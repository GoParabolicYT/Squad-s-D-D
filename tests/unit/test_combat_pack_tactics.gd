extends TestCase
## D2-SYS-80: Pack Tactics works on the DM's own turns, not only the AI's: a wolf attacking a hero with
## another wolf (able to act) next to that hero rolls with advantage, and says why. The "auto_traits" switch
## turns it off. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()
	Kit.pc(s, "Test Fighter", "p1")
	Kit.map(s)
	Kit.token(s, "fig", [2.5, 2.5], {"name": "Test Fighter", "owner": "p1"})
	Kit.token(s, "w1", [3.5, 2.5], {"name": "Wolf"})
	Kit.token(s, "w2", [8.5, 8.5], {"name": "Wolf 2"})
	var specs: Array = []
	var n := 20
	for t: String in ["fig", "w1", "w2"]:
		specs.append(CombatRunner.token_spec(s.state, "m", t).merged({"init": n}))
		n -= 1
	assert_ok(Kit.start(s, specs))


func _bite() -> Dictionary:
	return MonsterStats.find_action(MonsterStats.entry("wolf"), "Bite")


func _plan() -> Dictionary:
	var r := Kit.runner(s, [3, 15, 4, 4]).plan_attack(Kit.id_of(s, "Wolf"), Kit.id_of(s, "Test Fighter"), _bite())
	assert_ok(r)
	return (r.value as Dictionary)["payload"]["roll"]


func test_alone_it_rolls_normally() -> void:
	assert_eq(int(_plan()["natural"]), 3, "one d20: 3")


func test_with_a_packmate_next_to_the_target_it_has_advantage() -> void:
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "w2", "path": [[2.5, 3.5]]}))
	var roll := _plan()
	assert_eq(int(roll["natural"]), 15, "advantage: the higher of 3 and 15")
	assert_has(JSON.stringify(roll), "Pack Tactics (Wolf 2 is next to the target)")


func test_the_dm_can_switch_it_off() -> void:
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "w2", "path": [[2.5, 3.5]]}))
	assert_ok(Kit.run(s, CombatModule.SETTINGS, {"key": "auto_traits", "value": false}))
	assert_eq(int(_plan()["natural"]), 3)


func test_a_crocodiles_bite_grapples_on_a_hit() -> void:
	assert_ok(Kit.run(s, CombatModule.ADD, {"combatants": [{"monster": "crocodile", "name": "Crocodile", "init": 5}]}))
	var bite := MonsterStats.find_action(MonsterStats.entry("crocodile"), "Bite")
	assert_eq(int(CombatRiders.grab_of(bite)["escape_dc"]), 12)
	assert_ok(Kit.runner(s, [15, 5]).attack(Kit.id_of(s, "Crocodile"), Kit.id_of(s, "Test Fighter"), bite))
	assert_true(CombatState.has_condition(s.state, Kit.named(s, "Test Fighter"), "grappled"))
	assert_has(String(Kit.last_log(s)["text"]), "grappled by Crocodile's Bite (escape DC 12)")
