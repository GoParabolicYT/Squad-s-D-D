extends TestCase
## Concentration in a fight (Phase 8): damage to a concentrating creature asks for a Constitution save with the
## DC (half the damage, at least 10); failing it ends the spell, on the sheet for a PC.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()


func _prompt() -> Dictionary:
	var p := CombatState.prompts(s.state)
	return p.values()[0] if not p.is_empty() else {}


func test_golden_concentration_dc() -> void:
	assert_eq(CombatRules.concentration_dc(9), 10)
	assert_eq(CombatRules.concentration_dc(22), 11)
	assert_eq(CombatRules.concentration_dc(41), 20)


func test_a_concentrating_monster_is_asked_and_loses_the_spell_on_a_failure() -> void:
	assert_ok(Kit.start(s, [{"monster": "priest", "name": "Priest", "init": 10}, {"name": "Archer", "init": 5}]))
	var priest := Kit.id_of(s, "Priest")
	assert_ok(Kit.run(s, CombatModule.CONCENTRATION_SET, {"target": priest, "spell": "spiritual_weapon"}))
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [priest], "amount": 22, "type": "piercing"}))
	var p := _prompt()
	assert_eq(String(p["kind"]), "concentration")
	assert_eq(int(p["dc"]), 11)
	assert_has(String(p["text"]), "DC 11 Constitution save")
	# The priest (Con 12: +1) rolls 6: 7, a failure.
	assert_ok(Kit.runner(s, [6]).concentration(String(p["id"])))
	assert_eq(String(Kit.named(s, "Priest")["concentration"]), "")
	assert_has(String(Kit.last_log(s)["text"]), "loses concentration")
	assert_eq(CombatState.prompts(s.state).size(), 0)


func test_a_success_keeps_it_and_no_prompt_without_concentration() -> void:
	assert_ok(Kit.start(s, [{"monster": "priest", "name": "Priest", "init": 10}]))
	var priest := Kit.id_of(s, "Priest")
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [priest], "amount": 3}))
	assert_eq(CombatState.prompts(s.state).size(), 0, "not concentrating: nothing to ask")
	assert_ok(Kit.run(s, CombatModule.CONCENTRATION_SET, {"target": priest, "spell": "bless"}))
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [priest], "amount": 3}))
	var p := _prompt()
	assert_eq(int(p["dc"]), 10)
	assert_ok(Kit.run(s, CombatModule.CONCENTRATION_CHECK, {"prompt": p["id"], "roll": Kit.d20(15, 1, &"save")}))
	assert_eq(String(Kit.named(s, "Priest")["concentration"]), "bless")
	assert_has(String(Kit.last_log(s)["text"]), "keeps concentration on Bless")


func test_a_pc_loses_concentration_on_the_sheet() -> void:
	var pc := Kit.pc(s)
	assert_ok(Kit.start(s, [{"character": pc, "init": 10}, {"monster": "goblin", "name": "Goblin", "init": 5}]))
	var me := Kit.id_of(s, "Test Fighter")
	assert_ok(Kit.run(s, CombatModule.CONCENTRATION_SET, {"target": me, "spell": "bless"}))
	assert_eq(String(CharacterData.read(CharacterModule.record(s.state, pc), "sheet/spellcasting/concentrating_on", "")), "bless")
	assert_ok(Kit.run(s, CombatModule.ATTACK, {"attacker": Kit.id_of(s, "Goblin"), "target": me, "action": {"name": "Scimitar"},
		"roll": Kit.d20(15, 4), "damage": [Kit.damage("1d6 + 2", [3], "slashing")]}))
	var p := _prompt()
	assert_eq(int(p["dc"]), 10)
	assert_ok(Kit.run(s, CombatModule.CONCENTRATION_CHECK, {"prompt": p["id"], "roll": Kit.d20(2, 4, &"save")}))
	assert_null(CharacterData.read(CharacterModule.record(s.state, pc), "sheet/spellcasting/concentrating_on"), "the sheet says it's over")


func test_dropping_to_zero_ends_the_check_and_the_spell() -> void:
	assert_ok(Kit.start(s, [{"monster": "priest", "name": "Priest", "init": 10}]))
	var priest := Kit.id_of(s, "Priest")
	assert_ok(Kit.run(s, CombatModule.CONCENTRATION_SET, {"target": priest, "spell": "bless"}))
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [priest], "amount": 99}))
	assert_eq(CombatState.prompts(s.state).size(), 0, "no save to make when it drops")
	assert_eq(String(Kit.named(s, "Priest")["concentration"]), "")
