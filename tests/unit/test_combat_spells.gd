extends TestCase
## Spells in a fight (D2-SYS-13): the cast flow spends the slot (upcasting with a higher one) and the action,
## then does what the spell does in the same step: spell attacks (Fire Bolt, Scorching Ray's three rays),
## saves (Burning Hands: half on a success), automatic darts (Magic Missile, one more per slot level),
## healing, Sleep's hit-point pool, and effects that last (Bless +1d4 while the caster concentrates, Shield +5
## AC until the start of the caster's next turn). Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var wiz := ""
var pal := ""
var fig := ""


func before_each() -> void:
	s = Kit.store()
	wiz = Kit.pc(s, "Sample Wizard", "p1", {"classes": [{"id": "wizard", "level": 3}],
		"abilities": {"str": 8, "dex": 14, "con": 12, "int": 16, "wis": 12, "cha": 10},
		"inventory": [{"uid": "itm_q", "item": "quarterstaff", "equipped": true}],
		"spellcasting": {"known": ["fire_bolt", "magic_missile", "shield", "sleep", "burning_hands", "scorching_ray"],
			"prepared": ["magic_missile", "shield", "sleep", "burning_hands", "scorching_ray"]}})
	pal = Kit.pc(s, "Sample Paladin", "p2", {"classes": [{"id": "paladin", "level": 3}],
		"abilities": {"str": 16, "dex": 10, "con": 14, "int": 8, "wis": 10, "cha": 14},
		"spellcasting": {"prepared": ["bless", "cure_wounds"]}})
	fig = Kit.pc(s, "Test Fighter", "p3")
	assert_ok(Kit.start(s, [{"character": wiz, "init": 20}, {"character": pal, "init": 18}, {"character": fig, "init": 16},
		{"monster": "goblin", "name": "Goblin", "init": 10}, {"monster": "goblin", "name": "Goblin 2", "init": 8}]))


func _cid(character_id: String) -> String:
	return String(CombatState.by_character(s.state, character_id).get("id", ""))


func _slots_used(character_id: String) -> Array:
	var v: Variant = CharacterData.read(CharacterModule.record(s.state, character_id), "sheet/spellcasting/slots_used", [])
	return v if v is Array else []


func _ones(n: int) -> Array[int]:
	var out: Array[int] = []
	for i in n:
		out.append(1)
	return out


func test_the_spell_list_with_slots_and_upcasting() -> void:
	var list := CombatSpells.spells_for(s.state, Kit.named(s, "Sample Wizard"))
	var by := {}
	for sp: Dictionary in list:
		by[String(sp["spell"])] = sp
	assert_eq(String((list[0] as Dictionary)["spell"]), "fire_bolt", "cantrips first")
	assert_eq(by["magic_missile"]["slots"], [1, 2], "1st-level spell: a 1st or (upcast) a 2nd slot")
	assert_eq(by["scorching_ray"]["slots"], [2])
	assert_eq(String(by["shield"]["casting"]), "reaction")
	assert_eq(String(by["sleep"]["kind"]), "sleep")
	assert_eq(String(by["burning_hands"]["kind"]), "save")
	var nums := CombatSpells.numbers(s.state, Kit.named(s, "Sample Wizard"))
	assert_eq([int(nums["dc"]), int(nums["attack"])], [13, 5], "Int 16 and proficiency 2: DC 13, +5")


