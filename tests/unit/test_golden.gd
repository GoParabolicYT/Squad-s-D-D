extends TestCase
## Golden tests (Phase 4.11): hand-checked numbers from the 2014 rules (SRD 5.1). Every expected value here was
## worked out by hand from the book's rules, not from the code; if one of these fails, the code is wrong.

static var _lib: ContentLibrary = null


func lib() -> ContentLibrary:
	if _lib == null:
		_lib = ContentLibrary.new()
		_lib.load_dirs(PackedStringArray([ContentLibrary.SRD_DIR]))
	return _lib


func hero(classes: Array, scores: Dictionary, inventory: Array = [], extra: Dictionary = {}) -> Dictionary:
	var c := {"schema_version": 1, "name": "Test Hero", "abilities": {"str": 10, "dex": 10, "con": 10, "int": 10, "wis": 10, "cha": 10}, "classes": classes, "inventory": inventory}
	(c["abilities"] as Dictionary).merge(scores, true)
	c.merge(extra, true)
	return c


func derive(c: Dictionary, rules: Ruleset = null) -> Dictionary:
	var d := CharacterRules.compute(c, lib(), rules)
	assert_eq(d["warnings"], PackedStringArray(), "the test character should be fully known")
	return d


func total(d: Dictionary, key: String) -> int:
	return (d[key] as Breakdown).total()


func attack_named(d: Dictionary, item: String) -> Dictionary:
	for a: Dictionary in d["attacks"]:
		if a["item"] == item:
			return a
	fail("no attack with %s" % item)
	return {}


# ------------------------------------------------------------------------------------------------ Fighter 5

func test_fighter_5_longsword_and_board() -> void:
	# Human fighter 5: Str 16+1 = 17 (+3), Dex 14+1 = 15 (+2), Con 14+1 = 15 (+2). Proficiency +3 at level 5.
	var c := hero([{"id": "fighter", "level": 5}], {"str": 16, "dex": 14, "con": 14},
		[{"item": "longsword", "equipped": true}, {"item": "shield", "equipped": true}, {"item": "chain_mail", "equipped": true}],
		{"species": "human", "choices": {"fighting_style": ["dueling"]}})
	var d := derive(c)
	assert_eq(total(d, "proficiency"), 3)
	var ls := attack_named(d, "longsword")
	assert_eq((ls["attack"] as Breakdown).total(), 6, "+3 Str + 3 proficiency")
	assert_eq(ls["damage"], "1d8 + 5", "1d8 + 3 Str + 2 Dueling")
	assert_eq(ls["versatile"], "", "no free hand for the versatile grip while holding a shield")
	assert_eq(ls["crit_on"], 20)
	assert_eq(d["attacks_per_action"], 2, "Extra Attack at 5th level")
	assert_eq(total(d, "ac"), 18, "chain mail 16 + shield 2")
	assert_eq((d["ac"] as Breakdown).explain(), "AC 18 = 16 Chain Mail + 2 Shield")
	assert_eq(total(d, "hp_max"), 44, "10 + 4 × 6 average + 5 × 2 Con")
	assert_eq(((d["saves"] as Dictionary)["str"] as Breakdown).total(), 6)
	assert_eq(((d["saves"] as Dictionary)["con"] as Breakdown).total(), 5)
	assert_eq(((d["saves"] as Dictionary)["dex"] as Breakdown).total(), 2, "not proficient")
	assert_eq(total(d, "speed"), 30)


func test_fighter_5_great_weapon_and_archery() -> void:
	# No race: Str 18 (+4), Dex 14 (+2). Champion 5: crits on 19-20.
	var c := hero([{"id": "fighter", "level": 5, "subclass": "champion"}], {"str": 18, "dex": 14},
		[{"item": "greatsword", "equipped": true}, {"item": "longbow", "equipped": true}],
		{"choices": {"fighting_style": ["archery"]}})
	var d := derive(c)
	var gs := attack_named(d, "greatsword")
	assert_eq((gs["attack"] as Breakdown).total(), 7)
	assert_eq(gs["damage"], "2d6 + 4")
	assert_eq(gs["crit_on"], 19, "Improved Critical")
	var bow := attack_named(d, "longbow")
	assert_eq((bow["attack"] as Breakdown).total(), 7, "+2 Dex + 3 proficiency + 2 Archery")
	assert_eq(bow["damage"], "1d8 + 2")
	assert_eq(bow["range"], {"normal": 150, "long": 600})


