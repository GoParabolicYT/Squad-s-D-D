class_name SessionModule
extends RefCounted
## The session record and Session Zero (Phases 9.13, 9.14). The table's phase (lobby, setting the scene,
## playing, break), seats, roles, the X-card, stepping away, Lines & Veils and the safety switches belong to
## the lobby (core/lobby: TableLobby and TableSetup); the DM command center reads and changes them there.
## This module keeps what the story needs:
## - the story roster: which character each player plays, in which party, reading which languages (the
##   spoiler firewall's viewers come from it: StoryModules.viewer_for);
## - sessions: numbered, with when they started and ended (in event numbers too, so "Previously on..." and
##   the recap know what happened), attendance, the DM's "Previously on..." text, the recap, and XP;
## - Stars & Wishes feedback;
## - the Session Zero checklist (the lobby has no place for it yet; see core/session/data/session_zero.json).
##
## state["session"] = {
##   "current": <session number, 0 before the first>,
##   "roster": {player_id: {"name", "character", "party", "languages": [..], "hero", "chr", "color"}},
##   "parties": {id: {"name"}},
##   "sessions": {"<n>": {"n", "title", "started_ms", "ended_ms", "start_seq", "end_seq", "world_start",
##                        "world_end", "attendance": {player_id: present | absent | late | away},
##                        "previously", "previously_public", "recap", "recap_public", "xp", "next_previously"}},
##   "feedback": [{"id", "session", "kind": star | wish, "text", "seq"}],
##   "zero": {item: {"status", "note"}}
## }

const SET_PLAYER := &"session.roster.set"
const REMOVE_PLAYER := &"session.roster.remove"
const SET_PARTY := &"session.party.set"
const START := &"session.session.start"
const END := &"session.session.end"
const ATTENDANCE := &"session.attendance.set"
const SET_RECORD := &"session.record.set"         # previously / recap / xp / title, and making them public
const FEEDBACK := &"session.feedback.add"
const ZERO := &"session.zero.set"

const CHANGED := &"session.changed"
const STARTED := &"session.session.started"
const UNSTARTED := &"session.session.unstarted"
const ENDED := &"session.session.ended"
const REOPENED := &"session.session.reopened"
const LIST_ADDED := &"session.list.added"
const LIST_REMOVED := &"session.list.removed"

const ROOT := "session"
const ZERO_FILE := "res://core/session/data/session_zero.json"
const STATUSES: Array[String] = ["present", "absent", "late", "away"]
const ZERO_STATUSES: Array[String] = ["", "agreed", "talk", "no"]
const LISTS: Array[String] = ["feedback"]

static var _zero: Dictionary = {}


static func register(reg: ActionRegistry) -> void:
	reg.command(SET_PLAYER, _handle_set_player)
	reg.command(REMOVE_PLAYER, _handle_remove_player)
	reg.command(SET_PARTY, _handle_set_party)
	reg.command(START, _handle_start)
	reg.command(END, _handle_end)
	reg.command(ATTENDANCE, _handle_attendance)
	reg.command(SET_RECORD, _handle_record)
	reg.command(FEEDBACK, _handle_feedback)
	reg.command(ZERO, _handle_zero)
	reg.event(CHANGED, _reduce_changed, _invert_changed, _describe_changed)
	reg.event(STARTED, _reduce_started, _invert_started, _describe_session)
	reg.event(UNSTARTED, _reduce_unstarted, _invert_unstarted, _describe_session)
	reg.event(ENDED, _reduce_ended, _invert_ended, _describe_session)
	reg.event(REOPENED, _reduce_reopened, _invert_reopened, _describe_session)
	reg.event(LIST_ADDED, _reduce_list_added, _invert_list_added, _describe_list)
	reg.event(LIST_REMOVED, _reduce_list_removed, _invert_list_removed, _describe_list)


static func initial(state: Dictionary) -> void:
	state["session"] = {"current": 0, "roster": {}, "parties": {}, "sessions": {}, "feedback": [], "zero": {}}


# ------------------------------------------------------------------------------------------------ reading

static func data(state: Dictionary) -> Dictionary:
	return StoryUtil.dict_at(state, ROOT)


