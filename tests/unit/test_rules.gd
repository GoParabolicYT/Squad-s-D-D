extends TestCase
## The rules engine: rulesets and toggles, automation levels, the effect pipeline, the conditions engine,
## the action model and the character schema (Phases 4.1, 4.5-4.8).

static var _lib: ContentLibrary = null


func lib() -> ContentLibrary:
	if _lib == null:
		_lib = ContentLibrary.new()
		_lib.load_dirs(PackedStringArray([ContentLibrary.SRD_DIR]))
	return _lib


# ------------------------------------------------------------------------------------------------ ruleset

func test_rulesets_are_data_with_toggles() -> void:
	var r := Ruleset.new()
	assert_eq(r.base, "2014", "the campaign plays 2014 rules by default")
	assert_eq(r.value("species_label"), "race")
	assert_eq(r.value("exhaustion"), "levels_2014")
	assert_eq(r.value("weapon_mastery"), false)
	var r24 := Ruleset.new("2024")
	assert_eq(r24.value("species_label"), "species")
	assert_eq(r24.value("concentration_dc_cap"), 30)
	assert_eq(r24.value("hit_dice_recovery"), "all")
	for t: Dictionary in Ruleset.toggles():
		assert_true(Ruleset.base_values("2014").has(t["id"]), "2014 sets %s" % t["id"])
		assert_true(Ruleset.base_values("2024").has(t["id"]), "2024 sets %s" % t["id"])


func test_house_rules_override_one_toggle() -> void:
	var r := Ruleset.new("2014")
	assert_ok(r.set_value("encumbrance", "variant"))
	assert_true(r.is_house_rule("encumbrance"))
	assert_eq(r.value("encumbrance"), "variant")
	assert_ok(r.set_value("encumbrance", "capacity"))
	assert_false(r.is_house_rule("encumbrance"), "setting it back to the base value isn't a house rule")
	var bad := r.set_value("encumbrance", "heavy")
	assert_err(bad, &"bad_value")
	assert_has(bad.message, "Variant encumbrance")
	assert_err(r.set_value("no_such_rule", 1), &"unknown_toggle")
	r.set_value("crit", "max_plus_roll")
	var saved: Dictionary = JsonUtil.round_trip(r.to_dict())
	var back := Ruleset.new()
	assert_ok(back.load_dict(saved))
	assert_eq(back.value("crit"), "max_plus_roll")
	assert_eq(back.to_dict(), r.to_dict())


func test_automation_levels() -> void:
	var a := AutomationConfig.new()
	assert_eq(a.level("attacks"), "assist")
	assert_eq(a.level("resources"), "auto")
	assert_ok(a.set_level("damage", "off"))
	assert_true(a.is_off("damage"))
	assert_err(a.set_level("damage", "sometimes"), &"bad_level")
	assert_err(a.set_level("weather", "auto"), &"unknown_category")
	a.set_all("auto")
	assert_true(a.is_auto("movement"))
	var b := AutomationConfig.new()
	b.load_dict(JsonUtil.round_trip(a.to_dict()))
	assert_eq(b.to_dict(), a.to_dict())
	assert_eq(AutomationConfig.level_ids(), PackedStringArray(["off", "assist", "auto"]))


# ------------------------------------------------------------------------------------------------ effects

func test_layers_apply_in_order_and_explain_themselves() -> void:
	var base := Breakdown.new("AC").add("leather", 11).add("Dex", 3)
	var effects := [
		{"target": "ac", "op": "add", "value": 2, "source": "Shield of Faith", "layer": "temporary", "stacking": "shield_of_faith"},
		{"target": "ac", "op": "add", "value": 2, "source": "Shield of Faith (again)", "layer": "temporary", "stacking": "shield_of_faith"},
		{"target": "ac", "op": "add", "value": 1, "source": "Ring of Protection", "layer": "items"},
		{"target": "ac", "op": "add", "value": 1, "source": "Defense", "layer": "class", "while": "wearing_armor"},
		{"target": "speed", "op": "add", "value": 10, "source": "not AC"},
	]
	var ac := Effects.compute(base, effects, PackedStringArray(["ac"]), {}, {"wearing_armor": true})
	assert_eq(ac.total(), 18)
	assert_eq(ac.explain(), "AC 18 = 11 leather + 3 Dex + 1 Defense + 1 Ring of Protection + 2 Shield of Faith", "class before items before temporary; same-key effects don't stack")
	var no_armor := Effects.compute(base, effects, PackedStringArray(["ac"]), {}, {})
	assert_eq(no_armor.total(), 17, "Defense needs armor")


