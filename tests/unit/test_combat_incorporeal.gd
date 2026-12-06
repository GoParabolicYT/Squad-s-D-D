extends TestCase
## D2-SYS-80, Incorporeal Movement (a specter, a ghost, a wraith): it takes 1d10 force damage when it ends its
## turn inside an object (a solid prop on the map), rolled with Next turn; behind the DM's "auto_traits" switch.
## Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()
	Kit.pc(s, "Test Fighter", "p1")
	Kit.map(s)
	assert_ok(Kit.run(s, PropModule.CREATE, {"map": "m", "prop": {"id": "crate", "def": "crate", "label": "Crate", "at": [5.5, 5.5],
		"size": [1, 1], "blocks_move": true}}))
	Kit.token(s, "fig", [2.5, 2.5], {"name": "Test Fighter", "owner": "p1"})


func _start(at: Array, monster: String = "specter", label: String = "Specter") -> void:
	Kit.token(s, "spook", at, {"name": label})
	assert_ok(Kit.start(s, [CombatRunner.token_spec(s.state, "m", "spook").merged({"monster": monster, "init": 20}, true),
		CombatRunner.token_spec(s.state, "m", "fig").merged({"init": 10})]))


func test_ending_its_turn_inside_a_crate_costs_1d10_force() -> void:
	_start([5.5, 5.5])
	assert_true(CombatFeatures.incorporeal(Kit.named(s, "Specter")))
	assert_eq(CombatFeatures.inside_object(s.state, Kit.named(s, "Specter")), "Crate")
	var mx := int(Kit.hp(s, "Specter")["max"])
	assert_ok(Kit.runner(s, [7]).next_turn())
	assert_eq(int(Kit.hp(s, "Specter")["cur"]), mx - 7)
	assert_has(JSON.stringify(CombatState.log_entries(s.state)), "Specter ends its turn inside the crate")
	assert_eq(Kit.current_name(s), "Test Fighter")


func test_in_the_open_nothing_happens() -> void:
	_start([7.5, 7.5])
	assert_eq(CombatFeatures.inside_object(s.state, Kit.named(s, "Specter")), "")
	assert_ok(Kit.runner(s).next_turn())
	assert_eq(int(Kit.hp(s, "Specter")["cur"]), int(Kit.hp(s, "Specter")["max"]))


func test_only_incorporeal_creatures_and_only_with_auto_traits() -> void:
	_start([5.5, 5.5], "goblin", "Goblin")
	assert_false(CombatFeatures.incorporeal(Kit.named(s, "Goblin")))
	assert_ok(Kit.runner(s).next_turn())
	assert_eq(int(Kit.hp(s, "Goblin")["cur"]), int(Kit.hp(s, "Goblin")["max"]))


func test_the_dm_can_switch_it_off() -> void:
	_start([5.5, 5.5])
	assert_ok(Kit.run(s, CombatModule.SETTINGS, {"key": "auto_traits", "value": false}))
	assert_ok(Kit.runner(s).next_turn())
	assert_eq(int(Kit.hp(s, "Specter")["cur"]), int(Kit.hp(s, "Specter")["max"]))