static func roster(state: Dictionary) -> Dictionary:
	return StoryUtil.dict_at(state, ROOT + "/roster")


static func roster_entry(state: Dictionary, player_id: String) -> Dictionary:
	return StoryUtil.dict_at(state, ROOT + "/roster/" + player_id)


static func current_number(state: Dictionary) -> int:
	return int(StateStore.read(state, ROOT + "/current", 0))


static func record(state: Dictionary, n: int) -> Dictionary:
	return StoryUtil.dict_at(state, "%s/sessions/%d" % [ROOT, n])


static func current(state: Dictionary) -> Dictionary:
	return record(state, current_number(state))


## The last session that has ended (for "what changed since last session"), or {}.
static func last_finished(state: Dictionary) -> Dictionary:
	var n := current_number(state)
	while n > 0:
		var r := record(state, n)
		if int(r.get("end_seq", 0)) > 0:
			return r
		n -= 1
	return {}


static func display_name(state: Dictionary, player_id: String) -> String:
	var r := roster_entry(state, player_id)
	var c := String(r.get("character", ""))
	return String(r.get("name", c if not c.is_empty() else player_id))


## The Session Zero items from core/session/data/session_zero.json.
static func zero_items() -> Array:
	return _zero_data().get("items", [])


static func zero_status_names() -> Dictionary:
	return _zero_data().get("statuses", {})


static func _zero_data() -> Dictionary:
	if _zero.is_empty():
		var r := JsonUtil.read_file(ZERO_FILE)
		_zero = r.value if r.ok and r.value is Dictionary else {"items": [], "statuses": {}}
	return _zero


# ------------------------------------------------------------------------------------------------ commands

static func _change(state: Dictionary, changes: Dictionary, what: String) -> Array:
	var specs := StoryUtil.changed_specs(CHANGED, "session", data(state), changes)
	if not specs.is_empty():
		var p: Dictionary = specs[0]["payload"]
		p.erase("id")
		p.erase("name")
		p["what"] = what
	return specs


## {"player", "name"?, "character"?, "party"?, "languages"?, "hero"? (lobby seat id), "chr"? (character record
## id), "color"?}. SessionRoster fills these from the lobby's seats.
static func _handle_set_player(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "change the roster")
	if not allowed.ok:
		return allowed
	var pid := String(cmd.payload.get("player", ""))
	if not StoryUtil.is_id(pid) or pid == "dm":
		return Result.fail(&"bad_player", "Choose a player.")
	var entry := roster_entry(state, pid).duplicate(true)
	if entry.is_empty():
		entry = {"name": pid.capitalize(), "character": pid, "party": "", "languages": ["common"]}
	for key: String in ["name", "character", "party", "hero", "chr", "color"]:
		if cmd.payload.has(key):
			var t := StoryUtil.text(cmd.payload[key], 80, key)
			if not t.ok:
				return t
			entry[key] = t.value
	if cmd.payload.has("languages"):
		entry["languages"] = StoryUtil.strings(cmd.payload["languages"], 24, 40).map(func(l: String) -> String: return l.to_lower())
	var specs := _change(state, {"roster/" + pid: entry}, "roster")
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"no_change", "Nothing changed.")


static func _handle_remove_player(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "change the roster")
	if not allowed.ok:
		return allowed
	var pid := String(cmd.payload.get("player", ""))
	if roster_entry(state, pid).is_empty():
		return Result.fail(&"not_found", "That player isn't on the roster.")
	return Result.success(_change(state, {"roster/" + pid: null}, "roster"))


static func _handle_set_party(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "name parties")
	if not allowed.ok:
		return allowed
	var id := String(cmd.payload.get("id", ""))
	if not StoryUtil.is_id(id):
		return Result.fail(&"bad_party", "A party id uses lower-case letters, digits, - and _.")
	var name := StoryUtil.text(cmd.payload.get("name", ""), 80, "name")
	if not name.ok:
		return name
	var value: Variant = {"name": name.value} if not String(name.value).is_empty() else null
	var specs := _change(state, {"parties/" + id: value}, "party")
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"no_change", "Nothing changed.")


