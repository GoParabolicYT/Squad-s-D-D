class_name StoryLink
extends RefCounted
## What the Storyteller's screens talk to: the table's state, a way to ask for changes, and who is looking.
## The real app wires it to the Store service (a seat at the table, over the network path); the demo and
## tests wire it to a local StateStore. Screens never need to know which.
##
##   StoryLink.new(store, send, viewer)
##     store:  the StateStore whose state is shown (the seat's copy, or a local one)
##     send:   func(type: StringName, payload: Dictionary) -> Result (Store.request, or a local dispatch)
##     viewer: {"id", "role": "dm" | "player", ...}; players see StoryModules.project() of the state

signal changed(path: String)
signal applied(events: Array[GameEvent])
signal refused(message: String)

var store: StateStore
var send: Callable
var viewer: Dictionary = {"id": "dm", "role": "dm"}
## Injected by the tabletop (Phase 7): func(token: Dictionary) -> void, given NpcModule.token_spec().
var spawn_token: Callable = Callable()
## Injected by the character sheets (Phase 5): func() -> {player_id: {"hp", "max_hp", "temp_hp", "ac",
## "conditions": [..]}}. Without it, party vitals show the roster only.
var vitals: Callable = Callable()
## Injected by the audio director: func(cue_id: String) -> void.
var play_cue: Callable = Callable()
var campaign_name := "The Campaign"
## The lobby (core/lobby, Phase 1) owns the table's phase (lobby, setting the scene, playing, break), breaks,
## the X-card, stepping away and Lines & Veils. Wire it with:
##   seat.lobby_changed.connect(link.set_lobby); link.lobby_send = seat.lobby_request
## lobby_send: func(op: String, args: Dictionary) -> Result (TableLobby.handle ops: "start", "set_scene",
## "reveal_scene", "take_break", "end_break", "back_to_lobby", "set_setup" {key, value}...).
var lobby: Dictionary = {}
var lobby_send: Callable = Callable()

signal lobby_changed(view: Dictionary)


func _init(source: StateStore, sender: Callable, who: Dictionary = {"id": "dm", "role": "dm"}) -> void:
	store = source
	send = sender
	viewer = who
	# Method callables, not lambdas: a lambda would hold this object and make a reference cycle.
	store.changed.connect(_on_changed)
	store.events_applied.connect(_on_applied)


func _on_changed(path: String) -> void:
	changed.emit(path)


func _on_applied(evts: Array[GameEvent]) -> void:
	applied.emit(evts)


func is_dm() -> bool:
	return Vis.is_dm(viewer)


## The whole state as this viewer may see it (players get the Storyteller's projection).
func state() -> Dictionary:
	if is_dm():
		return store.state
	var projected := StoryModules.project(store.state, viewer)
	for key: String in store.state:
		if not projected.has(key):
			projected[key] = store.state[key]
	return projected


## Asks for a change. A refusal is also announced through `refused`, so callers can just toast it.
func request(type: StringName, payload: Dictionary = {}) -> Result:
	var r: Variant = send.call(type, payload)
	var res: Result = r if r is Result else Result.fail(&"bad_link", "Lantern couldn't send that.")
	if not res.ok:
		refused.emit(res.message)
	return res


## The latest lobby view (TableLobby.view_for): call it whenever the lobby changes.
func set_lobby(view: Dictionary) -> void:
	lobby = view
	lobby_changed.emit(view)


func has_lobby() -> bool:
	return lobby_send.is_valid()


## The table's phase from the lobby: "lobby", "prep" (setting the scene), "playing" or "break".
func phase() -> String:
	return String(lobby.get("phase", "lobby"))


## The lobby's table setup (TableSetup values the DM sees).
func setup() -> Dictionary:
	var s: Variant = lobby.get("setup", {})
	return s if s is Dictionary else {}


func lobby_request(op: String, args: Dictionary = {}) -> Result:
	if not lobby_send.is_valid():
		var no := Result.fail(&"no_lobby", "The table's lobby isn't connected.")
		refused.emit(no.message)
		return no
	var r: Variant = lobby_send.call(op, args)
	var res: Result = r if r is Result else Result.fail(&"bad_link", "Lantern couldn't send that.")
	if not res.ok:
		refused.emit(res.message)
	return res


func history() -> Array[GameEvent]:
	return store.history


func describe(e: GameEvent) -> String:
	return store.registry.describe(e)


func now_ms() -> int:
	return int(Time.get_unix_time_from_system() * 1000.0)