func test_fighter_versatile_and_defense() -> void:
	# Str 16 (+3). A longsword alone can be used two-handed: 1d10 + 3. Defense: +1 AC in armor.
	var c := hero([{"id": "fighter", "level": 1}], {"str": 16, "dex": 12},
		[{"item": "longsword", "equipped": true}, {"item": "scale_mail", "equipped": true}],
		{"choices": {"fighting_style": ["defense"]}})
	var d := derive(c)
	var ls := attack_named(d, "longsword")
	assert_eq(ls["damage"], "1d8 + 3")
	assert_eq(ls["versatile"], "1d10 + 3")
	assert_eq(total(d, "ac"), 16, "scale mail 14 + Dex 1 + Defense 1")
	c["inventory"][0]["two_handed"] = true
	assert_eq(attack_named(derive(c), "longsword")["damage"], "1d10 + 3")


func test_finesse_uses_the_better_ability() -> void:
	# Rogue 1, Str 8 (-1), Dex 16 (+3): a rapier attacks with Dex: +5, 1d8 + 3.
	var d := derive(hero([{"id": "rogue", "level": 1}], {"str": 8, "dex": 16}, [{"item": "rapier", "equipped": true}]))
	var r := attack_named(d, "rapier")
	assert_eq(r["ability"], "dex")
	assert_eq((r["attack"] as Breakdown).total(), 5)
	assert_eq(r["damage"], "1d8 + 3")


func test_non_proficient_weapons_add_no_proficiency() -> void:
	# Wizard 1 (Str 10) with a greataxe: not proficient, attack +0.
	var d := derive(hero([{"id": "wizard", "level": 1}], {}, [{"item": "greataxe", "equipped": true}]))
	var g := attack_named(d, "greataxe")
	assert_false(g["proficient"])
	assert_eq((g["attack"] as Breakdown).total(), 0)


# ------------------------------------------------------------------------------------------------ spell slots

func slots(classes: Array) -> Array[int]:
	return derive(hero(classes, {"str": 13, "dex": 13, "con": 13, "int": 13, "wis": 13, "cha": 13}))["spell_slots"]


func test_single_class_slot_tables() -> void:
	assert_eq(slots([{"id": "wizard", "level": 1}]), [2, 0, 0, 0, 0, 0, 0, 0, 0] as Array[int])
	assert_eq(slots([{"id": "cleric", "level": 20}]), [4, 3, 3, 3, 3, 2, 2, 1, 1] as Array[int])
	assert_eq(slots([{"id": "paladin", "level": 1}]), [0, 0, 0, 0, 0, 0, 0, 0, 0] as Array[int], "paladins cast from 2nd level")
	assert_eq(slots([{"id": "paladin", "level": 2}]), [2, 0, 0, 0, 0, 0, 0, 0, 0] as Array[int])
	assert_eq(slots([{"id": "ranger", "level": 5}]), [4, 2, 0, 0, 0, 0, 0, 0, 0] as Array[int])
	assert_eq(slots([{"id": "fighter", "level": 5}]), [0, 0, 0, 0, 0, 0, 0, 0, 0] as Array[int])


func test_multiclass_slot_table() -> void:
	# Combined caster level: full casters count all levels, paladin and ranger half (rounded down).
	assert_eq(slots([{"id": "wizard", "level": 3}, {"id": "cleric", "level": 2}]), [4, 3, 2, 0, 0, 0, 0, 0, 0] as Array[int], "caster level 5")
	assert_eq(slots([{"id": "paladin", "level": 4}, {"id": "sorcerer", "level": 3}]), [4, 3, 2, 0, 0, 0, 0, 0, 0] as Array[int], "2 + 3 = 5")
	assert_eq(slots([{"id": "ranger", "level": 5}, {"id": "wizard", "level": 1}]), [4, 2, 0, 0, 0, 0, 0, 0, 0] as Array[int], "2 + 1 = 3")
	assert_eq(slots([{"id": "paladin", "level": 1}, {"id": "wizard", "level": 1}]), [2, 0, 0, 0, 0, 0, 0, 0, 0] as Array[int], "0 + 1 = 1")
	assert_eq(slots([{"id": "bard", "level": 9}, {"id": "druid", "level": 9}]), [4, 3, 3, 3, 3, 1, 1, 1, 1] as Array[int], "caster level 18")
	assert_eq(slots([{"id": "fighter", "level": 5}, {"id": "wizard", "level": 3}]), [4, 2, 0, 0, 0, 0, 0, 0, 0] as Array[int], "one casting class uses its own table")


