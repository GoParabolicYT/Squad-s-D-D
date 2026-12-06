extends TestCase
## The 5e SRD conformance matrix, wave 2: expanded critical ranges (Champion), critical hits doubling Sneak
## Attack and Divine Smite dice, Mage Armor, Evasion, Magic Resistance and Gnome Cunning, Extra Attack, Action
## Surge and Second Wind, two-weapon fighting, opportunity attacks and Disengage, grappling, Rage damage and
## massive damage. Each expected number worked out by hand from the SRD 5.1 text. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")


func _sheet(cls: Array, abilities: Dictionary, items: Array, extra: Dictionary = {}) -> Dictionary:
	var inv: Array = []
	var i := 0
	for it: Variant in items:
		i += 1
		inv.append({"uid": "itm_%d" % i, "item": String(it), "equipped": true})
	var sheet := {"name": "Matrix", "species": "human", "background": "acolyte", "abilities": abilities, "classes": cls,
		"inventory": inv, "currency": {"gp": 0}}
	sheet.merge(extra, true)
	return sheet


func _abil(st: int, dx: int, cn: int = 12) -> Dictionary:
	return {"str": st, "dex": dx, "con": cn, "int": 10, "wis": 10, "cha": 10}


func _cid(s: StateStore, character_id: String) -> String:
	return String(CombatState.by_character(s.state, character_id).get("id", ""))


func _eco(s: StateStore, combatant_name: String) -> Dictionary:
	return Kit.named(s, combatant_name).get("economy", {})


# ------------------------------------------------------------------------------------------------ criticals

func test_expanded_critical_range() -> void:
	# [natural, crit from, total, AC, hit, crit, why]
	var cases: Array = [
		[19, 19, 24, 30, true, true, "Improved Critical: a 19 crits, and a crit always hits"],
		[18, 19, 23, 15, true, false, "an 18 isn't in 19-20"],
		[19, 20, 24, 15, true, false, "without the feature a 19 is an ordinary hit"],
		[18, 18, 20, 25, true, true, "Superior Critical: 18-20"],
		[1, 19, 6, 5, false, false, "a natural 1 always misses"],
	]
	for c: Variant in cases:
		var row: Array = c
		var j := CombatRules.judge_attack(int(row[2]), int(row[0]), int(row[1]), int(row[3]), false)
		assert_eq(bool(j["hit"]), bool(row[4]), "hit: %s" % row[6])
		assert_eq(bool(j["crit"]), bool(row[5]), "crit: %s" % row[6])
	# A Champion's sword crits on a 19 at the table: 2d8 + 3, the modifier once.
	var s := Kit.store()
	var champ := Kit.pc(s, "Test Champion", "p1", {"classes": [{"id": "fighter", "level": 3, "subclass": "champion"}]})
	assert_ok(Kit.start(s, [{"character": champ, "init": 20}, {"monster": "goblin", "name": "Goblin", "init": 10, "hp": 40}]))
	var sword := CombatRunner.actions_for(s.state, Kit.named(s, "Test Champion"))[0]
	assert_eq(int(sword["crit_on"]), 19, "Improved Critical on the sheet's attack")
	var plan := Kit.runner(s, [19, 4, 4]).plan_attack(_cid(s, champ), Kit.id_of(s, "Goblin"), sword)
	assert_ok(plan)
	assert_true(bool((plan.value as Dictionary)["crit"]), "a natural 19 crits")
	var dmg: Dictionary = ((plan.value as Dictionary)["payload"]["damage"] as Array)[0]
	assert_eq(int(dmg["total"]), 11, "1d8 + 3 on a crit: 2d8 (4 + 4) + 3")


