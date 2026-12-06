extends TestCase
## The 5e SRD conformance matrix for the battle (owner's "everything works 100%" pass): table-driven cases, each
## worked out by hand from the SRD 5.1 text. Hits and crits, advantage, cover, conditions on attacks and saves,
## critical damage dice, damage types and defences, temporary HP, saves for half, concentration DCs, initiative
## ties, and the SRD monsters' numbers. Sheet AC and attack numbers are in test_combat_rules_matrix_sheet.gd.


func _d20(faces: Array[int], adv: Array[String] = [], dis: Array[String] = [], bonus: int = 0) -> RollResult:
	var req := RollRequest.new(&"attack", "matrix", "1d20")
	if bonus != 0:
		req.add_modifier("bonus", bonus)
	for a: String in adv:
		req.add_advantage(a)
	for d: String in dis:
		req.add_disadvantage(d)
	var r := RollResult.resolve(req, ScriptedDiceSource.new(faces))
	assert_ok(r)
	return r.value


func _damage(formula: String, faces: Array[int], critical: bool) -> RollResult:
	var req := RollRequest.new(&"damage", "matrix", formula)
	req.damage_type = "slashing"
	req.critical = critical
	var r := RollResult.resolve(req, ScriptedDiceSource.new(faces))
	assert_ok(r)
	return r.value


# ------------------------------------------------------------------------------------------------ attacks

func test_hit_miss_and_crit() -> void:
	# [total, natural, crit_from, ac, auto_crit, hit, crit, why]
	var cases: Array = [
		[15, 10, 20, 15, false, true, false, "meets the AC: hits"],
		[14, 10, 20, 15, false, false, false, "one short: misses"],
		[25, 20, 20, 30, false, true, true, "natural 20 always hits and crits"],
		[5, 1, 20, 2, false, false, false, "natural 1 always misses"],
		[21, 19, 19, 25, false, true, true, "Improved Critical: 19 crits and hits"],
		[23, 19, 20, 25, false, false, false, "19 without the feature: just a total"],
		[24, 18, 18, 30, false, true, true, "Superior Critical: 18"],
		[16, 12, 20, 16, true, true, true, "paralyzed target within 5 ft: a hit is a crit"],
		[15, 11, 20, 16, true, false, false, "auto-crit needs a hit first"],
		[3, 1, 20, 2, true, false, false, "a natural 1 misses even a paralyzed target"],
		[17, 15, 20, 17, false, true, false, "AC 17 + 0"],
		[19, 15, 20, 17 + 2, false, true, false, "half cover: AC 19, 19 hits"],
		[21, 17, 20, 17 + 5, false, false, false, "three-quarters cover: AC 22, 21 misses"],
	]
	for c: Variant in cases:
		var row: Array = c
		var j := CombatRules.judge_attack(int(row[0]), int(row[1]), int(row[2]), int(row[3]), bool(row[4]))
		assert_eq(bool(j["hit"]), bool(row[5]), "hit: %s" % row[7])
		assert_eq(bool(j["crit"]), bool(row[6]), "crit: %s" % row[7])


func test_advantage_and_disadvantage() -> void:
	# [faces, advantage sources, disadvantage sources, expected advantage, expected natural]
	var cases: Array = [
		[[7, 15], ["Flanking"], [], 1, 15],
		[[15, 7], [], ["Prone"], -1, 7],
		[[7, 15], ["A", "B"], ["C"], 0, 7],
		[[12], ["Help"], ["Poisoned"], 0, 12],
		[[3, 18], ["Unseen"], [], 1, 18],
		[[18, 3], [], ["Long range", "Blinded"], -1, 3],
	]
	for c: Variant in cases:
		var row: Array = c
		var faces: Array[int] = []
		faces.assign(row[0])
		var adv: Array[String] = []
		adv.assign(row[1])
		var dis: Array[String] = []
		dis.assign(row[2])
		var r := _d20(faces, adv, dis)
		assert_eq(r.advantage, int(row[3]), "advantage %s / disadvantage %s" % [row[1], row[2]])
		assert_eq(r.natural, int(row[4]), "the d20 that counts for %s" % [row[0]])