func test_set_mul_min_max_and_dm_override() -> void:
	var speed := Breakdown.new("Speed").add("human", 30)
	var effects := [{"target": "speed", "op": "mul", "value": 0.5, "source": "Exhaustion 2", "layer": "conditions"}]
	assert_eq(Effects.compute(speed, effects, PackedStringArray(["speed"]), {}, {}).total(), 15)
	var grappled := [{"target": "speed", "op": "set", "value": 0, "source": "Grappled", "layer": "conditions"}, {"target": "speed", "op": "add", "value": 10, "source": "Longstrider", "layer": "class"}]
	assert_eq(Effects.compute(speed, grappled, PackedStringArray(["speed"]), {}, {}).total(), 0, "set in a later layer replaces earlier bonuses")
	var floor_cap := [{"target": "x", "op": "min", "value": 10, "source": "floor"}, {"target": "x", "op": "max", "value": 12, "source": "cap"}]
	assert_eq(Effects.compute(Breakdown.new("x").add("base", 4), floor_cap, PackedStringArray(["x"]), {}, {}).total(), 10)
	assert_eq(Effects.compute(Breakdown.new("x").add("base", 40), floor_cap, PackedStringArray(["x"]), {}, {}).total(), 12)
	var dm := Effects.compute(Breakdown.new("AC").add("base", 15), [], PackedStringArray(["ac"]), {}, {}, {"value": 20, "reason": "blessed by the river"})
	assert_eq(dm.total(), 20)
	assert_eq(dm.explain(), "AC 20 = 15 base + 5 DM override (blessed by the river)")


func test_formula_values_and_dice_bonuses() -> void:
	var refs := {"prof": 3, "cha": {"mod": 4}}
	var effects := [
		{"target": "save", "op": "add", "value": "@cha.mod", "source": "Aura of Protection", "layer": "class"},
		{"target": "save", "op": "add", "value": "1d4", "source": "Bless", "layer": "temporary"},
	]
	var dex_save := Effects.compute(Breakdown.new("Dex save").add("Dex", 1), effects, PackedStringArray(["save.dex"]), refs, {})
	assert_eq(dex_save.total(), 5, "\"save\" reaches save.dex; dice don't go into the fixed number")
	var dice := Effects.dice_bonuses(effects, PackedStringArray(["save.dex"]), {})
	assert_eq(dice, [{"formula": "1d4", "source": "Bless"}] as Array[Dictionary])


func test_advantage_and_disadvantage_cancel() -> void:
	var effects := [{"target": "attack", "op": "advantage", "source": "Invisible"}, {"target": "attack", "op": "disadvantage", "source": "Poisoned"}, {"target": "attack", "op": "disadvantage", "source": "Prone"}]
	var m := Effects.roll_mode(effects, PackedStringArray(["attack"]), {})
	assert_eq(m["mode"], "normal", "any advantage plus any disadvantage is a straight roll")
	assert_eq(m["disadvantage"], ["Poisoned", "Prone"] as Array[String])
	assert_eq(Effects.roll_mode(effects.slice(1), PackedStringArray(["attack"]), {})["mode"], "disadvantage")


# ------------------------------------------------------------------------------------------------ conditions

func cond(ids: Array) -> Array[Dictionary]:
	var active: Array[Dictionary] = []
	for i: Variant in ids:
		active.append({"id": i} if i is String else i)
	return Conditions.effects_of(active, lib())


func test_all_fifteen_conditions_exist() -> void:
	for id: String in Conditions.ALL:
		assert_false(lib().get_entry("condition", id).is_empty(), id)
		assert_false(Conditions.reminders([{"id": id}], lib()).is_empty(), "%s has reminder text" % id)


