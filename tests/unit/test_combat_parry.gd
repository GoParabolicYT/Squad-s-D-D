extends TestCase
## D2-SYS-80, reactions offered on manual turns: a knight's Parry adds 2 to its AC against one melee hit the
## bonus would turn, as its reaction (the battle screen asks the DM; the attack carries "parry"). Invented
## heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s)
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "knight", "name": "Knight", "init": 10}]))


func _me() -> String:
	return String(CombatState.by_character(s.state, pc).get("id", ""))


func test_the_knight_parries_a_hit_its_bonus_turns() -> void:
	var knight := Kit.named(s, "Knight")
	assert_eq(CombatFeatures.parry_bonus(knight), 2)
	var hp_before := int(Kit.hp(s, "Knight")["cur"])
	var sword := CombatRunner.actions_for(s.state, Kit.named(s, "Test Fighter"))[0]
	# 14 + 5 = 19 against AC 18: a hit that Parry (+2) turns.
	var plan := Kit.runner(s, [14, 5]).plan_attack(_me(), Kit.id_of(s, "Knight"), sword)
	assert_ok(plan)
	assert_true(bool((plan.value as Dictionary)["hit"]))
	assert_true(CombatFeatures.parry_turns(19, CombatState.ac(s.state, knight), 2, false, true))
	var parried := (plan.value as Dictionary).duplicate(true)
	(parried["payload"] as Dictionary)["parry"] = 2
	assert_ok(Kit.runner(s).send_plan(parried))
	assert_eq(int(Kit.hp(s, "Knight")["cur"]), hp_before, "parried: a miss")
	assert_eq(int((Kit.named(s, "Knight")["economy"] as Dictionary)["reaction"]), 0, "it spent its reaction")
	assert_eq(CombatFeatures.parry_bonus(Kit.named(s, "Knight")), 0, "no second Parry this round")
	var atk := Kit.log_of(s, "attack").back() as Dictionary
	assert_has(JSON.stringify(atk.get("dm_detail", [])), "Parry +2")


func test_parry_doesnt_turn_a_critical_or_a_ranged_hit() -> void:
	assert_false(CombatFeatures.parry_turns(19, 18, 2, true, true), "a critical hit")
	assert_false(CombatFeatures.parry_turns(19, 18, 2, false, false), "a ranged attack")
	assert_false(CombatFeatures.parry_turns(21, 18, 2, false, true), "21 still hits AC 20")
