class_name PresenceModule
extends RefCounted
## Presence (MASTER_PLAN 3.11), the parts TableLobby doesn't already keep (it has ready, raised hand, away,
## colour and ping): a status with a short note ("brb, pizza's here"), who is typing in chat, and the
## connection-quality badge.
##
##   Modules.registry():      PresenceModule.register(reg)
##   Modules.initial_state(): PresenceModule.initial(state)
##   A player list row:       PresenceModule.row(lobby_person, state, now_ms, ping, loss)
##
## state["presence"] = {"people": {actor: {"status": "here"|"brb"|"afk"|"busy", "note": "", "typing_at": ms}}}
## Typing is stored as when it started, and counts for typing_expires_ms only, so a lost "stopped typing"
## can never leave someone typing forever. Everyone may only change their own presence.
##
## Typing changes often, so it has its own event (TYPED), listed in AMBIENT: chatter, not a table action, so
## Undo and Redo step over it.

const SET_STATUS := &"presence.status.set"
const TYPING := &"presence.typing.set"
const CHANGED := &"presence.changed"
const TYPED := &"presence.typing.changed"
## Typing is chatter: Undo and Redo step over it (ActionRegistry.ambient). Status changes stay undoable.
const AMBIENT: Array[StringName] = [TYPED]
const ROOT := "presence"
const DATA_PATH := "res://core/presence/data/presence.json"

static func register(reg: ActionRegistry) -> void:
	reg.command(SET_STATUS, _handle_status)
	reg.command(TYPING, _handle_typing)
	reg.event(CHANGED, _reduce, _invert, _describe)
	reg.event(TYPED, _reduce, _invert, _describe)
	reg.ambient(AMBIENT)
	# The spoiler firewall's own events (net.root), known to every PC's registry. Presence is always
	# registered, so it carries this line until ActionRegistry registers them itself (ticket to phase1).
	Visibility.register(reg)


static func initial(state: Dictionary) -> void:
	state["presence"] = {"people": {}}


## The module's data file. Read each time (it's small): a static cache would outlive the tests and show up
## as leaks at exit (docs/adr/0006-no-self-type-checks.md).
## Presence is the same for everyone (the spoiler firewall, core/net/visibility.gd, asks).
static func project(state: Dictionary, _viewer: Dictionary) -> Dictionary:
	var raw: Variant = state.get(ROOT, {})
	return (raw as Dictionary).duplicate(true) if raw is Dictionary else {}


## Events here carry nothing secret: send them as they are.
const EVENTS_CARRY_VIS := true


## The firewall's per-player copy of a presence event: the event itself (status, typing and away notes are
## for the whole table). Without this, every "is typing" sent every player a whole new snapshot: 798 of the
## 1740 snapshots in the stress campaign's first run (tools/dev/stress/resync_census.gd).
static func project_event(e: Dictionary, _viewer: Dictionary, _state: Dictionary) -> Dictionary:
	return e


static func data() -> Dictionary:
	var r := JsonUtil.read_file(DATA_PATH)
	return r.value if r.ok and r.value is Dictionary else {}


## {"status", "note", "typing_at"} for `actor` (status "here" when they never set one).
static func of(state: Dictionary, actor: String) -> Dictionary:
	var p: Variant = StateStore.read(state, "%s/people/%s" % [ROOT, actor])
	var d: Dictionary = p if p is Dictionary else {}
	return {"status": String(d.get("status", "here")), "note": String(d.get("note", "")), "typing_at": int(d.get("typing_at", 0))}


static func is_typing(state: Dictionary, actor: String, now_ms: int) -> bool:
	var at := int(of(state, actor)["typing_at"])
	return at > 0 and now_ms - at < int(data().get("typing_expires_ms", 6000))


## Actors typing right now, except `me`: for "Brisk is typing..." under the chat box.
static func typing(state: Dictionary, now_ms: int, me: String = "") -> Array[String]:
	var out: Array[String] = []
	var people: Variant = StateStore.read(state, ROOT + "/people", {})
	for actor: Variant in (people as Dictionary if people is Dictionary else {}):
		if String(actor) != me and is_typing(state, String(actor), now_ms):
			out.append(String(actor))
	out.sort()
	return out


## "Brisk is typing…", "Brisk and Thorn are typing…", "3 people are typing…", or "".
static func typing_line(names: Array[String]) -> String:
	match names.size():
		0:
			return ""
		1:
			return "%s is typing…" % names[0]
		2:
			return "%s and %s are typing…" % [names[0], names[1]]
	return "%d people are typing…" % names.size()