func test_a_critical_hit_doubles_sneak_attack_and_smite_dice() -> void:
	var s := Kit.store()
	var rogue := Kit.pc(s, "Sample Rogue", "p1", {"classes": [{"id": "rogue", "level": 3}]})
	var pal := Kit.pc(s, "Sample Paladin", "p2", {"classes": [{"id": "paladin", "level": 3}], "abilities": {"str": 16, "dex": 10, "con": 14, "int": 8, "wis": 10, "cha": 14}})
	assert_ok(Kit.start(s, [{"character": rogue, "init": 20}, {"character": pal, "init": 18}, {"monster": "goblin", "name": "Goblin", "init": 10, "hp": 60},
		{"monster": "ghoul", "name": "Ghoul", "init": 5, "hp": 60}]))
	var gob := Kit.id_of(s, "Goblin")
	var ghoul := Kit.id_of(s, "Ghoul")
	# Every die shows 1, so the damage is the number of dice rolled.
	var ones: Array[int] = []
	for i in 20:
		ones.append(1)
	# [feature, target, opts, dice rolled, why]
	var cases: Array = [
		["sneak_attack", gob, {"crit": true, "type": "piercing"}, 4, "Sneak Attack 2d6, doubled on a crit: 4d6"],
		["divine_smite", gob, {"crit": true, "level": 1}, 4, "a 1st-level smite 2d8, doubled: 4d8"],
		["divine_smite", ghoul, {"crit": true, "level": 1}, 6, "against undead 3d8, doubled: 6d8"],
		["divine_smite", gob, {"crit": false, "level": 1}, 2, "no crit: 2d8"],
	]
	for c: Variant in cases:
		var row: Array = c
		var who := rogue if String(row[0]) == "sneak_attack" else pal
		var before := int(CombatState.hp(s.state, CombatState.combatant(s.state, String(row[1])))["cur"])
		assert_ok(Kit.runner(s, ones).feature(String(row[0]), _cid(s, who), String(row[1]), row[2]), String(row[4]))
		var after := int(CombatState.hp(s.state, CombatState.combatant(s.state, String(row[1])))["cur"])
		assert_eq(before - after, int(row[3]), String(row[4]))


# ------------------------------------------------------------------------------------------------ armour class

func test_mage_armor() -> void:
	var effects: Array = []
	for e: Variant in RulesAdapter.entry("spell", "mage_armor").get("effects", []):
		var d: Dictionary = (e as Dictionary).duplicate(true)
		d["id"] = "mage_armor"
		d["source"] = "Mage Armor"
		effects.append(d)
	assert_false(effects.is_empty(), "Mage Armor's effect is in the SRD data")
	# [Dex, items, AC, why]
	var cases: Array = [
		[16, [], 16, "13 + Dex 3"],
		[16, ["shield"], 18, "a shield still adds 2: 13 + 3 + 2"],
		[8, [], 12, "13 + Dex -1"],
		[16, ["leather_armor"], 14, "wearing armour, Mage Armor does nothing: leather 11 + 3"],
		[16, ["chain_mail"], 16, "chain mail 16"],
	]
	for c: Variant in cases:
		var row: Array = c
		var d := RulesAdapter.derive(_sheet([{"id": "wizard", "level": 3}], _abil(10, int(row[0])), row[1], {"effects": effects}))
		assert_eq((d["ac"] as Breakdown).total(), int(row[2]), "AC: %s" % row[3])


# ------------------------------------------------------------------------------------------------ saves

func test_evasion_on_dex_saves_for_half() -> void:
	var s := Kit.store()
	var rogue := Kit.pc(s, "Sample Rogue", "p1", {"classes": [{"id": "rogue", "level": 7}], "inventory": [{"uid": "itm_a", "item": "leather_armor", "equipped": true}]})
	var fighter := Kit.pc(s, "Test Fighter", "p2")
	assert_ok(Kit.start(s, [{"character": rogue, "init": 20}, {"character": fighter, "init": 15}, {"monster": "goblin", "init": 10}]))
	assert_true(CombatFeatures.evasion(s.state, Kit.named(s, "Sample Rogue")), "rogue 7: Evasion")
	assert_false(CombatFeatures.evasion(s.state, Kit.named(s, "Test Fighter")))
	var threes: Array[int] = [3, 3, 3, 3, 3, 3, 3, 3]
	# [who, natural, on_success, HP lost of 24 fire, why]
	var cases: Array = [
		["Sample Rogue", 20, "half", 0, "Evasion: a success takes none"],
		["Sample Rogue", 2, "half", 12, "Evasion: a failure takes half"],
		["Test Fighter", 20, "half", 12, "no Evasion: a success takes half"],
		["Test Fighter", 2, "half", 24, "no Evasion: a failure takes it all"],
		["Sample Rogue", 2, "none", 24, "Evasion only helps against saves for half"],
	]
	for c: Variant in cases:
		var row: Array = c
		var id := Kit.id_of(s, String(row[0]))
		var before := int(Kit.hp(s, String(row[0]))["cur"])
		assert_ok(Kit.run(s, CombatModule.SAVE, {"targets": [id], "saves": {id: Kit.d20(int(row[1]), 0, &"save")}, "ability": "dex", "dc": 15,
			"on_success": String(row[2]), "label": "Fire trap", "damage": [Kit.damage("8d6", threes, "fire")]}))
		assert_eq(before - int(Kit.hp(s, String(row[0]))["cur"]), int(row[3]), String(row[4]))
		assert_ok(Kit.undo(s))


