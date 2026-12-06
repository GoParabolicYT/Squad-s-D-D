extends TestCase
## The autoloads together (Phase 1.8-1.9): Net hosts over loopback, Store shows the DM's seat, Log keeps
## a history that is safe to share.


func after_each() -> void:
	Store.close()
	Net.stop()


func pump(rounds: int = 6) -> void:
	for i in rounds:
		Net.poll()


func test_hosting_puts_the_dm_at_the_table() -> void:
	var opened := [false]
	var on_open := func() -> void: opened[0] = true
	Store.table_opened.connect(on_open)
	Store.open(Net.host_local("Dee"))
	assert_false(Store.is_open(), "joining takes a round trip")
	pump()
	Store.table_opened.disconnect(on_open)
	assert_true(opened[0])
	assert_true(Store.is_open())
	assert_true(Store.seat.is_dm())
	assert_eq(Store.value(CounterModule.PATH), 0)


func test_the_dm_screen_goes_through_the_network_path() -> void:
	Store.open(Net.host_local())
	pump()
	var before := int(Net.stats()["events"])  # hosting itself may record events (the overland's reveals)
	var paths: Array[String] = []
	var on_change := func(p: String) -> void: paths.append(p)
	Store.changed.connect(on_change)
	assert_ok(Store.request(CounterModule.ADD, {"amount": 5}))
	assert_eq(Store.value(CounterModule.PATH), 0, "not until the host says so")
	pump()
	Store.changed.disconnect(on_change)
	assert_eq(Store.value(CounterModule.PATH), 5)
	assert_has(paths, CounterModule.PATH)
	var stats := Net.stats()
	assert_true(bool(stats["hosting"]))
	assert_eq(int(stats["events"]) - before, 1, "the DM's one command made one event")
	assert_true(int(stats["events_per_second"]) >= 1)


func test_refusals_reach_the_screen() -> void:
	Store.open(Net.host_local())
	pump()
	var heard: Array[String] = []
	var on_refused := func(message: String) -> void: heard.append(message)
	Store.refused.connect(on_refused)
	Store.request(CounterModule.ADD, {"amount": 100000})
	pump()
	Store.refused.disconnect(on_refused)
	assert_eq(heard.size(), 1)
	assert_has(heard[0], "999")


func test_a_test_player_sees_the_same_table() -> void:
	Store.open(Net.host_local())
	var avander := Net.add_test_player("Avander")
	pump()
	assert_true(avander.is_joined())
	assert_false(avander.is_dm())
	avander.request(CounterModule.ADD, {"amount": 2})
	pump()
	assert_eq(Store.value(CounterModule.PATH), 2)
	assert_eq(Net.host.people().size(), 2)


func test_a_local_tables_lobby_reaches_the_screens() -> void:
	var views: Array = []
	var heard := func(view: Dictionary) -> void: views.append(view)
	Net.lobby_changed.connect(heard)
	Store.open(Net.host_local("Dee"))
	pump()
	Net.add_test_player("Sam")
	pump()
	Net.lobby_changed.disconnect(heard)
	assert_false(views.is_empty(), "the DM's own seat drives Net.lobby_changed on a local table too")
	var people: Array = (views.back() as Dictionary).get("people", [])
	assert_eq(people.size(), 2, "and it shows who sat down")


func test_stopping_closes_the_table() -> void:
	Store.open(Net.host_local())
	pump()
	Net.stop()
	assert_false(Store.is_open())
	assert_false(Net.is_hosting())
	assert_eq(Store.value(CounterModule.PATH, "none"), "none")


func test_the_log_keeps_recent_lines_in_order() -> void:
	var before := Log.total()
	Log.info("first test line")
	Log.warn("second test line")
	assert_eq(Log.total(), before + 2)
	var last := Log.entries(2)
	assert_eq(last[0]["text"], "first test line")
	assert_eq(last[1]["level"], "warn")


func test_the_log_ring_wraps_without_losing_order() -> void:
	var ring := LogBuffer.new()
	for i in LogBuffer.CAPACITY + 5:
		ring.add("info", "line %d" % i)
	var all := ring.entries()
	assert_eq(all.size(), LogBuffer.CAPACITY)
	assert_eq(all[0]["text"], "line 5")
	assert_eq(all[all.size() - 1]["text"], "line %d" % (LogBuffer.CAPACITY + 4))
	assert_eq(ring.entries(3).size(), 3)


func test_diagnostics_are_safe_to_share() -> void:
	var home := OS.get_environment("USERPROFILE")
	if home.is_empty():
		home = OS.get_environment("HOME")
	assert_eq(LogService.scrub("saved to %s\\Lantern\\x.json" % home), "saved to ~\\Lantern\\x.json")
	var text := Log.diagnostics_text({"Test": "yes"})
	assert_has(text, "Lantern")
	assert_has(text, "Test: yes")
	assert_false(text.contains(home), "no home folder (it holds the Windows user name)")
