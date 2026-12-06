extends TestCase
## D6-SYS-02, a truce in the middle of a fight: with the "truce" table rule on, the first attack or spell at
## someone on the other side breaks it. Everyone sees who broke it, the rule turns off, and the DM's log asks
## what it costs them. Help for your own side doesn't count. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "goblin", "name": "Goblin", "init": 15},
		{"monster": "wolf", "name": "Wolf", "init": 10, "ally": true}]))
	assert_ok(Kit.run(s, CombatModule.SETTINGS, {"key": "truce", "value": true}))


func _attack(by: String, at: String) -> Result:
	return Kit.run(s, CombatModule.ATTACK, {"attacker": Kit.id_of(s, by), "target": Kit.id_of(s, at), "action": {"name": "Bite"},
		"roll": Kit.d20(2, 4), "damage": [], "spend": "none"})


func test_the_truce_is_off_by_default() -> void:
	assert_false(bool(CombatState.DEFAULT_SETTINGS["truce"]))
	assert_true(bool(CombatState.setting(s.state, "truce")))


func test_an_attack_at_the_other_side_breaks_the_truce() -> void:
	assert_ok(_attack("Goblin", "Test Fighter"))
	assert_false(bool(CombatState.setting(s.state, "truce")), "the truce is over")
	var broken: Dictionary = CombatState.root(s.state).get("truce_broken", {})
	assert_eq(String(broken.get("name", "")), "Goblin")
	var lines := Kit.log_of(s, "truce")
	assert_eq(lines.size(), 1)
	assert_eq(String(lines[0]["text"]), "Goblin breaks the truce!")
	assert_false(bool(lines[0]["secret"]), "everyone sees who broke it")
	var dm_lines := Kit.log_of(s, "objective")
	assert_eq(dm_lines.size(), 1)
	assert_true(bool(dm_lines[0]["secret"]), "the consequence prompt is the DM's")
	assert_ok(_attack("Goblin", "Test Fighter"))
	assert_eq(Kit.log_of(s, "truce").size(), 1, "it only breaks once")


func test_a_hero_can_break_it_too() -> void:
	assert_ok(_attack("Test Fighter", "Goblin"))
	assert_eq(String((CombatState.root(s.state)["truce_broken"] as Dictionary)["id"]), String(CombatState.by_character(s.state, pc)["id"]))


func test_a_blow_inside_one_side_does_not_break_it() -> void:
	assert_ok(_attack("Wolf", "Test Fighter"))
	assert_true(bool(CombatState.setting(s.state, "truce")), "the wolf is on the heroes' side")
	assert_true(Kit.log_of(s, "truce").is_empty())


func test_a_spell_at_the_other_side_breaks_it() -> void:
	assert_ok(Kit.run(s, CombatModule.CAST, {"caster": Kit.id_of(s, "Goblin"), "spell": "sacred_flame", "targets": [Kit.id_of(s, "Wolf")], "spend": "none"}))
	assert_false(bool(CombatState.setting(s.state, "truce")))


func test_without_the_rule_nothing_happens() -> void:
	assert_ok(Kit.run(s, CombatModule.SETTINGS, {"key": "truce", "value": false}))
	assert_ok(_attack("Goblin", "Test Fighter"))
	assert_true(Kit.log_of(s, "truce").is_empty())
	assert_false(CombatState.root(s.state).has("truce_broken"))


func test_undo_restores_the_truce() -> void:
	assert_ok(_attack("Goblin", "Test Fighter"))
	assert_ok(Kit.undo(s))
	assert_true(bool(CombatState.setting(s.state, "truce")))
	assert_false(CombatState.root(s.state).has("truce_broken"))


func test_the_tracker_flags_the_aggressor() -> void:
	assert_ok(_attack("Goblin", "Test Fighter"))
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var tracker := InitiativeTracker.new(link)
	tree.root.add_child(tracker)
	tracker.refresh()
	var found := {}
	for l: Node in tracker.list.find_children("*", "Label", true, false):
		if (l as Label).text == "broke the truce":
			found[l] = true
	assert_eq(found.size(), 1, "one chip, on the goblin's row")
	var row := tracker.list.find_child("Row_" + Kit.id_of(s, "Goblin"), true, false)
	assert_not_null(row)
	var on_row := false
	for l: Node in row.find_children("*", "Label", true, false):
		on_row = on_row or (l as Label).text == "broke the truce"
	assert_true(on_row)
	tracker.queue_free()


func test_a_shove_breaks_it_too() -> void:
	var me := String(CombatState.by_character(s.state, pc)["id"])
	assert_ok(Kit.runner(s, [12, 9]).contest(me, Kit.id_of(s, "Goblin"), "shove_prone"))
	assert_false(bool(CombatState.setting(s.state, "truce")))
	assert_eq(String((CombatState.root(s.state)["truce_broken"] as Dictionary)["name"]), "Test Fighter")
