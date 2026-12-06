extends TestCase
## Damage (Phase 8), with golden numbers: immunity → resistance → vulnerability, temporary HP first, critical
## dice, saves for half on many targets, mass damage on a multi-select, monsters dropping or knocked out.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()


# ------------------------------------------------------------------------------------------------ golden maths

func test_golden_defences() -> void:
	var none := {"resist": [], "immune": [], "vulnerable": []}
	assert_eq(int(CombatRules.defend({"fire": 10}, none)["total"]), 10)
	assert_eq(int(CombatRules.defend({"fire": 11}, {"resist": ["fire"], "immune": [], "vulnerable": []})["total"]), 5, "halved, rounded down")
	assert_eq(int(CombatRules.defend({"fire": 11}, {"resist": [], "immune": [], "vulnerable": ["fire"]})["total"]), 22)
	assert_eq(int(CombatRules.defend({"fire": 11}, {"resist": ["fire"], "immune": [], "vulnerable": ["fire"]})["total"]), 10, "halve first (5), then double")
	assert_eq(int(CombatRules.defend({"fire": 30}, {"resist": ["fire"], "immune": ["fire"], "vulnerable": []})["total"]), 0, "immunity wins")
	var mixed := CombatRules.defend({"slashing": 9, "fire": 7}, {"resist": ["bps_nonmagical"], "immune": [], "vulnerable": []})
	assert_eq(int(mixed["total"]), 11, "slashing halved to 4, fire 7")
	assert_eq(String(mixed["explain"]), "7 fire, 9 slashing → 4 (resistant: halved)")
	assert_eq(int(CombatRules.defend({"slashing": 9}, {"resist": ["bps_nonmagical"], "immune": [], "vulnerable": []}, true)["total"]), 9, "magic weapons get through")


func test_golden_temp_hp_soak_first() -> void:
	var r := CombatRules.take_damage({"cur": 10, "max": 20, "temp": 5}, 12)
	assert_eq(r["hp"], {"cur": 3, "max": 20, "temp": 0})
	assert_eq(int(r["absorbed"]), 5)
	assert_eq(int(r["lost"]), 7)
	var big := CombatRules.take_damage({"cur": 4, "max": 20, "temp": 0}, 30)
	assert_eq(int(big["hp"]["cur"]), 0, "never below 0")
	assert_eq(int(big["overflow"]), 26)
	assert_true(bool(big["dropped"]))
	assert_eq(CombatRules.save_damage(27, true, "half"), 13)
	assert_eq(CombatRules.save_damage(27, false, "half"), 27)
	assert_eq(CombatRules.save_damage(27, true, "none"), 0)


func test_golden_crit_resistance_vulnerability_and_temp_hp_together() -> void:
	# A Young Red Dragon (immune to fire) and an ogre-sized custom target: a critical 1d6 + 2 fire with dice
	# showing 3 and 4 is 9 fire. Resisted: 4. Temporary HP 3 soak the first 3, so 1 comes off its HP.
	var crit := Kit.damage("1d6 + 2", [3, 4], "fire", true)
	assert_eq(int(crit["total"]), 9, "2d6 (3 + 4) + 2 on a critical hit")
	assert_ok(Kit.start(s, [{"name": "Brute", "init": 10, "hp": 30}, {"name": "Hero", "init": 5}, {"monster": "young_red_dragon", "name": "Dragon", "init": 1}]))
	var brute := Kit.id_of(s, "Brute")
	assert_ok(Kit.run(s, CombatModule.TEMP_HP, {"targets": [brute], "amount": 3}))
	var c: Dictionary = (CombatState.combatant(s.state, brute)).duplicate(true)
	c["stat"] = {"damage_resistances": ["fire"]}
	var defended := CombatRules.defend({"fire": int(crit["total"])}, CombatState.defenses(s.state, c))
	assert_eq(int(defended["total"]), 4)
	var after := CombatRules.take_damage(CombatState.hp(s.state, c), int(defended["total"]))
	assert_eq(after["hp"], {"cur": 29, "max": 30, "temp": 0})
	# The dragon shrugs off fire entirely, and the log says so.
	assert_ok(Kit.run(s, CombatModule.ATTACK, {"attacker": Kit.id_of(s, "Hero"), "target": Kit.id_of(s, "Dragon"), "action": {"name": "Fire bolt"},
		"roll": Kit.d20(20, 5), "damage": [crit]}))
	assert_eq(int(Kit.hp(s, "Dragon")["cur"]), 178)
	assert_has(String(Kit.last_log(s)["text"]), "0 fire (immune)")


func test_golden_pc_damage_goes_through_the_sheet_with_temp_hp() -> void:
	var pc := Kit.pc(s)
	assert_ok(Kit.start(s, [{"character": pc, "init": 10}, {"monster": "goblin", "name": "Goblin", "init": 5}]))
	var me := Kit.id_of(s, "Test Fighter")
	assert_ok(Kit.run(s, CombatModule.TEMP_HP, {"targets": [me], "amount": 4}))
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [me], "amount": 10, "type": "piercing"}))
	var rec := CharacterModule.record(s.state, pc)
	assert_eq(int(CharacterData.read(rec, "sheet/hp/temp", -1)), 0)
	assert_eq(int(CharacterData.read(rec, "sheet/hp/current", -1)), 22, "28 - (10 - 4)")
	assert_has(String(Kit.last_log(s)["text"]), "Test Fighter takes 10 piercing.")


