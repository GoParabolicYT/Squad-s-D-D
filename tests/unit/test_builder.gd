extends TestCase
## The guided builder's rules (CharacterBuilder) and the party's starter characters (CharacterIO).


func test_quick_mode_makes_a_playable_character() -> void:
	var d := CharacterBuilder.new_draft("quick")
	d["species"] = "gnome"
	d["class"] = "rogue"
	d["name"] = "Quick Test"
	CharacterBuilder.quick_fill(d)
	assert_eq(CharacterBuilder.all_problems(d).size(), 0, "nothing left to fix: %s" % str(CharacterBuilder.all_problems(d)))
	var rec := CharacterBuilder.to_record(d)
	var sheet: Dictionary = rec["sheet"]
	assert_eq(int((sheet["abilities"] as Dictionary)["dex"]), 15, "the rogue's best score goes to Dex")
	assert_eq(((sheet["proficiencies"] as Dictionary)["skills"] as Array).size(), 4, "rogues pick four skills")
	assert_true((sheet["inventory"] as Array).size() > 5, "starting equipment, packs unpacked")
	var s := CharacterSession.new()
	var made := s.create(rec)
	assert_ok(made)
	var derived := RulesAdapter.derive(s.record(String(made.value))["sheet"])
	assert_eq((derived["ac"] as Breakdown).total(), 13, "leather armor 11 + Dex 2")


func test_standard_array_and_point_buy_checks() -> void:
	var d := CharacterBuilder.new_draft()
	d["ability_method"] = "standard_array"
	d["abilities"] = {"str": 15, "dex": 14, "con": 13, "int": 12, "wis": 10, "cha": 8}
	assert_eq(CharacterBuilder.ability_problems(d).size(), 0)
	d["abilities"]["cha"] = 15
	assert_eq(CharacterBuilder.ability_problems(d).size(), 1, "each number once")
	d["ability_method"] = "point_buy"
	d["abilities"] = {"str": 15, "dex": 15, "con": 15, "int": 8, "wis": 8, "cha": 8}
	assert_eq(CharacterBuilder.point_buy_cost(d["abilities"]), 27)
	assert_eq(CharacterBuilder.ability_problems(d).size(), 0)
	d["abilities"]["wis"] = 9
	assert_has(CharacterBuilder.ability_problems(d)[0], "28 points")


func test_rolled_scores_come_from_the_dice_hook() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var roll := RollHook.provisional_roll(RollHook.ability_scores(), rng)
	assert_eq((roll["sets"] as Array).size(), 6)
	for sv: Variant in roll["sets"]:
		var t := int((sv as Dictionary)["total"])
		assert_true(t >= 3 and t <= 18)
	var d := CharacterBuilder.new_draft()
	d["class"] = "wizard"
	CharacterBuilder.apply_rolled(d, roll)
	assert_eq(CharacterBuilder.ability_problems(d).size(), 0)
	var best := 0
	for v: Variant in d["rolled"]:
		best = maxi(best, int(v))
	assert_eq(int((d["abilities"] as Dictionary)["int"]), best, "the wizard's best roll goes to Int")
	assert_eq(RollHook.drop_lowest_total([1, 6, 6, 3]), 15)


func test_steps_explain_what_is_missing() -> void:
	var d := CharacterBuilder.new_draft()
	assert_has(CharacterBuilder.step_problems(d, "species")[0], "Choose a race")
	d["species"] = "half_elf"
	assert_has(CharacterBuilder.step_problems(d, "species")[0], "Choose 2 abilities")
	d["class"] = "cleric"
	assert_has(CharacterBuilder.step_problems(d, "class")[0], "divine domain")
	assert_eq(CharacterBuilder.steps("quick").size(), 4)


func test_equipment_options_and_any_picks() -> void:
	var d := CharacterBuilder.new_draft()
	d["class"] = "paladin"
	var lines := CharacterBuilder.equipment_lines(d)
	assert_eq(lines.size(), 4)
	assert_true(CharacterBuilder.any_candidates("martial_weapon").has("longsword"))
	assert_false(CharacterBuilder.any_candidates("martial_melee_weapon").has("longbow"))
	d["picks"] = {"0.0.0": "warhammer"}
	var inv: Array = CharacterBuilder.starting_inventory(d)["inventory"]
	var ids: Array = inv.map(func(x: Variant) -> String: return String((x as Dictionary)["item"]))
	assert_has(ids, "warhammer")
	assert_has(ids, "chain_mail")


func test_every_starter_loads_and_says_what_to_fill_in() -> void:
	var list := CharacterIO.starters()
	assert_eq(list.size(), 5, "Brisky, Avander, Itachi, Greythorn, Vax")
	var s := CharacterSession.new()
	for st: Dictionary in list:
		var r := CharacterIO.load_starter(String(st["id"]))
		assert_ok(r, String(st["id"]))
		if not r.ok:
			continue
		var made := s.create(r.value, "starter")
		assert_ok(made)
		var rec := s.record(String(made.value))
		assert_false(CharacterData.todo(rec).is_empty(), "%s has things to fill in" % st["name"])
	var brisky := CharacterIO.load_starter("brisky")
	assert_eq(String(CharacterData.read(brisky.value, "sheet/species")), "gnome")
	assert_almost(float(CharacterData.read(brisky.value, "meta/appearance/height_m")), 0.914)
	assert_err(CharacterIO.load_starter("../secret"), &"bad_id")


func test_finishing_a_starter_keeps_what_is_known() -> void:
	var r := CharacterIO.load_starter("brisky")
	var d := CharacterBuilder.from_record(r.value)
	assert_eq(String(d["class"]), "rogue")
	assert_eq(String(d["species"]), "gnome")
	assert_has(String((d["hints"] as Dictionary).get("level", "")), "level")
	CharacterBuilder.quick_fill(d)
	var rec := CharacterBuilder.to_record(d)
	assert_eq(String((rec["sheet"] as Dictionary)["name"]), "Brisky")
	assert_true(((rec["meta"] as Dictionary)["hints"] as Dictionary).has("level"), "the level stays 'to confirm'")


func test_the_sample_character_is_complete() -> void:
	var r := CharacterIO.load_sample("sera_vale")
	assert_ok(r)
	var s := CharacterSession.new()
	var made := s.create(r.value)
	assert_ok(made)
	var rec := s.record(String(made.value))
	var d := RulesAdapter.derive(rec["sheet"])
	assert_eq((d["warnings"] as PackedStringArray).size(), 0, "every id resolves: %s" % str(d["warnings"]))
	assert_eq((d["ac"] as Breakdown).total(), 19, "chain mail 16 + shield 2 + Defense 1")
	assert_eq(CharacterData.todo(rec).size(), 0)
