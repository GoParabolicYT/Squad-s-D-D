extends TestCase
## Lantern's extras pack (content/lantern_extras: the homebrew avian race, generic loot and keepsake items) and the
## SRD 5.1 monsters added for days 2-3 (D2-SYS-14, D2-SYS-57), with golden numbers from the SRD stat blocks.

static var _lib: ContentLibrary = null


func _library() -> ContentLibrary:
	if _lib == null:
		_lib = ContentLibrary.new()
		_lib.load_dirs(ContentLibrary.builtin_dirs())
	return _lib


func test_the_extras_pack_loads_cleanly_after_the_srd() -> void:
	var lib := _library()
	assert_true(ContentLibrary.builtin_dirs().has(ContentLibrary.EXTRAS_DIR))
	for e: Dictionary in lib.errors:
		fail("content error: %s" % e["message"])
	assert_eq(lib.origin("race", "avian"), "lantern_extras")
	var avian := lib.get_entry("race", "avian")
	assert_has(avian["tags"] as Array, "homebrew", "the avian race is marked homebrew")
	assert_eq(int((avian["speed"] as Dictionary)["fly"]), 50)
	for id: String in ["avian_talons", "magic_bracers", "membership_badge", "lucky_coin", "valuables", "boar_tusk", "key", "banner", "evidence", "trinket"]:
		assert_true(lib.has_entry("item", id), id)


func test_srd_monsters_for_days_two_and_three() -> void:
	var lib := _library()
	# id: [AC, HP, HP formula, CR, XP, first attack bonus, first damage formula]
	var golden := {
		"giant_boar": [12, 42, "5d10 + 15", "2", 450, 5, "2d6 + 3"],
		"saber_toothed_tiger": [12, 52, "7d10 + 14", "2", 450, 6, "1d10 + 5"],
		"panther": [12, 13, "3d8", "1/4", 50, 4, "1d6 + 2"],
		"cult_fanatic": [13, 33, "6d8 + 6", "2", 450, 4, "1d4 + 2"],
		"goblin_boss": [17, 21, "6d6", "1", 200, 4, "1d6 + 2"],
		"warhorse_skeleton": [13, 22, "3d10 + 6", "1/2", 100, 6, "2d6 + 4"],
	}
	for id: String in golden:
		var m := lib.get_entry("monster", id)
		assert_false(m.is_empty(), id)
		if m.is_empty():
			continue
		var g: Array = golden[id]
		assert_eq(int(((m["ac"] as Array)[0] as Dictionary)["value"]), int(g[0]), id + " AC")
		assert_eq(int((m["hp"] as Dictionary)["average"]), int(g[1]), id + " HP")
		assert_eq(String((m["hp"] as Dictionary)["formula"]), String(g[2]), id + " HP dice")
		assert_eq(String(m["cr"]), String(g[3]), id + " CR")
		assert_eq(int(m["xp"]), int(g[4]), id + " XP")
		var attack: Dictionary = {}
		for a: Variant in m["actions"]:
			if (a as Dictionary).has("attack"):
				attack = a
				break
		assert_eq(int((attack["attack"] as Dictionary)["bonus"]), int(g[5]), id + " to hit")
		assert_eq(String(((attack["damage"] as Array)[0] as Dictionary)["formula"]), String(g[6]), id + " damage")
	var fanatic := lib.get_entry("monster", "cult_fanatic")
	assert_eq(int((fanatic["spellcasting"] as Dictionary)["dc"]), 11)
	assert_has(((fanatic["spellcasting"] as Dictionary)["spells"] as Dictionary)["2"] as Array, "spiritual_weapon")
	assert_has(lib.get_entry("monster", "warhorse_skeleton")["damage_vulnerabilities"] as Array, "bludgeoning")


func test_an_avian_flies_until_it_wears_medium_or_heavy_armor() -> void:
	var sheet := {"name": "Wing", "species": "avian", "classes": [{"id": "fighter", "level": 3}],
		"abilities": {"str": 13, "dex": 15, "con": 14, "int": 8, "wis": 12, "cha": 10},
		"inventory": [{"uid": "t", "item": "avian_talons", "equipped": true}, {"uid": "l", "item": "leather_armor", "equipped": true}]}
	var d := CharacterRules.compute(sheet, _library())
	assert_eq((((d["abilities"] as Dictionary)["dex"] as Dictionary)["score"] as Breakdown).total(), 17, "Dex +2")
	assert_eq((d["speed"] as Breakdown).total(), 25)
	assert_eq(((d["speeds"] as Dictionary)["fly"] as Breakdown).total(), 50, "flies in light armor")
	var talons: Dictionary = (d["attacks"] as Array)[0]
	assert_true(bool(talons["proficient"]), "avians are proficient with their talons")
	assert_eq(String(talons["damage"]), "1d4 + 1")
	(sheet["inventory"] as Array)[1] = {"uid": "c", "item": "chain_mail", "equipped": true}
	d = CharacterRules.compute(sheet, _library())
	assert_eq(((d["speeds"] as Dictionary)["fly"] as Breakdown).total(), 0, "no flying in heavy armor")
	sheet["conditions"] = [{"id": "exhaustion", "level": 2}]
	(sheet["inventory"] as Array)[1] = {"uid": "l", "item": "leather_armor", "equipped": true}
	d = CharacterRules.compute(sheet, _library())
	assert_eq(((d["speeds"] as Dictionary)["fly"] as Breakdown).total(), 25, "exhaustion 2 halves every speed")


func test_carrying_explains_its_numbers() -> void:
	var sheet := {"name": "Mule", "species": "human", "classes": [{"id": "fighter", "level": 1}],
		"abilities": {"str": 14, "dex": 10, "con": 10, "int": 10, "wis": 10, "cha": 10},
		"inventory": [{"uid": "c", "item": "chain_mail"}, {"uid": "r", "item": "rations", "qty": 4}]}
	var carry: Dictionary = CharacterRules.compute(sheet, _library())["carrying"]
	assert_eq((carry["capacity_breakdown"] as Breakdown).total(), 225, "Str 14 + 1 (human) × 15 lb")
	assert_eq(String(((carry["items"] as Array)[0] as Dictionary)["name"]), "Chain Mail", "heaviest first")