## Starts the next session record: numbered, everyone on the roster present. (The lobby's "start" moves
## the table itself to playing; the DM command center does both.)
static func _handle_start(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "start a session")
	if not allowed.ok:
		return allowed
	var cur := current(state)
	if not cur.is_empty() and int(cur.get("end_seq", 0)) == 0:
		return Result.fail(&"already_running", "Session %d is still running. End it first." % int(cur["n"]))
	var title := StoryUtil.text(cmd.payload.get("title", ""), 120, "title")
	if not title.ok:
		return title
	var attendance := {}
	for pid: String in roster(state):
		attendance[pid] = "present"
	var n := current_number(state) + 1
	var previous := record(state, n - 1)
	return Result.success([{"type": STARTED, "payload": {"n": n, "title": title.value, "attendance": attendance, "world_start": CalendarModule.now(state),
		"previously": String(previous.get("next_previously", ""))}}])


static func _handle_end(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "end a session")
	if not allowed.ok:
		return allowed
	var cur := current(state)
	if cur.is_empty() or int(cur.get("end_seq", 0)) > 0:
		return Result.fail(&"not_running", "No session is running.")
	var xp := StoryUtil.whole(cmd.payload.get("xp", cur.get("xp", 0)), "XP", 0, 1000000)
	if not xp.ok:
		return xp
	return Result.success([{"type": ENDED, "payload": {"n": cur["n"], "world_end": CalendarModule.now(state), "xp": xp.value, "was_xp": cur.get("xp", 0)}}])


## {"player", "status": present | absent | late | away}. The DM takes attendance; stepping away during play
## is the lobby's (Open Door).
static func _handle_attendance(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "take attendance")
	if not allowed.ok:
		return allowed
	var pid := String(cmd.payload.get("player", ""))
	if not StoryUtil.is_id(pid):
		return Result.fail(&"bad_player", "Choose a player.")
	var s := StoryUtil.one_of(cmd.payload.get("status"), STATUSES, "attendance")
	if not s.ok:
		return s
	var n := current_number(state)
	if n == 0 or current(state).is_empty():
		return Result.fail(&"no_session", "Start a session first.")
	var specs := _change(state, {"sessions/%d/attendance/%s" % [n, pid]: s.value}, "attendance")
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"no_change", "Already marked %s." % s.value)


## {"n"?: session (default current), "previously"?, "recap"?, "xp"?, "title"?, "previously_public"?,
##  "recap_public"?, "next_previously"? (a draft to open the next session with)}
static func _handle_record(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "edit session records")
	if not allowed.ok:
		return allowed
	var n := int(cmd.payload.get("n", current_number(state)))
	if record(state, n).is_empty():
		return Result.fail(&"not_found", "There's no session %d." % n)
	var changes := {}
	for key: String in ["previously", "recap", "title", "next_previously"]:
		if cmd.payload.has(key):
			var t := StoryUtil.text(cmd.payload[key], 120 if key == "title" else 20000, key.replace("_", " "))
			if not t.ok:
				return t
			changes["sessions/%d/%s" % [n, key]] = t.value
	for key: String in ["previously_public", "recap_public"]:
		if cmd.payload.has(key):
			changes["sessions/%d/%s" % [n, key]] = bool(cmd.payload[key])
	if cmd.payload.has("xp"):
		var xp := StoryUtil.whole(cmd.payload["xp"], "XP", 0, 1000000)
		if not xp.ok:
			return xp
		changes["sessions/%d/xp" % n] = xp.value
	var specs := _change(state, changes, "record")
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"no_change", "Nothing changed.")


## Stars & Wishes: {"kind": star | wish, "text"}. Anyone at the table.
static func _handle_feedback(state: Dictionary, cmd: Command, _ctx: CommandContext) -> Result:
	var kind := StoryUtil.one_of(cmd.payload.get("kind"), ["star", "wish"], "kind")
	if not kind.ok:
		return kind
	var text := StoryUtil.text(cmd.payload.get("text"), 500, "feedback", true)
	if not text.ok:
		return text
	var n := current_number(state)
	return Result.success([_list_spec("feedback", {"id": "fb_" + cmd.id.substr(4).to_lower(), "session": n, "kind": kind.value, "text": text.value})])


