class_name NetService
extends Node
## Autoload `Net`: hosting and joining. In Phase 1 everything runs over loopback in this process: the
## host, the DM's own seat and optional test players. Phase 3 adds real connections behind the same calls.

signal hosting_started
signal hosting_stopped
signal player_joined(display_name: String)
signal player_left(display_name: String)

var host: HostSession
var host_store: StateStore
var test_players: Array[ClientSession] = []

var _host_end: LoopbackTransport
var _ends: Array[Transport] = []
var _event_times: Array[int] = []  # msec of recent events, for events/sec on the F3 overlay


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _exit_tree() -> void:
	stop()  # tell every seat the table closed, and drop the links, before the app goes away


func _process(_delta: float) -> void:
	poll()


func poll() -> void:
	for end in _ends:
		end.poll()


func is_hosting() -> bool:
	return host != null


## Starts a table on this machine and returns the DM's own seat (already linked; joined after a poll).
func host_local(dm_name: String = "DM") -> ClientSession:
	stop()
	host_store = StateStore.new(Modules.registry(), Modules.initial_state())
	_host_end = LoopbackTransport.new()
	_ends = [_host_end]
	host = HostSession.new(host_store, _host_end)
	host.player_joined.connect(func(_actor: String, display_name: String, _role: StringName) -> void: player_joined.emit(display_name))
	host.player_left.connect(func(_actor: String, display_name: String) -> void: player_left.emit(display_name))
	host_store.events_applied.connect(_count_events)
	var dm_seat := _seat(dm_name, host.dm_key)
	hosting_started.emit()
	return dm_seat


## A pretend player on this machine, to see what a player sees and test permissions.
func add_test_player(display_name: String) -> ClientSession:
	assert(is_hosting(), "host first")
	var seat := _seat(display_name)
	test_players.append(seat)
	return seat


func remove_test_player(seat: ClientSession) -> void:
	seat.leave()
	test_players.erase(seat)


func stop() -> void:
	if host == null:
		return
	_host_end.close()
	poll()
	host = null
	host_store = null
	_host_end = null
	_ends.clear()
	test_players.clear()
	_event_times.clear()
	hosting_stopped.emit()


func events_per_second() -> int:
	var cutoff := Time.get_ticks_msec() - 1000
	while not _event_times.is_empty() and _event_times[0] < cutoff:
		_event_times.pop_front()
	return _event_times.size()


func stats() -> Dictionary:
	if not is_hosting():
		return {"hosting": false}
	var s := _host_end.stats()
	s["hosting"] = true
	s["events"] = host_store.last_seq
	s["events_per_second"] = events_per_second()
	s["commands_run"] = host.commands_run
	s["commands_refused"] = host.commands_refused
	return s


func _seat(display_name: String, dm_key: String = "") -> ClientSession:
	var end := LoopbackTransport.new()
	LoopbackTransport.link(_host_end, end)
	_ends.append(end)
	return ClientSession.new(StateStore.new(Modules.registry()), end, display_name, dm_key)


func _count_events(applied: Array[GameEvent]) -> void:
	var now := Time.get_ticks_msec()
	for i in applied.size():
		_event_times.append(now)
