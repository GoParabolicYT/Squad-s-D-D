class_name CombatLink
extends RefCounted
## What the battle screen talks to (Phase 8), like StoryLink: the table's state, a way to ask for changes,
## who is looking, and, for the DM, the dice and the runner that rolls before sending.
##
##   CombatLink.new(store, send, viewer, dice?, undo?)
##     store:  the StateStore whose state is shown (the seat's copy, or a local one)
##     send:   func(type: StringName, payload: Dictionary) -> Result (Store.request, or a local dispatch)
##     viewer: {"id", "role": "dm" | "co_dm" | "player"}; players see CombatView.project() of the state
##     dice:   the DM's CombatDice (the host's DiceHost); null makes a private one
##     undo:   func() -> Result (the store's undo); without it the log's rewind is hidden

signal changed
signal refused(message: String)
## The table's events as they're applied (the screen watches token moves for opportunity attacks).
signal applied(events: Array[GameEvent])

var store: StateStore
var send: Callable
var viewer: Dictionary = {"id": "dm", "role": "dm"}
var dice: CombatDice
var runner: CombatRunner
var undo: Callable = Callable()
## The map whose tokens can join a fight ("" = the map this viewer is looking at, see board_map()).
var map_id := ""
## Where new monsters' tokens go on the board (cells; INF = near the board's selection, else the map's middle).
## The table sets it from the DM's last pick on the board.
var place_hint := Vector2.INF
## The board's selected tokens (the table passes them on): fight setup places new tokens next to them.
var board_selection: Array[String] = []


func _init(source: StateStore, sender: Callable, who: Dictionary = {"id": "dm", "role": "dm"}, combat_dice: CombatDice = null, undoer: Callable = Callable()) -> void:
	store = source
	send = sender
	viewer = who
	undo = undoer
	dice = combat_dice if combat_dice != null else CombatDice.new()
	# Method callables, not lambdas: a lambda would hold this object and make a reference cycle.
	runner = CombatRunner.new(dice, _full_state, request)
	store.changed.connect(_on_changed)
	store.events_applied.connect(_on_applied)


func _on_changed(_path: String) -> void:
	changed.emit()


func _on_applied(events: Array[GameEvent]) -> void:
	applied.emit(events)


func _full_state() -> Dictionary:
	return store.state


## The map the fight is on: map_id when set, else the one this viewer's table shows ("" when none).
func board_map() -> String:
	if not map_id.is_empty():
		return map_id
	return TableData.map_for(store.state, String(viewer.get("id", "")))


## Where new tokens should go (cells): place_hint, else the middle of the selected tokens, else INF.
func place_near() -> Vector2:
	if is_finite(place_hint.x):
		return place_hint
	var m := board_map()
	var sum := Vector2.ZERO
	var n := 0
	for tid: String in board_selection:
		var tok := TableData.token(store.state, m, tid)
		if not tok.is_empty():
			sum += TableData.token_pos(tok)
			n += 1
	return sum / n if n > 0 else Vector2.INF


func is_dm() -> bool:
	return CombatView.is_dm(viewer)


## The state as this viewer may see it.
func state() -> Dictionary:
	return store.state if is_dm() else CombatView.state_for(store.state, viewer)


## The fight as this viewer may see it (state()["combat"]).
func combat() -> Dictionary:
	return CombatState.root(state())


## Asks for a change. A refusal is also announced through `refused`, so callers can just toast it.
func request(type: StringName, payload: Dictionary = {}) -> Result:
	var r: Variant = send.call(type, payload)
	var res: Result = r if r is Result else Result.fail(&"bad_link", "Lantern couldn't send that.")
	if not res.ok and res.code != &"no_change":
		refused.emit(res.message)
	return res


## Says why a runner step didn't happen (the runner's refusals don't pass through request()).
func check(r: Result) -> Result:
	if not r.ok and r.code != &"no_change" and r.code != &"bad_link":
		refused.emit(r.message)
	return r


func can_rewind() -> bool:
	return is_dm() and undo.is_valid()


## The combatant this viewer plays whose turn it is, or "".
func my_turn_id() -> String:
	var s := state()
	var cur := CombatState.current(s)
	if cur.is_empty():
		return ""
	return String(cur["id"]) if String(cur.get("owner", "")) == String(viewer.get("id", "")) else ""