func test_cover_bonuses() -> void:
	var a := {"id": "a"}
	var t := {"id": "t"}
	var cases := {"none": 0, "half": 2, "three_quarters": 5}
	for lvl: String in cases:
		var c := CombatModule.cover_for({}, a, t, lvl)
		assert_eq(int(c["bonus"]), int(cases[lvl]), "%s cover" % lvl)
	assert_eq(String(CombatModule.cover_for({}, a, t, "total")["level"]), "total", "total cover: no target")


func _effects(conds: Array) -> Array:
	var active: Array = []
	for cid: Variant in conds:
		active.append({"id": String(cid)})
	return Conditions.effects_of(active, RulesAdapter.library(), RulesAdapter.ruleset())


func test_conditions_on_attack_rolls() -> void:
	# The target's condition -> attacks against it. [condition, within_5ft, advantage?, disadvantage?, auto_crit?]
	var against: Array = [
		["prone", true, true, false, false],
		["prone", false, false, true, false],
		["paralyzed", true, true, false, true],
		["paralyzed", false, true, false, false],
		["unconscious", true, true, false, true],
		["stunned", false, true, false, false],
		["restrained", false, true, false, false],
		["blinded", false, true, false, false],
		["invisible", true, false, true, false],
		["petrified", false, true, false, false],
	]
	for c: Variant in against:
		var row: Array = c
		var m := Conditions.attacked(_effects([row[0]]), bool(row[1]))
		assert_eq(not (m["advantage"] as Array).is_empty(), bool(row[2]), "attacks against %s (within 5 ft: %s): advantage" % [row[0], row[1]])
		assert_eq(not (m["disadvantage"] as Array).is_empty(), bool(row[3]), "attacks against %s: disadvantage" % row[0])
		assert_eq(not (m.get("auto_crit", []) as Array).is_empty(), bool(row[4]), "attacks against %s: automatic crit" % row[0])
	# The attacker's condition -> its own attack rolls. [condition, advantage?, disadvantage?]
	var own: Array = [
		["poisoned", false, true],
		["blinded", false, true],
		["prone", false, true],
		["restrained", false, true],
		["invisible", true, false],
		["frightened", false, true],
	]
	for c: Variant in own:
		var row: Array = c
		var m := Conditions.roll(_effects([row[0]]), "attack.melee", {"source_in_sight": true})
		assert_eq(not (m["advantage"] as Array).is_empty(), bool(row[1]), "%s attacker: advantage" % row[0])
		assert_eq(not (m["disadvantage"] as Array).is_empty(), bool(row[2]), "%s attacker: disadvantage" % row[0])


func test_conditions_on_saves() -> void:
	# [condition, save, auto fail?]
	var cases: Array = [
		["paralyzed", "save.str", true], ["paralyzed", "save.dex", true], ["paralyzed", "save.con", false],
		["stunned", "save.dex", true], ["unconscious", "save.str", true], ["petrified", "save.dex", true],
		["prone", "save.dex", false], ["restrained", "save.str", false],
	]
	for c: Variant in cases:
		var row: Array = c
		var m := Conditions.roll(_effects([row[0]]), String(row[1]))
		assert_eq(not (m["auto_fail"] as Array).is_empty(), bool(row[2]), "%s on a %s" % [row[0], row[1]])
	var r := Conditions.roll(_effects(["restrained"]), "save.dex")
	assert_false((r["disadvantage"] as Array).is_empty(), "restrained: disadvantage on Dex saves")


# ------------------------------------------------------------------------------------------------ damage

func test_critical_hits_double_the_dice_not_the_modifier() -> void:
	# [formula, faces, critical, total]
	var cases: Array = [
		["1d8 + 3", [6], false, 9],
		["1d8 + 3", [6, 5], true, 14],
		["2d6 + 3", [1, 2, 3, 4], true, 13],
		["1d12 + 3", [12, 1], true, 16],
		["2d6", [6, 6, 6, 6], true, 24],
		["3d8", [8, 8, 8, 1, 1, 1], true, 27],
		["1d4 + 2", [4, 4], true, 10],
	]
	for c: Variant in cases:
		var row: Array = c
		var faces: Array[int] = []
		faces.assign(row[1])
		assert_eq(_damage(String(row[0]), faces, bool(row[2])).total, int(row[3]), "%s%s" % [row[0], " (crit)" if bool(row[2]) else ""])
	var cf := CombatRules.crit_formula("1d8 + 3", "double_dice")
	assert_ok(cf)
	assert_eq(String((cf.value as Dictionary)["notation"]), "2d8 + 3")


