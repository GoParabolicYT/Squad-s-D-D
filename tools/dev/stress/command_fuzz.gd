extends Node
## Malformed commands from a client, every command type (part of the stress campaign's "limits"): the host
## runs whatever a player's PC sends through the same StateStore.dispatch, so a handler must refuse bad
## input with a plain Result, never with a script error, and a refused command must leave the table as it
## was. This fills a table (story, maps, interiors, heroes, a fight), then sends every registered command
## with one bad value at a time in every field name the game uses, as a player and as the DM.
##
## Prints "FUZZ FINDING ..." per distinct problem and "FUZZ SUMMARY {json}" at the end. Exit code 0 = none.
## User args: --max-per-type=N (default all), --only=<prefix> (command types starting with it).

const KEYS: Array[String] = ["id", "map", "token", "path", "text", "kind", "to", "heroes", "hero", "portal", "space", "at", "targets", "target",
	"amount", "patch", "seat", "x_m", "z_m", "combatants", "character", "record", "name", "sections", "what", "objective", "state", "by",
	"hours", "item", "value", "owner", "hidden", "settings", "rolls", "expect", "attacker", "action", "type", "walls", "light", "props",
	"message", "status", "on", "expr", "emoji", "locked", "mode", "zoom", "pace", "route", "place", "rations", "size", "label", "count"]

var store: StateStore
var findings: Dictionary = {}   # "type | where" -> {"count", "example"}
var _current := ""
var _logger: _Catch
var _ran := 0
var _changed_on_refusal := 0


func _ready() -> void:
	var max_per_type := 1 << 30
	var only := ""
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() == 2 and kv[0] == "max-per-type":
			max_per_type = kv[1].to_int()
		elif kv.size() == 2 and kv[0] == "only":
			only = kv[1]
	_logger = _Catch.new()
	_logger.owner_node = self
	OS.add_logger(_logger)
	store = _table()
	var values: Array = [null, -1, 1e308, "", "x".repeat(5000), [], {}, [[1, "a"]], {"k": {}}, true, "street", "tok_avander"]
	if OS.get_cmdline_user_args().has("--few"):
		values = [null, 7, [], {}, true]  # the JSON types a string field can be confused with
	var types := store.registry.command_types()
	types.sort()
	var t0 := Time.get_ticks_msec()
	for t: StringName in types:
		if not only.is_empty() and not String(t).begins_with(only):
			continue
		var n := 0
		var payloads: Array = [{}]
		for k in KEYS:
			for v: Variant in values:
				payloads.append({k: v})
		for p: Variant in payloads:
			if n >= max_per_type:
				break
			n += 1
			for as_dm: bool in [false, true]:
				_one(t, p as Dictionary, as_dm)
	OS.remove_logger(_logger)
	var summary := {"command_types": types.size(), "dispatches": _ran, "findings": findings.size(), "changed_on_refusal": _changed_on_refusal, "seconds": (Time.get_ticks_msec() - t0) / 1000.0}
	var keys := findings.keys()
	keys.sort()
	for k: Variant in keys:
		var f: Dictionary = findings[k]
		print("FUZZ FINDING %s ×%d e.g. %s" % [k, int(f["count"]), f["example"]])
	print("FUZZ SUMMARY %s" % JSON.stringify(summary))
	get_tree().quit(0 if findings.is_empty() else 1)


func _one(t: StringName, payload: Dictionary, as_dm: bool) -> void:
	var ctx := CommandContext.new("dm" if as_dm else "p_fuzz", CommandContext.DM if as_dm else CommandContext.PLAYER, 1_700_000_000_000 + _ran)
	_current = "%s as %s with %s" % [t, "DM" if as_dm else "player", JSON.stringify(payload).left(120)]
	var sample := _ran % 8 == 0  # hashing the whole table every time is slow: one in eight
	var before := store.state.hash() if sample else 0
	var seq := store.last_seq
	_ran += 1
	var r: Variant = store.dispatch(Command.create(t, payload.duplicate(true), ctx.actor), ctx)
	var ok := r is Result and (r as Result).ok
	if not (r is Result):
		_note(t, "dispatch returned %s, not a Result" % type_string(typeof(r)))
	elif not ok and ((sample and store.state.hash() != before) or store.last_seq != seq):
		_changed_on_refusal += 1
		_note(t, "refused (%s) but the table changed" % (r as Result).code)


func _note(t: StringName, where: String) -> void:
	var key := "%s | %s" % [t, where]
	if not findings.has(key):
		findings[key] = {"count": 0, "example": _current}
	findings[key]["count"] = int(findings[key]["count"]) + 1


func _on_engine_error(where: String) -> void:
	var t := _current.get_slice(" ", 0)
	_note(StringName(t), where)


## A table with something in every module, as a session would have it, so handlers reach their deep code.
static func _table() -> StateStore:
	var s := StorySample.store()
	var go := func(type: StringName, payload: Dictionary) -> void:
		s.dispatch(Command.create(type, payload, "dm"), CommandContext.new("dm", CommandContext.DM, 1_700_000_000_000))
	go.call(TableModule.MAP_CREATE, {"id": "street", "name": "Street", "cols": 30, "rows": 20, "activate": true})
	go.call(TableModule.MAP_CREATE, {"id": "inn", "name": "Inn", "cols": 12, "rows": 10, "activate": false})
	go.call(InteriorModule.SPACE_SET, {"map": "inn", "name": "Inn", "kind": "tavern"})
	go.call(InteriorModule.PORTAL_SET, {"portal": {"id": "front", "name": "door", "kind": "door", "a": {"space": "street", "at": [12, 10.5]}, "b": {"space": "inn", "at": [6, 9.5]}}})
	go.call(CharacterModule.CREATE, {"record": {"sheet": {"name": "Avander", "class": "fighter", "level": 3, "abilities": {"str": 16, "dex": 12, "con": 14, "int": 10, "wis": 10, "cha": 10}}, "meta": {"seat": "avander"}}, "new_id": "c_avander", "owner": "p_fuzz"})
	go.call(TokenModule.CREATE, {"map": "street", "token": {"id": "tok_avander", "name": "Avander", "hero": "avander", "owner": "p_fuzz", "at": [4.5, 10.5], "size": "medium", "hp": {"cur": 30, "max": 30}}})
	var specs: Array = [CombatRunner.token_spec(s.state, "street", "tok_avander")]
	specs.append_array(CombatPlacement.place(s.state, CombatRunner.monster_specs("goblin", 2, true, s.state, false), "street", Vector2(8.5, 10.5), func(_id: String) -> String: return ""))
	for sp: Variant in specs:
		(sp as Dictionary)["init"] = 10
	go.call(CombatModule.START, {"combatants": specs})
	go.call(ChatModule.POST, {"kind": "say", "text": "hello"})
	return s


class _Catch:
	extends Logger
	var owner_node: Node

	var _lines: Dictionary = {}

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == Logger.ERROR_TYPE_WARNING or owner_node == null:
			return
		owner_node.call("_on_engine_error", "%s:%d %s [%s]" % [file.get_file(), line, (rationale if not rationale.is_empty() else code).left(140), _source(file, line)])

	## The offending line itself, so a report can be acted on without opening the file.
	func _source(file: String, line: int) -> String:
		if not file.begins_with("res://"):
			return ""
		if not _lines.has(file):
			_lines[file] = FileAccess.get_file_as_string(file).split("\n")
		var all: PackedStringArray = _lines[file]
		return all[line - 1].strip_edges().left(110) if line >= 1 and line <= all.size() else ""

	func _log_message(_message: String, _error: bool) -> void:
		pass