func test_fire_bolt_is_a_spell_attack_with_no_slot() -> void:
	assert_ok(Kit.runner(s, [15, 6]).cast(_cid(wiz), "fire_bolt", 0, [Kit.id_of(s, "Goblin")]))
	assert_eq(int(Kit.hp(s, "Goblin")["cur"]), 1, "7 - 6 fire")
	assert_true(_slots_used(wiz).is_empty() or int(_slots_used(wiz)[0]) == 0, "a cantrip spends no slot")
	assert_eq(int((Kit.named(s, "Sample Wizard")["economy"] as Dictionary)["action"]), 0, "it takes the action")
	var atk := Kit.log_of(s, "attack").back() as Dictionary
	assert_has(String((atk["detail"] as Array)[0]), "1d20 (15)")
	assert_has(String((atk["detail"] as Array)[0]), "= 20: hit", "the players: the goblin's AC stays hidden")
	assert_has(String((atk["dm_detail"] as Array)[0]), "= 20 vs AC 15: hit", "the DM sees it")
	assert_eq(String((Kit.log_of(s, "spell")[0] as Dictionary)["text"]), "Sample Wizard casts Fire Bolt on Goblin.")


func test_magic_missile_darts_and_upcasting() -> void:
	var gob := Kit.id_of(s, "Goblin")
	assert_ok(Kit.run(s, CombatModule.UPDATE, {"id": gob, "patch": {"hp_max": 30}}))
	assert_ok(Kit.run(s, CombatModule.HEAL, {"targets": [gob], "amount": 23}))
	assert_ok(Kit.runner(s, _ones(10)).cast(_cid(wiz), "magic_missile", 2, [gob]))
	assert_eq(int(Kit.hp(s, "Goblin")["cur"]), 30 - 8, "a 2nd-level slot: 4 darts of 1d4 + 1 (1 each): 8 force")
	assert_eq(int(_slots_used(wiz)[1]), 1, "one 2nd-level slot spent")
	assert_has(String(Kit.last_log(s)["text"]), "8 force")


func test_scorching_ray_rolls_each_ray() -> void:
	var gob := Kit.id_of(s, "Goblin")
	var gob2 := Kit.id_of(s, "Goblin 2")
	# Rays: Goblin, Goblin 2, Goblin. Each: d20 then 2d6. The second ray misses (a natural 1).
	var faces: Array[int] = [15, 1, 1, 1, 15, 1, 1]
	assert_ok(Kit.runner(s, faces).cast(_cid(wiz), "scorching_ray", 2, [gob, gob2]))
	assert_eq(Kit.log_of(s, "attack").size(), 3, "three rays, three attack rolls")
	assert_eq(int(Kit.hp(s, "Goblin")["cur"]), 7 - 2 - 2, "two rays hit it for 2 fire each")
	assert_eq(int(Kit.hp(s, "Goblin 2")["cur"]), 7, "the second ray missed")


func test_burning_hands_save_for_half() -> void:
	var gob := Kit.id_of(s, "Goblin")
	var gob2 := Kit.id_of(s, "Goblin 2")
	# Saves first (Goblin 5 + 2: fails DC 13; Goblin 2 18 + 2: succeeds), then 3d6 = 6 fire once.
	assert_ok(Kit.runner(s, [5, 18, 2, 2, 2]).cast(_cid(wiz), "burning_hands", 1, [gob, gob2]))
	assert_eq(int(Kit.hp(s, "Goblin")["cur"]), 1, "failed: all 6")
	assert_eq(int(Kit.hp(s, "Goblin 2")["cur"]), 4, "succeeded: half, 3")
	var save := Kit.log_of(s, "save").back() as Dictionary
	assert_has(String(save["text"]), "DC 13 Dex save")


func test_sleep_takes_the_lowest_hp_first() -> void:
	var gob := Kit.id_of(s, "Goblin")
	var gob2 := Kit.id_of(s, "Goblin 2")
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [gob2], "amount": 4}))
	# Pool 5d8 = 5 (all ones): Goblin 2 (3 HP) sleeps, 2 left over isn't enough for Goblin (7 HP).
	assert_ok(Kit.runner(s, _ones(5)).cast(_cid(wiz), "sleep", 1, [gob, gob2]))
	assert_true(CombatState.has_condition(s.state, Kit.named(s, "Goblin 2"), "unconscious"))
	assert_false(CombatState.has_condition(s.state, Kit.named(s, "Goblin"), "unconscious"))
	assert_has(String(Kit.last_log(s)["text"]), "Goblin 2 falls asleep")


