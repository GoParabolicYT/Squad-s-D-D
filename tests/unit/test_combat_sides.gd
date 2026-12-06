extends TestCase
## D6-SYS-03, sides: a monster or NPC can fight beside the heroes ("ally"), from the setup or by changing sides
## mid-fight on the DM's panel; opportunity attacks, Pack Tactics and the enemy AI follow it, and allies give no
## XP. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "wolf", "name": "Wolf", "init": 15, "ally": true},
		{"monster": "goblin", "name": "Goblin", "init": 10}]))


func _hostile(a: String, b: String) -> bool:
	return CombatReach._hostile(Kit.named(s, a), Kit.named(s, b))


func test_an_ally_from_the_setup_is_on_the_heroes_side() -> void:
	assert_true(bool(Kit.named(s, "Wolf").get("ally", false)))
	assert_false(_hostile("Wolf", "Test Fighter"))
	assert_true(_hostile("Wolf", "Goblin"))


func test_changing_sides_mid_fight() -> void:
	assert_ok(Kit.run(s, CombatModule.UPDATE, {"id": Kit.id_of(s, "Goblin"), "patch": {"ally": true}}))
	assert_has(String(Kit.last_log(s)["text"]), "Goblin now fights beside the heroes.")
	assert_false(_hostile("Goblin", "Test Fighter"))
	assert_ok(Kit.run(s, CombatModule.UPDATE, {"id": Kit.id_of(s, "Wolf"), "patch": {"ally": false}}))
	assert_has(String(Kit.last_log(s)["text"]), "Wolf now fights against the heroes.")
	assert_true(_hostile("Wolf", "Test Fighter"))
	assert_err(Kit.run(s, CombatModule.UPDATE, {"id": String(CombatState.by_character(s.state, pc)["id"]), "patch": {"ally": false}}), &"pc_side")


func test_allies_give_no_xp() -> void:
	for who: String in ["Wolf", "Goblin"]:
		assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [Kit.id_of(s, who)], "amount": 100, "type": "slashing"}))
	assert_eq(int(CombatView.summary(s.state)["xp"]), 50, "the goblin's 50; the wolf was a friend")


func test_players_see_who_is_on_their_side() -> void:
	var seen: Dictionary = CombatView.project(s.state, {"id": "p1", "role": "player"})["combatants"]
	assert_true(bool((seen[Kit.id_of(s, "Wolf")] as Dictionary).get("ally", false)))


func test_the_dms_panel_switches_sides() -> void:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var panel := CombatantPanel.new(link)
	tree.root.add_child(panel)
	panel.show_combatant(Kit.id_of(s, "Goblin"))
	var side := panel.find_child("AllySide", true, false) as CheckBox
	assert_not_null(side)
	side.button_pressed = true  # toggled fires
	assert_true(bool(Kit.named(s, "Goblin").get("ally", false)))
	panel.queue_free()


func test_the_setup_marks_allies() -> void:
	var s2 := Kit.store()
	Kit.pc(s2, "A")
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s2, type, payload)
	var link := CombatLink.new(s2, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var setup := CombatSetupView.new(link)
	tree.root.add_child(setup)
	setup.pending.append({"monster": "wolf", "count": 2, "grouped": true, "hidden": false, "asleep": false, "ally": true})
	var allies := setup.specs().filter(func(sp: Dictionary) -> bool: return bool(sp.get("ally", false)))
	assert_eq(allies.size(), 2)
	setup.queue_free()