func test_magic_resistance_and_gnome_cunning() -> void:
	var s := Kit.store()
	var gnome := Kit.pc(s, "Sample Gnome", "p1", {"species": "gnome"})
	var human := Kit.pc(s, "Test Fighter", "p2")
	assert_ok(Kit.start(s, [{"character": gnome, "init": 20}, {"character": human, "init": 15}, {"monster": "satyr", "name": "Satyr", "init": 12},
		{"monster": "goblin", "name": "Goblin", "init": 10}]))
	var ids: Array = [Kit.id_of(s, "Sample Gnome"), Kit.id_of(s, "Test Fighter"), Kit.id_of(s, "Satyr"), Kit.id_of(s, "Goblin")]
	var tens: Array[int] = []
	for i in 20:
		tens.append(10)
	# [spec, advantage for gnome, human, satyr, goblin, why]
	var cases: Array = [
		[{"label": "Hold Person", "ability": "wis", "dc": 13, "spell": "hold_person", "on_success": "none"}, [1, 0, 1, 0], "a Wis save against a spell"],
		[{"label": "Burning Hands", "ability": "dex", "dc": 13, "spell": "burning_hands"}, [0, 0, 1, 0], "Gnome Cunning is Int, Wis and Cha only"],
		[{"label": "Frightful howl", "ability": "wis", "dc": 13, "on_success": "none"}, [0, 0, 0, 0], "not magic: no advantage"],
	]
	for c: Variant in cases:
		var row: Array = c
		var plan := Kit.runner(s, tens).plan_save(ids, row[0])
		assert_ok(plan)
		var saves: Dictionary = (plan.value as Dictionary)["payload"]["saves"]
		for i in ids.size():
			assert_eq(int((saves[String(ids[i])] as Dictionary)["advantage"]), int((row[1] as Array)[i]), "%s: %s" % [row[2], ["gnome", "human", "satyr", "goblin"][i]])


# ------------------------------------------------------------------------------------------------ actions

func test_extra_attack_spends_one_action_for_two_attacks() -> void:
	var s := Kit.store()
	var f5 := Kit.pc(s, "Test Veteran", "p1", {"classes": [{"id": "fighter", "level": 5}]})
	var f3 := Kit.pc(s, "Test Fighter", "p2")
	assert_ok(Kit.start(s, [{"character": f5, "init": 20}, {"character": f3, "init": 15}, {"monster": "goblin", "name": "Goblin", "init": 10, "hp": 80}]))
	var gob := Kit.id_of(s, "Goblin")
	var sword := CombatRunner.actions_for(s.state, Kit.named(s, "Test Veteran"))[0]
	assert_eq(int(CombatState.derived(s.state, Kit.named(s, "Test Veteran"))["attacks_per_action"]), 2, "fighter 5: Extra Attack")
	assert_ok(Kit.runner(s, [15, 4]).attack(_cid(s, f5), gob, sword))
	assert_eq(int(_eco(s, "Test Veteran")["action"]), 0, "the first attack takes the action")
	assert_eq(int(_eco(s, "Test Veteran")["attacks_left"]), 1, "one more attack in it")
	assert_ok(Kit.runner(s, [15, 4]).attack(_cid(s, f5), gob, sword))
	assert_eq(int(_eco(s, "Test Veteran")["attacks_left"]), 0)
	var sword3 := CombatRunner.actions_for(s.state, Kit.named(s, "Test Fighter"))[0]
	assert_ok(Kit.runner(s, [15, 4]).attack(_cid(s, f3), gob, sword3))
	assert_eq(int(_eco(s, "Test Fighter")["attacks_left"]), 0, "fighter 3: one attack per action")


