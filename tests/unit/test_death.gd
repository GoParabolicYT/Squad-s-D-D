extends TestCase
## Death and dying in a fight (Phase 8), golden: 0 HP means unconscious and dying; a death save at the start
## of the PC's turn through the dice; 10+ succeeds, a natural 20 is back up with 1 HP, a natural 1 is two
## failures; damage at 0 HP is a failure (a critical hit, two); massive damage kills outright; stabilizing.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""
var me := ""
var gob := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s)
	assert_ok(Kit.start(s, [{"character": pc, "init": 12}, {"monster": "goblin", "name": "Goblin", "init": 15}]))
	me = Kit.id_of(s, "Test Fighter")
	gob = Kit.id_of(s, "Goblin")


func _read(path: String, fallback: Variant = null) -> Variant:
	return CharacterData.read(CharacterModule.record(s.state, pc), path, fallback)


func _saves() -> Array:
	var ds: Dictionary = _read("sheet/death_saves", {})
	return [int(ds.get("successes", 0)), int(ds.get("failures", 0))]


func _down() -> void:
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [me], "amount": 28, "type": "slashing"}))


func _save(natural: int) -> Result:
	return Kit.run(s, CombatModule.DEATH_SAVE, {"target": me, "roll": Kit.d20(natural, 0, &"custom")})


func test_zero_hp_means_unconscious_and_dying() -> void:
	_down()
	assert_eq(int(_read("sheet/hp/current", -1)), 0)
	assert_true(CombatState.has_condition(s.state, Kit.named(s, "Test Fighter"), "unconscious"))
	assert_true(CombatState.is_dying(s.state, Kit.named(s, "Test Fighter")))
	assert_has(String(Kit.last_log(s)["text"]), "Test Fighter falls unconscious.")
	assert_false(CombatState.is_defeated(s.state, Kit.named(s, "Test Fighter")), "dying isn't out of the fight")


func test_the_death_save_is_rolled_when_the_dying_pcs_turn_starts() -> void:
	_down()
	var runner := Kit.runner(s, [12])
	assert_ok(runner.next_turn())
	assert_eq(Kit.current_name(s), "Test Fighter")
	assert_eq(_saves(), [1, 0])
	assert_has(String(Kit.last_log(s)["text"]), "succeeded on a death save (1/3)")
	assert_eq(Kit.log_of(s, "death_save").size(), 1)


func test_golden_death_save_rules() -> void:
	_down()
	assert_ok(_save(10))
	assert_eq(_saves(), [1, 0], "10 succeeds")
	assert_ok(_save(9))
	assert_eq(_saves(), [1, 1], "9 fails")
	assert_ok(_save(1))
	assert_eq(_saves(), [1, 3], "a natural 1 is two failures")
	assert_true(bool(_read("sheet/flags/dead", false)), "three failures: dead")
	assert_true(CombatState.is_defeated(s.state, Kit.named(s, "Test Fighter")))
	assert_err(_save(15), &"not_dying")


func test_three_successes_stabilize_and_a_natural_twenty_is_back_up() -> void:
	_down()
	for i in 3:
		assert_ok(_save(14))
	assert_true(bool(_read("sheet/flags/stable", false)))
	assert_false(CombatState.is_dying(s.state, Kit.named(s, "Test Fighter")))
	assert_ok(Kit.undo(s))
	assert_ok(_save(20))
	assert_eq(int(_read("sheet/hp/current", -1)), 1, "a natural 20: 1 HP")
	assert_false(CombatState.has_condition(s.state, Kit.named(s, "Test Fighter"), "unconscious"))


func test_damage_at_zero_is_a_failure_and_a_critical_two() -> void:
	_down()
	assert_ok(Kit.run(s, CombatModule.ATTACK, {"attacker": gob, "target": me, "action": {"name": "Scimitar"},
		"roll": Kit.d20(12, 4), "damage": [Kit.damage("1d6 + 2", [1], "slashing")]}))
	assert_eq(_saves(), [0, 1])
	assert_has(String(Kit.last_log(s)["text"]), "suffers 1 failed death save (1/3)")
	assert_ok(Kit.run(s, CombatModule.ATTACK, {"attacker": gob, "target": me, "action": {"name": "Scimitar"},
		"roll": Kit.d20(20, 4), "damage": [Kit.damage("1d6 + 2", [1, 1], "slashing", true)]}))
	assert_eq(_saves(), [0, 3], "a critical hit at 0 HP: two more")
	assert_true(bool(_read("sheet/flags/dead", false)))
	assert_has(String(Kit.last_log(s)["text"]), "Test Fighter dies.")


func test_massive_damage_kills_outright() -> void:
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [me], "amount": 56, "type": "fire"}))
	assert_true(bool(_read("sheet/flags/dead", false)), "28 left over after 0 is at least the 28 maximum")
	assert_has(String(Kit.last_log(s)["text"]), "Test Fighter dies.")


func test_stabilize_and_the_dead_are_skipped() -> void:
	_down()
	assert_ok(Kit.run(s, CombatModule.STABILIZE, {"target": me}))
	assert_true(bool(_read("sheet/flags/stable", false)))
	assert_eq(_saves(), [0, 0])
	assert_has(String(Kit.last_log(s)["text"]), "is stable")
	assert_err(Kit.run(s, CombatModule.STABILIZE, {"target": me}), &"not_dying")
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(Kit.current_name(s), "Test Fighter", "a stable PC still has a turn")
	assert_eq(CombatState.prompts(s.state).size(), 0, "no death save to ask for")
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [me], "amount": 60}))
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(Kit.current_name(s), "Goblin", "the dead don't get turns")


func test_without_a_roll_the_turn_asks_for_a_death_save() -> void:
	_down()
	assert_ok(Kit.run(s, CombatModule.NEXT))
	var prompts := CombatState.prompts(s.state)
	assert_eq(prompts.size(), 1)
	var p: Dictionary = prompts.values()[0]
	assert_eq(String(p["kind"]), "death_save")
	assert_ok(Kit.runner(s, [4]).death_save(me))
	assert_eq(_saves(), [0, 1])
	assert_eq(CombatState.prompts(s.state).size(), 0, "the prompt is answered")