func test_condition_mechanics() -> void:
	assert_eq(Conditions.roll(cond(["poisoned"]), "attack")["mode"], "disadvantage")
	assert_eq(Conditions.roll(cond(["poisoned"]), "check.str")["mode"], "disadvantage")
	assert_eq(Conditions.roll(cond(["blinded"]), "attack")["mode"], "disadvantage")
	assert_eq(Conditions.attacked(cond(["blinded"]), false)["mode"], "advantage")
	assert_eq(Conditions.roll(cond(["invisible"]), "attack")["mode"], "advantage")
	assert_eq(Conditions.attacked(cond(["invisible"]), true)["mode"], "disadvantage")
	assert_eq(Conditions.roll(cond(["restrained"]), "save.dex")["mode"], "disadvantage")
	assert_true(Conditions.speed_zero(cond(["restrained"])))
	assert_true(Conditions.speed_zero(cond(["grappled"])))
	assert_false(Conditions.speed_zero(cond(["poisoned"])))
	# Prone: melee attackers within 5 ft have advantage, others disadvantage.
	assert_eq(Conditions.attacked(cond(["prone"]), true)["mode"], "advantage")
	assert_eq(Conditions.attacked(cond(["prone"]), false)["mode"], "disadvantage")
	# Frightened only while the source is in sight; when unknown, it's a reminder.
	assert_eq(Conditions.roll(cond(["frightened"]), "attack", {"source_in_sight": true})["mode"], "disadvantage")
	assert_eq(Conditions.roll(cond(["frightened"]), "attack", {"source_in_sight": false})["mode"], "normal")
	assert_false((Conditions.roll(cond(["frightened"]), "attack")["maybe"] as Array).is_empty())


func test_paralyzed_and_unconscious_include_other_conditions() -> void:
	for id: String in ["paralyzed", "unconscious"]:
		var fx := cond([id])
		assert_true(Conditions.incapacitated(fx), "%s is incapacitated" % id)
		assert_eq(Conditions.roll(fx, "save.str")["auto_fail"].size(), 1, "%s fails Str saves" % id)
		assert_eq(Conditions.roll(fx, "save.dex")["auto_fail"].size(), 1)
		assert_eq(Conditions.roll(fx, "save.wis")["auto_fail"].size(), 0)
		var near := Conditions.attacked(fx, true)
		assert_eq(near["mode"], "advantage")
		assert_false((near["auto_crit"] as Array).is_empty(), "a hit from within 5 ft is a critical")
		assert_true((Conditions.attacked(fx, false)["auto_crit"] as Array).is_empty(), "but not from farther away")
	assert_has(Conditions.expand([{"id": "unconscious"}], lib()), "prone")
	assert_true(Conditions.incapacitated(cond(["stunned"])))
	assert_true(Conditions.incapacitated(cond(["petrified"])))
	assert_false(Conditions.incapacitated(cond(["charmed"])))


func test_petrified_resists_everything_and_ignores_poison() -> void:
	var fx := cond(["petrified", "poisoned"])
	assert_eq(Effects.values(fx, "damage", "resist", {}), ["all"])
	assert_eq(Conditions.roll(fx, "attack")["mode"], "normal", "petrification suspends the poison")


func test_exhaustion_levels_by_ruleset() -> void:
	var two := Conditions.effects_of([{"id": "exhaustion", "level": 2}], lib())
	assert_eq(Conditions.roll(two, "check.wis")["mode"], "disadvantage", "level 1 still applies at level 2")
	assert_eq(Effects.compute(Breakdown.new("Speed").add("base", 30), two, PackedStringArray(["speed"]), {}, {}).total(), 15)
	assert_eq(Conditions.roll(two, "attack")["mode"], "normal")
	var three := Conditions.effects_of([{"id": "exhaustion", "level": 3}], lib())
	assert_eq(Conditions.roll(three, "save.con")["mode"], "disadvantage")
	assert_true(Conditions.dies(Conditions.effects_of([{"id": "exhaustion", "level": 6}], lib())))
	var modern := Conditions.effects_of([{"id": "exhaustion", "level": 3}], lib(), Ruleset.new("2024"))
	assert_eq(Effects.compute(Breakdown.new("Speed").add("base", 30), modern, PackedStringArray(["speed"]), {}, {}).total(), 15, "2024: -5 ft per level")
	assert_eq(Effects.compute(Breakdown.new("roll").add("base", 0), modern, PackedStringArray(["d20"]), {}, {}).total(), -6, "2024: -2 per level to d20 Tests")
	assert_eq(Conditions.reminders([{"id": "exhaustion", "level": 2}], lib()), PackedStringArray(["Exhaustion 2: Disadvantage on ability checks; Speed halved."]))