func test_pact_magic_stays_separate() -> void:
	var d := derive(hero([{"id": "warlock", "level": 3}, {"id": "sorcerer", "level": 2}], {"cha": 14}))
	assert_eq(d["spell_slots"], [3, 0, 0, 0, 0, 0, 0, 0, 0] as Array[int], "sorcerer 2 alone")
	assert_eq(d["pact_slots"], {"slots": 2, "slot_level": 2})


# ------------------------------------------------------------------------------------------------ armor class

func ac_with(item: String, dex_score: int) -> int:
	return total(derive(hero([{"id": "fighter", "level": 1}], {"dex": dex_score, "str": 15}, [{"item": item, "equipped": true}])), "ac")


func test_ac_for_every_armor() -> void:
	# [armor, AC with Dex 18 (+4), Dex 12 (+1), Dex 8 (-1)]
	var table := [
		["padded_armor", 15, 12, 10], ["leather_armor", 15, 12, 10], ["studded_leather_armor", 16, 13, 11],
		["hide_armor", 14, 13, 11], ["chain_shirt", 15, 14, 12], ["scale_mail", 16, 15, 13], ["breastplate", 16, 15, 13],
		["half_plate", 17, 16, 14], ["ring_mail", 14, 14, 14], ["chain_mail", 16, 16, 16], ["splint_armor", 17, 17, 17],
		["plate_armor", 18, 18, 18],
	]
	for row: Array in table:
		assert_eq(ac_with(row[0], 18), row[1], "%s with Dex 18" % row[0])
		assert_eq(ac_with(row[0], 12), row[2], "%s with Dex 12" % row[0])
		assert_eq(ac_with(row[0], 8), row[3], "%s with Dex 8" % row[0])
	var capped := derive(hero([{"id": "fighter", "level": 1}], {"dex": 18}, [{"item": "half_plate", "equipped": true}]))
	assert_eq((capped["ac"] as Breakdown).explain(), "AC 17 = 15 Half Plate + 2 Dex (max 2)")


func test_unarmored_ac_variants() -> void:
	assert_eq(total(derive(hero([{"id": "wizard", "level": 1}], {"dex": 14})), "ac"), 12, "10 + Dex")
	var barb := hero([{"id": "barbarian", "level": 1}], {"dex": 14, "con": 16})
	assert_eq(total(derive(barb), "ac"), 15, "Unarmored Defense: 10 + 2 + 3")
	barb["inventory"] = [{"item": "shield", "equipped": true}]
	assert_eq(total(derive(barb), "ac"), 17, "a barbarian keeps the shield bonus")
	var monk := hero([{"id": "monk", "level": 1}], {"dex": 16, "wis": 14})
	assert_eq(total(derive(monk), "ac"), 15, "10 + 3 + 2")
	monk["inventory"] = [{"item": "shield", "equipped": true}]
	assert_eq(total(derive(monk), "ac"), 15, "with a shield the monk loses Unarmored Defense: 10 + 3 + 2 shield")
	var sorc := hero([{"id": "sorcerer", "level": 1, "subclass": "draconic_bloodline"}], {"dex": 14})
	assert_eq(total(derive(sorc), "ac"), 15, "Draconic Resilience: 13 + 2")
	var barb_armor := hero([{"id": "barbarian", "level": 1}], {"dex": 14, "con": 16}, [{"item": "chain_shirt", "equipped": true}])
	assert_eq(total(derive(barb_armor), "ac"), 15, "chain shirt 13 + 2; Unarmored Defense doesn't apply in armor")


