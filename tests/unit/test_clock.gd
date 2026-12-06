extends TestCase
## Progress clocks (C5): 0-6 segments, ticked up or down, an alert when one fills.

const DM := CommandContext.DM

var store: StateStore


func before_each() -> void:
	store = StorySample.store(1000, false)


func run(type: StringName, payload: Dictionary) -> Result:
	return store.dispatch(Command.create(type, payload), CommandContext.new("dm", DM, 1000))


func test_a_clock_fills_and_alerts_once() -> void:
	assert_ok(run(TrackModule.CREATE, {"id": "c", "preset": "clock", "name": "The river floods"}))
	var c := TrackModule.track(store.state, "c")
	assert_eq(TrackMath.range_of(c), Vector2i(0, 6))
	for i in range(5):
		assert_ok(run(TrackModule.ADJUST, {"id": "c", "by": 1}))
	assert_eq(TrackModule.alerts(store.state).size(), 0)
	assert_ok(run(TrackModule.ADJUST, {"id": "c", "by": 1}))
	assert_true(TrackMath.is_full(TrackModule.track(store.state, "c")))
	var alerts := TrackModule.alerts(store.state)
	assert_eq(alerts.size(), 1)
	assert_eq(alerts[0]["message"], "The river floods has filled (6/6).")
	assert_err(run(TrackModule.ADJUST, {"id": "c", "by": 1}), &"at_limit")
	assert_ok(run(TrackModule.ADJUST, {"id": "c", "by": -1}))
	assert_ok(run(TrackModule.ADJUST, {"id": "c", "by": 1}))
	assert_eq(TrackModule.alerts(store.state).size(), 2, "filling again alerts again")


func test_undoing_the_last_tick_takes_the_alert_back() -> void:
	assert_ok(run(TrackModule.CREATE, {"id": "c", "preset": "clock", "name": "Ritual", "value": 5}))
	assert_ok(run(TrackModule.ADJUST, {"id": "c", "by": 1}))
	assert_eq(TrackModule.alerts(store.state).size(), 1)
	assert_ok(run(StateStore.UNDO, {}))
	assert_eq(TrackModule.track(store.state, "c")["value"], 5)
	assert_eq(TrackModule.alerts(store.state).size(), 0, "one undo reverses the tick and its alert")


func test_clock_sizes_can_be_chosen() -> void:
	assert_ok(run(TrackModule.CREATE, {"id": "c", "preset": "clock", "name": "Short", "max": 4}))
	assert_eq(TrackMath.range_of(TrackModule.track(store.state, "c")), Vector2i(0, 4))
	assert_err(run(TrackModule.CREATE, {"preset": "clock", "name": "Broken", "min": 3, "max": 3}), &"bad_range")
	assert_almost(TrackMath.fraction(TrackModule.track(store.state, "c"), 2), 0.5)