func test_conditions_flow_into_derived_stats() -> void:
	var c := {"schema_version": 1, "name": "Tired", "abilities": {"str": 10, "dex": 14, "con": 10, "int": 10, "wis": 10, "cha": 10},
		"classes": [{"id": "rogue", "level": 1}], "species": "human", "conditions": [{"id": "exhaustion", "level": 2}, {"id": "poisoned"}],
		"proficiencies": {"skills": ["perception"]}}
	var d := CharacterRules.compute(c, lib())
	assert_eq((d["speed"] as Breakdown).total(), 15)
	assert_eq(((d["rolls"] as Dictionary)["attack"] as Dictionary)["mode"], "disadvantage")
	assert_eq(((d["passive"] as Dictionary)["perception"] as Breakdown).total(), 7, "10 + 2 - 5 for disadvantage (poisoned, exhausted)")
	assert_eq((d["conditions"] as PackedStringArray).size(), 2)


func test_damage_defenses() -> void:
	assert_eq(RulesMath.apply_defenses(15, "fire", ["fire"], [], [])["amount"], 7, "resistance halves, rounding down")
	assert_eq(RulesMath.apply_defenses(15, "fire", [], ["fire"], [])["amount"], 0)
	assert_eq(RulesMath.apply_defenses(15, "bludgeoning", [], [], ["bludgeoning"])["amount"], 30)
	assert_eq(RulesMath.apply_defenses(15, "slashing", ["bps_nonmagical"], [], [])["amount"], 7)
	assert_eq(RulesMath.apply_defenses(15, "slashing", ["bps_nonmagical"], [], [], true)["amount"], 15, "magic weapons get through")
	assert_eq(RulesMath.apply_defenses(15, "piercing", ["bps_nonmagical_nonsilvered"], [], [], false, true)["amount"], 15, "silver gets through")
	assert_eq(RulesMath.apply_defenses(10, "cold", ["all"], [], [])["explain"], "10 cold → 5 (resistant: halved)")


# ------------------------------------------------------------------------------------------------ action model

func test_action_economy() -> void:
	var turn := ActionModel.new_turn(30)
	var r := ActionModel.spend(turn, "bonus_action")
	assert_ok(r)
	var again := ActionModel.spend(r.value, "bonus_action")
	assert_err(again, &"used")
	assert_eq(again.message, "You've already used your bonus action this turn.")
	assert_err(ActionModel.spend(turn, "movement", 35), &"no_movement")
	var attack := ActionModel.take_attack_action(turn, 2)
	assert_ok(attack)
	var t: Dictionary = attack.value
	t = ActionModel.make_attack(t).value
	t = ActionModel.make_attack(t).value
	assert_err(ActionModel.make_attack(t), &"no_attacks")
	assert_err(ActionModel.take_attack_action(t, 2), &"used")
	var surge := ActionModel.new_turn(30, {"action": 1})
	assert_eq(surge["action"], 2, "Action Surge")
	assert_eq(ActionModel.standard_actions().size(), 10)
	assert_eq(ActionModel.standard_actions(Ruleset.new("2024")).size(), 12)


