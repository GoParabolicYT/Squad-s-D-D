extends Node
## One seat of the session rehearsal (tools/dev/session_rehearsal.ps1): a DM and four friends as separate
## Godot processes over real UDP, through the real Net, Store and lobby, playing the prototype flow:
##
##   host, join by pasted invite, seats by name, ready → set the scene (players' actions refused) → reveal →
##   Sam declares, the DM asks for Stealth (hidden DC), Sam rolls, the DM resolves → the DM asks everyone for
##   a group Perception check → Kim's line drops (the DM pilots Brisky) and Kim reconnects to the same seat →
##   the DM closes the table and everyone hears why.
##
## User args: --role=dm|player --name=Sam --code-file=PATH --port=N
## Prints "REHEARSAL <step>" as it goes and "REHEARSAL OK ..." or "REHEARSAL FAIL ..." at the end.

const TIMEOUT_MS := 330000
## Six seats: the party's five starters and the generic sixth hero (a placeholder until the owner supplies one).
const PLAYERS := {"Sam": "avander", "Kim": "brisky", "Lee": "itachi", "Ash": "greythorn", "Ren": "vax", "Mo": "hero6"}

var role := ""
var display_name := ""
var code_file := ""

var _step := "start"
var _started := 0
var _done := false
var _decl_id := ""
var _call_id := ""
var _dropped_once := false
var _saw_dm_pilot := false

# Day 2 (D2-SYS-66): the DM announces each step in chat ("STEP <name>"); every player checks it on their own PC
# and raises a hand; the DM goes on once it has seen the hands go down and all six come back up.
const CLEARING := "area_d2c1_clearing"
const ROAD := "area_d2c3_road"
const DAY2: Array[String] = ["clearing", "hidden", "fight", "wave", "flee", "aftermath", "road"]
const DAY2_WHAT := {"clearing": "the clearing at night (story sky, hero tokens, exhaustion)", "hidden": "three ghouls hidden in the grass",
	"fight": "they break cover: lightning, combat", "wave": "a second wave of two", "flee": "a group Dexterity save to break for the road",
	"aftermath": "the fight ends, a short rest", "road": "four days on the road to Silverstream, by day"}
var _d2 := -1
var _d2_hands_down := false
var _d2_at := 0
var _d2_fixed := false
var _seen_step := ""
var _checked_step := ""


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() == 2:
			match kv[0]:
				"role": role = kv[1]
				"name": display_name = kv[1]
				"code-file": code_file = kv[1]
	_started = Time.get_ticks_msec()
	Net.join_state_changed.connect(_on_join_state)
	Store.refused.connect(_on_refused)
	if role == "dm":
		_host()
	else:
		_go("waiting for the invite")


func _go(step: String) -> void:
	_step = step
	print("REHEARSAL %s: %s" % [display_name if role != "dm" else "DM", step])


func _process(_d: float) -> void:
	if _done:
		return
	if Time.get_ticks_msec() - _started > TIMEOUT_MS:
		_finish(false, "timed out while: " + _step)
		return
	if role == "dm":
		_dm_tick()
	else:
		_player_tick()


# ------------------------------------------------------------------------------------------------ the DM

func _host() -> void:
	var setup := TableSetup.preset(TableSetup.PRESET_OUR_CAMPAIGN)
	setup["connection/address"] = "this_pc"
	setup["connection/open_router"] = false
	setup["seats/absent"] = "dm_pilots"
	setup["table/dm_notes"] = "REHEARSAL-DM-ONLY-NOTE"
	var seats: Array = []
	for who: String in PLAYERS:
		seats.append({"id": PLAYERS[who], "character": "Hero 6" if PLAYERS[who] == "hero6" else String(PLAYERS[who]).capitalize(), "player": who})
	setup["seats"] = seats
	var r := Net.host_online(setup, "", true)  # the OS picks a free port (QA-025); the code carries it
	if not r.ok:
		_finish(false, "couldn't host: " + r.message)
		return
	var f := FileAccess.open(code_file, FileAccess.WRITE)
	f.store_string(Net.invite.invite_message())
	f.close()
	_go("gathering the party")


