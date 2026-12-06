extends TestCase
## D5-SYS-04, a set piece that ends on an objective: the DM sets the HP a creature's fight ends at (it flees,
## yields, the spell breaks); the log tells the DM, and only the DM, when a blow takes it there. SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "ogre", "name": "Ogre", "init": 10}]))


func _hit(amount: int) -> void:
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [Kit.id_of(s, "Ogre")], "amount": amount, "type": "slashing"}))


func test_the_dm_hears_when_the_objective_is_reached() -> void:
	assert_ok(Kit.run(s, CombatModule.UPDATE, {"id": Kit.id_of(s, "Ogre"), "patch": {"objective_hp": 30}}))
	var mx := int(Kit.hp(s, "Ogre")["max"])
	_hit(mx - 31)
	assert_false(JSON.stringify(CombatState.log_entries(s.state)).contains("Objective reached"))
	_hit(2)
	assert_has(JSON.stringify(CombatState.log_entries(s.state)), "Objective reached: Ogre is down to 29 HP")
	assert_false(JSON.stringify(CombatView.project(s.state, {"id": "p1", "role": "player"})["log"]).contains("Objective"), "the DM's alone")
	_hit(5)
	assert_eq(JSON.stringify(CombatState.log_entries(s.state)).count("Objective reached"), 1, "once, when it crosses the line")


func test_a_hero_has_no_objective() -> void:
	assert_err(Kit.run(s, CombatModule.UPDATE, {"id": String(CombatState.by_character(s.state, pc)["id"]), "patch": {"objective_hp": 5}}), &"pc_objective")


func test_the_dms_panel_sets_it() -> void:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var panel := CombatantPanel.new(link)
	tree.root.add_child(panel)
	panel.show_combatant(Kit.id_of(s, "Ogre"))
	var goal := panel.find_child("ObjectiveHp", true, false) as NumberField
	assert_not_null(goal)
	goal.submitted.emit(20)
	assert_eq(int(Kit.named(s, "Ogre").get("objective_hp", 0)), 20)
	panel.queue_free()
