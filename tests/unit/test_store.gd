extends TestCase
## Command -> Event -> Reducer -> State (Phase 1.6), using the counter demo.

const DM := CommandContext.DM
const PLAYER := CommandContext.PLAYER

var store: StateStore


func before_each() -> void:
	store = StateStore.new(Modules.registry(), Modules.initial_state())


func run(type: StringName, payload: Dictionary, actor: String = "dm", role: StringName = DM) -> Result:
	return store.dispatch(Command.create(type, payload), CommandContext.new(actor, role, 1000))


func counter() -> int:
	return CounterModule.value(store.state)


func test_a_command_becomes_an_event_and_changes_the_state() -> void:
	var r := run(CounterModule.ADD, {"amount": 5})
	assert_ok(r)
	assert_eq(counter(), 5)
	var made: Array[GameEvent] = r.value
	assert_eq(made.size(), 1)
	var e := made[0]
	assert_eq(e.type, CounterModule.CHANGED)
	assert_eq(e.seq, 1)
	assert_eq(e.actor, "dm")
	assert_eq(e.at_ms, 1000, "the time comes from the context, not the clock")
	assert_eq(e.payload["by"], 5)
	assert_eq(store.last_seq, 1)
	assert_eq(store.history.size(), 1)


func test_refused_commands_change_nothing_and_explain_why() -> void:
	assert_ok(run(CounterModule.ADD, {"amount": 990}))
	var r := run(CounterModule.ADD, {"amount": 10})
	assert_err(r, &"too_high")
	assert_has(r.message, "999")
	assert_eq(counter(), 990)
	assert_eq(store.last_seq, 1, "a refusal writes no history")
	assert_err(run(CounterModule.ADD, {"amount": "lots"}), &"not_a_number")
	assert_err(run(CounterModule.ADD, {"amount": 2.5}), &"not_a_number")
	assert_err(run(CounterModule.ADD, {"amount": 0}), &"no_change")
	assert_err(run(&"demo.nothing.here", {}), &"unknown_command")


func test_whole_floats_from_json_count_as_numbers() -> void:
	assert_ok(run(CounterModule.ADD, {"amount": 4.0}))
	assert_eq(counter(), 4)


func test_only_the_dm_can_set_the_counter() -> void:
	var r := run(CounterModule.SET, {"value": 50}, "player_2", PLAYER)
	assert_err(r, &"dm_only")
	assert_has(r.message, "You can still add")
	assert_ok(run(CounterModule.SET, {"value": 50}))
	assert_eq(counter(), 50)
	var e: GameEvent = store.history.back()
	assert_eq(e.payload["by"], 50, "set is stored as a relative change")
	assert_eq(store.registry.describe(e), "Set the counter to 50")


func test_change_signals_name_the_paths_that_changed() -> void:
	var seen: Array[String] = []
	store.changed.connect(func(path: String) -> void: seen.append(path))
	var batches: Array[int] = []
	store.events_applied.connect(func(applied: Array[GameEvent]) -> void: batches.append(applied.size()))
	assert_ok(run(CounterModule.ADD, {"amount": 2}))
	assert_eq(seen, ["demo/counter"] as Array[String])
	assert_eq(batches, [1] as Array[int])


func test_handlers_that_change_the_state_directly_are_caught() -> void:
	var reg := Modules.registry()
	reg.command(&"test.bad.cheat", func(state: Dictionary, _cmd: Command, _ctx: CommandContext) -> Result:
		state["demo"]["counter"] = 500
		return Result.success([]))
	var s := StateStore.new(reg, Modules.initial_state())
	s.strict = true
	# The store also reports this with push_error, so a developer sees it in the console.
	var r: Result = expect_errors(func() -> Result: return s.dispatch(Command.create(&"test.bad.cheat"), CommandContext.new("dm", DM)))
	assert_err(r, &"handler_changed_state")
	assert_eq(CounterModule.value(s.state), 0, "the state is put back")


func test_handlers_returning_unknown_events_are_refused() -> void:
	var reg := Modules.registry()
	reg.command(&"test.bad.event", func(_state: Dictionary, _cmd: Command, _ctx: CommandContext) -> Result:
		return Result.success([{"type": &"test.never.registered", "payload": {}}]))
	var s := StateStore.new(reg, Modules.initial_state())
	assert_err(s.dispatch(Command.create(&"test.bad.event"), CommandContext.new("dm", DM)), &"bad_handler")
	assert_eq(s.last_seq, 0)


