class_name DiceTableFeed
extends RefCounted
## Every roll one seat hears about at the live table, as one stream of roll entries, each exactly once
## (D2-SYS-31 tray, D2-SYS-32 roll log). It only reads what the seat already receives, so it can never show more
## than the spoiler firewall lets through:
## - the turn view (TurnDesk.view_for): sheet rolls ("rolls"), the DM's calls for checks and saves, group and
##   secret calls ("calls"), and approved turns' rolls and contests ("declarations");
## - chat /r rolls (chat.message.posted events, already filtered per player by chat's Vis rule);
## - on the DM's PC, rolls the table's DiceHost makes for nobody in particular (combat: attacks, damage,
##   initiative), via take_result().
## Rolls are matched by their fairness receipt, so one seen twice (the host's dice, then the turn view) counts
## once. The first turn view only primes: a late joiner doesn't get every earlier roll thrown at once.
##
## An entry: {"key", "roller_id", "name", "label", "source": "sheet" | "call" | "turn" | "opposed" | "chat" | "host",
##   "hidden": bool (only the roller and the DM may see it), "secret": bool (behind the DM's screen),
##   "visible": bool (this viewer may see its dice), "faces": [{"sides", "value", "kept"}], "total": int,
##   "breakdown": String, "crit": bool, "fumble": bool, "result": RollResult dict ({} when not visible),
##   "receipt": Dictionary, "at": int (ms)}

signal rolled(entry: Dictionary)

const DM_ACTOR := "dm"
const MAX_REMEMBERED := 1000

var viewer := ""                 # this seat's actor
var is_dm := false
var names: Dictionary = {}       # actor -> display name (from the lobby)
var colors: Dictionary = {}      # actor -> Color (from the lobby)
var roles: Dictionary = {}       # actor -> lobby role ("dm", "co_dm", "player", ...)
var primed := false
## The first turn view normally only primes (the tray shouldn't throw old rolls). The roll log wants them:
## with this on, the first view's rolls are published too, oldest first.
var publish_history := false
var clock: Callable = func() -> int: return int(Time.get_unix_time_from_system() * 1000.0)

var _seen: Dictionary = {}
var _seen_order: Array[String] = []
var _net: Node
var _seat: ClientSession
var _host_dice: DiceHost


# ------------------------------------------------------------------------------------------------ binding

## Follows the Net autoload (NetService): its seat and, on the DM's PC, the table's dice. Call poll() now and
## then (the seat changes when a table opens, closes or reconnects).
func bind_net(net: Node) -> void:
	_net = net
	poll()


func poll() -> void:
	if _net == null or not is_instance_valid(_net):
		return
	var s: Variant = _net.get("seat")
	var h: Variant = _net.get("host")
	bind(s as ClientSession if s is ClientSession else null, (h as HostSession).dice if h is HostSession else null)


## Listens to one seat (its turn view, its chat events, its lobby) and, on the DM's PC, the table's dice.
func bind(seat: ClientSession, host_dice: DiceHost = null) -> void:
	if seat != _seat:
		_unbind_seat()
		_seat = seat
		primed = false
		if seat != null:
			seat.turns_changed.connect(_on_turns)
			seat.lobby_changed.connect(_on_lobby)
			if seat.store != null:
				seat.store.events_applied.connect(_on_events)
			_on_lobby(seat.lobby)
			if not seat.turns.is_empty():
				take_view(seat.turns)
	if host_dice != _host_dice:
		if _host_dice != null and _host_dice.rolled.is_connected(_on_host_rolled):
			_host_dice.rolled.disconnect(_on_host_rolled)
		_host_dice = host_dice
		if host_dice != null:
			host_dice.rolled.connect(_on_host_rolled)
	if _seat != null:
		viewer = _seat.actor
		is_dm = _seat.is_dm()


## Stops listening. keep_net: poll() binds again later (a screen leaving the tree for a moment).
func unbind(keep_net: bool = false) -> void:
	_unbind_seat()
	if _host_dice != null and _host_dice.rolled.is_connected(_on_host_rolled):
		_host_dice.rolled.disconnect(_on_host_rolled)
	_host_dice = null
	if not keep_net:
		_net = null


## Whether an actor rolls with the DM's dice (the DM, a co-DM).
func is_dm_actor(actor: String) -> bool:
	return actor == DM_ACTOR or str(roles.get(actor, "")) in ["dm", "co_dm"]


func _unbind_seat() -> void:
	if _seat == null or not is_instance_valid(_seat):
		_seat = null
		return
	if _seat.turns_changed.is_connected(_on_turns):
		_seat.turns_changed.disconnect(_on_turns)
	if _seat.lobby_changed.is_connected(_on_lobby):
		_seat.lobby_changed.disconnect(_on_lobby)
	if _seat.store != null and _seat.store.events_applied.is_connected(_on_events):
		_seat.store.events_applied.disconnect(_on_events)
	_seat = null


