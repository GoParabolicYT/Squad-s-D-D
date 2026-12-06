extends TestCase
## D3-ENC-01, Intimidate in a fight: the actor's action, its Intimidation against the target's Insight (higher
## wins, a tie fails); size doesn't matter, and nothing happens to the target by itself: what it does then
## (talks, gives up, runs) is the DM's call. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "goblin", "name": "Goblin", "init": 10},
		{"monster": "thug", "name": "Thug", "init": 8}, {"monster": "hill_giant", "name": "Hill Giant", "init": 5}]))


func _me() -> String:
	return String(CombatState.by_character(s.state, pc).get("id", ""))


func _bonus(who: String, skill: String) -> int:
	return CombatState.skill_bonus(s.state, Kit.named(s, who), skill).total()


func test_a_hero_intimidates_with_its_action() -> void:
	var mine := _bonus("Test Fighter", "intimidation")
	assert_eq(_bonus("Goblin", "insight"), -1, "Wis 8")
	assert_ok(Kit.runner(s, [15, 5]).contest(_me(), Kit.id_of(s, "Goblin"), "intimidate"))
	assert_has(String(Kit.last_log(s)["text"]), "Test Fighter intimidates Goblin (Intimidation %d vs Insight 4)" % (15 + mine))
	assert_eq(int((Kit.named(s, "Test Fighter")["economy"] as Dictionary)["action"]), 0, "it took the action")
	assert_true((Kit.named(s, "Goblin").get("conditions", []) as Array).is_empty(), "no condition: the DM decides what it does")


func test_a_lower_roll_fails() -> void:
	var mine := _bonus("Test Fighter", "intimidation")
	assert_ok(Kit.runner(s, [2, 20]).contest(_me(), Kit.id_of(s, "Goblin"), "intimidate"))
	assert_has(String(Kit.last_log(s)["text"]), "Test Fighter tries to intimidate Goblin and fails (Intimidation %d vs Insight 19)" % (2 + mine))


func test_a_monster_uses_its_intimidation_skill() -> void:
	assert_eq(_bonus("Thug", "intimidation"), 2, "the thug's stat block: Intimidation +2")
	var theirs := _bonus("Test Fighter", "insight")
	assert_ok(Kit.runner(s, [10, 1]).contest(Kit.id_of(s, "Thug"), _me(), "intimidate"))
	assert_has(String(Kit.last_log(s)["text"]), "Thug intimidates Test Fighter (Intimidation 12 vs Insight %d)" % (1 + theirs))


func test_size_doesnt_matter() -> void:
	var giant := Kit.id_of(s, "Hill Giant")
	assert_err(Kit.runner(s, [20, 1]).contest(_me(), giant, "shove_prone"), &"too_big")
	assert_ok(Kit.runner(s, [20, 1]).contest(_me(), giant, "intimidate"))
	assert_has(String(Kit.last_log(s)["text"]), "Test Fighter intimidates Hill Giant")


func test_the_dms_panel_offers_intimidate() -> void:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var panel := CombatantPanel.new(link)
	tree.root.add_child(panel)
	panel.show_combatant(_me())
	var chosen: Array[Dictionary] = []
	panel.action_chosen.connect(func(_actor: String, action: Dictionary) -> void: chosen.append(action))
	var b := panel.find_child("Contest_intimidate", true, false) as Button
	assert_not_null(b)
	b.pressed.emit()
	assert_eq(chosen.size(), 1)
	assert_eq(String(chosen[0].get("contest", "")), "intimidate")
	panel.queue_free()