func test_a_failing_journal_stops_the_change() -> void:
	var written: Array[int] = []
	store.journal = func(evts: Array[GameEvent]) -> Result:
		written.append(evts.size())
		return Result.success()
	assert_ok(run(CounterModule.ADD, {"amount": 1}))
	assert_eq(written, [1] as Array[int], "events reach the journal before they apply")
	store.journal = func(_evts: Array[GameEvent]) -> Result: return Result.fail(&"disk_full", "The disk is full.")
	var r := run(CounterModule.ADD, {"amount": 1})
	assert_err(r, &"not_saved")
	assert_has(r.message, "The disk is full.")
	assert_eq(counter(), 1, "nothing applied that wasn't saved")


func test_replaying_history_rebuilds_the_same_state() -> void:
	for n: int in [3, -1, 7, 10, -4]:
		assert_ok(run(CounterModule.ADD, {"amount": n}))
	assert_ok(run(StateStore.UNDO, {}))
	var replica := StateStore.new(Modules.registry())
	assert_ok(replica.replay(store.history, Modules.initial_state()))
	assert_eq(JsonUtil.stringify(replica.state), JsonUtil.stringify(store.state))
	assert_eq(replica.last_seq, store.last_seq)


func test_events_must_arrive_in_order() -> void:
	assert_ok(run(CounterModule.ADD, {"amount": 1}))
	assert_ok(run(CounterModule.ADD, {"amount": 1}))
	var replica := StateStore.new(Modules.registry(), Modules.initial_state())
	var only_second: Array[GameEvent] = [store.history[1]]
	assert_err(replica.apply_events(only_second), &"out_of_sync")
	assert_eq(CounterModule.value(replica.state), 0)


func test_snapshots_survive_json() -> void:
	assert_ok(run(CounterModule.ADD, {"amount": 12}))
	assert_ok(run(CounterModule.ADD, {"amount": -2}, "player_2", PLAYER))
	var text := JsonUtil.stringify(store.to_snapshot())
	var replica := StateStore.new(Modules.registry())
	assert_ok(replica.load_snapshot(JsonUtil.parse(text).value))
	assert_eq(CounterModule.value(replica.state), 10)
	assert_eq(replica.last_seq, 2)
	assert_ok(replica.undo_target("player_2", PLAYER), "the undo index is rebuilt from the history")


func test_commands_and_events_round_trip() -> void:
	var c := Command.create(CounterModule.ADD, {"amount": 3}, "dm")
	var back := Command.from_dict(JsonUtil.round_trip(c.to_dict()))
	assert_ok(back)
	var c2: Command = back.value
	assert_eq(c2.id, c.id)
	assert_eq(c2.type, c.type)
	assert_eq(c2.payload["amount"], 3)
	assert_err(Command.from_dict({"id": "nope", "type": "x"}), &"bad_command")
	assert_err(Command.from_dict({"id": c.id, "type": "x", "payload": [1]}), &"bad_command")
	assert_err(GameEvent.from_dict({"type": "x", "seq": 0}), &"bad_event")


func test_read_paths() -> void:
	var d := {"a": {"b": {"c": 3}}}
	assert_eq(StateStore.read(d, "a/b/c"), 3)
	assert_eq(StateStore.read(d, "a/x/c", -1), -1)
	assert_eq(StateStore.read(d, "a/b/c/d", "none"), "none")



func test_a_long_table_keeps_its_memory_bounded_and_undo_still_works() -> void:
	store.strict = false  # thousands of commands: the deep-copy guard would only make this slow
	for i in StateStore.TX_KEEP + 60:
		assert_ok(run(CounterModule.ADD, {"amount": 1}))
	assert_true(store.transactions().size() <= StateStore.TX_KEEP + 50, "old transactions are forgotten")
	assert_ok(run(StateStore.UNDO, {}), "the newest is still undoable")
	assert_eq(counter(), StateStore.TX_KEEP + 59)
	for i in StateStore.HISTORY_KEEP:
		run(CounterModule.ADD, {"amount": 1})
	assert_true(store.history.size() <= StateStore.HISTORY_KEEP + 500, "the in-memory history has a bound (%d)" % store.history.size())


func test_undo_reaches_the_newest_twenty_five_actions() -> void:
	store.strict = false
	for i in 30:
		assert_ok(run(CounterModule.ADD, {"amount": 1}))
	for i in StateStore.UNDO_DEPTH:
		assert_ok(run(StateStore.UNDO, {}))
	assert_eq(counter(), 5)
	assert_err(run(StateStore.UNDO, {}), &"undo_limit")