func _dm_tick() -> void:
	if Net.seat == null:
		return
	var view := Net.seat.lobby
	var turns := Net.seat.turns
	match _step:
		"gathering the party":
			if _count(view, func(p: Dictionary) -> bool: return p["role"] == "player" and p["ready"] and not String(p["seat"]).is_empty()) == PLAYERS.size():
				Net.seat.lobby_request("start")
				Net.seat.lobby_request("set_scene", {"note": "rehearsal"})
				_go("setting the scene (players should be refused)")
		"setting the scene (players should be refused)":
			if _count(view, func(p: Dictionary) -> bool: return bool(p["hand"])) == PLAYERS.size():
				Net.seat.lobby_request("lower_hands")
				Net.seat.lobby_request("reveal_scene")
				_go("waiting for Sam's declaration")
		"waiting for Sam's declaration":
			for d: Variant in turns.get("declarations", []):
				if String((d as Dictionary)["status"]) == "pending":
					_decl_id = String((d as Dictionary)["id"])
					Net.seat.turn_request("roll", {"id": _decl_id, "label": "Stealth", "dc": 10, "dc_hidden": true})
					_go("waiting for Sam's Stealth roll")
		"waiting for Sam's Stealth roll":
			if _status_of(turns, _decl_id) == "rolled":
				Net.seat.turn_request("resolve", {"id": _decl_id, "success": true, "note": "rehearsal"})
				Net.seat.turn_request("call", {"who": ["all"], "label": "Perception", "dc": 5, "group": true})
				_go("everyone rolls Perception")
		"everyone rolls Perception":
			for c: Variant in turns.get("calls", []):
				var call := c as Dictionary
				if String(call["label"]) == "Perception" and String(call["status"]) == "closed":
					_go("waiting for Kim to drop and come back")
		"waiting for Kim to drop and come back":
			for s: Variant in view.get("seats", []):
				if String((s as Dictionary)["id"]) == "brisky" and String((s as Dictionary).get("controller", "")) == "dm":
					_saw_dm_pilot = true
			var kim := _person(view, "Kim")
			if _saw_dm_pilot and not kim.is_empty() and String(kim["status"]) == "here" and String(kim["seat"]) == "brisky":
				_d2 = 0
				_day2_do(DAY2[0])
		_:
			if _step.begins_with("day 2"):
				_dm_day2(view)


# ------------------------------------------------------------------------------------------------ day 2, the DM

func _host_state() -> Dictionary:
	return Net.host_store.state if Net.host_store != null else {}


func _req(type: StringName, payload: Dictionary) -> void:
	var r := Net.seat.request(type, payload)
	if not r.ok:
		_finish(false, "DM couldn't send %s: %s" % [type, r.message])


func _dm_day2(view: Dictionary) -> void:
	var step := DAY2[_d2]
	if not _d2_fixed and Time.get_ticks_msec() - _d2_at > 1500:
		_d2_fixed = true
		_day2_fixups(step)
	var hands := _count(view, func(p: Dictionary) -> bool: return p["role"] == "player" and bool(p["hand"]))
	if not _d2_hands_down:
		_d2_hands_down = hands == 0
		return
	if hands < PLAYERS.size():
		return
	_d2 += 1
	if _d2 >= DAY2.size():
		_go("closing the table")
		Net.stop()
		_finish(true, "DM: hosted, gathered 6, scene gate, declaration + hidden-DC roll + resolve, group Perception, DM piloted Brisky while Kim dropped, Kim back in his seat; DAY 2: " + ", ".join(DAY2))
		return
	_day2_do(DAY2[_d2])


