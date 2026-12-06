extends TestCase
## D2-SYS-80, aura saves at the start of a turn: a hero who starts their turn within 5 feet of a ghast makes a
## DC 10 Constitution save against its Stench or is poisoned until the start of their next turn; a success makes
## them immune for the fight. Works on every turn (the runner rolls the save with the turn). Invented heroes,
## SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()
	Kit.pc(s, "Test Fighter", "p1")
	Kit.map(s)
	Kit.token(s, "gh", [3.5, 2.5], {"name": "Ghast"})
	Kit.token(s, "fig", [2.5, 2.5], {"name": "Test Fighter", "owner": "p1"})
	var specs: Array = []
	var n := 20
	for t: String in ["gh", "fig"]:
		specs.append(CombatRunner.token_spec(s.state, "m", t).merged({"init": n}))
		n -= 1
	assert_ok(Kit.start(s, specs))
	assert_eq(Kit.current_name(s), "Ghast")


func _poisoned() -> bool:
	return CombatState.has_condition(s.state, Kit.named(s, "Test Fighter"), "poisoned")


func test_the_stench_is_read_from_the_trait() -> void:
	var aura := CombatFeatures.aura_of(Kit.named(s, "Ghast"))
	assert_eq([String(aura["ability"]), int(aura["dc"]), String(aura["condition"])], ["con", 10, "poisoned"])
	assert_eq(CombatFeatures.auras_on(s.state, Kit.named(s, "Test Fighter")).size(), 1)


func test_a_failed_save_poisons_until_the_next_turn_and_a_success_makes_them_immune() -> void:
	# Con save +4 (Con 14, a fighter's proficiency): 3 + 4 = 7 fails DC 10.
	assert_ok(Kit.runner(s, [3]).next_turn())
	assert_eq(Kit.current_name(s), "Test Fighter")
	assert_true(_poisoned(), "poisoned by the Stench")
	assert_has(String(Kit.last_log(s)["text"]), "Stench")
	assert_ok(Kit.runner(s).next_turn())
	# Back to the fighter: the poison ends at the start of the turn, then a new save: 15 + 4 succeeds.
	assert_ok(Kit.runner(s, [15]).next_turn())
	assert_false(_poisoned())
	assert_true(CombatFeatures.auras_on(s.state, Kit.named(s, "Test Fighter")).is_empty(), "immune to this ghast's Stench now")


func test_off_with_the_auto_traits_switch() -> void:
	assert_ok(Kit.run(s, CombatModule.SETTINGS, {"key": "auto_traits", "value": false}))
	assert_ok(Kit.runner(s, [3]).next_turn())
	assert_false(_poisoned(), "the DM runs it by hand")