func _on_turns(view: Dictionary) -> void:
	if _seat != null:
		viewer = _seat.actor
		is_dm = _seat.is_dm()
	take_view(view)


func _on_events(applied: Array[GameEvent]) -> void:
	take_events(applied)


func _on_lobby(view: Dictionary) -> void:
	for p: Variant in view.get("people", []):
		if not p is Dictionary:
			continue
		var person: Dictionary = p
		var actor := str(person.get("actor", ""))
		if actor.is_empty():
			continue
		names[actor] = str(person.get("name", actor))
		roles[actor] = str(person.get("role", ""))
		var c: Variant = person.get("color")
		if c is Color:
			colors[actor] = c
		elif c is String and Color.html_is_valid(String(c)):
			colors[actor] = Color.html(String(c))


## The DM's PC: a roll the table's dice made for nobody in particular (the battle: attacks, damage,
## initiative). Rolls made for someone (sheet rolls, calls, turns) come with names and secrecy in the turn view.
func _on_host_rolled(result: RollResult) -> void:
	if result.request != null and not result.request.actor.is_empty():
		return
	take_result(result, DM_ACTOR, "DM")


# ------------------------------------------------------------------------------------------------ taking rolls


## A turn view (ClientSession.turns_changed). Returns the new entries (and emits `rolled` for each).
func take_view(view: Dictionary) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	for e: Variant in view.get("rolls", []):
		if not e is Dictionary:
			continue
		var r: Dictionary = e
		var res: Variant = r.get("result")
		found.append(_entry("sheet", "fr:" + str(r.get("id", "")), str(r.get("actor", "")), str(r.get("name", "")), str(r.get("label", "")),
			res as Dictionary if res is Dictionary else {}, bool(r.get("hidden", false)), false, int(r.get("at", 0))))
	for c: Variant in view.get("calls", []):
		if not c is Dictionary:
			continue
		var call: Dictionary = c
		var secret := bool(call.get("secret", false))
		var everyone: Array = (call.get("targets", []) as Array).duplicate() if call.get("targets") is Array else []
		if call.get("others") is Array:
			everyone.append_array(call["others"] as Array)  # the rest of a group roll, as any player may see it
		for tv: Variant in everyone:
			if not tv is Dictionary or not (tv as Dictionary).get("result") is Dictionary:
				continue
			var t: Dictionary = tv
			found.append(_entry("call", "call:%s:%s" % [str(call.get("id", "")), str(t.get("actor", ""))], str(t.get("actor", "")), str(t.get("name", "")),
				str(call.get("label", "")), t["result"], secret, secret, int(call.get("at", 0))))
	for dv: Variant in view.get("declarations", []):
		if not dv is Dictionary or not (dv as Dictionary).get("roll") is Dictionary:
			continue
		var d: Dictionary = dv
		var spec: Dictionary = d["roll"]
		var private := bool(d.get("private", false))
		if spec.get("result") is Dictionary:
			found.append(_entry("turn", "turn:" + str(d.get("id", "")), str(d.get("actor", "")), str(d.get("name", "")), str(spec.get("label", "")),
				spec["result"], private, false, int(d.get("at", 0))))
		if spec.get("opposed") is Dictionary:
			var who := str(spec.get("opponent", ""))
			found.append(_entry("opposed", "opp:" + str(d.get("id", "")), DM_ACTOR, "DM", who if not who.is_empty() else "Opponent",
				spec["opposed"], false, false, int(d.get("at", 0))))
	if not primed:
		primed = true
		if publish_history:
			found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["at"]) < int(b["at"]))
			return _publish(found)
		for e: Dictionary in found:
			_remember(e)
		return [] as Array[Dictionary]
	return _publish(found)


## Store events (GameEvent or {"type", "payload"}): chat rolls. Returns the new entries.
func take_events(events: Array) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	for ev: Variant in events:
		var type := ""
		var payload: Dictionary = {}
		if ev is GameEvent:
			type = String((ev as GameEvent).type)
			payload = (ev as GameEvent).payload
		elif ev is Dictionary:
			type = str((ev as Dictionary).get("type", ""))
			payload = (ev as Dictionary).get("payload", {}) if (ev as Dictionary).get("payload") is Dictionary else {}
		if type != "chat.message.posted" or not payload.get("message") is Dictionary:
			continue
		var m: Dictionary = payload["message"]
		if str(m.get("kind", "")) != "roll" or not m.get("roll") is Dictionary:
			continue
		var roll: Dictionary = m["roll"]
		var who := str(m.get("from", ""))
		var hidden := bool(m.get("hidden", false))
		var e := _blank("chat", "chat:" + str(m.get("id", "")), who, str(names.get(who, "")), str(roll.get("expr", "")), hidden, false, int(m.get("at_ms", 0)))
		e["visible"] = true  # chat only delivers what this seat may see
		e["faces"] = chat_faces(str(roll.get("detail", "")))
		e["total"] = int(roll.get("total", 0))
		e["breakdown"] = str(roll.get("detail", ""))
		found.append(e)
	return _publish(found)


