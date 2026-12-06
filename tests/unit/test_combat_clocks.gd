extends TestCase
## D5-SYS-10, clocks in a fight: a clock moves on a stage every N rounds at the top of the round, each stage
## logs what it brings, the last one completes it; the heroes can set it back. The DM's unless made visible.
## Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "goblin", "name": "Goblin", "init": 10}]))


func _add(extra: Dictionary = {}) -> String:
	var p := {"op": "add", "name": "The ritual", "stages": 2, "effects": ["The candles gutter.", "The portal opens!"]}
	p.merge(extra, true)
	assert_ok(Kit.run(s, CombatModule.CLOCK, p))
	return String(CombatClocks.clocks(s.state).keys()[0])


func _round() -> void:
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_ok(Kit.run(s, CombatModule.NEXT))


func _dm_log() -> String:
	return JSON.stringify(CombatState.log_entries(s.state))


func _player_log() -> String:
	return JSON.stringify(CombatView.project(s.state, {"id": "p1", "role": "player"})["log"])


func test_a_clock_moves_on_each_round_and_completes() -> void:
	var id := _add()
	assert_has(_dm_log(), "A clock starts: The ritual (2 stages, one every round).")
	_round()
	assert_eq(int(CombatClocks.clock(s.state, id)["stage"]), 1)
	assert_has(_dm_log(), "The ritual reaches stage 1 of 2: The candles gutter.")
	_round()
	assert_true(bool(CombatClocks.clock(s.state, id)["done"]))
	assert_has(_dm_log(), "The ritual is complete: The portal opens!")
	_round()
	assert_eq(int(CombatClocks.clock(s.state, id)["stage"]), 2, "a complete clock stays put")


func test_a_slower_clock_waits_its_rounds() -> void:
	var id := _add({"every": 2})
	_round()
	assert_eq([int(CombatClocks.clock(s.state, id)["stage"]), int(CombatClocks.clock(s.state, id)["rounds"])], [0, 1])
	assert_eq(CombatClocks.status(CombatClocks.clock(s.state, id)), "stage 0 of 2 · next in 1 round")
	_round()
	assert_eq(int(CombatClocks.clock(s.state, id)["stage"]), 1)


func test_the_heroes_can_set_it_back() -> void:
	var id := _add()
	_round()
	assert_ok(Kit.run(s, CombatModule.CLOCK, {"op": "push", "id": id, "by": -1}))
	assert_eq(int(CombatClocks.clock(s.state, id)["stage"]), 0)
	assert_has(_dm_log(), "The ritual is set back: stage 0 of 2.")
	assert_err(Kit.run(s, CombatModule.CLOCK, {"op": "push", "id": id, "by": -1}), &"no_change")
	assert_ok(Kit.run(s, CombatModule.CLOCK, {"op": "push", "id": id, "by": 1}))
	assert_eq(int(CombatClocks.clock(s.state, id)["stage"]), 1)


func test_the_dms_clock_stays_hidden_unless_shown() -> void:
	_add()
	_round()
	assert_false(_player_log().contains("The ritual"), "the DM's clock stays the DM's")
	_add({"name": "The flood", "visible": true})
	_round()
	assert_has(_player_log(), "The flood reaches stage 1 of 2")


func test_stop_and_permissions() -> void:
	var id := _add()
	assert_err(Kit.run(s, CombatModule.CLOCK, {"op": "push", "id": id}, "p1", Kit.PLAYER), &"dm_only")
	assert_ok(Kit.run(s, CombatModule.CLOCK, {"op": "remove", "id": id}))
	assert_true(CombatClocks.clocks(s.state).is_empty())
	assert_err(Kit.run(s, CombatModule.CLOCK, {"op": "add", "name": ""}), &"no_name")


func test_the_dms_box_starts_and_lists_clocks() -> void:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var box := TargetBox.new(link)
	tree.root.add_child(box)
	box.set_targets([])
	(box.find_child("ClockName", true, false) as LineEdit).text = "Rising water"
	(box.find_child("AddClock", true, false) as Button).pressed.emit()
	var all := CombatClocks.clocks(s.state)
	assert_eq(all.size(), 1)
	var id := String(all.keys()[0])
	assert_eq(String((all[id] as Dictionary)["name"]), "Rising water")
	box.set_targets([])
	assert_not_null(box.find_child("ClockBack_" + id, true, false))
	assert_true(box.clocks.get_combined_minimum_size().x <= 360.0, "fits the right column at 1366 x 768")
	box.queue_free()
