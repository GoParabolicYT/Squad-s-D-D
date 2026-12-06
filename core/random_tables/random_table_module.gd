class_name RandomTableModule
extends RefCounted
## Random tables at the table (Phase 9.9): the DM rolls secretly (only the DM sees it) or openly (everyone
## sees the result), and keeps their own tables in the campaign beside the built-in ones.
##
## state["tables"] = {"custom": {id: table}, "log": [{"id", "table", "name", "text", "secret", "rolls", "seq",
##                    "at_ms", "actor", "encounter"?}]}  (the last LOG_SIZE rolls; "encounter" when the roll
##                    landed on a fight: RandomTables.roll_encounter, for the DM's "Set up this fight")
##
## The host rolls when the command runs; the event holds the result, so replays and clients never re-roll.
## Inject the host's dice with use_dice(func(sides: int) -> int) (core/dice).

const ROLL := &"tables.table.roll"
const SAVE := &"tables.table.save"
const DELETE := &"tables.table.delete"

const ROLLED := &"tables.roll.made"
const ROLL_REMOVED := &"tables.roll.removed"
const CREATED := &"tables.table.created"
const CHANGED := &"tables.table.changed"
const DELETED := &"tables.table.deleted"

const CUSTOM := "tables/custom"
const LOG := "tables/log"
const LOG_SIZE := 50
const MAX_TIMES := 10

static var _tables: Dictionary = {}
static var _problems: PackedStringArray = []
static var _loaded := false
static var _dice: Callable = Callable()


static func register(reg: ActionRegistry) -> void:
	reg.command(ROLL, _handle_roll)
	reg.command(SAVE, _handle_save)
	reg.command(DELETE, _handle_delete)
	reg.event(ROLLED, _reduce_rolled, _invert_rolled, _describe_rolled)
	reg.event(ROLL_REMOVED, _reduce_removed, _invert_removed, _describe_rolled)
	StoryUtil.register_collection(reg, CREATED, CHANGED, DELETED, CUSTOM, _describe_table)


static func initial(state: Dictionary) -> void:
	state["tables"] = {"custom": {}, "log": []}


## The dice the host rolls with: func(sides: int) -> int, 1..sides. An invalid Callable goes back to the
## built-in generator.
static func use_dice(roller: Callable) -> void:
	_dice = roller


## The built-in tables (content/random_tables): the files are read once; each call gives a light engine
## over them with the current dice. (Only plain data is kept between calls: an engine object kept in a
## static would outlive the app and show up as a leak at exit.)
static func engine() -> RandomTables:
	var e := RandomTables.new()
	if not _loaded:
		_loaded = true
		e.load_dir()
		_tables = e.tables
		_problems = e.problems
	else:
		e.tables = _tables
		e.problems = _problems
	e.dice = _dice
	return e


static func custom(state: Dictionary) -> Dictionary:
	return StoryUtil.dict_at(state, CUSTOM)


static func log_entries(state: Dictionary) -> Array:
	var l: Variant = StateStore.read(state, LOG, [])
	return l if l is Array else []


## Built-in and campaign tables for a picker (campaign tables replace built-ins with the same id).
static func list(state: Dictionary) -> Array:
	var seen := {}
	var out: Array = []
	for id: String in custom(state):
		var t: Dictionary = custom(state)[id]
		seen[id] = true
		if not bool(t.get("hidden", false)):
			out.append({"id": id, "name": t.get("name", id), "category": t.get("category", "Campaign"), "dice": t.get("dice", ""), "custom": true})
	for t: Variant in engine().list():
		if not seen.has((t as Dictionary)["id"]):
			out.append(t)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["category"] != b["category"]:
			return String(a["category"]) < String(b["category"])
		return String(a["name"]).naturalnocasecmp_to(String(b["name"])) < 0)
	return out


# ------------------------------------------------------------------------------------------------ commands