# ------------------------------------------------------------------------------------------------ many targets

func test_one_save_for_many_targets_half_on_success() -> void:
	var pc := Kit.pc(s)
	assert_ok(Kit.start(s, [{"character": pc, "init": 10}, {"monster": "young_red_dragon", "name": "Dragon", "init": 20},
		{"monster": "goblin", "name": "Goblin", "init": 5}, {"monster": "orc", "name": "Orc", "init": 4}]))
	var dragon := Kit.named(s, "Dragon")
	var breath := MonsterStats.find_action(dragon["stat"], "Fire Breath")
	# Saves: fighter Dex +1 rolls 16 (17: success), goblin +2 rolls 3 (5: failure), orc +1 rolls 19 (20: success).
	# Fire damage 16d6 shows all 3s: 48. Half is 24.
	var faces: Array[int] = [16, 3, 19]
	for i in 16:
		faces.append(3)
	var runner := Kit.runner(s, faces)
	var targets := [Kit.id_of(s, "Test Fighter"), Kit.id_of(s, "Goblin"), Kit.id_of(s, "Orc")]
	var plan := runner.plan_save(targets, CombatRunner.save_spec_for(dragon, breath))
	assert_ok(plan)
	assert_ok(runner.send_plan(plan.value))
	assert_eq(int(CharacterData.read(CharacterModule.record(s.state, pc), "sheet/hp/current", -1)), 4, "28 - 24")
	assert_true(bool(Kit.named(s, "Goblin")["dead"]))
	assert_true(bool(Kit.named(s, "Orc")["dead"]), "15 HP: 24 still drops it")
	var line := Kit.last_log(s)
	assert_has(String(line["text"]), "DC 17 Dex save")
	assert_has(String(line["dm"]), "Goblin 5: failure, 48 fire")
	assert_has(String(line["dm"]), "Test Fighter 17: success, 24 fire")
	var uses: Dictionary = Kit.named(s, "Dragon")["uses"]["fire_breath"]
	assert_eq(int(uses["used"]), 1, "the breath weapon needs a recharge now")


func test_targets_from_an_area_template() -> void:
	Kit.map(s)
	Kit.token(s, "a", [2.5, 2.5], {"name": "Goblin A"})
	Kit.token(s, "b", [3.5, 2.5], {"name": "Goblin B"})
	Kit.token(s, "c", [9.5, 9.5], {"name": "Goblin C"})
	var specs: Array = []
	for id: String in ["a", "b", "c"]:
		specs.append(CombatRunner.token_spec(s.state, "m", id).merged({"init": 10}))
	assert_ok(Kit.start(s, specs))
	var tpl := {"shape": "sphere", "x": 3.0, "y": 3.0, "size": 10}
	var hit := CombatRunner.targets_in_template(s.state, "m", tpl)
	assert_eq(hit.size(), 2)
	assert_has(hit, Kit.id_of(s, "Goblin A"))
	assert_false(hit.has(Kit.id_of(s, "Goblin C")))


func test_mass_damage_on_a_multi_select() -> void:
	assert_ok(Kit.start(s, [{"monster": "goblin", "name": "G1", "init": 3}, {"monster": "goblin", "name": "G2", "init": 2}, {"monster": "skeleton", "name": "Bones", "init": 1}]))
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [Kit.id_of(s, "G1"), Kit.id_of(s, "G2"), Kit.id_of(s, "Bones")], "amount": 6, "type": "bludgeoning"}))
	assert_eq(int(Kit.hp(s, "G1")["cur"]), 1)
	assert_eq(int(Kit.hp(s, "G2")["cur"]), 1)
	assert_eq(int(Kit.hp(s, "Bones")["cur"]), 1, "skeletons are vulnerable to bludgeoning: 12 of its 13")
	assert_eq(Kit.log_of(s, "damage").size(), 3, "a line per target")
	assert_ok(Kit.undo(s))
	assert_eq(int(Kit.hp(s, "Bones")["cur"]), 13, "one undo for the whole multi-select")
	assert_ok(Kit.run(s, CombatModule.HEAL, {"targets": [Kit.id_of(s, "G1")], "amount": 50}))
	assert_eq(int(Kit.hp(s, "G1")["cur"]), 7, "healing stops at the maximum")


func test_monsters_drop_at_zero_unless_knocked_out() -> void:
	assert_ok(Kit.start(s, [{"monster": "bandit", "name": "Bandit", "init": 3}, {"monster": "bandit", "name": "Captive", "init": 2}]))
	var captive := Kit.id_of(s, "Captive")
	assert_ok(Kit.run(s, CombatModule.UPDATE, {"id": captive, "patch": {"knock_out": true}}))
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [Kit.id_of(s, "Bandit"), captive], "amount": 30}))
	assert_true(bool(Kit.named(s, "Bandit")["dead"]))
	assert_false(bool(Kit.named(s, "Captive")["dead"]))
	assert_true(CombatState.has_condition(s.state, Kit.named(s, "Captive"), "unconscious"))
	assert_has(String(Kit.log_of(s, "damage")[1]["text"]), "Captive is knocked out.")
	assert_has(String(Kit.log_of(s, "damage")[0]["text"]), "Bandit drops.")
