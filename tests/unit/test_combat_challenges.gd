extends TestCase
## D5-SYS-03 skill challenges in a fight: so many successes before so many failures, kept with the clocks
## (combat.clock add kind "challenge", mark success | failure). Each mark logs the tally where players read it;
## the round doesn't move a challenge. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "goblin", "name": "Goblin", "init": 10}]))


func _add(need: int, fails: int) -> String:
	assert_ok(Kit.run(s, CombatModule.CLOCK, {"op": "add", "kind": "challenge", "name": "The climb", "need": need, "fails": fails}))
	return String(CombatClocks.clocks(s.state).keys()[0])


func _mark(id: String, result: String) -> Result:
	return Kit.run(s, CombatModule.CLOCK, {"op": "mark", "id": id, "result": result})


func test_successes_win_it() -> void:
	var id := _add(2, 2)
	assert_eq(String(Kit.last_log(s)["text"]), "A challenge starts: The climb (2 successes before 2 failures).")
	assert_false(bool(Kit.last_log(s)["secret"]), "players see it")
	assert_ok(_mark(id, "success"))
	assert_eq(String(Kit.last_log(s)["text"]), "The climb: a success (1 of 2 successes, 0 of 2 failures).")
	assert_ok(_mark(id, "failure"))
	assert_ok(_mark(id, "success"))
	assert_eq(String(Kit.last_log(s)["text"]), "The climb: success! (2 of 2 successes, 1 of 2 failures)")
	assert_eq(CombatClocks.status(CombatClocks.clock(s.state, id)), "succeeded")
	assert_err(_mark(id, "success"), &"no_change")


func test_failures_lose_it_and_rounds_dont_move_it() -> void:
	var id := _add(3, 1)
	for i in 3:
		assert_ok(Kit.run(s, CombatModule.NEXT, {}))
	assert_eq(CombatClocks.status(CombatClocks.clock(s.state, id)), "0 of 3 successes, 0 of 1 failures")
	assert_ok(_mark(id, "failure"))
	assert_eq(String(Kit.last_log(s)["text"]), "The climb: it fails. (0 of 3 successes, 1 of 1 failures)")
	assert_eq(CombatClocks.status(CombatClocks.clock(s.state, id)), "failed")


func test_refusals_and_undo() -> void:
	var id := _add(2, 2)
	assert_err(Kit.run(s, CombatModule.CLOCK, {"op": "push", "id": id, "by": 1}), &"bad_op")
	assert_err(_mark(id, "maybe"), &"bad_result")
	assert_err(Kit.run(s, CombatModule.CLOCK, {"op": "mark", "id": id, "result": "success"}, "p1", Kit.PLAYER), &"dm_only")
	assert_ok(_mark(id, "success"))
	assert_ok(Kit.undo(s))
	assert_eq(int(CombatClocks.clock(s.state, id)["ok"]), 0)


func test_the_panel_runs_it() -> void:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var panel := ClockPanel.new(link)
	tree.root.add_child(panel)
	panel.refresh()
	panel.challenge_name.text = "The talks"
	(panel.find_child("AddChallenge", true, false) as Button).pressed.emit()
	var id := String(CombatClocks.clocks(s.state).keys()[0])
	assert_eq(String(CombatClocks.clock(s.state, id)["name"]), "The talks")
	panel.refresh()
	(panel.find_child("ChallengeOk_" + id, true, false) as Button).pressed.emit()
	assert_eq(int(CombatClocks.clock(s.state, id)["ok"]), 1)
	panel.refresh()
	(panel.find_child("ChallengeBad_" + id, true, false) as Button).pressed.emit()
	assert_eq(int(CombatClocks.clock(s.state, id)["bad"]), 1)
	panel.queue_free()