func test_damage_types_and_defences() -> void:
	# [parts, resist, immune, vulnerable, magical, total]
	var cases: Array = [
		[{"slashing": 9}, [], [], [], false, 9],
		[{"slashing": 9}, ["slashing"], [], [], false, 4],
		[{"slashing": 1}, ["slashing"], [], [], false, 0],
		[{"fire": 7}, [], [], ["fire"], false, 14],
		[{"poison": 12}, [], ["poison"], [], false, 0],
		[{"slashing": 7, "radiant": 9}, [], [], [], false, 16],
		[{"slashing": 7, "necrotic": 9}, ["necrotic"], [], [], false, 11],
		[{"piercing": 10}, ["bps_nonmagical"], [], [], false, 5],
		[{"piercing": 10}, ["bps_nonmagical"], [], [], true, 10],
		[{"cold": 11}, ["cold"], [], ["cold"], false, 10],
		[{"fire": 5, "poison": 5, "slashing": 5}, ["fire"], ["poison"], ["slashing"], false, 12],
	]
	for c: Variant in cases:
		var row: Array = c
		var d := CombatRules.defend(row[0], {"resist": row[1], "immune": row[2], "vulnerable": row[3]}, bool(row[4]))
		assert_eq(int(d["total"]), int(row[5]), "%s vs resist %s, immune %s, vulnerable %s" % [row[0], row[1], row[2], row[3]])


func test_temporary_hp_soak_damage_first() -> void:
	# [cur, max, temp, damage, cur after, temp after, dropped]
	var cases: Array = [
		[20, 20, 5, 3, 20, 2, false],
		[20, 20, 5, 5, 20, 0, false],
		[20, 20, 5, 8, 17, 0, false],
		[4, 20, 0, 4, 0, 0, true],
		[4, 20, 0, 30, 0, 0, true],
		[0, 20, 0, 5, 0, 0, false],
	]
	for c: Variant in cases:
		var row: Array = c
		var r := CombatRules.take_damage({"cur": row[0], "max": row[1], "temp": row[2]}, int(row[3]))
		assert_eq(int((r["hp"] as Dictionary)["cur"]), int(row[4]), "HP after %d on %s" % [row[3], row])
		assert_eq(int((r["hp"] as Dictionary)["temp"]), int(row[5]), "temp HP after %d" % row[3])
		assert_eq(bool(r["dropped"]), bool(row[6]))
	assert_eq(int(CombatRules.heal({"cur": 0, "max": 20, "temp": 0}, 7)["cur"]), 7, "healing from 0")
	assert_eq(int(CombatRules.heal({"cur": 18, "max": 20, "temp": 0}, 7)["cur"]), 20, "never above the maximum")


func test_saves_for_half_and_concentration() -> void:
	# [base, success, on_success, dealt]
	var saves: Array = [[28, false, "half", 28], [28, true, "half", 14], [27, true, "half", 13], [1, true, "half", 0],
		[20, true, "none", 0], [20, true, "negates", 0], [9, false, "negates", 9]]
	for c: Variant in saves:
		var row: Array = c
		assert_eq(CombatRules.save_damage(int(row[0]), bool(row[1]), String(row[2])), int(row[3]), "%s" % [row])
	# Concentration: DC 10 or half the damage, whichever is higher.
	var conc := {0: 10, 1: 10, 19: 10, 21: 10, 22: 11, 23: 11, 35: 17, 100: 50}
	for dmg: int in conc:
		assert_eq(RulesMath.concentration_dc(dmg), int(conc[dmg]), "concentration after %d damage" % dmg)


