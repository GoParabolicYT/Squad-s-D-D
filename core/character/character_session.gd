class_name CharacterSession
extends RefCounted
## A character table of your own: a local StateStore running CharacterModule, for building and editing
## characters away from a table (the main menu's Characters screen), in previews and in tests. At a table
## the same commands go through Store to the host instead; the sheet and builder don't know the difference.
##
## Locally you are in charge of your own characters (the DM role), so nothing waits for approval.

var store: StateStore
var actor := "local"
var role: StringName = CommandContext.DM
## The clock for commands (tests pin it).
var clock: Callable = func() -> int: return int(Time.get_unix_time_from_system() * 1000.0)


func _init(actor_id: String = "local", as_role: StringName = CommandContext.DM) -> void:
	actor = actor_id
	role = as_role
	var reg := ActionRegistry.new()
	CharacterModule.register(reg)
	var st := {"format": 1}
	CharacterModule.initial(st)
	store = StateStore.new(reg, st)


## Runs a command as this session's actor. Result.value: the applied events.
func send(type: StringName, payload: Dictionary = {}) -> Result:
	var cmd := Command.create(type, payload, actor)
	return store.dispatch(cmd, CommandContext.new(actor, role, int(clock.call())))


## Runs a command as someone else (tests: a player and the DM at one table).
func send_as(who: String, as_role: StringName, type: StringName, payload: Dictionary = {}) -> Result:
	var cmd := Command.create(type, payload, who)
	return store.dispatch(cmd, CommandContext.new(who, as_role, int(clock.call())))


func undo() -> Result:
	return store.dispatch(Command.create(StateStore.UNDO, {}, actor), CommandContext.new(actor, role, int(clock.call())))


func redo() -> Result:
	return store.dispatch(Command.create(StateStore.REDO, {}, actor), CommandContext.new(actor, role, int(clock.call())))


func record(id: String) -> Dictionary:
	return CharacterModule.record(store.state, id)


## Creates a character from {"sheet", "meta"}. Value: the new id.
func create(rec: Dictionary, source: String = "") -> Result:
	var id := Ids.make("chr_")
	var r := send(CharacterModule.CREATE, {"record": rec, "new_id": id, "source": source, "owner": actor})
	if not r.ok:
		return r
	return Result.success(id)
