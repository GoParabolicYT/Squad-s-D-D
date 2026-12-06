extends TestCase
## Cover from walls (Phase 8), the DMG grid rule: lines from the attacker's best corner to the target's four
## corners; 1-2 blocked is half cover (+2 AC), 3 is three-quarters (+5), 4 is total (no attack).

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s)
	Kit.map(s)
	Kit.token(s, "hero", [1.5, 1.5], {"name": "Hero", "owner": "p1"})
	Kit.token(s, "gob", [5.5, 1.5], {"name": "Goblin"})
	var specs: Array = []
	for t: String in ["hero", "gob"]:
		specs.append(CombatRunner.token_spec(s.state, "m", t).merged({"init": 10}))
	assert_ok(Kit.start(s, specs))


func _wall(a: Array, b: Array, extra: Dictionary = {}) -> void:
	var w := {"a": a, "b": b, "kind": "wall"}
	w.merge(extra, true)
	assert_ok(Kit.run(s, WallModule.CREATE, {"map": "m", "walls": [w]}))


func _cover() -> Dictionary:
	return CombatCover.between(s.state, Kit.named(s, "Hero"), Kit.named(s, "Goblin"))


func test_golden_levels() -> void:
	assert_eq(String(CombatCover.level_for(0)["level"]), "none")
	assert_eq(int(CombatCover.level_for(2)["bonus"]), 2)
	assert_eq(int(CombatCover.level_for(3)["bonus"]), 5)
	assert_eq(String(CombatCover.level_for(4)["level"]), "total")
	assert_eq(String(CombatCover.level_for(1)["why"]), "Half cover: walls block 1 of 4 lines")


func test_open_ground_is_no_cover() -> void:
	assert_eq(String(_cover()["level"]), "none")


func test_a_wall_across_the_way_is_total_cover_and_the_attack_is_refused() -> void:
	_wall([3, 0], [3, 6])
	assert_eq(String(_cover()["level"]), "total")
	var r := Kit.run(s, CombatModule.ATTACK, {"attacker": Kit.id_of(s, "Hero"), "target": Kit.id_of(s, "Goblin"), "action": {"name": "Longsword"},
		"roll": Kit.d20(15, 5), "damage": [Kit.damage("1d8 + 3", [5], "slashing")]})
	assert_err(r, &"total_cover")
	assert_has(r.message, "total cover")


func test_a_low_corner_gives_half_cover_and_raises_the_ac() -> void:
	# A wall stub reaching down to the goblin's row: some lines pass under it.
	_wall([4, 0], [4, 1.5])
	var c := _cover()
	assert_eq(String(c["level"]), "half", "blocked %d" % int(c["blocked"]))
	# 16 hits AC 15 in the open, but not AC 17 behind half cover.
	assert_ok(Kit.run(s, CombatModule.ATTACK, {"attacker": Kit.id_of(s, "Hero"), "target": Kit.id_of(s, "Goblin"), "action": {"name": "Longsword"},
		"roll": Kit.d20(11, 5), "damage": [Kit.damage("1d8 + 3", [5], "slashing")]}))
	assert_has(String(Kit.last_log(s)["dm"]), "16 vs AC 17 with half cover")
	assert_has(String(Kit.last_log(s)["text"]), "misses")


func test_an_open_door_or_a_window_gives_none_and_the_dm_can_override() -> void:
	_wall([3, 0], [3, 6], {"kind": "window"})
	assert_eq(String(_cover()["level"]), "none", "a window doesn't block sight")
	var dm := CombatModule.cover_for(s.state, Kit.named(s, "Hero"), Kit.named(s, "Goblin"), "three_quarters")
	assert_eq(int(dm["bonus"]), 5)
	assert_has(String(dm["why"]), "the DM's call")