# ------------------------------------------------------------------------------------------------ encumbrance

func test_carrying_capacity_and_encumbrance() -> void:
	var c := RulesMath.carrying(15)
	assert_eq(c["capacity"], 225, "Str 15 × 15")
	assert_eq(c["push_drag_lift"], 450)
	assert_eq(RulesMath.carrying(15, "large")["capacity"], 450, "Large doubles it")
	assert_eq(RulesMath.carrying(15, "tiny")["capacity"], 112, "Tiny halves it (rounded down)")
	assert_eq(RulesMath.encumbrance(80, 15, "medium", "capacity")["status"], "normal")
	assert_eq(RulesMath.encumbrance(75, 15, "medium", "variant")["status"], "normal", "exactly 5 × Str is fine")
	var e := RulesMath.encumbrance(76, 15, "medium", "variant")
	assert_eq(e["status"], "encumbered")
	assert_eq(e["speed_penalty"], 10)
	var h := RulesMath.encumbrance(151, 15, "medium", "variant")
	assert_eq(h["status"], "heavily_encumbered")
	assert_eq(h["speed_penalty"], 20)
	assert_true(h["disadvantage"])
	assert_eq(RulesMath.encumbrance(226, 15)["status"], "over_capacity")


func test_encumbrance_slows_a_character() -> void:
	# Str 10 human fighter in plate (65 lb) with a longsword (3 lb): 68 lb. Variant rule: over 50 → -10 ft.
	# Plate also needs Str 15: another -10 ft. 30 - 10 - 10 = 10.
	var c := hero([{"id": "fighter", "level": 1}], {}, [{"item": "plate_armor", "equipped": true}, {"item": "longsword", "equipped": true}], {"species": "human"})
	var rules := Ruleset.new("2014", {"encumbrance": "variant"})
	var d := CharacterRules.compute(c, lib(), rules)
	assert_almost(float((d["carrying"] as Dictionary)["weight"]), 68.0)
	assert_eq((d["carrying"] as Dictionary)["status"], "encumbered")
	assert_eq(total(d, "speed"), 10)
	assert_eq(total(CharacterRules.compute(c, lib()), "speed"), 20, "default rule: only the plate's Strength requirement")
	var dwarf := c.duplicate(true)
	dwarf["species"] = "dwarf"
	assert_eq(total(CharacterRules.compute(dwarf, lib()), "speed"), 25, "dwarves aren't slowed by heavy armor")


func test_ammunition_weighs_per_piece() -> void:
	var d := derive(hero([{"id": "fighter", "level": 1}], {}, [{"item": "arrow", "qty": 20}, {"item": "explorers_pack", "qty": 1}]))
	var pack_weight := float(lib().get_entry("item", "explorers_pack")["weight"])
	assert_almost(float((d["carrying"] as Dictionary)["weight"]), 1.0 + pack_weight, 0.001, "20 arrows weigh 1 lb")


# ------------------------------------------------------------------------------------------------ Sneak Attack

func test_sneak_attack_dice() -> void:
	var expected := {1: "1d6", 2: "1d6", 3: "2d6", 4: "2d6", 5: "3d6", 9: "5d6", 10: "5d6", 11: "6d6", 17: "9d6", 19: "10d6", 20: "10d6"}
	for lvl: int in expected:
		assert_eq(RulesMath.sneak_attack_dice(lvl), expected[lvl], "rogue %d" % lvl)
	var rogue := lib().get_entry("class", "rogue")
	for i in range(20):
		assert_eq(String(rogue["levels"][i]["columns"]["sneak_attack"]), RulesMath.sneak_attack_dice(i + 1), "class table, rogue %d" % (i + 1))


func test_sneak_attack_crits_double_every_die() -> void:
	# A rogue 5 hits with a rapier (Dex +4) and Sneak Attack, critically: every die doubles, the modifier doesn't.
	var crit := RulesMath.crit_damage("1d8 + 3d6 + 4")
	assert_ok(crit)
	assert_eq(crit.value["text"], "2d8 + 6d6 + 4")
	assert_eq(RulesMath.crit_damage("1d8 + 3d6 + 4", "max_plus_roll").value["text"], "1d8 + 3d6 + 30", "variant: 8 + 18 maximum + 4")
	assert_eq(RulesMath.crit_damage("1d8 + 4", "double_total").value["multiplier"], 2)


