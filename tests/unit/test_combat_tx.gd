extends TestCase
## PERF-014: a combat command's scratch copy deep-copies only the maps the fight stands on (the DM's pack has
## dozens of maps; copying every one cost ~50 ms per command). The other maps are shared read-only until an
## event is about to change one, and nothing a command plans ever leaks into the real state.
## Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()
	Kit.map(s)
	assert_ok(Kit.run(s, TableModule.MAP_CREATE, {"id": "far", "name": "Far map", "cols": 8, "rows": 8, "ambient": "bright"}))
	Kit.token(s, "g1", [4.5, 2.5], {"name": "Goblin"})
	assert_ok(Kit.run(s, TokenModule.CREATE, {"map": "far", "token": {"id": "w1", "name": "Wolf", "at": [1.5, 1.5]}}))
	assert_ok(Kit.start(s, [CombatRunner.token_spec(s.state, "m", "g1").merged({"init": 10})]))


func _tx() -> CombatTx:
	return CombatTx.new(Kit.registry(), s.state, Command.create(CombatModule.DAMAGE, {}, "dm"), CommandContext.new("dm", Kit.DM, 1000))


func _maps(state: Dictionary) -> Dictionary:
	return TableData.maps(state)


func test_only_the_fights_map_is_copied() -> void:
	var tx := _tx()
	assert_false(is_same(_maps(tx.sim)["m"], _maps(s.state)["m"]), "the fight's map: the copy's own")
	assert_true(is_same(_maps(tx.sim)["far"], _maps(s.state)["far"]), "another map: shared, not copied")
	assert_false(is_same(tx.sim["combat"], s.state["combat"]))


func test_an_event_on_another_map_copies_that_map_first() -> void:
	var tx := _tx()
	var wolf := TableData.token(s.state, "far", "w1")
	tx.add(TableModule.changed("far", "tokens", wolf, {"name": "Dire Wolf"}))
	assert_eq(String(TableData.token(tx.sim, "far", "w1")["name"]), "Dire Wolf", "the copy sees it")
	assert_eq(String(TableData.token(s.state, "far", "w1")["name"]), "Wolf", "the real state doesn't")


func test_a_table_wide_event_copies_the_whole_table_and_keeps_changes_made_before() -> void:
	var tx := _tx()
	var gob := TableData.token(s.state, "m", "g1")
	tx.add(TableModule.changed("m", "tokens", gob, {"name": "Goblin Boss"}))
	var before := String(TableData.root(s.state).get("active_map", ""))
	tx.add({"type": TableModule.ACTIVE_CHANGED, "payload": {"before": before, "after": "far"}})
	assert_eq(String(TableData.root(tx.sim).get("active_map", "")), "far")
	assert_eq(String(TableData.root(s.state).get("active_map", "")), before, "the real state keeps its map")
	assert_eq(String(TableData.token(tx.sim, "m", "g1")["name"]), "Goblin Boss", "the earlier change survives the copy")
	assert_eq(String(TableData.token(s.state, "m", "g1")["name"]), "Goblin")


func test_a_fight_on_one_map_leaves_the_others_alone() -> void:
	var far_before := JSON.stringify(_maps(s.state)["far"])
	var gob := Kit.id_of(s, "Goblin")
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [gob], "amount": 3}))
	assert_eq(int(Kit.hp(s, "Goblin")["cur"]), 4, "the goblin's token HP on its map")
	assert_eq(JSON.stringify(_maps(s.state)["far"]), far_before)
	assert_ok(Kit.undo(s))
	assert_eq(int(Kit.hp(s, "Goblin")["cur"]), 7)