## A roll seen directly (the DM's PC: DiceHost.rolled). Returns the entry, or {} if it was already seen.
func take_result(result: RollResult, roller_id: String = DM_ACTOR, roller_name: String = "", hidden: bool = false) -> Dictionary:
	var label := result.request.label if result.request != null else ""
	var e := _entry("host", "host:" + str(result.receipt.get("commitment", str(clock.call()))), roller_id, roller_name, label, result.to_dict(), hidden, false, int(clock.call()))
	var out := _publish([e] as Array[Dictionary])
	return out[0] if not out.is_empty() else {}


## Whether a roll (by its key or receipt commitment) was already seen.
func has_seen(key: String) -> bool:
	return _seen.has(key)


## "1d20 (14) + 5", "- 2d6 (3, 4) + 1d4 (2)" -> [{"sides": 20, "value": 14, "kept": true}, ...]
static func chat_faces(detail: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var re := RegEx.create_from_string("(\\d+)d(\\d+) \\(([0-9, ]+)\\)")
	for m: RegExMatch in re.search_all(detail):
		var sides := int(m.get_string(2))
		for v: String in m.get_string(3).split(",", false):
			out.append({"sides": sides, "value": int(v.strip_edges()), "kept": true})
	return out


## The dice of a RollResult dict, for the tray: [{"sides", "value", "kept"}].
static func faces_of(result: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for g: Variant in result.get("groups", []):
		if not g is Dictionary:
			continue
		for d: Variant in (g as Dictionary).get("dice", []):
			if d is Dictionary:
				var die: Dictionary = d
				out.append({"sides": int(die.get("sides", 0)), "value": int(die.get("raw", die.get("value", 0))), "kept": bool(die.get("kept", true))})
	return out


# ------------------------------------------------------------------------------------------------ inside

func _entry(source: String, key: String, actor: String, actor_name: String, label: String, result: Dictionary, hidden: bool, secret: bool, at: int) -> Dictionary:
	var e := _blank(source, key, actor, actor_name, label, hidden, secret, at)
	var may_see := not result.is_empty() and (is_dm or not (hidden or secret) or actor == viewer)
	e["visible"] = may_see
	if not may_see and not is_dm and actor != viewer:
		e["label"] = ""  # not even what was rolled
	if may_see:
		var receipt: Dictionary = result.get("receipt", {}) if result.get("receipt") is Dictionary else {}
		e["result"] = result
		e["receipt"] = receipt
		e["faces"] = faces_of(result)
		e["total"] = int(result.get("total", 0))
		e["breakdown"] = str(result.get("breakdown", ""))
		e["crit"] = bool(result.get("crit", false))
		e["fumble"] = bool(result.get("fumble", false))
		var commitment := str(receipt.get("commitment", ""))
		if not commitment.is_empty():
			e["commitment"] = commitment
		if label.is_empty() and result.get("request") is Dictionary:
			e["label"] = str((result["request"] as Dictionary).get("label", ""))
	return e


func _blank(source: String, key: String, actor: String, actor_name: String, label: String, hidden: bool, secret: bool, at: int) -> Dictionary:
	var who := actor if not actor.is_empty() else DM_ACTOR
	var shown := actor_name
	if shown.is_empty():
		shown = str(names.get(who, "DM" if who == DM_ACTOR else who))
	return {"key": key, "roller_id": who, "name": shown, "label": label, "source": source, "hidden": hidden, "secret": secret,
		"visible": false, "faces": [] as Array[Dictionary], "total": 0, "breakdown": "", "crit": false, "fumble": false,
		"result": {}, "receipt": {}, "at": at if at > 0 else int(clock.call()), "mine": who == viewer}


func _publish(found: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Dictionary in found:
		if _seen.has(str(e["key"])) or (e.has("commitment") and _seen.has(str(e["commitment"]))):
			_remember(e)
			continue
		_remember(e)
		out.append(e)
	for e: Dictionary in out:
		rolled.emit(e)
	return out


func _remember(e: Dictionary) -> void:
	for k: String in [str(e["key"]), str(e.get("commitment", ""))]:
		if k.is_empty() or _seen.has(k):
			continue
		_seen[k] = true
		_seen_order.append(k)
	while _seen_order.size() > MAX_REMEMBERED:
		_seen.erase(_seen_order.pop_front())