func test_action_surge_and_second_wind() -> void:
	var s := Kit.store()
	var f := Kit.pc(s)
	assert_ok(Kit.start(s, [{"character": f, "init": 20}, {"monster": "goblin", "name": "Goblin", "init": 10, "hp": 80}]))
	var me := _cid(s, f)
	var acts := CombatRunner.actions_for(s.state, Kit.named(s, "Test Fighter"))
	var names := PackedStringArray()
	for a: Dictionary in acts:
		names.append(String(a["name"]))
	assert_has(" | ".join(names), "Second Wind")
	assert_has(" | ".join(names), "Action Surge")
	assert_ok(Kit.runner(s, [15, 4]).attack(me, Kit.id_of(s, "Goblin"), acts[0]))
	assert_eq(int(_eco(s, "Test Fighter")["action"]), 0)
	assert_ok(Kit.runner(s).feature("action_surge", me, me))
	assert_eq(int(_eco(s, "Test Fighter")["action"]), 1, "Action Surge: one more action")
	assert_eq(int(CombatFeatures.uses_left(s.state, Kit.named(s, "Test Fighter"), "action_surge")["left"]), 0, "one use per short rest")
	assert_false(Kit.runner(s).feature("action_surge", me, me).ok, "no use left")
	# Second Wind: a bonus action, 1d10 + fighter level.
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [me], "amount": 15, "type": "slashing"}))
	assert_ok(Kit.runner(s, [5]).feature("second_wind", me, me))
	assert_eq(int(Kit.hp(s, "Test Fighter")["cur"]), 28 - 15 + 8, "1d10 (5) + 3")
	assert_eq(int(_eco(s, "Test Fighter")["bonus_action"]), 0, "it takes the bonus action")
	assert_false(Kit.runner(s, [5]).feature("second_wind", me, me).ok, "once per short rest")


func _offhand(d: Array[Dictionary]) -> Dictionary:
	for a: Dictionary in d:
		if String(a["name"]).ends_with("(off-hand)"):
			return a
	return {}


func test_two_weapon_fighting() -> void:
	# [abilities, items, style, off-hand damage, why]
	var cases: Array = [
		[_abil(10, 16), ["shortsword", "shortsword"], [], "1d6", "no ability modifier on the off-hand's damage"],
		[_abil(10, 16), ["shortsword", "shortsword"], ["two_weapon_fighting"], "1d6+3", "the Two-Weapon Fighting style adds it"],
		[_abil(8, 8), ["handaxe", "handaxe"], [], "1d6-1", "a negative modifier still counts"],
	]
	for c: Variant in cases:
		var row: Array = c
		var s := Kit.store()
		var hero := Kit.pc(s, "Test Duelist", "p1", {"abilities": row[0], "inventory": [{"uid": "itm_a", "item": (row[1] as Array)[0], "equipped": true},
			{"uid": "itm_b", "item": (row[1] as Array)[1], "equipped": true}], "choices": {"fighting_style": row[2]}})
		assert_ok(Kit.start(s, [{"character": hero, "init": 20}, {"monster": "goblin", "init": 10}]))
		var off := _offhand(CombatRunner.actions_for(s.state, Kit.named(s, "Test Duelist")))
		assert_false(off.is_empty(), "an off-hand attack is offered: %s" % row[4])
		if off.is_empty():
			continue
		assert_eq(String((off["damage"] as Array)[0]["formula"]), String(row[3]), String(row[4]))
		assert_eq(String(off["spend"]), "bonus_action", "the off-hand attack is a bonus action")
	# One light weapon: no off-hand attack.
	var s1 := Kit.store()
	var solo := Kit.pc(s1, "Test Solo", "p1", {"inventory": [{"uid": "itm_a", "item": "shortsword", "equipped": true}]})
	assert_ok(Kit.start(s1, [{"character": solo, "init": 20}, {"monster": "goblin", "init": 10}]))
	assert_true(_offhand(CombatRunner.actions_for(s1.state, Kit.named(s1, "Test Solo"))).is_empty())