## What the DM does for a step, then the announcement.
func _day2_do(step: String) -> void:
	var st := _host_state()
	var linked := LobbyHeroes.linked(st)
	match step:
		"clearing":
			_req(TableModule.MAP_CREATE, {"id": CLEARING, "name": "The tall-grass clearing", "cols": 24, "rows": 24, "ambient": "dim", "activate": true})
			var i := 0
			for who: String in PLAYERS:
				_req(TokenModule.CREATE, {"map": CLEARING, "token": {"id": "hero_" + String(PLAYERS[who]), "name": who, "hero": String(PLAYERS[who]), "at": [9.5 + i, 12.5]}})
				i += 1
			for hero: String in linked:
				_req(CharacterModule.CONDITION_ADD, {"id": String(linked[hero]), "condition": "exhaustion", "level": 2, "source": "the winery"})
		"hidden":
			var preset := EncounterPresets.find("d2c1_ghoul_ambush")
			var groups: Array = preset.get("groups", [{"monster": "ghoul", "name": "Ghoul", "count": 3, "hidden": true}])
			for c in EnemySpawner.spawn_commands(st, CLEARING, groups, Vector2(4, 4), true):
				_req(c.type, c.payload)
		"fight":
			var ghouls: Array = _ghoul_ids(st)
			for c in EnemySpawner.reveal_commands(CLEARING, ghouls):
				_req(c.type, c.payload)
			_req(PowersModule.CAST, {"map": CLEARING, "power": "lightning_strike", "at": [4.5, 4.5], "seed": 7})
			var specs: Array = []
			var n := 20
			for hero: String in linked:
				specs.append({"token": {"map": CLEARING, "id": "hero_" + hero}, "name": hero.capitalize(), "character": String(linked[hero]), "init": n, "tiebreak": n})
				n -= 1
			for g: Variant in ghouls:
				specs.append(CombatRunner.token_spec(st, CLEARING, String(g)).merged({"init": n, "tiebreak": n}))
				n -= 1
			_req(CombatModule.START, {"combatants": specs})
		"wave":
			for c in EnemySpawner.spawn_commands(st, CLEARING, [{"monster": "ghoul", "name": "Ghoul", "count": 2}], Vector2(20, 20), false):
				_req(c.type, c.payload)
		"flee":
			var r := Net.seat.turn_request("call", {"who": ["all"], "label": "Dexterity save", "dc": 12, "dc_hidden": true, "group": true})
			if not r.ok:
				_finish(false, "flee call: " + r.message)
		"aftermath":
			_req(CombatModule.END, {})
			var ids: Array = []
			for hero: String in linked:
				ids.append(String(linked[hero]))
			_req(CharacterModule.GROUP_REST, {"ids": ids, "kind": "short_rest"})
			for c in EnemySpawner.remove_commands(CLEARING, _ghoul_ids(st)):
				_req(c.type, c.payload)
		"road":
			_req(CalendarModule.ADVANCE, {"days": 4, "why": "The road to Silverstream"})
			_req(TableModule.MAP_CREATE, {"id": ROAD, "name": "The road to Silverstream", "cols": 20, "rows": 40, "activate": true})
	_d2_at = Time.get_ticks_msec()
	_d2_fixed = false
	_d2_hands_down = false
	Net.seat.lobby_request("lower_hands")
	_req(ChatModule.POST, {"kind": "broadcast", "text": "STEP " + step})
	_go("day 2: %s" % DAY2_WHAT[step])


## A moment after a step: checks on the DM's own PC, and the sky's fallback when this PC has no story file.
func _day2_fixups(step: String) -> void:
	var st := _host_state()
	match step:
		"clearing":
			if PowersModule.sky_entry(st, CLEARING).is_empty():
				_req(PowersModule.SKY_SET, {"map": CLEARING, "sky": {"phase": "night"}, "weather": {"kind": "fog", "intensity": 0.25}})
		"hidden":
			if _ghoul_ids(st).size() != 3:
				_finish(false, "DM: expected 3 hidden ghouls, the table has %d" % _ghoul_ids(st).size())
		"road":
			if PowersModule.sky_entry(st, ROAD).is_empty():
				_req(PowersModule.SKY_SET, {"map": ROAD, "sky": {"phase": "day"}})


func _ghoul_ids(st: Dictionary) -> Array:
	for e in EnemySpawner.enemies_on(st, CLEARING):
		if String(e["name"]) == "Ghoul":
			return e["ids"]
	return []


# ------------------------------------------------------------------------------------------------ day 2, a player

