extends TestCase
## Sheet rules the battle's rules matrix (wave 2) found missing: armour that gives disadvantage on Stealth,
## Rage's full benefits (and none in heavy armour), and concentration ending when the character drops to
## 0 hit points or becomes incapacitated outside a fight. Each expected number worked out from the SRD 5.1 text.


func _sheet(cls: String, abilities: Dictionary, items: Array, flags: Dictionary = {}) -> Dictionary:
	var inv: Array = []
	var i := 0
	for it: Variant in items:
		i += 1
		inv.append({"uid": "itm_%d" % i, "item": String(it), "equipped": true})
	return {"name": "Gap", "species": "human", "abilities": abilities, "classes": [{"id": cls, "level": 3}],
		"inventory": inv, "currency": {"gp": 0}, "flags": flags}


func _abil(st: int, dx: int) -> Dictionary:
	return {"str": st, "dex": dx, "con": 14, "int": 10, "wis": 12, "cha": 10}


func _mode(d: Dictionary, stat: String) -> String:
	return String(((d["rolls"] as Dictionary).get(stat, {}) as Dictionary).get("mode", "missing"))


func test_armour_with_a_stealth_penalty_gives_disadvantage_on_stealth() -> void:
	# [armour, Stealth roll, why]
	var cases: Array = [
		["chain_mail", "disadvantage", "chain mail: Stealth disadvantage"],
		["scale_mail", "disadvantage", "medium armour with the penalty"],
		["padded_armor", "disadvantage", "light armour with the penalty"],
		["leather_armor", "normal", "leather has no penalty"],
		["breastplate", "normal", "nor does a breastplate"],
	]
	for c: Variant in cases:
		var row: Array = c
		var d := RulesAdapter.derive(_sheet("fighter", _abil(16, 12), [row[0]]))
		assert_eq(_mode(d, "skill.stealth"), String(row[1]), String(row[2]))
		assert_eq(_mode(d, "skill.acrobatics"), "normal", "only Stealth: " + String(row[2]))
	var heavy := RulesAdapter.derive(_sheet("fighter", _abil(16, 12), ["chain_mail"]))
	assert_has(str(((heavy["rolls"] as Dictionary)["skill.stealth"] as Dictionary)["disadvantage"]), "Chain Mail", "the armour is named as the reason")


func test_rage_gives_all_its_benefits_but_not_in_heavy_armour() -> void:
	var calm := RulesAdapter.derive(_sheet("barbarian", _abil(16, 14), ["greataxe"]))
	assert_false((calm["resistances"] as Array).has("slashing"), "no rage, no resistance")
	assert_eq(_mode(calm, "save.str"), "normal")
	var raging := RulesAdapter.derive(_sheet("barbarian", _abil(16, 14), ["greataxe"], {"raging": true}))
	for t: String in ["bludgeoning", "piercing", "slashing"]:
		assert_true((raging["resistances"] as Array).has(t), "raging: resistant to " + t)
	assert_eq(_mode(raging, "save.str"), "advantage", "raging: advantage on Strength saves")
	assert_eq(_mode(raging, "check.str"), "advantage", "and Strength checks")
	assert_eq(_mode(raging, "skill.athletics"), "advantage", "Athletics is a Strength check")
	assert_eq(_mode(raging, "save.dex"), "normal")
	var axe: Dictionary = (raging["attacks"] as Array)[0]
	assert_eq(String(axe["damage"]), "1d12 + 5", "greataxe: Str 3 + Rage 2")
	var armoured := RulesAdapter.derive(_sheet("barbarian", _abil(16, 14), ["greataxe", "chain_mail"], {"raging": true}))
	assert_false((armoured["resistances"] as Array).has("slashing"), "heavy armour: no rage resistance")
	assert_eq(_mode(armoured, "save.str"), "normal", "heavy armour: no rage advantage")
	assert_eq(String(((armoured["attacks"] as Array)[0] as Dictionary)["damage"]), "1d12 + 3", "heavy armour: no rage damage")


func test_concentration_ends_at_zero_hp_and_when_incapacitated() -> void:
	var s := CharacterSession.new("dm", CommandContext.DM)
	var id := Ids.make("chr_")
	var sheet := _sheet("cleric", _abil(10, 10), [])
	sheet["abilities"] = {"str": 10, "dex": 10, "con": 10, "int": 10, "wis": 16, "cha": 10}
	assert_ok(s.send(CharacterModule.CREATE, {"new_id": id, "owner": "p1", "record": {"sheet": sheet, "meta": {"status": "approved"}}}))
	var concentrate := func() -> void:
		assert_ok(s.send(CharacterModule.CONCENTRATION, {"id": id, "spell": "bless"}))
		assert_ok(s.send(CharacterModule.EFFECT_ADD, {"id": id, "spell": "bless"}))
	concentrate.call()
	assert_ok(s.send(CharacterModule.HP_DAMAGE, {"id": id, "amount": 1}))
	assert_eq(String(CharacterData.read(s.record(id), "sheet/spellcasting/concentrating_on", "")), "bless", "a hit only calls for a save")
	var hp := int(CharacterData.read(s.record(id), "sheet/hp/current", 0))
	assert_ok(s.send(CharacterModule.HP_DAMAGE, {"id": id, "amount": hp}))
	assert_eq(int(CharacterData.read(s.record(id), "sheet/hp/current", -1)), 0)
	assert_eq(CharacterData.read(s.record(id), "sheet/spellcasting/concentrating_on"), null, "down to 0 HP: concentration ends")
	assert_true((CharacterData.read(s.record(id), "sheet/effects", []) as Array).is_empty(), "and Bless's effects with it")
	assert_ok(s.send(CharacterModule.HP_SET, {"id": id, "current": 5}))
	for cid: String in ["stunned", "paralyzed", "incapacitated", "petrified"]:
		concentrate.call()
		assert_ok(s.send(CharacterModule.CONDITION_ADD, {"id": id, "condition": cid}))
		assert_eq(CharacterData.read(s.record(id), "sheet/spellcasting/concentrating_on"), null, cid + " ends concentration")
		assert_ok(s.send(CharacterModule.CONDITION_REMOVE, {"id": id, "condition": cid}))
	concentrate.call()
	assert_ok(s.send(CharacterModule.CONDITION_ADD, {"id": id, "condition": "prone"}))
	assert_eq(String(CharacterData.read(s.record(id), "sheet/spellcasting/concentrating_on", "")), "bless", "prone doesn't")
	assert_ok(s.undo())
	assert_ok(s.send(CharacterModule.CONDITION_ADD, {"id": id, "condition": "stunned"}))
	assert_ok(s.undo())
	assert_eq(String(CharacterData.read(s.record(id), "sheet/spellcasting/concentrating_on", "")), "bless", "undo brings it back")
	assert_false((CharacterData.read(s.record(id), "sheet/effects", []) as Array).is_empty(), "with its effects")
