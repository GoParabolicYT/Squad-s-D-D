extends TestCase
## The 5e SRD conformance matrix, heroes' side: armour class from the sheet (light, medium with Dex at most +2,
## heavy, shields, Unarmored Defense), heavy armour's Strength requirement, and weapon attacks (Str, Dex for
## ranged, the better for finesse, proficiency) with their damage. Each expected number worked out by hand.


func _sheet(cls: String, level: int, abilities: Dictionary, items: Array, species: String = "human") -> Dictionary:
	var inv: Array = []
	var i := 0
	for it: Variant in items:
		i += 1
		inv.append({"uid": "itm_%d" % i, "item": String(it), "equipped": true})
	return {"name": "Matrix", "species": species, "background": "acolyte", "abilities": abilities,
		"classes": [{"id": cls, "level": level}], "inventory": inv, "currency": {"gp": 0}}


func _abil(st: int, dx: int, cn: int, wi: int = 10) -> Dictionary:
	return {"str": st, "dex": dx, "con": cn, "int": 10, "wis": wi, "cha": 10}


func _total(d: Dictionary, key: String) -> int:
	var b: Variant = d.get(key)
	return (b as Breakdown).total() if b is Breakdown else -999


func test_armour_class_from_the_sheet() -> void:
	# [class, level, abilities, items, AC, why]
	var cases: Array = [
		["fighter", 1, _abil(16, 12, 14), ["chain_mail"], 16, "chain mail 16, heavy: no Dex"],
		["fighter", 1, _abil(16, 12, 14), ["chain_mail", "shield"], 18, "+2 shield"],
		["fighter", 1, _abil(10, 16, 12), ["leather_armor"], 14, "leather 11 + Dex 3"],
		["fighter", 1, _abil(10, 16, 12), ["studded_leather_armor"], 15, "studded 12 + Dex 3"],
		["fighter", 1, _abil(10, 16, 12), ["scale_mail"], 16, "scale 14 + Dex 3 capped at 2"],
		["fighter", 1, _abil(10, 14, 12), ["breastplate"], 16, "breastplate 14 + Dex 2"],
		["fighter", 1, _abil(10, 18, 12), ["half_plate", "shield"], 19, "half plate 15 + Dex 2 (of 4) + shield 2"],
		["fighter", 1, _abil(10, 14, 12), ["hide_armor"], 14, "hide 12 + Dex 2"],
		["fighter", 1, _abil(15, 8, 12), ["plate_armor"], 18, "plate 18, a Dex penalty doesn't count"],
		["fighter", 1, _abil(10, 14, 12), [], 12, "no armour: 10 + Dex 2"],
		["fighter", 1, _abil(10, 8, 12), ["chain_shirt"], 12, "chain shirt 13 + Dex -1"],
		["barbarian", 1, _abil(16, 14, 16), [], 15, "Unarmored Defense: 10 + Dex 2 + Con 3"],
		["barbarian", 1, _abil(16, 14, 16), ["shield"], 17, "a barbarian's Unarmored Defense allows a shield"],
		["monk", 1, _abil(10, 16, 12, 14), [], 15, "Unarmored Defense: 10 + Dex 3 + Wis 2"],
		["barbarian", 1, _abil(16, 14, 16), ["scale_mail"], 16, "in armour, the armour counts (14 + 2)"],
	]
	for c: Variant in cases:
		var row: Array = c
		var d := RulesAdapter.derive(_sheet(String(row[0]), int(row[1]), row[2], row[3]))
		assert_eq(_total(d, "ac"), int(row[4]), "AC: %s" % row[5])


func test_heavy_armour_strength_and_speed() -> void:
	var weak := RulesAdapter.derive(_sheet("fighter", 1, _abil(12, 10, 12), ["plate_armor"]))
	assert_eq(_total(weak, "speed"), 20, "plate needs Str 15: 10 feet slower")
	var strong := RulesAdapter.derive(_sheet("fighter", 1, _abil(15, 10, 12), ["plate_armor"]))
	assert_eq(_total(strong, "speed"), 30)
	var chain := RulesAdapter.derive(_sheet("fighter", 1, _abil(13, 10, 12), ["chain_mail"]))
	assert_eq(_total(chain, "speed"), 30, "chain mail needs Str 13")


func _attack(d: Dictionary, item_name: String) -> Dictionary:
	for a: Variant in d.get("attacks", []):
		if String((a as Dictionary).get("name", "")).to_lower() == item_name.to_lower():
			return a
	return {}


func test_weapon_attacks_and_damage() -> void:
	# [class, level, abilities, items, weapon, to hit, damage]
	var cases: Array = [
		["fighter", 3, _abil(16, 12, 14), ["longsword"], "Longsword", 5, "1d8+3", "Str 3 + prof 2"],
		["fighter", 5, _abil(18, 12, 14), ["greataxe"], "Greataxe", 7, "1d12+4", "Str 4 + prof 3"],
		["rogue", 3, _abil(10, 16, 12), ["rapier"], "Rapier", 5, "1d8+3", "finesse: Dex 3 + prof 2"],
		["fighter", 3, _abil(16, 12, 14), ["rapier"], "Rapier", 5, "1d8+3", "finesse: the better (Str 3)"],
		["fighter", 3, _abil(10, 16, 14), ["longbow"], "Longbow", 5, "1d8+3", "ranged: Dex 3 + prof 2"],
		["rogue", 1, _abil(10, 14, 12), ["shortbow"], "Shortbow", 4, "1d6+2", "Dex 2 + prof 2"],
		["wizard", 1, _abil(8, 14, 12), ["dagger"], "Dagger", 4, "1d4+2", "finesse dagger: Dex 2 + prof 2"],
		["wizard", 1, _abil(10, 10, 12), ["longsword"], "Longsword", 0, "1d8", "not proficient: Str 0, no prof"],
		["fighter", 1, _abil(8, 10, 12), ["mace"], "Mace", 1, "1d6-1", "Str -1 + prof 2"],
	]
	for c: Variant in cases:
		var row: Array = c
		var d := RulesAdapter.derive(_sheet(String(row[0]), int(row[1]), row[2], row[3]))
		var a := _attack(d, String(row[4]))
		assert_false(a.is_empty(), "%s on the sheet" % row[4])
		if a.is_empty():
			continue
		assert_eq((a["attack"] as Breakdown).total(), int(row[5]), "%s to hit: %s" % [row[4], row[7]])
		assert_eq(String(a["damage"]).replace(" ", ""), String(row[6]), "%s damage: %s" % [row[4], row[7]])
