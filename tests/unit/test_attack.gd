extends TestCase
## The attack flow (Phase 8): roll vs AC (hidden when the DM wants), critical hits and fumbles, damage to the
## right home (the PC's sheet, the monster's record or token), advantage and disadvantage from conditions
## with the reason shown, and the log line.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""
var g1 := ""
var fighter := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s)
	assert_ok(Kit.start(s, [
		{"character": pc, "init": 12},
		{"monster": "goblin", "name": "Goblin 1", "init": 15},
		{"monster": "goblin", "name": "Goblin 2", "init": 9},
	]))
	g1 = Kit.id_of(s, "Goblin 1")
	fighter = Kit.id_of(s, "Test Fighter")


func _sheet_hp() -> int:
	return int(CharacterData.read(CharacterModule.record(s.state, pc), "sheet/hp/current", -1))


func test_a_goblin_hits_the_fighter_and_the_sheet_takes_the_damage() -> void:
	var r := Kit.run(s, CombatModule.ATTACK, {"attacker": g1, "target": fighter, "action": {"name": "Scimitar"},
		"roll": Kit.d20(13, 4), "damage": [Kit.damage("1d6 + 2", [3], "slashing")], "spend": "attack"})
	assert_ok(r)
	assert_eq(_sheet_hp(), 23, "28 - 5, through the character's own command")
	assert_false((Kit.named(s, "Test Fighter") as Dictionary).has("hp"), "combat keeps no copy of a PC's HP")
	var line := Kit.last_log(s)
	assert_eq(String(line["text"]), "Goblin 1 hits Test Fighter with Scimitar: 5 slashing.", "the monster's roll is hidden from players")
	assert_has(String(line["dm"]), "17 vs AC 16")
	assert_eq(int((Kit.named(s, "Goblin 1")["economy"] as Dictionary)["action"]), 0, "the attack took the action")
	var heroes_changed := false
	for e: GameEvent in (r.value as Array):
		heroes_changed = heroes_changed or e.type == CharacterModule.CHANGED
	assert_true(heroes_changed, "the PC's HP changed through CharacterModule's event")
	assert_ok(Kit.undo(s))
	assert_eq(_sheet_hp(), 28, "one undo takes the whole attack back")


func test_the_fighter_hits_a_goblin_whose_ac_is_hidden() -> void:
	assert_ok(Kit.run(s, CombatModule.ATTACK, {"attacker": fighter, "target": g1, "action": {"name": "Longsword"},
		"roll": Kit.d20(12, 5), "damage": [Kit.damage("1d8 + 3", [2], "slashing")]}))
	assert_eq(int(Kit.hp(s, "Goblin 1")["cur"]), 2)
	var line := Kit.last_log(s)
	assert_eq(String(line["text"]), "Test Fighter hits Goblin 1 with Longsword: 17, 5 slashing.", "the total, but not the AC")
	assert_has(String(line["dm"]), "17 vs AC 15")
	assert_has(String(line["dm"]), "Goblin 1: 2/7 HP")


func test_a_natural_one_misses_and_a_natural_twenty_crits_with_double_dice() -> void:
	assert_ok(Kit.run(s, CombatModule.ATTACK, {"attacker": fighter, "target": g1, "action": {"name": "Longsword"}, "roll": Kit.d20(1, 30), "damage": []}))
	assert_eq(int(Kit.hp(s, "Goblin 1")["cur"]), 7, "31 to hit, but a natural 1 always misses")
	assert_has(String(Kit.last_log(s)["text"]), "misses")
	assert_err(Kit.run(s, CombatModule.ATTACK, {"attacker": fighter, "target": g1, "action": {"name": "Longsword"},
		"roll": Kit.d20(20, 5), "damage": [Kit.damage("1d8 + 3", [2], "slashing")]}), &"not_crit")
	assert_ok(Kit.run(s, CombatModule.ATTACK, {"attacker": fighter, "target": Kit.id_of(s, "Goblin 2"), "action": {"name": "Longsword"},
		"roll": Kit.d20(20, -10), "damage": [Kit.damage("1d8 + 3", [1, 1], "slashing", true)]}))
	assert_has(String(Kit.last_log(s)["text"]), "lands a critical hit on Goblin 2")
	assert_eq(int(Kit.hp(s, "Goblin 2")["cur"]), 2, "2d8 (1 + 1) + 3 = 5, and a natural 20 hits whatever the total")


