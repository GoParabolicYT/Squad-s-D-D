class_name TableLink
extends RefCounted
## How the 3D table reaches the game: where to read the state, who is looking, and how to ask for changes.
##
## The real app links to its seat (Store.seat.store, sending with Store.request). Demos and tests use
## `local()`: a private StateStore that runs commands straight away. The view never cares which.

signal changed(path: String)
signal events_applied(events: Array[GameEvent])

var store: StateStore
var actor: String = "dm"
var is_dm: bool = true
## Whose eyes the fog shows ("" = the DM's full view). The DM can preview a player's view.
var view_as: String = ""
## func(type: StringName, payload: Dictionary) -> Result
var send: Callable = Callable()


## A table on this PC only: commands run immediately on a private store, as `who` in `role`.
static func local(with_store: StateStore, who: String = "dm", role: StringName = CommandContext.DM) -> TableLink:
	var link := TableLink.new()
	link.store = with_store
	link.actor = who
	link.is_dm = role == CommandContext.DM
	# The callable captures plain values, never `link` itself (a cycle would leak at exit).
	link.send = func(type: StringName, payload: Dictionary) -> Result:
		return with_store.dispatch(Command.create(type, payload, who), CommandContext.new(who, role, int(Time.get_unix_time_from_system() * 1000.0)))
	link.attach()
	return link


## A table seen through a networked seat: reads `seat_store`, sends with `sender(type, payload)`.
static func remote(seat_store: StateStore, who: String, dm: bool, sender: Callable) -> TableLink:
	var link := TableLink.new()
	link.store = seat_store
	link.actor = who
	link.is_dm = dm
	link.send = sender
	link.attach()
	return link


func attach() -> void:
	store.changed.connect(_on_changed)
	store.events_applied.connect(_on_events)


func detach() -> void:
	if store != null and store.changed.is_connected(_on_changed):
		store.changed.disconnect(_on_changed)
		store.events_applied.disconnect(_on_events)


func state() -> Dictionary:
	return store.state if store != null else {}


func request(type: StringName, payload: Dictionary) -> Result:
	if not send.is_valid():
		return Result.fail(&"no_table", "The table isn't connected.")
	var r: Variant = send.call(type, payload)
	return r if r is Result else Result.fail(&"bad_send", "Lantern couldn't send that.")


## The actor whose sight the fog follows, or "" for the DM's unfogged view.
func eyes() -> String:
	if not view_as.is_empty():
		return view_as
	return "" if is_dm else actor


func map_id() -> String:
	return TableData.map_for(state(), eyes() if not eyes().is_empty() else actor)


func _on_changed(path: String) -> void:
	changed.emit(path)


func _on_events(evts: Array[GameEvent]) -> void:
	events_applied.emit(evts)
