extends TestCase
## D2-SYS-13, caster monsters: a monster whose stat block has Spellcasting casts from its own list in a fight,
## with its own DC and attack bonus, and its slots count down for the fight ("slots_used" on its row). The DM's
## panel lists its spells like a hero's. Invented heroes, SRD monsters (the priest).

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "priest", "name": "Priest", "init": 10}]))


func _priest() -> Dictionary:
	return Kit.named(s, "Priest")


func _row(spell: String) -> Dictionary:
	for sp: Dictionary in CombatSpells.spells_for(s.state, _priest()):
		if String(sp["spell"]) == spell:
			return sp
	return {}


func test_its_list_and_numbers() -> void:
	assert_eq(int(_row("sacred_flame").get("level", -1)), 0, "a cantrip")
	assert_eq(_row("guiding_bolt").get("slots", []), [1, 2, 3], "upcast with any slot it has")
	assert_eq(_row("spirit_guardians").get("slots", []), [3])
	var nums := CombatSpells.numbers(s.state, _priest())
	assert_eq(int(nums["dc"]), 13)
	assert_eq(int(nums["attack"]), 5)
	assert_eq(int(nums["caster_level"]), 5)
	assert_true(CombatSpells.spells_for(s.state, Kit.named(s, "Test Fighter")).is_empty(), "the fighter has none")


func test_its_slots_count_down() -> void:
	var me := String(_priest()["id"])
	for i in 2:
		assert_ok(Kit.run(s, CombatModule.CAST, {"caster": me, "spell": "cure_wounds", "level": 3, "targets": [me], "spend": "none"}))
	assert_eq(int((_priest()["slots_used"] as Dictionary)["3"]), 2)
	assert_eq(_row("spirit_guardians").get("slots", []), [], "its two 3rd-level slots are spent")
	assert_eq(_row("cure_wounds").get("slots", []), [1, 2])
	assert_err(Kit.run(s, CombatModule.CAST, {"caster": me, "spell": "spirit_guardians", "level": 3, "targets": [], "spend": "none"}), &"no_slot")
	assert_ok(Kit.undo(s))
	assert_eq(int((_priest()["slots_used"] as Dictionary)["3"]), 1)


func test_the_runner_uses_its_numbers() -> void:
	var me := String(_priest()["id"])
	var fighter := String(CombatState.by_character(s.state, pc)["id"])
	var r := Kit.runner(s, [15, 4, 4, 4, 4]).cast(me, "guiding_bolt", 1, [fighter])
	assert_ok(r)
	assert_has(String((r.value as Dictionary)["preview"]), "20 vs AC 16", "15 + its +5")


func test_the_dms_panel_lists_them() -> void:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var panel := CombatantPanel.new(link)
	tree.root.add_child(panel)
	panel.show_combatant(String(_priest()["id"]))
	assert_not_null(panel.find_child("Spell_sacred_flame_0", true, false))
	assert_not_null(panel.find_child("Spell_guiding_bolt_1", true, false))
	assert_not_null(panel.find_child("Spell_spirit_guardians_3", true, false))
	panel.queue_free()