## The connection badge from a ping (ms, -1 unknown) and packet loss (0..1). local: the DM's own seats.
static func quality(ping_ms: int, loss: float = 0.0, local: bool = false) -> Dictionary:
	if local:
		return (data().get("quality_local", {}) as Dictionary).duplicate()
	if ping_ms < 0:
		return (data().get("quality_unknown", {}) as Dictionary).duplicate()
	for q: Variant in data().get("quality", []):
		var grade: Dictionary = q
		if ping_ms <= int(grade.get("max_ping_ms", 0)) and loss <= float(grade.get("max_loss", 0.0)):
			return grade.duplicate()
	return (data().get("quality", [{}]) as Array).back().duplicate()


static func status_info(status: String) -> Dictionary:
	var all: Dictionary = data().get("statuses", {})
	return (all.get(status, all.get("here", {})) as Dictionary).duplicate()


## Everything a player-list row shows about one person: TableLobby's public person plus this module's
## status, note, typing and quality. `person` is from the lobby view (TableLobby.public).
static func row(person: Dictionary, state: Dictionary, now_ms: int, ping_ms: int = -2, loss: float = 0.0) -> Dictionary:
	var actor := String(person.get("actor", ""))
	var mine := of(state, actor)
	var out := person.duplicate()
	out["presence"] = mine["status"]
	out["presence_info"] = status_info(String(mine["status"]))
	out["note"] = mine["note"]
	out["typing"] = is_typing(state, actor, now_ms)
	var p := ping_ms if ping_ms != -2 else int(person.get("ping", -1))
	out["quality"] = quality(p, loss, actor == "dm")
	return out


# ------------------------------------------------------------------------------------------------ commands

static func _handle_status(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if ctx.role == CommandContext.SPECTATOR:
		return Result.fail(&"spectator", _say("spectator"))
	var status := ChatModule.text_of(cmd.payload.get("status", "here"))  # stress campaign: no script errors from odd values
	if not (data().get("statuses", {}) as Dictionary).has(status):
		return Result.fail(&"bad_status", _say("bad_status"))
	var note := ChatModule.text_of(cmd.payload.get("note", "")).strip_edges()
	var max_note := int(data().get("max_note", 60))
	if note.length() > max_note:
		return Result.fail(&"note_too_long", _say("note_too_long", {"max": max_note}))
	var before := of(state, ctx.actor)
	if before["status"] == status and before["note"] == note:
		return Result.success([])
	return Result.success([_change(ctx.actor, {"status": before["status"], "note": before["note"]}, {"status": status, "note": note})])


static func _handle_typing(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var on_raw: Variant = cmd.payload.get("on", true)
	var on: bool = on_raw if on_raw is bool else true
	var before := of(state, ctx.actor)
	var was := int(before["typing_at"])
	if not on and was == 0:
		return Result.success([])
	# Still typing: only refresh once in a while, so typing doesn't flood the table with events.
	if on and was > 0 and ctx.now_ms - was < int(data().get("typing_resend_ms", 3000)):
		return Result.success([])
	var spec := _change(ctx.actor, {"typing_at": was}, {"typing_at": ctx.now_ms if on else 0})
	spec["type"] = TYPED
	return Result.success([spec])


static func _change(actor: String, before: Dictionary, after: Dictionary) -> Dictionary:
	return {"type": CHANGED, "payload": {"actor": actor, "before": before, "after": after}}


# ------------------------------------------------------------------------------------------------ events

static func _reduce(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var root: Dictionary = state.get_or_add(ROOT, {"people": {}})
	var people: Dictionary = root.get_or_add("people", {})
	var actor := String(e.payload.get("actor", ""))
	var p: Dictionary = people.get_or_add(actor, {})
	var after: Dictionary = e.payload.get("after", {})
	for k: String in after:
		p[k] = after[k]
	return PackedStringArray([ROOT])


static func _invert(e: GameEvent) -> Array:
	return [{"type": e.type, "payload": {"actor": e.payload.get("actor", ""), "before": e.payload.get("after", {}), "after": e.payload.get("before", {})}}]


static func _describe(e: GameEvent) -> String:
	var after: Dictionary = e.payload.get("after", {})
	if after.has("status"):
		return "Set status to %s" % String(status_info(String(after["status"])).get("label", after["status"]))
	return "Typing" if int(after.get("typing_at", 0)) > 0 else "Stopped typing"


static func _say(key: String, values: Dictionary = {}) -> String:
	return String((data().get("text", {}) as Dictionary).get(key, key)).format(values)