func test_the_runner_rolls_advantage_from_a_prone_target_and_disadvantage_from_poison() -> void:
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": fighter, "condition": "prone"}))
	var runner := Kit.runner(s, [18, 4, 3])  # advantage: 18 and 4, then 1d6 damage shows 3
	var scim := MonsterStats.find_action(Kit.named(s, "Goblin 1")["stat"], "Scimitar")
	var plan := runner.plan_attack(g1, fighter, scim)
	assert_ok(plan)
	var roll: Dictionary = plan.value["payload"]["roll"]
	assert_eq(int(roll["natural"]), 18)
	assert_has(String(roll["advantage_note"]), "Advantage (Prone target)")
	assert_true(bool(plan.value["hit"]))
	assert_ok(runner.send_plan(plan.value))
	assert_eq(_sheet_hp(), 23)
	# Poisoned attacker against a prone target: advantage and disadvantage cancel out.
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": g1, "condition": "poisoned"}))
	var r2 := Kit.runner(s, [10, 2]).plan_attack(g1, fighter, scim)
	assert_ok(r2)
	assert_has(String(r2.value["payload"]["roll"]["advantage_note"]), "cancel out")
	assert_eq((r2.value["payload"]["roll"]["d20_rolls"] as Array).size(), 1, "a normal roll: one d20")


func test_a_hit_on_a_paralysed_creature_from_within_five_feet_is_a_critical() -> void:
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": g1, "condition": "paralyzed"}))
	var runner := Kit.runner(s, [12, 6, 4, 4])  # advantage (12 and 6), then 2d8 for the critical: 4 and 4
	var plan := runner.plan_attack(fighter, g1, {"name": "Longsword", "attack": {"kind": "melee_weapon", "bonus": 5}, "damage": [{"formula": "1d8 + 3", "type": "slashing"}]})
	assert_ok(plan)
	assert_has(String(plan.value["payload"]["roll"]["advantage_note"]), "Paralyzed target")
	assert_true(bool(plan.value["crit"]), "17 hits AC 15, and a hit from within 5 ft on a paralysed creature is critical")
	assert_ok(runner.send_plan(plan.value))
	assert_has(String(Kit.last_log(s)["text"]), "lands a critical hit on Goblin 1")
	assert_eq(int(Kit.hp(s, "Goblin 1")["cur"]), 0, "4 + 4 + 3 = 11")


func test_reasons_and_crit_rules() -> void:
	var j := CombatRules.judge_attack(15, 10, 20, 15)
	assert_true(bool(j["hit"]))
	assert_false(bool(j["crit"]))
	assert_eq(String(j["why"]), "15 vs AC 15: hits")
	assert_true(bool(CombatRules.judge_attack(20, 19, 19, 25)["crit"]), "a Champion crits on 19 even against AC 25")
	assert_false(bool(CombatRules.judge_attack(14, 9, 20, 15, true)["hit"]), "auto-crit needs a hit first")
	var dd := CombatRules.crit_formula("1d6 + 2", "double_dice")
	assert_eq(String(dd.value["notation"]), "2d6 + 2")
	var mp := CombatRules.crit_formula("1d6 + 2", "max_plus_roll")
	assert_eq(String(mp.value["notation"]), "1d6 + 8")
	var dt := CombatRules.crit_formula("2d10 + 6", "double_total")
	assert_eq(String(dt.value["notation"]), "2d10 + 6")
	assert_eq(int(dt.value["multiplier"]), 2)


func test_only_the_dm_sends_rolled_attacks() -> void:
	assert_err(Kit.run(s, CombatModule.ATTACK, {"attacker": fighter, "target": g1, "action": {"name": "Longsword"},
		"roll": Kit.d20(20, 5), "damage": []}, "p1", Kit.PLAYER), &"dm_only")
	assert_err(Kit.run(s, CombatModule.ATTACK, {"attacker": fighter, "target": g1, "action": {"name": "Longsword"}}), &"no_roll")


