extends TestCase
## Monster traits on the road (SRD): a boar's Relentless keeps it up at 1 HP once (a DM switch turns that off),
## a boar's Charge adds 1d6 slashing and a DC 11 Strength save or prone after a tusk hit, and a panther's Pounce
## knocks a clawed hero prone on a failed DC 12 save. Charge and Pounce are offered after the hit (the DM judges
## the 20-foot run), never applied by themselves. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s)
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "boar", "name": "Boar", "init": 12},
		{"monster": "panther", "name": "Panther", "init": 10}]))


func _me() -> String:
	return String(CombatState.by_character(s.state, pc).get("id", ""))


func test_relentless_keeps_the_boar_up_once() -> void:
	var boar := Kit.id_of(s, "Boar")
	assert_eq(CombatFeatures.relentless_max(Kit.named(s, "Boar")), 7, "the SRD boar: 7 damage or less")
	assert_eq(int(Kit.hp(s, "Boar")["cur"]), 11)
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [boar], "amount": 5}))
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [boar], "amount": 7}))
	assert_eq(int(Kit.hp(s, "Boar")["cur"]), 1, "6 HP and 7 damage: Relentless, 1 HP")
	assert_has(String(Kit.last_log(s)["text"]), "Relentless")
	assert_false(CombatState.is_defeated(s.state, Kit.named(s, "Boar")))
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [boar], "amount": 1}))
	assert_true(CombatState.is_defeated(s.state, Kit.named(s, "Boar")), "only once")


func test_relentless_doesnt_stop_a_big_blow_or_a_dm_who_switched_it_off() -> void:
	var boar := Kit.id_of(s, "Boar")
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [boar], "amount": 11 + 1}))
	assert_true(CombatState.is_defeated(s.state, Kit.named(s, "Boar")), "12 damage: more than 7")
	assert_ok(Kit.undo(s))
	assert_ok(Kit.run(s, CombatModule.SETTINGS, {"key": "auto_traits", "value": false}))
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [boar], "amount": 5}))
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [boar], "amount": 6}))
	assert_true(CombatState.is_defeated(s.state, Kit.named(s, "Boar")), "switched off: the DM applies it by hand")


func test_the_boars_charge_is_offered_after_a_tusk_hit() -> void:
	var tusk := MonsterStats.find_action(MonsterStats.entry("boar"), "Tusk")
	var r := Kit.runner(s)
	var extras := r.extras_after_hit(Kit.id_of(s, "Boar"), _me(), {"hit": true, "melee": true}, tusk)
	assert_eq(extras.size(), 1)
	assert_eq(String(extras[0]["feature"]), "charge")
	assert_has(String(extras[0]["label"]), "+1d6 slashing")
	assert_has(String(extras[0]["label"]), "DC 11 Str")
	var bite := MonsterStats.find_action(MonsterStats.entry("panther"), "Bite")
	assert_true(r.extras_after_hit(Kit.id_of(s, "Panther"), _me(), {"hit": true}, bite).is_empty(), "Pounce comes with the claw, not the bite")


func test_charge_adds_damage_and_knocks_prone_on_a_failed_save() -> void:
	# 1d6 = 4 slashing, then the fighter's Strength save: 3 + 3 (Str 16) + 2 (proficient) = 8 against DC 11.
	assert_ok(Kit.runner(s, [4, 3]).feature("charge", Kit.id_of(s, "Boar"), _me(), {"attack": "Tusk"}))
	assert_eq(int(Kit.hp(s, "Test Fighter")["cur"]), 28 - 4)
	assert_true(CombatState.has_condition(s.state, Kit.named(s, "Test Fighter"), "prone"))
	var line := String(Kit.last_log(s)["text"])
	assert_has(line, "Boar's Charge: 4 slashing to Test Fighter")
	assert_has(line, "knocked prone")
	assert_eq(String(((Kit.last_log(s)["fx"]) as Dictionary)["kind"]), "hit")


func test_pounce_on_a_made_save_keeps_the_hero_up() -> void:
	assert_ok(Kit.runner(s, [15]).feature("pounce", Kit.id_of(s, "Panther"), _me(), {"attack": "Claw"}))
	assert_false(CombatState.has_condition(s.state, Kit.named(s, "Test Fighter"), "prone"))
	assert_has(String(Kit.last_log(s)["text"]), "keeps its footing")
	assert_err(Kit.runner(s, [15]).feature("pounce", Kit.id_of(s, "Panther"), _me(), {"attack": "Bite"}), &"no_feature")


func test_a_two_type_hit_on_a_downed_hero_costs_one_death_save() -> void:
	# QA oracle (b): one hit, one failure, however many damage types it carries (heroes' "same_hit").
	var me := _me()
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [me], "amount": 28}))
	assert_eq(int(Kit.hp(s, "Test Fighter")["cur"]), 0)
	var bolt := {"name": "Burning Bolt", "key": "test_bolt", "attack": {"kind": "ranged_weapon", "bonus": 5, "range": 80},
		"damage": [{"formula": "1d4", "type": "piercing"}, {"formula": "1d4", "type": "fire"}]}
	# Advantage on an unconscious target: two d20s, then 1d4 + 1d4.
	assert_ok(Kit.runner(s, [12, 12, 1, 1]).attack(Kit.id_of(s, "Panther"), me, bolt))
	assert_eq(int(CombatState.death_saves(s.state, Kit.named(s, "Test Fighter"))["failures"]), 1)
