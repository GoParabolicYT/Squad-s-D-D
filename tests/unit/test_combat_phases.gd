extends TestCase
## D7-SYS-08, a boss with phases: the DM sets the HP at which it changes; falling that low moves it on a phase
## (everyone sees it change, the DM's log says to switch its tactics or stat block) and the DM sets the next
## threshold. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "ogre", "name": "Ogre", "init": 10}]))


func _hit(amount: int) -> void:
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [Kit.id_of(s, "Ogre")], "amount": amount, "type": "slashing"}))


func _set_phase_at(hp: int) -> Result:
	return Kit.run(s, CombatModule.UPDATE, {"id": Kit.id_of(s, "Ogre"), "patch": {"phase_hp": hp}})


func test_the_boss_changes_when_its_hp_falls_to_the_threshold() -> void:
	var mx := int(Kit.hp(s, "Ogre")["max"])
	assert_ok(_set_phase_at(mx - 30))
	_hit(20)
	assert_false(Kit.named(s, "Ogre").has("phase"), "not yet")
	_hit(10)
	var ogre := Kit.named(s, "Ogre")
	assert_eq(int(ogre.get("phase", 0)), 2)
	assert_false(ogre.has("phase_hp"), "the DM sets the next threshold")
	var seen := Kit.log_of(s, "phase")
	assert_eq(seen.size(), 1)
	assert_eq(String(seen[0]["text"]), "Ogre changes!")
	assert_false(bool(seen[0]["secret"]))
	var dm := Kit.log_of(s, "objective")
	assert_eq(dm.size(), 1)
	assert_true(bool(dm[0]["secret"]))
	assert_has(String(dm[0]["dm"]), "Phase 2: Ogre")
	_hit(1)
	assert_eq(int(Kit.named(s, "Ogre")["phase"]), 2, "one change per threshold")


func test_a_third_phase() -> void:
	var mx := int(Kit.hp(s, "Ogre")["max"])
	assert_ok(_set_phase_at(mx - 10))
	_hit(10)
	assert_ok(_set_phase_at(10))
	_hit(mx - 20)  # down to 10
	assert_eq(int(Kit.named(s, "Ogre")["phase"]), 3)


func test_zero_clears_it_and_heroes_have_none() -> void:
	assert_ok(_set_phase_at(20))
	assert_ok(_set_phase_at(0))
	assert_false(Kit.named(s, "Ogre").has("phase_hp"))
	var me := String(CombatState.by_character(s.state, pc)["id"])
	assert_err(Kit.run(s, CombatModule.UPDATE, {"id": me, "patch": {"phase_hp": 5}}), &"pc_phase")


func test_players_see_the_phase_and_undo_puts_it_back() -> void:
	assert_ok(_set_phase_at(int(Kit.hp(s, "Ogre")["max"]) - 5))
	_hit(5)
	var seen: Dictionary = CombatView.project(s.state, {"id": "p1", "role": "player"})["combatants"]
	assert_eq(int((seen[Kit.id_of(s, "Ogre")] as Dictionary).get("phase", 0)), 2)
	assert_false((seen[Kit.id_of(s, "Ogre")] as Dictionary).has("phase_hp"), "the next threshold is the DM's")
	assert_ok(Kit.undo(s))
	assert_false(Kit.named(s, "Ogre").has("phase"))
	assert_true(Kit.named(s, "Ogre").has("phase_hp"))


func test_the_panel_sets_it_and_the_tracker_shows_it() -> void:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var panel := CombatantPanel.new(link)
	tree.root.add_child(panel)
	panel.show_combatant(Kit.id_of(s, "Ogre"))
	var field := panel.find_child("PhaseHp", true, false) as NumberField
	assert_not_null(field)
	field.submitted.emit(int(Kit.hp(s, "Ogre")["max"]) - 1)
	assert_eq(int(Kit.named(s, "Ogre").get("phase_hp", 0)), int(Kit.hp(s, "Ogre")["max"]) - 1)
	panel.queue_free()
	_hit(1)
	var tracker := InitiativeTracker.new(link)
	tree.root.add_child(tracker)
	tracker.refresh()
	var row := tracker.list.find_child("Row_" + Kit.id_of(s, "Ogre"), true, false)
	assert_not_null(row)
	var chip := false
	for l: Node in row.find_children("*", "Label", true, false):
		chip = chip or (l as Label).text == "phase 2"
	assert_true(chip)
	tracker.queue_free()