func test_ability_modifiers_and_proficiency() -> void:
	var mods := {1: -5, 3: -4, 8: -1, 9: -1, 10: 0, 11: 0, 12: 1, 15: 2, 16: 3, 19: 4, 20: 5, 30: 10}
	for sc: int in mods:
		assert_eq(RulesMath.ability_mod(sc), int(mods[sc]), "score %d" % sc)
	var prof := {1: 2, 4: 2, 5: 3, 8: 3, 9: 4, 13: 5, 17: 6, 20: 6}
	for lvl: int in prof:
		assert_eq(RulesMath.proficiency_for_level(lvl), int(prof[lvl]), "level %d" % lvl)
	# Save DCs: 8 + proficiency + ability modifier.
	assert_eq(8 + RulesMath.proficiency_for_level(3) + RulesMath.ability_mod(16), 13, "a level-3 caster with 16")
	var sneak := {1: "1d6", 2: "1d6", 3: "2d6", 5: "3d6", 9: "5d6", 19: "10d6"}
	for lvl: int in sneak:
		assert_eq(RulesMath.sneak_attack_dice(lvl), String(sneak[lvl]), "Sneak Attack at rogue %d" % lvl)


func test_initiative_ties() -> void:
	var a := {"id": "a", "name": "A", "init": 15, "dex": 12, "tiebreak": 3}
	var b := {"id": "b", "name": "B", "init": 15, "dex": 14, "tiebreak": 1}
	var c := {"id": "c", "name": "C", "init": 15, "dex": 14, "tiebreak": 9}
	var d := {"id": "d", "name": "D", "init": 17, "dex": 8, "tiebreak": 0}
	assert_eq(CombatRules.sorted_order({"a": a, "b": b, "c": c, "d": d}), ["d", "c", "b", "a"], "higher roll, then Dex, then the roll-off")


# ------------------------------------------------------------------------------------------------ monsters

func test_srd_monster_numbers() -> void:
	# [id, AC, HP average, HP dice, attack name, bonus, damage]
	var cases: Array = [
		["goblin", 15, 7, "2d6", "Scimitar", 4, "1d6 + 2"],
		["goblin", 15, 7, "2d6", "Shortbow", 4, "1d6 + 2"],
		["goblin_boss", 17, 21, "6d6", "Scimitar", 4, "1d6 + 2"],
		["ghoul", 12, 22, "5d8", "Claws", 4, "2d4 + 2"],
		["ghoul", 12, 22, "5d8", "Bite", 2, "2d6 + 2"],
		["ghast", 13, 36, "8d8", "Claws", 5, "2d6 + 3"],
		["wolf", 13, 11, "2d8 + 2", "Bite", 4, "2d4 + 2"],
		["dire_wolf", 14, 37, "5d10 + 10", "Bite", 5, "2d6 + 3"],
		["bandit", 12, 11, "2d8 + 2", "Scimitar", 3, "1d6 + 1"],
		["cultist", 12, 9, "2d8", "Scimitar", 3, "1d6 + 1"],
		["orc", 13, 15, "2d8 + 6", "Greataxe", 5, "1d12 + 3"],
		["ogre", 11, 59, "7d10 + 21", "Greatclub", 6, "2d8 + 4"],
		["giant_boar", 12, 42, "5d10 + 15", "Tusk", 5, "2d6 + 3"],
		["specter", 12, 22, "5d8", "Life Drain", 4, "3d6"],
	]
	for c: Variant in cases:
		var row: Array = c
		var st := MonsterStats.snapshot(MonsterStats.entry(String(row[0])))
		assert_eq(MonsterStats.ac_value(st), int(row[1]), "%s AC" % row[0])
		assert_eq(MonsterStats.hp_average(st), int(row[2]), "%s HP" % row[0])
		assert_eq(MonsterStats.hp_formula(st).replace(" ", ""), String(row[3]).replace(" ", ""), "%s HP dice" % row[0])
		var act := MonsterStats.find_action(st, String(row[4]))
		assert_false(act.is_empty(), "%s has %s" % [row[0], row[4]])
		assert_eq(int((act.get("attack", {}) as Dictionary).get("bonus", -99)), int(row[5]), "%s %s to hit" % [row[0], row[4]])
		assert_eq(String(((act.get("damage", []) as Array)[0] as Dictionary)["formula"]).replace(" ", ""), String(row[6]).replace(" ", ""), "%s %s damage" % [row[0], row[4]])
	# The ghoul: immune to poison damage, and charmed / exhaustion / poisoned can't touch it.
	var ghoul := MonsterStats.entry("ghoul")
	assert_has(ghoul["damage_immunities"], "poison")
	assert_has(ghoul["condition_immunities"], "poisoned")