# ------------------------------------------------------------------------------------------------ concentration

func test_concentration_dc() -> void:
	var table := {1: 10, 19: 10, 20: 10, 21: 10, 22: 11, 23: 11, 45: 22, 100: 50}
	for dmg: int in table:
		assert_eq(RulesMath.concentration_dc(dmg), table[dmg], "%d damage" % dmg)
	var rules_2024 := Ruleset.new("2024")
	assert_eq(RulesMath.concentration_dc(100, int(rules_2024.value("concentration_dc_cap"))), 30, "2024 caps it at 30")
	assert_eq(RulesMath.concentration_dc(100, int(Ruleset.new("2014").value("concentration_dc_cap"))), 50)


# ------------------------------------------------------------------------------------------------ spellcasting

func test_level_1_wizard_spell_dc() -> void:
	# High elf wizard: Int 15 + 1 = 16 (+3). DC = 8 + 2 + 3 = 13; spell attack +5. HP 6 + Con.
	var c := hero([{"id": "wizard", "level": 1}], {"int": 15, "dex": 14, "con": 13}, [], {"species": "elf", "subspecies": "high_elf"})
	var d := derive(c)
	var sc: Dictionary = (d["spellcasting"] as Array)[0]
	assert_eq(sc["ability"], "int")
	assert_eq((sc["dc"] as Breakdown).total(), 13)
	assert_eq((sc["dc"] as Breakdown).explain(), "Spell save DC 13 = 8 base + 2 proficiency + 3 Int")
	assert_eq((sc["attack"] as Breakdown).total(), 5)
	assert_eq(total(d, "hp_max"), 7, "d6 maximum + Con 1")
	assert_eq(int(((d["abilities"] as Dictionary)["dex"] as Dictionary)["mod"]), 3, "elf +2 Dex: 16")
	assert_eq(((d["skills"] as Dictionary)["perception"] as Breakdown).total(), 2, "Keen Senses: proficient in Perception")
	assert_eq(total((d["passive"] as Dictionary), "perception"), 12)


# ------------------------------------------------------------------------------------------------ skills

func test_expertise_and_jack_of_all_trades() -> void:
	# Rogue 1, Dex 16: Stealth with expertise = 3 + 2 × 2 = 7. Bard 3, Dex 14: unproficient Stealth = 2 + 1.
	var rogue := hero([{"id": "rogue", "level": 1}], {"dex": 16}, [], {"proficiencies": {"skills": ["stealth", "perception"], "expertise": ["stealth"]}})
	var d := derive(rogue)
	assert_eq(((d["skills"] as Dictionary)["stealth"] as Breakdown).total(), 7)
	assert_eq((d["skill_proficiency"] as Dictionary)["stealth"], "expertise")
	var bard := hero([{"id": "bard", "level": 3}], {"dex": 14})
	var b := derive(bard)
	assert_eq(((b["skills"] as Dictionary)["stealth"] as Breakdown).total(), 3, "Jack of All Trades adds half of +2")
	assert_eq(total(b, "initiative"), 3, "initiative is a Dex check, so Jack applies too")


func test_hit_points_with_rolls_and_multiclass() -> void:
	# Fighter 2 (rolled 7) / Wizard 2 (average 4 each), Con 14 (+2): 10 + 7 + 4 + 4 + 4 × 2 = 33.
	var c := hero([{"id": "fighter", "level": 2, "hp_rolls": [7]}, {"id": "wizard", "level": 2}], {"con": 14, "int": 13, "str": 13})
	assert_eq(total(derive(c), "hp_max"), 33)
	var dwarf := hero([{"id": "cleric", "level": 3}], {"con": 12}, [], {"species": "dwarf", "subspecies": "hill_dwarf"})
	# Con 12 + 2 = 14 (+2). 8 + 5 + 5 + 3 × 2 + 3 Dwarven Toughness = 27.
	assert_eq(total(derive(dwarf), "hp_max"), 27)