func test_opportunity_attacks_and_disengage() -> void:
	var s := Kit.store()
	var f := Kit.pc(s)
	Kit.map(s)
	Kit.token(s, "hero", [2.5, 2.5], {"name": "Test Fighter", "owner": "p1"})
	Kit.token(s, "gob", [3.5, 2.5], {"name": "Goblin"})
	var specs: Array = []
	for t: String in ["hero", "gob"]:
		specs.append(CombatRunner.token_spec(s.state, "m", t).merged({"init": 10}))
	assert_ok(Kit.start(s, specs))
	var me := _cid(s, f)
	var away: Array = [Vector2(2.5, 2.5), Vector2(1.5, 2.5), Vector2(0.5, 2.5)]
	var around: Array = [Vector2(2.5, 2.5), Vector2(2.5, 3.5), Vector2(3.5, 3.5)]
	assert_eq(CombatReach.opportunity_attacks(s.state, me, away).size(), 1, "leaving its reach provokes")
	assert_true(CombatReach.opportunity_attacks(s.state, me, around).is_empty(), "moving within its reach doesn't")
	assert_ok(Kit.runner(s).standard(me, "disengage"))
	assert_true(CombatReach.opportunity_attacks(s.state, me, away).is_empty(), "Disengage: no opportunity attacks this turn")


func test_grapple_contests() -> void:
	var s := Kit.store()
	var f := Kit.pc(s)
	assert_ok(Kit.start(s, [{"character": f, "init": 20}, {"monster": "goblin", "name": "Goblin", "init": 10}, {"monster": "ogre", "name": "Ogre", "init": 8},
		{"monster": "hill_giant", "name": "Hill Giant", "init": 5}]))
	var me := _cid(s, f)
	var gob := Kit.id_of(s, "Goblin")
	# The fighter's Athletics +5 against the goblin's Acrobatics +2 (better than its Athletics -1).
	# [fighter's d20, goblin's d20, grappled, why]
	var cases: Array = [
		[11, 13, true, "16 beats 15"],
		[10, 13, false, "15 against 15: a tie leaves things as they were"],
		[5, 12, false, "10 against 14"],
	]
	for c: Variant in cases:
		var row: Array = c
		assert_ok(Kit.runner(s, [int(row[0]), int(row[1])]).contest(me, gob, "grapple"))
		assert_eq(CombatState.has_condition(s.state, Kit.named(s, "Goblin"), "grappled"), bool(row[2]), String(row[3]))
		assert_ok(Kit.undo(s))
	assert_ok(Kit.runner(s, [20, 1]).contest(me, Kit.id_of(s, "Ogre"), "grapple"), "a Large ogre: one size larger is allowed")
	assert_err(Kit.runner(s, [20, 1]).contest(me, Kit.id_of(s, "Hill Giant"), "grapple"), &"too_big")


# ------------------------------------------------------------------------------------------------ damage

func test_rage_adds_its_damage_to_strength_melee_attacks() -> void:
	# [flags, damage, why]
	var cases: Array = [
		[{}, "1d12+3", "not raging: Str 3"],
		[{"raging": true}, "1d12+5", "raging at barbarian 1: +2 Rage damage"],
	]
	for c: Variant in cases:
		var row: Array = c
		var d := RulesAdapter.derive(_sheet([{"id": "barbarian", "level": 1}], _abil(16, 12, 14), ["greataxe"], {"flags": row[0]}))
		var a: Dictionary = (d["attacks"] as Array)[0]
		assert_eq(String(a["damage"]).replace(" ", ""), String(row[1]), String(row[2]))


func test_massive_damage_boundary() -> void:
	# The fighter has 28 HP: damage left over after reaching 0 kills when it is at least 28.
	# [damage, dead, why]
	var cases: Array = [
		[55, false, "27 left over: unconscious and dying"],
		[56, true, "28 left over: instant death"],
	]
	for c: Variant in cases:
		var row: Array = c
		var s := Kit.store()
		var f := Kit.pc(s)
		assert_ok(Kit.start(s, [{"character": f, "init": 20}, {"monster": "goblin", "init": 10}]))
		assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [_cid(s, f)], "amount": int(row[0]), "type": "bludgeoning"}))
		assert_eq(bool(CharacterData.read(CharacterModule.record(s.state, f), "sheet/flags/dead", false)), bool(row[1]), String(row[2]))