## The DM's newest "STEP" announcement in the chat ("" when none).
func _announced() -> String:
	var log := ChatModule.log_of(Net.seat.store.state)
	for i in range(log.size() - 1, -1, -1):
		var m: Dictionary = log[i]
		if String(m.get("kind", "")) == "broadcast" and String(m.get("text", "")).begins_with("STEP "):
			return String(m["text"]).substr(5)
	return ""


func _player_day2() -> void:
	var step := _announced()
	if step.is_empty() or step == _checked_step:
		return
	if step != _seen_step:
		_seen_step = step
		_go("day 2 check: %s" % step)
	if _day2_check(step):
		_checked_step = step
		Net.seat.lobby_request("hand", {"up": true})


func _visible_ghouls(st: Dictionary) -> int:
	var n := 0
	var toks: Variant = StateStore.read(st, "table/maps/%s/tokens" % CLEARING, {})
	if toks is Dictionary:
		for t: Variant in (toks as Dictionary).values():
			if String((t as Dictionary).get("name", "")).begins_with("Ghoul"):
				n += 1
	return n


## What this player's PC must show for a step (only what a player may know).
func _day2_check(step: String) -> bool:
	var st := Net.seat.store.state
	var active := String(StateStore.read(st, "table/active_map", ""))
	match step:
		"clearing":
			var mine: Variant = StateStore.read(st, "table/maps/%s/tokens/hero_%s" % [CLEARING, String(PLAYERS[display_name])], {})
			var night := String(PowersModule.sky(st, CLEARING)["phase"]) == "night"
			return active == CLEARING and night and mine is Dictionary and not (mine as Dictionary).is_empty()
		"hidden":
			if _visible_ghouls(st) > 0:
				_finish(false, "%s's PC received a hidden ghoul" % display_name)
			return active == CLEARING
		"fight":
			var cast := false
			for c: Variant in PowersModule.casts(st):
				cast = cast or String((c as Dictionary).get("power", "")) == "lightning_strike"
			return _visible_ghouls(st) == 3 and CombatState.is_active(st) and cast
		"wave":
			return _visible_ghouls(st) == 5
		"flee":
			for c: Variant in Net.seat.turns.get("calls", []):
				var call := c as Dictionary
				if String(call["label"]) != "Dexterity save":
					continue
				var own: Array = call.get("targets", [])
				var rolled := 0
				for o: Variant in call.get("others", []):
					if (o as Dictionary).has("result"):
						rolled += 1
				return not own.is_empty() and (own[0] as Dictionary).has("result") and rolled == PLAYERS.size() - 1
			return false
		"aftermath":
			return not CombatState.is_active(st) and _visible_ghouls(st) == 0
		"road":
			return active == ROAD and String(PowersModule.sky(st, ROAD)["phase"]) == "day"
	return false


## Every roll call this player is asked for, answered.
func _answer_calls() -> void:
	for c: Variant in Net.seat.turns.get("calls", []):
		var call := c as Dictionary
		var own: Array = call.get("targets", [])
		if own.is_empty():
			continue
		var t: Dictionary = own[0]
		if String(call["status"]) == "open" and not t.has("result") and String(call["id"]) != _call_id:
			_call_id = String(call["id"])
			Net.seat.turn_request("call_roll", {"id": call["id"], "seed": display_name})


# ------------------------------------------------------------------------------------------------ a friend