static func _handle_zero(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "fill in the Session Zero checklist")
	if not allowed.ok:
		return allowed
	var item := String(cmd.payload.get("item", ""))
	if not StoryUtil.is_id(item):
		return Result.fail(&"bad_item", "Choose a checklist item.")
	var entry := StoryUtil.dict_at(state, ROOT + "/zero/" + item).duplicate()
	if cmd.payload.has("status"):
		var s := StoryUtil.one_of(cmd.payload["status"], ZERO_STATUSES, "status")
		if not s.ok:
			return s
		entry["status"] = s.value
	if cmd.payload.has("note"):
		var t := StoryUtil.text(cmd.payload["note"], 2000, "note")
		if not t.ok:
			return t
		entry["note"] = t.value
	var specs := _change(state, {"zero/" + item: entry}, "zero")
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"no_change", "Nothing changed.")


static func _list_spec(list: String, item: Dictionary) -> Dictionary:
	return {"type": LIST_ADDED, "payload": {"list": list, "item": item}}


# ------------------------------------------------------------------------------------------------ events

static func _session_root(state: Dictionary) -> Dictionary:
	return state.get_or_add("session", {})


static func _reduce_changed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var root := _session_root(state)
	var set_map: Dictionary = e.payload.get("set", {})
	var paths := PackedStringArray()
	for path: String in set_map:
		var v: Variant = set_map[path]
		StoryUtil.set_field(root, path, (v as Dictionary).duplicate(true) if v is Dictionary else ((v as Array).duplicate(true) if v is Array else v))
		paths.append(ROOT + "/" + path.get_slice("/", 0))
	return paths


static func _invert_changed(e: GameEvent) -> Array:
	return [{"type": CHANGED, "payload": {"set": e.payload.get("was", {}), "was": e.payload.get("set", {}), "what": e.payload.get("what", "")}}]