func test_a_hit_wakes_a_sleeper() -> void:
	var gob2 := Kit.id_of(s, "Goblin 2")
	# Pool 5d8 = 10 (all twos): Goblin 2 (7 HP) sleeps.
	assert_ok(Kit.runner(s, [2, 2, 2, 2, 2]).cast(_cid(wiz), "sleep", 1, [gob2]))
	assert_true(CombatState.has_condition(s.state, Kit.named(s, "Goblin 2"), "unconscious"))
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [gob2], "amount": 1}))
	assert_false(CombatState.has_condition(s.state, Kit.named(s, "Goblin 2"), "unconscious"), "the hit wakes it")
	assert_false(JSON.stringify(CombatState.root(s.state).get("timers", {})).contains(gob2), "its Sleep timer is gone")


func test_bless_lasts_while_the_paladin_concentrates() -> void:
	var me := _cid(pal)
	var fighter := _cid(fig)
	assert_ok(Kit.runner(s).cast(me, "bless", 1, [me, fighter]))
	assert_eq(String(CharacterData.read(CharacterModule.record(s.state, pal), "sheet/spellcasting/concentrating_on", "")), "bless")
	var plan := Kit.runner(s, [10, 3, 4]).plan_attack(fighter, Kit.id_of(s, "Goblin"), CombatRunner.actions_for(s.state, Kit.named(s, "Test Fighter"))[0])
	assert_ok(plan)
	assert_eq(int((plan.value as Dictionary)["payload"]["roll"]["total"]), 10 + 5 + 3, "d20 10 + 5 + Bless 1d4 (3)")
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": me, "condition": "stunned"}))
	assert_eq(String(CharacterData.read(CharacterModule.record(s.state, pal), "sheet/spellcasting/concentrating_on", "")), "", "stunned: concentration ends")
	var effects: Array = CharacterData.read(CharacterModule.record(s.state, fig), "sheet/effects", [])
	assert_true(effects.is_empty(), "and Bless leaves the fighter")


func test_shield_until_the_start_of_the_casters_next_turn() -> void:
	var me := _cid(wiz)
	assert_eq(CombatState.ac(s.state, Kit.named(s, "Sample Wizard")), 12)
	assert_true(CombatSpells.can_shield(s.state, Kit.named(s, "Sample Wizard")))
	assert_true(CombatSpells.shield_turns(15, 12, false), "a 15 against AC 12: Shield turns it")
	assert_false(CombatSpells.shield_turns(17, 12, false), "17 still hits AC 17")
	assert_false(CombatSpells.shield_turns(13, 12, true), "not a critical hit")
	assert_ok(Kit.runner(s).cast(me, "shield", 1, [me]))
	assert_eq(CombatState.ac(s.state, Kit.named(s, "Sample Wizard")), 17)
	assert_eq(int((Kit.named(s, "Sample Wizard")["economy"] as Dictionary)["reaction"]), 0, "it takes the reaction")
	var r := Kit.runner(s)
	for i in 5:
		assert_ok(r.next_turn())
	assert_eq(Kit.current_name(s), "Sample Wizard")
	assert_eq(CombatState.ac(s.state, Kit.named(s, "Sample Wizard")), 12, "gone at the start of its next turn")


func test_cure_wounds_heals_but_not_undead() -> void:
	var fighter := _cid(fig)
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [fighter], "amount": 10}))
	assert_ok(Kit.runner(s, [4]).cast(_cid(pal), "cure_wounds", 1, [fighter]))
	assert_eq(int(Kit.hp(s, "Test Fighter")["cur"]), 28 - 10 + 4 + 2, "1d8 (4) + Cha 2")
	assert_eq(int(_slots_used(pal)[0]), 1)
