extends TestCase
## Class features in a fight (D2-SYS-12): Divine Smite spends a slot (2d8, +1d8 per level above 1st, +1d8 vs
## undead: a 1st-level smite on a ghoul is 3d8), Sneak Attack is offered only when it applies and only once
## per turn, Lay on Hands heals from its pool (never undead). Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pal := ""
var rogue := ""
var fighter := ""


func before_each() -> void:
	s = Kit.store()
	pal = Kit.pc(s, "Sample Paladin", "p1", {"classes": [{"id": "paladin", "level": 3}], "abilities": {"str": 16, "dex": 10, "con": 14, "int": 8, "wis": 10, "cha": 14}})
	rogue = Kit.pc(s, "Sample Rogue", "p2", {"classes": [{"id": "rogue", "level": 3}], "abilities": {"str": 10, "dex": 16, "con": 12, "int": 12, "wis": 12, "cha": 10}})
	fighter = Kit.pc(s, "Test Fighter", "p3")
	Kit.map(s)
	Kit.token(s, "pal", [1.5, 1.5], {"name": "Sample Paladin", "owner": "p1"})
	Kit.token(s, "rog", [2.5, 2.5], {"name": "Sample Rogue", "owner": "p2"})
	Kit.token(s, "fig", [4.5, 2.5], {"name": "Test Fighter", "owner": "p3"})
	Kit.token(s, "gh", [3.5, 2.5], {"name": "Ghoul"})
	var specs: Array = []
	var n := 20
	for t: String in ["rog", "pal", "fig", "gh"]:
		specs.append(CombatRunner.token_spec(s.state, "m", t).merged({"init": n}))
		n -= 1
	assert_ok(Kit.start(s, specs))


func _cid(character_id: String) -> String:
	return String(CombatState.by_character(s.state, character_id).get("id", ""))


func test_smite_dice() -> void:
	assert_eq(CombatFeatures.smite_formula(1, false), "2d8")
	assert_eq(CombatFeatures.smite_formula(1, true), "3d8", "a 1st-level smite on a ghoul")
	assert_eq(CombatFeatures.smite_formula(2, false), "3d8")
	assert_eq(CombatFeatures.smite_formula(4, false), "5d8", "5d8 at most from the slot")
	assert_eq(CombatFeatures.smite_formula(5, true), "6d8")


func test_divine_smite_on_a_ghoul_is_3d8_radiant_and_spends_a_slot() -> void:
	var gh := Kit.id_of(s, "Ghoul")
	var offers := Kit.runner(s).extras_after_hit(_cid(pal), gh, {"hit": true, "melee": true, "kind": "melee_weapon"}, {})
	var labels := PackedStringArray()
	for o: Dictionary in offers:
		labels.append(String(o["label"]))
	assert_has(" | ".join(labels), "Divine Smite (1st slot): 3d8 radiant")
	var before := CombatFeatures.free_slot_levels(s.state, CombatState.by_character(s.state, pal)).size()
	assert_ok(Kit.runner(s, [4, 4, 4]).feature("divine_smite", _cid(pal), gh, {"level": 1}))
	assert_eq(int(Kit.hp(s, "Ghoul")["cur"]), 22 - 12, "3d8 radiant: 12")
	var rec := CharacterModule.record(s.state, pal)
	assert_eq(int((CharacterData.read(rec, "sheet/spellcasting/slots_used", [0]) as Array)[0]), 1, "one 1st-level slot spent")
	assert_true(CombatFeatures.free_slot_levels(s.state, CombatState.by_character(s.state, pal)).size() <= before)
	assert_true(String(Kit.last_log(s)["text"]).contains("Divine Smite"))


func test_sneak_attack_only_when_it_applies_and_once_per_turn() -> void:
	var gh := Kit.id_of(s, "Ghoul")
	var r := Kit.runner(s, [3, 3, 3, 3])
	var hit := {"hit": true, "melee": true, "advantage": 0, "kind": "melee_weapon"}
	# The fighter stands next to the ghoul: an ally next to the target.
	var offers := r.extras_after_hit(_cid(rogue), gh, hit, {"properties": ["finesse"]})
	assert_eq(offers.size(), 1)
	assert_eq(String(offers[0]["feature"]), "sneak_attack")
	assert_eq(String(offers[0]["label"]), "Sneak Attack +2d6")
	assert_true(r.extras_after_hit(_cid(rogue), gh, hit, {"properties": ["heavy"]}).is_empty(), "not with a heavy, non-finesse weapon")
	assert_ok(r.feature("sneak_attack", _cid(rogue), gh, {"type": "piercing"}))
	assert_eq(int(Kit.hp(s, "Ghoul")["cur"]), 22 - 6)
	assert_true(r.extras_after_hit(_cid(rogue), gh, hit, {"properties": ["finesse"]}).is_empty(), "once per turn")
	assert_err(r.feature("sneak_attack", _cid(rogue), gh, {"type": "piercing"}), &"once_per_turn")
	# Without an ally next to it and without advantage: not offered.
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "fig", "path": [[5.5, 2.5], [6.5, 2.5]]}))
	assert_ok(Kit.runner(s, [10]).next_turn())
	assert_true(r.extras_after_hit(_cid(rogue), gh, hit, {"properties": ["finesse"]}).is_empty(), "no ally next to the ghoul, no advantage")
	assert_eq(r.extras_after_hit(_cid(rogue), gh, {"hit": true, "melee": true, "advantage": 1}, {"properties": ["finesse"]}).size(), 1, "advantage")


func test_lay_on_hands_heals_from_the_pool_but_not_undead() -> void:
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [_cid(fighter)], "amount": 10, "type": "slashing"}))
	var pool := CombatFeatures.lay_on_hands(s.state, CombatState.by_character(s.state, pal))
	assert_eq(int(pool["max"]), 15, "5 x paladin level 3")
	var r := Kit.runner(s)
	assert_ok(r.feature("lay_on_hands", _cid(pal), _cid(fighter)))
	var h := CombatState.hp(s.state, CombatState.by_character(s.state, fighter))
	assert_eq(int(h["cur"]), int(h["max"]), "healed the 10 missing")
	assert_eq(int(CombatFeatures.lay_on_hands(s.state, CombatState.by_character(s.state, pal))["left"]), 5)
	assert_err(r.feature("lay_on_hands", _cid(pal), Kit.id_of(s, "Ghoul"), {"amount": 3}), &"no_effect")
	var acts := CombatRunner.actions_for(s.state, CombatState.by_character(s.state, pal))
	assert_true(acts.any(func(a: Dictionary) -> bool: return String(a.get("feature", "")) == "lay_on_hands"), "a Lay on Hands button")
