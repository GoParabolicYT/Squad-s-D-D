extends TestCase
## D2-SYS-61, the chase tracker: the quarry starts with a head start; runners move their speed, or twice it with
## a Dash; 3 + Constitution modifier Dashes are free, then a DC 10 Constitution check or a level of exhaustion;
## the gap gives a band; complications on a d20 of 1-4. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")  # Con 14 (+2): 5 free Dashes, speed 30
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "goblin", "name": "Goblin", "init": 10},
		{"monster": "wolf", "name": "Wolf", "init": 5}]))


func _me() -> String:
	return String(CombatState.by_character(s.state, pc).get("id", ""))


func _gob() -> String:
	return Kit.id_of(s, "Goblin")


func _row(who: String) -> Dictionary:
	return CombatChase.row(s.state, Kit.id_of(s, who))


func _start() -> void:
	assert_ok(Kit.run(s, CombatModule.CHASE, {"op": "start", "quarry": [_gob()], "lead": 30}))


func test_the_quarry_starts_ahead_and_everyone_else_gives_chase() -> void:
	_start()
	assert_eq([int(_row("Goblin")["ft"]), String(_row("Goblin")["side"])], [30, "quarry"])
	assert_eq(String(_row("Wolf")["side"]), "pursuer")
	assert_eq(CombatChase.gap(s.state, _me()), 30)
	assert_eq(CombatChase.band(30), "close")
	assert_has(String(Kit.last_log(s)["text"]), "A chase! Goblin flees with a 30 ft head start")


func test_running_and_dashing_change_the_gap() -> void:
	_start()
	assert_ok(Kit.runner(s).chase_move(_me(), true))
	assert_eq(int(_row("Test Fighter")["ft"]), 60, "a Dash: twice its speed")
	assert_eq(CombatChase.band(CombatChase.gap(s.state, _me())), "in reach")
	assert_has(String(Kit.last_log(s)["text"]), "free Dash 1 of 5")
	assert_ok(Kit.runner(s).chase_move(_gob(), false))
	assert_eq(CombatChase.gap(s.state, _me()), 0, "the goblin runs 30 to 60: level")
	assert_ok(Kit.runner(s).chase_move(_gob(), true))
	assert_eq(CombatChase.gap(s.state, _me()), 60)


func test_past_its_free_dashes_a_failed_check_costs_a_monster_a_level_of_exhaustion() -> void:
	_start()
	assert_eq(CombatChase.free_dashes(s.state, Kit.named(s, "Goblin")), 3, "Con 10: three")
	for _i in 3:
		assert_ok(Kit.runner(s).chase_move(_gob(), true))
	assert_true(CombatChase.dash_needs_check(s.state, Kit.named(s, "Goblin")))
	assert_ok(Kit.runner(s, [5]).chase_move(_gob(), true))
	assert_has(String(Kit.last_log(s)["text"]), "one more level of exhaustion")
	assert_eq(_exhaustion("Goblin"), 1)
	assert_ok(Kit.runner(s, [15]).chase_move(_gob(), true))
	assert_has(String(Kit.last_log(s)["text"]), "it keeps going")
	assert_eq(_exhaustion("Goblin"), 1)
	assert_ok(Kit.runner(s, [2]).chase_move(_gob(), true))
	assert_eq(_exhaustion("Goblin"), 2)


func _exhaustion(who: String) -> int:
	for v: Variant in Kit.named(s, who).get("conditions", []):
		if String((v as Dictionary).get("id", "")) == "exhaustion":
			return int((v as Dictionary).get("level", 1))
	return 0


func test_a_hero_past_its_free_dashes_gets_exhaustion_on_the_sheet() -> void:
	_start()
	for _i in 5:
		assert_ok(Kit.runner(s).chase_move(_me(), true))
	assert_ok(Kit.runner(s, [1]).chase_move(_me(), true))  # 1 + 2 = 3: fails DC 10
	assert_eq(CharacterOps.exhaustion_of(CharacterModule.record(s.state, pc)), 1)