static func _reduce_started(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var root := _session_root(state)
	var n := int(e.payload.get("n", 1))
	var sessions: Dictionary = root.get_or_add("sessions", {})
	sessions[str(n)] = {"n": n, "title": e.payload.get("title", ""), "started_ms": e.at_ms, "ended_ms": 0, "start_seq": e.seq, "end_seq": 0,
		"world_start": e.payload.get("world_start", 0), "world_end": 0, "attendance": (e.payload.get("attendance", {}) as Dictionary).duplicate(),
		"previously": e.payload.get("previously", ""), "previously_public": false, "recap": "", "recap_public": false, "xp": 0}
	root["current"] = n
	return PackedStringArray([ROOT + "/sessions", ROOT + "/current"])


static func _invert_started(e: GameEvent) -> Array:
	return [{"type": UNSTARTED, "payload": e.payload.duplicate(true)}]


static func _reduce_unstarted(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var root := _session_root(state)
	var n := int(e.payload.get("n", 1))
	(root.get_or_add("sessions", {}) as Dictionary).erase(str(n))
	root["current"] = n - 1
	return PackedStringArray([ROOT + "/sessions", ROOT + "/current"])


static func _invert_unstarted(e: GameEvent) -> Array:
	return [{"type": STARTED, "payload": e.payload.duplicate(true)}]


static func _reduce_ended(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var root := _session_root(state)
	var r: Variant = StateStore.read(root, "sessions/%d" % int(e.payload.get("n", 0)))
	if r is Dictionary:
		var rd: Dictionary = r
		rd["end_seq"] = e.seq
		rd["ended_ms"] = e.at_ms
		rd["world_end"] = e.payload.get("world_end", 0)
		rd["xp"] = int(e.payload.get("xp", rd.get("xp", 0)))
	return PackedStringArray([ROOT + "/sessions"])


static func _invert_ended(e: GameEvent) -> Array:
	return [{"type": REOPENED, "payload": e.payload.duplicate(true)}]


static func _reduce_reopened(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var r: Variant = StateStore.read(_session_root(state), "sessions/%d" % int(e.payload.get("n", 0)))
	if r is Dictionary:
		var rd: Dictionary = r
		rd["end_seq"] = 0
		rd["ended_ms"] = 0
		rd["world_end"] = 0
		rd["xp"] = int(e.payload.get("was_xp", 0))
	return PackedStringArray([ROOT + "/sessions"])


static func _invert_reopened(e: GameEvent) -> Array:
	return [{"type": ENDED, "payload": e.payload.duplicate(true)}]


static func _reduce_list_added(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var list_path := String(e.payload.get("list", ""))
	if not LISTS.has(list_path):
		return PackedStringArray()
	var list: Array = _session_root(state).get_or_add(list_path, [])
	var item: Dictionary = (e.payload.get("item", {}) as Dictionary).duplicate(true)
	item["seq"] = e.seq
	list.append(item)
	return PackedStringArray([ROOT + "/" + list_path])


static func _reduce_list_removed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var list_path := String(e.payload.get("list", ""))
	var list: Variant = StateStore.read(_session_root(state), list_path)
	if list is Array:
		var id := String((e.payload.get("item", {}) as Dictionary).get("id", ""))
		var arr: Array = list
		for i in range(arr.size() - 1, -1, -1):
			if String((arr[i] as Dictionary).get("id", "")) == id:
				arr.remove_at(i)
	return PackedStringArray([ROOT + "/" + list_path])


static func _invert_list_added(e: GameEvent) -> Array:
	return [{"type": LIST_REMOVED, "payload": e.payload.duplicate(true)}]


static func _invert_list_removed(e: GameEvent) -> Array:
	return [{"type": LIST_ADDED, "payload": e.payload.duplicate(true)}]


# ------------------------------------------------------------------------------------------------ descriptions

static func _describe_changed(e: GameEvent) -> String:
	var set_map: Dictionary = e.payload.get("set", {})
	match String(e.payload.get("what", "")):
		"roster":
			return "Changed the roster"
		"party":
			return "Renamed a party"
		"attendance":
			for path: String in set_map:
				return "Marked %s %s" % [path.get_slice("/", 3), set_map[path]]
		"record":
			return "Edited the session record"
		"zero":
			return "Updated the Session Zero checklist"
	return "Changed the session"


static func _describe_session(e: GameEvent) -> String:
	var n := int(e.payload.get("n", 0))
	match e.type:
		STARTED:
			var title := String(e.payload.get("title", ""))
			return "Started session %d%s" % [n, (": " + title) if not title.is_empty() else ""]
		UNSTARTED:
			return "Took back the start of session %d" % n
		ENDED:
			return "Ended session %d" % n
	return "Reopened session %d" % n


static func _describe_list(e: GameEvent) -> String:
	var added := e.type == LIST_ADDED
	match String(e.payload.get("list", "")):
		"feedback":
			var kind := String((e.payload.get("item", {}) as Dictionary).get("kind", "star"))
			return ("Shared a %s" if added else "Removed a %s") % kind
	return "Changed a list"


## What a player sees: the roster's names, the agreed Session Zero checklist, and only the "Previously on..."
## and recap texts the DM made public. No feedback, no DM drafts, no other players' languages.
static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	var d := data(state)
	if Vis.is_dm(viewer):
		return d.duplicate(true)
	var people := {}
	var r := roster(state)
	for pid: String in r:
		var entry: Dictionary = r[pid]
		people[pid] = {"name": entry.get("name", ""), "character": entry.get("character", ""), "party": entry.get("party", ""),
			"hero": entry.get("hero", ""), "chr": entry.get("chr", ""), "color": entry.get("color", "")}
		if pid == String(viewer.get("id", "")):
			people[pid]["languages"] = (entry.get("languages", []) as Array).duplicate()
	var sessions := {}
	var all: Dictionary = d.get("sessions", {})
	for key: String in all:
		var s: Dictionary = all[key]
		var shown := {"n": s.get("n", 0), "title": s.get("title", ""), "started_ms": s.get("started_ms", 0), "ended_ms": s.get("ended_ms", 0)}
		if bool(s.get("previously_public", false)):
			shown["previously"] = s.get("previously", "")
		if bool(s.get("recap_public", false)):
			shown["recap"] = s.get("recap", "")
			shown["xp"] = s.get("xp", 0)
		sessions[key] = shown
	return {"current": d.get("current", 0), "roster": people, "parties": (d.get("parties", {}) as Dictionary).duplicate(true), "sessions": sessions,
		"feedback": [], "zero": (d.get("zero", {}) as Dictionary).duplicate(true)}
