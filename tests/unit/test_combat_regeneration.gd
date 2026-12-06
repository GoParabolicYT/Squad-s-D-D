extends TestCase
## D5-SYS-90, Regeneration from the stat block: a troll regains 10 HP at the start of its turn; acid or fire
## damage switches that off for its next turn; at 0 HP it is down, not dead, and dies only if its turn starts and
## it can't regenerate. An oni regenerates only with at least 1 HP. Behind "auto_traits". SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore


func _start(monster: String = "troll", label: String = "Troll") -> void:
	s = Kit.store()
	var pc := Kit.pc(s, "Test Fighter", "p1")
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": monster, "name": label, "init": 10}]))


func _hit(amount: int, type: String, who: String = "Troll") -> void:
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [Kit.id_of(s, who)], "amount": amount, "type": type}))


func _hp(who: String = "Troll") -> int:
	return int(Kit.hp(s, who)["cur"])


func _log() -> String:
	return JSON.stringify(CombatState.log_entries(s.state))


func test_the_stat_block_reads_as_regeneration() -> void:
	_start()
	var r := CombatFeatures.regeneration(Kit.named(s, "Troll"))
	assert_eq([int(r["amount"]), " ".join(PackedStringArray(r["stopped_by"] as Array)), bool(r["dies_only_at_turn"])], [10, "acid fire", true])


func test_a_troll_regains_10_at_the_start_of_its_turn() -> void:
	_start()
	_hit(30, "slashing")
	assert_eq(_hp(), 54)
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(_hp(), 64)
	assert_has(_log(), "Troll regenerates 10 hit points.")


func test_fire_stops_it_for_one_turn() -> void:
	_start()
	_hit(30, "fire")
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(_hp(), 54)
	assert_has(_log(), "Troll's Regeneration doesn't work this turn (it took fire damage).")
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(_hp(), 64, "back the turn after")


func test_a_downed_troll_gets_back_up_unless_burned() -> void:
	_start()
	_hit(100, "slashing")
	var t := Kit.named(s, "Troll")
	assert_false(bool(t.get("dead", false)), "down, not dead")
	assert_true(CombatState.has_condition(s.state, t, "unconscious"))
	assert_has(_log(), "Troll drops, but it can still regenerate")
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(Kit.current_name(s), "Troll", "its turn still comes")
	assert_eq(_hp(), 10)
	assert_false(CombatState.has_condition(s.state, Kit.named(s, "Troll"), "unconscious"))


func test_a_downed_troll_burned_before_its_turn_dies() -> void:
	_start()
	_hit(100, "slashing")
	_hit(3, "fire")
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_true(bool(Kit.named(s, "Troll").get("dead", false)))
	assert_has(_log(), "can't regenerate (it took fire damage): it dies.")


func test_an_oni_needs_a_hit_point_and_dies_at_0() -> void:
	_start("oni", "Oni")
	assert_true(bool(CombatFeatures.regeneration(Kit.named(s, "Oni"))["needs_hp"]))
	_hit(200, "slashing", "Oni")
	assert_true(bool(Kit.named(s, "Oni").get("dead", false)))


func test_the_dm_can_switch_it_off() -> void:
	_start()
	assert_ok(Kit.run(s, CombatModule.SETTINGS, {"key": "auto_traits", "value": false}))
	_hit(30, "slashing")
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(_hp(), 54)
