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


## The table's state through the Store autoload (the seat this PC has at the table). Rolls go to the
## table's dice on the DM's PC (NetService.sheet_roll: TurnDesk.free_roll, with receipts, shown to the table);
## a player's result comes back through Net.sheet_rolled.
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
	roller = _table_roll
	if not Net.sheet_rolled.is_connected(_on_table_rolled):
		Net.sheet_rolled.connect(_on_table_rolled)


## Rolls waiting for the DM's PC to answer (a player's own rolls at a table), oldest first:
## {"request": the request (the same Dictionary Net.sheet_rolled brings back), "done": Callable(result)}.
var _waiting: Array[Dictionary] = []
## A roll the table refused never comes back: past this many, the oldest waiting one is dropped.
const MAX_WAITING := 16


func _table_roll(request: Dictionary) -> Dictionary:
	var r: Dictionary = Net.sheet_roll(request)
	if r.is_empty():
		return RollHook.provisional_roll(request)  # no table, or something the table's dice don't roll this way
	if bool(r.get("pending", false)):
		Bus.toast("Rolling %s on the DM's table…" % String(request.get("label", "")), Bus.INFO)
	return r


func _on_table_rolled(request: Dictionary, result: Dictionary) -> void:
	answer(request, result)


## The DM's PC rolled one of this link's waiting rolls (Net.sheet_rolled lands here): shows it and hands it
## to whoever asked with roll_then. False when the request isn't one this link is waiting for (another
## sheet's roll, or the DM's own, which came back at once).
func answer(request: Dictionary, result: Dictionary) -> bool:
	for i in range(_waiting.size()):
		if not is_same(_waiting[i]["request"], request):
			continue
		var done: Callable = _waiting[i]["done"]
		_waiting.remove_at(i)
		last_result = result
		rolled.emit(request, result)
		_announce(request, result)
		if done.is_valid() and result.has("total"):
			done.call(result)
		return true
	return false


## How many rolls are still waiting for the DM's PC.
func waiting() -> int:
	return _waiting.size()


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


## Rolls a request through the dice hook (or provisionally) and shows the result. At a table a player's
## roll is answered later by the DM's PC: this returns {"pending": true, ...} then. When the result changes
## the sheet, use roll_then.
func roll(request: Dictionary, quiet: bool = false) -> Dictionary:
	return roll_then(request, Callable(), quiet)


## Rolls a request and calls `done(result)` once the result is known: at once for a local roll or the
## DM's own, or when the DM's PC answers a player's roll. Death saves, hit dice and level-up hit points
## record their roll this way, so a player's roll at a table is never lost. Returns what roll() returns.
func roll_then(request: Dictionary, done: Callable, quiet: bool = false) -> Dictionary:
	var result: Dictionary = roller.call(request) if roller.is_valid() else RollHook.provisional_roll(request)
	last_result = result
	if bool(result.get("pending", false)):
		_waiting.append({"request": request, "done": done})
		if _waiting.size() > MAX_WAITING:
			_waiting.pop_front()
		return result  # the DM's PC answers later (answer)
	rolled.emit(request, result)
	if not quiet:
		_announce(request, result)
	if done.is_valid() and result.has("total"):
		done.call(result)
	return result


func _announce(request: Dictionary, result: Dictionary) -> void:
	if not result.has("total"):
		return
	var kept: Array = result.get("kept", [])
	var dice := ", ".join(PackedStringArray(kept.map(func(x: Variant) -> String: return str(x))))
	var mode_txt := "" if String(request.get("mode", "normal")) == "normal" else " (%s)" % request["mode"]
	Bus.toast("%s%s: %d   [%s → %s]%s" % [request.get("label", "Roll"), mode_txt, int(result["total"]), request.get("formula", ""), dice,
		"  (local roll)" if bool(result.get("provisional", false)) else ""], Bus.INFO)


## Sends a sheet edit and offers to take it back: a toast says what changed, with Undo. Use for edits a
## person makes on purpose (not for rolls). Returns the Result.
func edit(type: StringName, payload: Dictionary) -> Result:
	var r := send(type, payload)
	if r.ok:
		var what := ""
		if r.value is Array and not (r.value as Array).is_empty() and (r.value as Array)[0] is GameEvent:
			what = String(((r.value as Array)[0] as GameEvent).payload.get("what", ""))
		Bus.toast(what if not what.is_empty() else "Saved.", Bus.SUCCESS, "Undo", undo)
	return r