func test_pc_weapons_come_from_the_sheet() -> void:
	var acts := CombatRunner.actions_for(s.state, Kit.named(s, "Test Fighter"))
	assert_true(acts.size() >= 1)
	var sword: Dictionary = acts[0]
	assert_eq(String(sword["name"]), "Longsword")
	assert_eq(int(sword["attack"]["bonus"]), 5, "Str +3 and proficiency +2")
	assert_has(String(sword["damage"][0]["formula"]), "1d8")
	var gob := CombatRunner.actions_for(s.state, Kit.named(s, "Goblin 1"))
	assert_eq(gob.size(), 2, "scimitar and shortbow")


func test_a_monster_on_a_token_takes_damage_on_its_token() -> void:
	Kit.map(s)
	Kit.token(s, "orc", [2.5, 2.5], {"name": "Orc"})
	assert_ok(Kit.run(s, CombatModule.ADD, {"combatants": [CombatRunner.token_spec(s.state, "m", "orc").merged({"init": 5})]}))
	var orc := Kit.named(s, "Orc")
	assert_eq(String(orc["monster"]), "orc", "the token's name picked the SRD stat block")
	assert_false(orc.has("hp"), "the token is the HP home")
	assert_eq(int(TableData.token(s.state, "m", "orc")["hp"]["max"]), 15)
	assert_ok(Kit.run(s, CombatModule.ATTACK, {"attacker": fighter, "target": String(orc["id"]), "action": {"name": "Longsword"},
		"roll": Kit.d20(15, 5), "damage": [Kit.damage("1d8 + 3", [5], "slashing")]}))
	assert_eq(int(TableData.token(s.state, "m", "orc")["hp"]["cur"]), 7)
	assert_eq(int(Kit.hp(s, "Orc")["cur"]), 7)


func test_grapple_and_shove_are_contests() -> void:
	var s2 := Kit.store()
	var me_pc := Kit.pc(s2)
	assert_ok(Kit.start(s2, [{"character": me_pc, "init": 15}, {"monster": "goblin", "name": "Goblin", "init": 10},
		{"monster": "young_red_dragon", "name": "Dragon", "init": 5}]))
	var me := Kit.id_of(s2, "Test Fighter")
	var gob := Kit.id_of(s2, "Goblin")
	# The fighter's Athletics (+5: Str 3, proficiency 2) 12 + 5 = 17 against the goblin's Acrobatics (Dex +2) 9 + 2 = 11.
	assert_ok(Kit.runner(s2, [12, 9]).contest(me, gob, "grapple"))
	assert_true(CombatState.has_condition(s2.state, Kit.named(s2, "Goblin"), "grappled"))
	var line := String(Kit.log_of(s2, "contest").back()["text"])
	assert_eq(line, "Test Fighter grapples Goblin (Athletics 17 vs Acrobatics 11).")
	# A tie keeps things as they were.
	assert_ok(Kit.runner(s2, [6, 9]).contest(me, gob, "shove_prone"))
	assert_false(CombatState.has_condition(s2.state, Kit.named(s2, "Goblin"), "prone"))
	assert_has(String(Kit.log_of(s2, "contest").back()["text"]), "tries to shove Goblin and fails")
	# A large dragon is fine (one size up); one attack of the Attack action is used.
	assert_ok(Kit.runner(s2, [20, 1]).contest(me, Kit.id_of(s2, "Dragon"), "shove_prone"))
	assert_true(CombatState.has_condition(s2.state, Kit.named(s2, "Dragon"), "prone"))
	var too_big := Kit.run(s2, CombatModule.CONTEST, {"attacker": gob, "target": Kit.id_of(s2, "Dragon"), "kind": "grapple",
		"roll": Kit.d20(20, 0, &"check"), "defend_roll": Kit.d20(1, 0, &"check")})
	assert_err(too_big, &"too_big")
	assert_has(too_big.message, "at most one size larger")
