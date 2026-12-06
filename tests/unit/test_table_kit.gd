extends RefCounted
## Shared setup for the table tests (not a test itself): a store with only the table module, and helpers
## to run commands as the DM or a player.

const DM := CommandContext.DM
const PLAYER := CommandContext.PLAYER


static func store() -> StateStore:
	var reg := ActionRegistry.new()
	TableModule.register(reg)
	var state := {"format": 1}
	TableModule.initial(state)
	return StateStore.new(reg, state)


static func run(s: StateStore, type: StringName, payload: Dictionary, actor: String = "dm", role: StringName = DM) -> Result:
	return s.dispatch(Command.create(type, payload), CommandContext.new(actor, role, 1000))


## A blank 10 x 10 map called "m" (bright unless told otherwise).
static func blank_map(s: StateStore, ambient: String = "bright", cols: int = 10, rows: int = 10) -> Result:
	return run(s, TableModule.MAP_CREATE, {"id": "m", "name": "Test map", "cols": cols, "rows": rows, "ambient": ambient})


static func token(s: StateStore, id: String, at: Array, extra: Dictionary = {}) -> Result:
	var t := {"id": id, "name": id.capitalize(), "at": at}
	t.merge(extra, true)
	return run(s, TokenModule.CREATE, {"map": "m", "token": t})


static func wall(s: StateStore, id: String, a: Array, b: Array, kind: String = "wall", extra: Dictionary = {}) -> Result:
	var w := {"id": id, "a": a, "b": b, "kind": kind}
	w.merge(extra, true)
	return run(s, WallModule.CREATE, {"map": "m", "walls": [w]})


static func map(s: StateStore, id: String = "m") -> Dictionary:
	return TableData.map_of(s.state, id)


static func tok(s: StateStore, id: String) -> Dictionary:
	return TableData.token(s.state, "m", id)


## The whole sample dungeon, built as the DM.
static func dungeon() -> StateStore:
	var s := store()
	for c in SampleDungeon.commands():
		var r := run(s, StringName(c["type"]), c["payload"])
		assert(r.ok, "sample dungeon command failed: %s" % r.message)
	return s
