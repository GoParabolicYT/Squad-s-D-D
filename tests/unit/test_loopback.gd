extends TestCase
## The networked path over loopback (Phase 1.8): the DM's screen and a player both talk to the host through
## JSON messages, exactly as they will over the internet in Phase 3.

var host_store: StateStore
var host_end: LoopbackTransport
var host: HostSession
var dm: ClientSession
var player: ClientSession
var _ends: Array[LoopbackTransport] = []


func before_each() -> void:
	host_store = StateStore.new(Modules.registry(), Modules.initial_state())
	host_end = LoopbackTransport.new()
	host = HostSession.new(host_store, host_end)
	_ends = [host_end]
	dm = seat("Dee the DM", host.dm_key)
	player = seat("Avander")
	pump()


func seat(display_name: String, key: String = "") -> ClientSession:
	var end := LoopbackTransport.new()
	LoopbackTransport.link(host_end, end)
	_ends.append(end)
	return ClientSession.new(StateStore.new(Modules.registry()), end, display_name, key)


## Delivers messages back and forth until everything has settled.
func pump(rounds: int = 6) -> void:
	for i in rounds:
		for end in _ends:
			end.poll()


func counter(of: ClientSession) -> int:
	return CounterModule.value(of.store.state)


func test_everyone_joins_with_the_right_role() -> void:
	assert_true(dm.is_joined())
	assert_true(dm.is_dm())
	assert_eq(dm.actor, HostSession.DM_ACTOR)
	assert_true(player.is_joined())
	assert_false(player.is_dm())
	assert_eq(player.role, CommandContext.PLAYER)
	assert_eq(host.people().size(), 2)


func test_a_wrong_dm_key_makes_you_a_player() -> void:
	var sneaky := seat("Sneaky", "key_NOT_THE_REAL_ONE")
	pump()
	assert_true(sneaky.is_joined())
	assert_false(sneaky.is_dm())


func test_commands_reach_every_replica() -> void:
	assert_ok(player.request(CounterModule.ADD, {"amount": 7}))
	assert_eq(player.waiting_count(), 1)
	assert_eq(counter(player), 0, "nothing changes until the host answers")
	pump()
	assert_eq(CounterModule.value(host_store.state), 7)
	assert_eq(counter(player), 7)
	assert_eq(counter(dm), 7)
	assert_eq(player.waiting_count(), 0)
	assert_eq(dm.store.last_seq, 1)


func test_the_host_decides_who_sent_a_command() -> void:
	# A hand-made message from the player's connection that claims to come from the DM.
	var forged := Command.create(CounterModule.SET, {"value": 999}, HostSession.DM_ACTOR)
	var refusals: Array[String] = []
	player.refused.connect(func(_t: StringName, _c: StringName, message: String) -> void: refusals.append(message))
	_ends[2].send(Transport.HOST_PEER, Envelope.encode(&"command", forged.to_dict()))
	pump()
	assert_eq(counter(dm), 0)
	assert_eq(refusals.size(), 1)
	assert_has(refusals[0], "Only the DM")


func test_refusals_go_to_the_sender_only() -> void:
	var dm_heard: Array[String] = []
	dm.refused.connect(func(_t: StringName, _c: StringName, message: String) -> void: dm_heard.append(message))
	var player_heard: Array[String] = []
	player.refused.connect(func(_t: StringName, _c: StringName, message: String) -> void: player_heard.append(message))
	player.request(CounterModule.ADD, {"amount": 5000})
	pump()
	assert_eq(player_heard.size(), 1)
	assert_has(player_heard[0], "999")
	assert_eq(dm_heard.size(), 0)
	assert_eq(player.waiting_count(), 0)


func test_undo_and_redo_over_the_network() -> void:
	player.request(CounterModule.ADD, {"amount": 3})
	pump()
	dm.request(CounterModule.ADD, {"amount": 10})
	pump()
	assert_eq(player.undo_label().code, &"dm_acted", "the player's Undo button explains why it's off")
	assert_eq(dm.undo_label().value, "Undo: Added 10 to the counter")
	dm.undo()
	pump()
	assert_eq(counter(player), 3)
	assert_eq(player.undo_label().value, "Undo: Added 3 to the counter")
	player.undo()
	pump()
	assert_eq(counter(dm), 0)
	player.redo()
	pump()
	assert_eq(counter(dm), 3)


func test_a_late_joiner_gets_the_whole_picture() -> void:
	dm.request(CounterModule.ADD, {"amount": 42})
	pump()
	var late := seat("Brisky")
	pump()
	assert_true(late.is_joined())
	assert_eq(counter(late), 42)
	assert_eq(late.store.history.size(), 1)


func test_a_replica_that_misses_an_update_resyncs() -> void:
	dm.request(CounterModule.ADD, {"amount": 1})
	pump()
	# Simulate a lost message: wind the player's replica back one event.
	player.store.replay([] as Array[GameEvent], Modules.initial_state())
	var problems: Array[String] = []
	player.problem.connect(func(message: String) -> void: problems.append(message))
	dm.request(CounterModule.ADD, {"amount": 1})
	pump()
	assert_eq(problems.size(), 1, "the gap is noticed")
	assert_eq(counter(player), 2, "and the snapshot fixes it")
	assert_eq(player.store.last_seq, 2)


func test_garbage_messages_are_ignored() -> void:
	var problems: Array[String] = []
	host.problem.connect(func(message: String) -> void: problems.append(message))
	var end := _ends[2]  # the player's end
	end.send(Transport.HOST_PEER, "not json at all")
	end.send(Transport.HOST_PEER, JsonUtil.stringify({"v": 99, "kind": "command", "body": {}}))
	end.send(Transport.HOST_PEER, Envelope.encode(&"command", {"id": "bad", "type": ""}))
	pump()
	assert_eq(problems.size(), 2)
	assert_has(problems[1], "same version")
	assert_eq(host_store.last_seq, 0)


func test_leaving_the_table() -> void:
	var left: Array[String] = []
	host.player_left.connect(func(actor: String, _display_name: String) -> void: left.append(actor))
	var player_left := [false]
	player.left.connect(func() -> void: player_left[0] = true)
	var who := player.actor
	player.leave()
	pump()
	assert_eq(left, [who] as Array[String])
	assert_eq(host.people().size(), 1)
	assert_true(player_left[0])
	assert_false(player.is_joined())


func test_transport_stats_count_traffic() -> void:
	dm.request(CounterModule.ADD, {"amount": 1})
	pump()
	var stats := host_end.stats()
	assert_eq(stats["peers"], 2)
	assert_true(int(stats["messages_sent"]) >= 4, "welcomes plus event broadcasts")
	assert_true(int(stats["bytes_received"]) > 0)