func _player_tick() -> void:
	var at_table := Net.seat != null and Net.seat.is_joined() and String(Net.seat.lobby.get("phase", "")) == "playing"
	if at_table and (_step in ["playing", "waiting for the DM to close"] or _step.begins_with("day 2")):
		_answer_calls()
		_player_day2()
	match _step:
		"waiting for the invite":
			if FileAccess.file_exists(code_file):
				var code := InviteCode.read(FileAccess.get_file_as_string(code_file))
				if code.ok:
					_go("joining")
					var r := Net.join(code.value, display_name)
					if not r.ok:
						_finish(false, "join: " + r.message)
		"in the lobby":
			if Net.seat != null and String((Net.seat.lobby.get("you", {}) as Dictionary).get("seat", "")) == String(PLAYERS[display_name]):
				Net.seat.lobby_request("ready", {"ready": true})
				_go("ready, waiting for the scene")
		"ready, waiting for the scene":
			if Net.seat != null and String(Net.seat.lobby.get("phase", "")) == "prep":
				_go("trying to act while the DM sets the scene")
				Store.request(CounterModule.ADD, {"amount": 1})
		"refused as expected":
			if Net.seat != null and String(Net.seat.lobby.get("phase", "")) == "playing":
				if display_name == "Sam":
					Net.seat.turn_request("submit", {"intent": "Sneak past the guard", "steps": [{"kind": "move", "text": "behind the crates"}, {"kind": "action", "text": "Stealth"}]})
				_go("playing")
		"playing":
			if Net.seat == null:
				return
			for d: Variant in Net.seat.turns.get("declarations", []):
				var dd := d as Dictionary
				if String(dd["actor"]) == Net.seat.actor and String(dd["status"]) == "roll":
					Net.seat.turn_request("roll_now", {"id": dd["id"], "seed": display_name})
			for c: Variant in Net.seat.turns.get("calls", []):
				var call := c as Dictionary
				if String(call["status"]) == "closed" and display_name == "Kim" and not _dropped_once:
					_dropped_once = true
					_go("dropping my connection on purpose")
					Net.seat.transport.close()  # the cable is pulled: Net reconnects by itself
				elif String(call["status"]) == "closed" and display_name != "Kim" and _step == "playing":
					_go("waiting for the DM to close")


func _on_join_state(state: StringName, text: String) -> void:
	if role == "dm" or _done:
		return
	match state:
		&"joined":
			if _dropped_once:
				var seat_id := String((Net.seat.lobby.get("you", {}) as Dictionary).get("seat", ""))
				if seat_id == String(PLAYERS[display_name]) and String(Net.seat.lobby.get("phase", "")) == "playing":
					_go("back in my seat, in the running session")
					_step = "waiting for the DM to close"
				else:
					_finish(false, "came back to seat '%s', phase %s" % [seat_id, Net.seat.lobby.get("phase", "")])
			else:
				if JSON.stringify(Net.seat.lobby).contains("REHEARSAL-DM-ONLY-NOTE"):
					_finish(false, "a DM-only note reached a player")
					return
				_go("in the lobby")
		&"failed":
			if (_step == "waiting for the DM to close" or _step.begins_with("day 2")) and text.contains("closed the table"):
				if _checked_step != DAY2[DAY2.size() - 1]:
					_finish(false, "%s: the table closed before day 2 finished (last check: %s)" % [display_name, _checked_step])
					return
				_finish(true, "%s: joined, seated as %s, refused during prep, rolled, %s; day 2 checks passed (%s); told the table closed" % [display_name, PLAYERS[display_name], "dropped and came back" if _dropped_once else "stayed connected", ", ".join(DAY2)])
			else:
				_finish(false, "%s failed while %s: %s" % [display_name, _step, text])


func _on_refused(message: String) -> void:
	if _step == "trying to act while the DM sets the scene" and message.contains("setting the scene"):
		_go("refused as expected")
		Net.seat.lobby_request("hand", {"up": true})  # tells the DM this check passed


# ------------------------------------------------------------------------------------------------ helpers

func _count(view: Dictionary, test: Callable) -> int:
	var n := 0
	for p: Variant in view.get("people", []):
		if bool(test.call(p as Dictionary)):
			n += 1
	return n


func _person(view: Dictionary, who: String) -> Dictionary:
	for p: Variant in view.get("people", []):
		if String((p as Dictionary)["name"]) == who:
			return p as Dictionary
	return {}


func _status_of(turns: Dictionary, id: String) -> String:
	for d: Variant in turns.get("declarations", []):
		if String((d as Dictionary)["id"]) == id:
			return String((d as Dictionary)["status"])
	return ""


func _finish(ok: bool, what: String) -> void:
	if _done:
		return
	_done = true
	print("REHEARSAL %s %s" % ["OK" if ok else "FAIL", what])
	await get_tree().create_timer(0.6).timeout
	get_tree().quit(0 if ok else 1)
