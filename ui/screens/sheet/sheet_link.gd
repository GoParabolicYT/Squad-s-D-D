class_name SheetLink
extends RefCounted
## What the sheet, the builder and the HUD talk to: the character state, a way to send commands, and the two
## hooks "everything is a button" needs (Phase 5.3):
## - `roller` rolls a RollHook request: plug the dice service in (Phase 6). Empty: a provisional local roll.
## - `declarer` turns a button press into a turn declaration (Phase 6.5; the declaration stream plugs in
##   here). Empty: the button rolls directly. `mode` says which one buttons do.
##
## Use a CharacterSession away from a table (use_session), or the table's Store (use_table).

signal changed(path: String)
## Every roll made from a sheet, with its result (the dice tray and the log can listen).
signal rolled(request: Dictionary, result: Dictionary)
## A button asked for a declaration ({"intent", "steps": [{"kind", "text"}], "character", "roll": request}).
signal declare_requested(seed: Dictionary)

var store: StateStore
var actor := "local"
var role: StringName = CommandContext.DM
## func(type: StringName, payload: Dictionary) -> Result
var sender: Callable = Callable()
## func(request: Dictionary) -> Dictionary (a RollHook result)
var roller: Callable = Callable()
## func(seed: Dictionary) -> void
var declarer: Callable = Callable()
## "roll": buttons roll at once; "declare": they open a declaration (when a declarer is set).
var mode := "roll"
var session: CharacterSession = null
var last_result: Dictionary = {}

var _undo: Callable = Callable()
## Who is playing a character right now if not its own player: "dm" (the DM pilots it while its player is
## away), a stand-in's actor id, or "". Callable(record) -> String. use_table() reads it from the lobby.
var pilot: Callable = Callable()


func use_session(s: CharacterSession) -> void:
	_drop_store()
	session = s
	store = s.store
	actor = s.actor
	role = s.role
	sender = func(type: StringName, payload: Dictionary) -> Result: return s.send(type, payload)
	_undo = s.undo
	store.changed.connect(_on_changed)


## The table's state through the Store autoload (the seat this PC has at the table).
func use_table() -> void:
	_drop_store()
	if Store.seat == null:
		return
	store = Store.seat.store
	actor = Store.seat.actor
	role = Store.seat.role
	sender = func(type: StringName, payload: Dictionary) -> Result: return Store.request(type, payload)
	_undo = Store.undo
	pilot = _lobby_pilot
	store.changed.connect(_on_changed)


func _drop_store() -> void:
	if store != null and store.changed.is_connected(_on_changed):
		store.changed.disconnect(_on_changed)


func _on_changed(path: String) -> void:
	changed.emit(path)


## "dm", a stand-in's actor id, or "" (see `pilot`).
func pilot_of(rec: Dictionary) -> String:
	return String(pilot.call(rec)) if pilot.is_valid() else ""


## The lobby view this seat received: the seat linked to the character, and who controls it now.
static func _lobby_pilot(rec: Dictionary) -> String:
	var seat_id := CharacterModule.hero_seat(rec)
	if seat_id.is_empty() or Store.seat == null:
		return ""
	for sv: Variant in Store.seat.lobby.get("seats", []):
		if sv is Dictionary and String((sv as Dictionary).get("id", "")) == seat_id:
			return String((sv as Dictionary).get("controller", ""))
	return ""


func state() -> Dictionary:
	return store.state if store != null else {}


func record(id: String) -> Dictionary:
	return CharacterModule.record(state(), id)


func is_dm() -> bool:
	return role == CommandContext.DM


## Sends a command; a refusal is explained in a toast. Returns the Result.
func send(type: StringName, payload: Dictionary = {}) -> Result:
	if not sender.is_valid():
		return Result.fail(&"no_table", "Open a character first.")
	var r: Result = sender.call(type, payload)
	if r == null:
		return Result.fail(&"no_answer", "That didn't go through.")
	if not r.ok and r.code != &"no_change":
		Bus.toast(r.message, Bus.WARNING)
	elif not r.ok:
		Bus.toast(r.message, Bus.INFO)
	return r


func undo() -> void:
	if _undo.is_valid():
		var r: Result = _undo.call()
		if r != null and not r.ok:
			Bus.toast(r.message, Bus.INFO)


## A button was pressed: roll it, or open a declaration when this table declares first.
func act(request: Dictionary, intent: String = "") -> Dictionary:
	if mode == "declare" and declarer.is_valid():
		var seed := {"intent": intent if not intent.is_empty() else String(request.get("label", "")), "character": String(request.get("character", "")),
			"steps": [{"kind": "action", "text": String(request.get("label", ""))}], "roll": request}
		declarer.call(seed)
		declare_requested.emit(seed)
		return {}
	return roll(request)


## Rolls a request through the dice hook (or provisionally) and shows the result.
func roll(request: Dictionary, quiet: bool = false) -> Dictionary:
	var result: Dictionary = roller.call(request) if roller.is_valid() else RollHook.provisional_roll(request)
	last_result = result
	rolled.emit(request, result)
	if not quiet and result.has("total"):
		var kept: Array = result.get("kept", [])
		var dice := ", ".join(PackedStringArray(kept.map(func(x: Variant) -> String: return str(x))))
		var mode_txt := "" if String(request.get("mode", "normal")) == "normal" else " (%s)" % request["mode"]
		Bus.toast("%s%s: %d   [%s → %s]%s" % [request.get("label", "Roll"), mode_txt, int(result["total"]), request.get("formula", ""), dice,
			"  (local roll)" if bool(result.get("provisional", false)) else ""], Bus.INFO)
	return result