## {"table", "secret": bool (default true), "times"?: 1..10}
static func _handle_roll(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "roll on the DM's tables")
	if not allowed.ok:
		return allowed
	var id := String(cmd.payload.get("table", ""))
	var times := StoryUtil.whole(cmd.payload.get("times", 1), "times", 1, MAX_TIMES)
	if not times.ok:
		return times
	var secret := bool(cmd.payload.get("secret", true))
	var specs: Array = []
	var body := cmd.id.substr(4).to_lower()
	for i in range(int(times.value)):
		var r := engine().roll(id, custom(state))
		if not r.ok:
			return r
		var v: Dictionary = r.value
		var entry := {"id": "roll_%s_%d" % [body, i], "table": id, "name": v["name"], "text": v["text"], "secret": secret, "rolls": v["rolls"]}
		if v.get("encounter") is Dictionary:
			entry["encounter"] = v["encounter"]
		specs.append({"type": ROLLED, "payload": {"roll": entry}})
	return Result.success(specs)


static func _handle_save(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "edit random tables")
	if not allowed.ok:
		return allowed
	var checked := RandomTables.validate(cmd.payload.get("table"))
	if not checked.ok:
		return checked
	var t: Dictionary = checked.value
	t["title"] = t["name"]
	var existing := StoryUtil.dict_at(state, CUSTOM + "/" + String(t["id"]))
	if existing.is_empty():
		return Result.success([StoryUtil.created_spec(CREATED, t["id"], t)])
	var changes := {}
	for k: String in t:
		changes[k] = t[k]
	var specs := StoryUtil.changed_specs(CHANGED, t["id"], existing, changes)
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"no_change", "That table hasn't changed.")


static func _handle_delete(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "delete random tables")
	if not allowed.ok:
		return allowed
	var t := StoryUtil.dict_at(state, CUSTOM + "/" + String(cmd.payload.get("id", "")))
	if t.is_empty():
		return Result.fail(&"not_found", "That table isn't in this campaign.")
	return Result.success([StoryUtil.deleted_spec(DELETED, t["id"], t.duplicate(true))])


# ------------------------------------------------------------------------------------------------ events

static func _reduce_rolled(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var tables: Dictionary = state.get_or_add("tables", {})
	var list: Array = tables.get_or_add("log", [])
	var entry: Dictionary = (e.payload.get("roll", {}) as Dictionary).duplicate(true)
	entry["seq"] = e.seq
	entry["at_ms"] = e.at_ms
	entry["actor"] = e.actor
	list.append(entry)
	if list.size() > LOG_SIZE:
		tables["log"] = list.slice(list.size() - LOG_SIZE)
	return PackedStringArray([LOG])


static func _reduce_removed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var list: Array = (state.get_or_add("tables", {}) as Dictionary).get_or_add("log", [])
	var id := String((e.payload.get("roll", {}) as Dictionary).get("id", ""))
	for i in range(list.size() - 1, -1, -1):
		if String((list[i] as Dictionary).get("id", "")) == id:
			list.remove_at(i)
	return PackedStringArray([LOG])


static func _invert_rolled(e: GameEvent) -> Array:
	return [{"type": ROLL_REMOVED, "payload": e.payload.duplicate(true)}]


static func _invert_removed(e: GameEvent) -> Array:
	return [{"type": ROLLED, "payload": e.payload.duplicate(true)}]


static func _describe_rolled(e: GameEvent) -> String:
	var r: Dictionary = e.payload.get("roll", {})
	if e.type == ROLL_REMOVED:
		return "Took back a roll on %s" % r.get("name", "a table")
	return "%s on %s: %s" % ["Rolled secretly" if bool(r.get("secret", true)) else "Rolled", r.get("name", "a table"), r.get("text", "")]


static func _describe_table(e: GameEvent) -> String:
	var name := StoryUtil.name_in(e)
	match e.type:
		CREATED:
			return "Added the random table \"%s\"" % name
		DELETED:
			return "Deleted the random table \"%s\"" % name
	return "Edited the random table \"%s\"" % name


## Players see open rolls only; the DM's own tables and secret rolls stay with the DM.
static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	if Vis.is_dm(viewer):
		return StoryUtil.dict_at(state, "tables").duplicate(true)
	var shown: Array = []
	for r: Variant in log_entries(state):
		var entry: Dictionary = r
		if not bool(entry.get("secret", true)):
			shown.append({"id": entry.get("id", ""), "name": entry.get("name", ""), "text": entry.get("text", ""), "seq": entry.get("seq", 0)})
	return {"custom": {}, "log": shown}