func test_limited_uses_and_recharge() -> void:
	var surge := ActionModel.make_uses(1, "short_rest")
	surge = ActionModel.use(surge).value
	var none := ActionModel.use(surge)
	assert_err(none, &"no_uses")
	assert_eq(none.message, "No uses left. It recharges on a short or long rest.")
	assert_eq(ActionModel.remaining(ActionModel.rest(surge, "short_rest")), 1)
	var rage: Dictionary = ActionModel.use(ActionModel.make_uses(2, "long_rest")).value
	assert_eq(ActionModel.remaining(ActionModel.rest(rage, "short_rest")), 1, "a short rest doesn't bring back rages")
	assert_eq(ActionModel.remaining(ActionModel.rest(rage, "long_rest")), 2)
	var breath := ActionModel.uses_for_action({"name": "Fire Breath", "recharge": "5-6"})
	assert_eq(breath["recharge_on"], 5)
	breath = ActionModel.use(breath).value
	assert_eq(ActionModel.remaining(ActionModel.recharge_roll(breath, 4)), 0)
	assert_eq(ActionModel.remaining(ActionModel.recharge_roll(breath, 5)), 1)
	assert_eq(ActionModel.uses_for_action({"uses": {"count": 3, "per": "day"}}), {"max": 3, "used": 0, "recharge": "dawn"})
	var bard := lib().get_entry("class", "bard")
	var inspiration: Dictionary = {}
	for f: Dictionary in bard["features"]:
		if f["id"] == "bardic_inspiration":
			inspiration = f
			break
	assert_eq(ActionModel.uses_for_feature(inspiration, {"cha": {"mod": 3}})["max"], 3, "Bardic Inspiration: Cha modifier uses")
	var rage_feature: Dictionary = {}
	for f: Dictionary in lib().get_entry("class", "barbarian")["features"]:
		if f["id"] == "rage":
			rage_feature = f
			break
	assert_eq(ActionModel.uses_for_feature(rage_feature, {"barbarian": {"rages": 4}})["max"], 4, "Rages column")
	var endless: Dictionary = ActionModel.uses_for_feature(rage_feature, {"barbarian": {"rages": "unlimited"}})
	assert_eq(ActionModel.remaining(endless), ActionModel.UNLIMITED, "20th level: unlimited rages")
	assert_ok(ActionModel.use(endless, 5), "an unlimited resource never runs out")
	assert_eq(RulesMath.hit_dice_regained(5, String(Ruleset.new().value("hit_dice_recovery"))), 2)
	assert_eq(RulesMath.hit_dice_regained(1, "half"), 1)
	assert_eq(RulesMath.hit_dice_regained(5, String(Ruleset.new("2024").value("hit_dice_recovery"))), 5)


# ------------------------------------------------------------------------------------------------ character schema

func test_character_schema_accepts_a_full_character() -> void:
	var c := {
		"schema_version": 1, "id": "chr_test", "name": "Test Paladin", "ruleset": "2014", "species": "dwarf", "subspecies": "hill_dwarf",
		"background": "acolyte", "abilities": {"str": 15, "dex": 10, "con": 14, "int": 8, "wis": 12, "cha": 13},
		"ability_increases": {"str": 2}, "classes": [{"id": "paladin", "level": 4, "hp_rolls": [9, 3, 7]}],
		"choices": {"fighting_style": ["defense"]}, "proficiencies": {"skills": ["athletics", "persuasion"]},
		"feats": [], "inventory": [{"item": "chain_mail", "qty": 1, "equipped": true}, {"item": "longsword", "equipped": true}],
		"currency": {"gp": 15}, "hp": {"current": 30, "temp": 0}, "conditions": [{"id": "prone"}],
		"overrides": {"ac": {"value": 20, "reason": "a gift from the DM"}},
		"resources": {"lay_on_hands": {"max": 20, "used": 5, "recharge": "long_rest"}},
		"spellcasting": {"slots_used": [1, 0, 0, 0, 0, 0, 0, 0, 0], "prepared": ["bless"], "concentrating_on": null},
		"inspiration": false, "xp": 2700, "details": {"alignment": "lawful good"},
	}
	var schema := ContentSchema.new()
	assert_eq(schema.validate(c, "character.schema.json"), [] as Array[Dictionary])
	var d := CharacterRules.compute(c, lib())
	assert_eq((d["ac"] as Breakdown).total(), 20, "the DM override wins")
	assert_has((d["ac"] as Breakdown).explain(), "DM override (a gift from the DM)")
	var broken := c.duplicate(true)
	broken["classes"] = []
	var issues := schema.validate(broken, "character.schema.json")
	assert_eq(issues.size(), 1)
	assert_eq(issues[0]["message"], "classes needs at least 1 item (it has 0)")
