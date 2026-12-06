extends TestCase
## Traps (core/table/trap_module.gd, D3-SYS-01): hidden until spotted or sprung, set off by stepping on them,
## a pit's fall leaves the mini prone and hurt, disarming, and what each player's board shows.

const Kit := preload("res://tests/unit/test_table_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()
	assert_ok(Kit.blank_map(s))
	assert_ok(Kit.token(s, "vax", [1.5, 4.5], {"owner": "p1", "hp": {"cur": 20, "max": 20}}))
	assert_ok(Kit.run(s, TrapModule.SET, {"map": "m", "trap": {"id": "pit", "kind": "pit", "at": [5.2, 4.7]}}))


func _trap() -> Dictionary:
	return TableData.item(Kit.map(s), TrapModule.COLL, "pit")


func test_a_pit_is_hidden_from_players_until_spotted() -> void:
	var t := _trap()
	assert_almost(float(t["x"]), 5.5, 1e-6, "snapped to its square")
	assert_eq(int(t["dc_spot"]), 12)
	assert_eq(int(t["fall_ft"]), 10)
	assert_true(TrapModule.visible_to(t, "dm", true))
	assert_false(TrapModule.visible_to(t, "p1", false), "players don't know it's there")
	assert_err(Kit.run(s, TrapModule.SET, {"map": "m", "trap": {"at": [2.5, 2.5]}}, "p1", Kit.PLAYER), &"dm_only")
	assert_ok(Kit.run(s, TrapModule.SPOT, {"map": "m", "id": "pit", "actor": "p1"}))
	assert_true(TrapModule.visible_to(_trap(), "p1", false), "Vax's player spotted it")
	assert_false(TrapModule.visible_to(_trap(), "p2", false), "the others haven't")


func test_the_hosts_spoiler_filter_sends_a_trap_only_to_who_knows() -> void:
	assert_false(_sent_to("p1").has("pit"), "a secret trap never leaves the DM's PC")
	assert_ok(Kit.run(s, TrapModule.SPOT, {"map": "m", "id": "pit", "actor": "p1"}))
	assert_true(_sent_to("p1").has("pit"), "the spotter gets it")
	assert_false(_sent_to("p2").has("pit"), "the others still don't")
	assert_ok(Kit.run(s, TrapModule.SPRING, {"map": "m", "id": "pit"}))
	assert_true(_sent_to("p2").has("pit"), "once sprung, everyone does")
	assert_false((_trap() as Dictionary).has("vis"))


func _sent_to(actor: String) -> Dictionary:
	var t := Visibility.project_table(s.state, {"id": actor, "role": Visibility.PLAYER})
	var m: Dictionary = (t.get("maps", {}) as Dictionary).get("m", {})
	return m.get(TrapModule.COLL, {})


func test_walking_onto_it_finds_it_and_coming_close_asks_for_perception() -> void:
	var path: Array = [Vector2(2.5, 4.5), Vector2(3.5, 4.5), Vector2(4.5, 4.5), Vector2(5.5, 4.5), Vector2(6.5, 4.5)]
	assert_eq(TrapModule.on_path(Kit.map(s), path), ["pit"] as Array[String])
	assert_true(TrapModule.on_path(Kit.map(s), [Vector2(5.5, 6.5)]).is_empty(), "the next square over is safe")
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "vax", "path": [[3.5, 4.5]]}))
	assert_eq(TrapModule.near(Kit.map(s), Kit.tok(s, "vax")), ["pit"] as Array[String], "two squares away: the DM checks passive Perception")
	assert_ok(Kit.run(s, TrapModule.SPOT, {"map": "m", "id": "pit", "actor": "p1"}))
	assert_true(TrapModule.near(Kit.map(s), Kit.tok(s, "vax")).is_empty(), "spotted: no more prompts")


func test_springing_a_pit_drops_the_mini_prone_and_hurts_and_undo_restores() -> void:
	assert_ok(Kit.run(s, TrapModule.SPRING, {"map": "m", "id": "pit", "token": "vax", "damage": 4}))
	var t := _trap()
	assert_true(bool(t["sprung"]))
	assert_false(bool(t["armed"]))
	assert_true(TrapModule.visible_to(t, "p2", false), "everyone sees a sprung trap")
	assert_has(Kit.tok(s, "vax")["conditions"], "prone")
	assert_eq(int((Kit.tok(s, "vax")["hp"] as Dictionary)["cur"]), 16)
	assert_ok(Kit.run(s, StateStore.UNDO, {}))
	assert_eq(int((Kit.tok(s, "vax")["hp"] as Dictionary)["cur"]), 20, "undo")
	assert_true(bool(_trap()["armed"]))


func test_a_disarmed_trap_no_longer_goes_off() -> void:
	assert_ok(Kit.run(s, TrapModule.DISARM, {"map": "m", "id": "pit"}))
	assert_true(TrapModule.on_path(Kit.map(s), [Vector2(5.5, 4.5)]).is_empty())
	assert_err(Kit.run(s, TrapModule.DISARM, {"map": "m", "id": "pit"}), &"no_change")
	assert_ok(Kit.run(s, TrapModule.DELETE, {"map": "m", "id": "pit"}))
	assert_true(TrapModule.traps(Kit.map(s)).is_empty())


func test_the_board_shows_each_viewer_their_traps() -> void:
	var tv := TrapsView.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(tv)
	tv.sync(Kit.map(s), "p1", false, 1.524)
	assert_eq(tv.markers.size(), 0, "a player sees nothing")
	tv.sync(Kit.map(s), "dm", true, 1.524)
	assert_eq(tv.markers.size(), 1, "the DM sees the pit")
	tv.queue_free()