func test_complications_ground_lost_and_the_end() -> void:
	_start()
	assert_ok(Kit.runner(s, [3, 2]).chase_complication(_gob()))
	assert_has(String(Kit.last_log(s)["text"]), "complication! Loose ground underfoot")
	assert_ok(Kit.runner(s, [12, 1]).chase_complication(_gob()))
	assert_has(String(Kit.last_log(s)["text"]), "no complication (12)")
	assert_ok(Kit.run(s, CombatModule.CHASE, {"op": "shift", "id": _gob(), "ft": -10}))
	assert_eq(int(_row("Goblin")["ft"]), 20)
	assert_ok(Kit.run(s, CombatModule.CHASE, {"op": "drop", "id": Kit.id_of(s, "Wolf")}))
	assert_true(_row("Wolf").is_empty())
	assert_ok(Kit.run(s, CombatModule.CHASE, {"op": "end"}))
	assert_false(CombatChase.is_on(s.state))
	assert_err(Kit.run(s, CombatModule.CHASE, {"op": "end"}), &"no_chase")


func test_players_run_their_own_hero_and_nothing_else() -> void:
	assert_err(Kit.run(s, CombatModule.CHASE, {"op": "start", "quarry": [_gob()]}, "p1", Kit.PLAYER), &"dm_only")
	_start()
	assert_ok(Kit.run(s, CombatModule.CHASE, {"op": "move", "id": _me()}, "p1", Kit.PLAYER))
	assert_err(Kit.run(s, CombatModule.CHASE, {"op": "move", "id": _gob()}, "p1", Kit.PLAYER), &"not_yours")


func test_the_dms_panel_starts_and_lists_the_chase() -> void:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var box := TargetBox.new(link)
	tree.root.add_child(box)
	box.set_targets([_gob()])
	var start := box.find_child("StartChase", true, false) as Button
	assert_not_null(start)
	start.pressed.emit()
	assert_true(CombatChase.is_on(s.state))
	box.set_targets([])
	assert_not_null(box.find_child("EndChase", true, false), "the rows and End the chase")
	box.queue_free()


func test_players_see_the_rows_they_may_and_their_own_dashes() -> void:
	_start()
	assert_ok(Kit.run(s, CombatModule.UPDATE, {"id": Kit.id_of(s, "Wolf"), "patch": {"hidden": true}}))
	var rows: Dictionary = CombatView.project(s.state, {"id": "p1", "role": "player"})["chase"]["rows"]
	assert_eq(int((rows[_me()] as Dictionary)["dashes"]), 0, "their hero's Dashes")
	assert_eq(int((rows[_gob()] as Dictionary)["ft"]), 30)
	assert_false((rows[_gob()] as Dictionary).has("dashes"), "not a monster's")
	assert_false(rows.has(Kit.id_of(s, "Wolf")), "a hidden runner stays hidden")
	assert_ok(Kit.run(s, CombatModule.CHASE, {"op": "end"}))
	assert_true((CombatView.project(s.state, {"id": "p1", "role": "player"})["chase"] as Dictionary).is_empty())


func test_a_player_runs_from_their_heros_panel() -> void:
	_start()
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload, "p1", Kit.PLAYER)
	var link := CombatLink.new(s, send, {"id": "p1", "role": "player"}, CombatDice.scripted([]))
	var panel := CombatantPanel.new(link)
	tree.root.add_child(panel)
	panel.show_combatant(_me())
	assert_not_null(panel.find_child("ChaseRow", true, false))
	(panel.find_child("ChaseDash", true, false) as Button).pressed.emit()
	assert_eq(int(_row("Test Fighter")["ft"]), 60)
	panel.show_combatant(_gob())
	assert_null(panel.find_child("ChaseRow", true, false), "not theirs to run")
	panel.queue_free()
