extends TestCase
## The table module (Phase 7.1): maps, items, settings, the split party, pings and notes, undo for all.

const Kit := preload("res://tests/unit/test_table_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()


func test_a_new_table_starts_empty_with_the_default_rules() -> void:
	var t := TableData.root(s.state)
	assert_eq(t["maps"], {})
	assert_eq(t["active_map"], "")
	assert_eq(TableData.setting(s.state, "dm_approves_moves"), false)


func test_the_first_map_becomes_the_active_map() -> void:
	assert_ok(Kit.blank_map(s))
	assert_eq(TableData.root(s.state)["active_map"], "m")
	var m := Kit.map(s)
	assert_eq(m["name"], "Test map")
	assert_eq(TableGrid.type_of(m["grid"]), "square")
	for coll: String in TableData.COLLECTIONS:
		assert_true(m.has(coll), "map has %s" % coll)
	assert_ok(Kit.run(s, TableModule.MAP_CREATE, {"id": "m2", "name": "Second"}))
	assert_eq(TableData.root(s.state)["active_map"], "m", "a second map doesn't steal the table")


func test_players_cannot_make_or_change_maps() -> void:
	var r := Kit.run(s, TableModule.MAP_CREATE, {"name": "Mine"}, "p1", Kit.PLAYER)
	assert_err(r, &"dm_only")
	assert_has(r.message, "DM")
	assert_ok(Kit.blank_map(s))
	assert_err(Kit.run(s, TableModule.MAP_UPDATE, {"map": "m", "patch": {"name": "x"}}, "p1", Kit.PLAYER), &"dm_only")


func test_aligning_the_grid_is_one_undoable_change() -> void:
	assert_ok(Kit.run(s, TableModule.MAP_CREATE, {"id": "m", "image": "user://x.png", "image_size": [1400, 1000]}))
	assert_ok(Kit.run(s, TableModule.MAP_UPDATE, {"map": "m", "patch": {"grid": {"type": "square", "cell_px": 70, "offset_px": [10, 5], "feet": 5}}}))
	var b := TableGrid.bounds(Kit.map(s))
	assert_almost(b.size.x, 20.0, 1e-6)
	assert_almost(b.position.x, -10.0 / 70.0, 1e-6)
	assert_eq(s.registry.describe(s.history.back()), "Aligned the map's grid")
	assert_ok(Kit.run(s, StateStore.UNDO, {}))
	assert_almost(TableGrid.cell_px(Kit.map(s)["grid"]), 100.0, 1e-6)


func test_the_party_can_be_split_across_maps() -> void:
	assert_ok(Kit.blank_map(s))
	assert_ok(Kit.run(s, TableModule.MAP_CREATE, {"id": "cellar"}))
	assert_eq(TableData.map_for(s.state, "p1"), "m")
	assert_ok(Kit.run(s, TableModule.VIEW_ASSIGN, {"actor": "p1", "map": "cellar"}))
	assert_eq(TableData.map_for(s.state, "p1"), "cellar")
	assert_eq(TableData.map_for(s.state, "p2"), "m")
	assert_ok(Kit.token(s, "hero", [1.5, 1.5], {"owner": "p1"}))
	assert_ok(Kit.run(s, TokenModule.TRANSFER, {"map": "m", "id": "hero", "to_map": "cellar", "at": [3.2, 3.9]}))
	assert_true(Kit.tok(s, "hero").is_empty())
	var moved := TableData.token(s.state, "cellar", "hero")
	assert_almost(float(moved["x"]), 3.5)
	assert_almost(float(moved["y"]), 3.5)
	assert_ok(Kit.run(s, StateStore.UNDO, {}))
	assert_false(Kit.tok(s, "hero").is_empty(), "undo brings the token back")


func test_deleting_a_map_takes_everyone_off_it_and_undo_restores_everything() -> void:
	assert_ok(Kit.blank_map(s))
	assert_ok(Kit.token(s, "a", [2.5, 2.5]))
	assert_ok(Kit.run(s, TableModule.MAP_DELETE, {"map": "m"}))
	assert_eq(TableData.root(s.state)["active_map"], "")
	assert_true(Kit.map(s).is_empty())
	assert_ok(Kit.run(s, StateStore.UNDO, {}))
	assert_eq(TableData.root(s.state)["active_map"], "m")
	assert_false(Kit.tok(s, "a").is_empty())


func test_settings_are_checked_and_undoable() -> void:
	assert_err(Kit.run(s, TableModule.SETTINGS_UPDATE, {"patch": {"nope": true}}), &"unknown_setting")
	assert_err(Kit.run(s, TableModule.SETTINGS_UPDATE, {"patch": {"dm_approves_moves": 3}}), &"bad_setting")
	assert_ok(Kit.run(s, TableModule.SETTINGS_UPDATE, {"patch": {"dm_approves_moves": true}}))
	assert_true(bool(TableData.setting(s.state, "dm_approves_moves")))
	assert_ok(Kit.run(s, StateStore.UNDO, {}))
	assert_false(bool(TableData.setting(s.state, "dm_approves_moves")))


func test_pings_keep_only_the_latest_few() -> void:
	assert_ok(Kit.blank_map(s))
	for i in 10:
		assert_ok(Kit.run(s, TableModule.PING, {"map": "m", "at": [i + 0.5, 1.0]}, "p1", Kit.PLAYER))
	var pings := TableData.items(Kit.map(s), "pings")
	assert_eq(pings.size(), 8)
	assert_err(Kit.run(s, TableModule.PING, {"map": "m", "at": [50, 50]}), &"off_map")


func test_players_draw_and_remove_only_their_own_drawings() -> void:
	assert_ok(Kit.blank_map(s))
	assert_ok(Kit.run(s, TableModule.DRAWING_CREATE, {"map": "m", "id": "d1", "points": [[1, 1], [2, 2], [3, 1]]}, "p1", Kit.PLAYER))
	var d: Dictionary = TableData.item(Kit.map(s), "drawings", "d1")
	assert_eq(d["permanent"], false, "players' drawings are temporary by default")
	assert_err(Kit.run(s, TableModule.DRAWING_DELETE, {"map": "m", "id": "d1"}, "p2", Kit.PLAYER), &"not_yours")
	assert_ok(Kit.run(s, TableModule.DRAWING_DELETE, {"map": "m", "id": "d1"}, "p1", Kit.PLAYER))
	assert_ok(Kit.run(s, TableModule.SETTINGS_UPDATE, {"patch": {"players_draw": false}}))
	assert_err(Kit.run(s, TableModule.DRAWING_CREATE, {"map": "m", "points": [[1, 1], [2, 2]]}, "p1", Kit.PLAYER), &"no_drawing")


func test_clearing_drawings_keeps_the_permanent_ones() -> void:
	assert_ok(Kit.blank_map(s))
	assert_ok(Kit.run(s, TableModule.DRAWING_CREATE, {"map": "m", "id": "keep", "points": [[1, 1], [2, 2]], "permanent": true}))
	assert_ok(Kit.run(s, TableModule.DRAWING_CREATE, {"map": "m", "id": "temp", "points": [[1, 1], [2, 2]], "permanent": false}))
	assert_ok(Kit.run(s, TableModule.DRAWING_CLEAR, {"map": "m"}))
	assert_eq(TableData.items(Kit.map(s), "drawings").keys(), ["keep"])


func test_markers_and_sticky_notes() -> void:
	assert_ok(Kit.blank_map(s))
	assert_ok(Kit.run(s, TableModule.MARKER_CREATE, {"map": "m", "id": "x", "at": [4, 4], "label": "Trap?"}, "p1", Kit.PLAYER))
	assert_ok(Kit.run(s, TableModule.NOTE_CREATE, {"map": "m", "id": "n", "at": [5, 5], "text": "Check the statue"}, "p1", Kit.PLAYER))
	assert_err(Kit.run(s, TableModule.NOTE_CREATE, {"map": "m", "at": [5, 5], "text": "  "}, "p1", Kit.PLAYER), &"empty_note")
	assert_ok(Kit.run(s, TableModule.NOTE_UPDATE, {"map": "m", "id": "n", "text": "Statue moved!"}, "p1", Kit.PLAYER))
	assert_eq(TableData.item(Kit.map(s), "notes", "n")["text"], "Statue moved!")
	assert_err(Kit.run(s, TableModule.NOTE_UPDATE, {"map": "m", "id": "n", "text": "mine now"}, "p2", Kit.PLAYER), &"not_yours")
	assert_ok(Kit.run(s, StateStore.UNDO, {}, "p1", Kit.PLAYER))
	assert_eq(TableData.item(Kit.map(s), "notes", "n")["text"], "Check the statue")


func test_look_here_is_dm_only() -> void:
	assert_ok(Kit.blank_map(s))
	assert_err(Kit.run(s, TableModule.LOOK, {"map": "m", "at": [3, 3]}, "p1", Kit.PLAYER), &"dm_only")
	assert_ok(Kit.run(s, TableModule.LOOK, {"map": "m", "at": [3, 3]}))
	assert_almost(float(TableData.root(s.state)["look"]["x"]), 3.0)


func test_a_permission_hook_can_replace_the_rules() -> void:
	assert_ok(Kit.blank_map(s))
	TablePermissions.hook = func(_st: Dictionary, ctx: CommandContext, action: StringName, _subj: Dictionary) -> Result:
		if action == &"ping" and ctx.actor == "muted":
			return Result.fail(&"muted", "You're muted.")
		return null
	var r := Kit.run(s, TableModule.PING, {"map": "m", "at": [1, 1]}, "muted", Kit.PLAYER)
	TablePermissions.hook = Callable()
	assert_err(r, &"muted")
	assert_ok(Kit.run(s, TableModule.PING, {"map": "m", "at": [1, 1]}, "other", Kit.PLAYER))


func test_replaying_the_history_rebuilds_the_same_table() -> void:
	var d := Kit.dungeon()
	assert_ok(Kit.run(d, TokenModule.MOVE, {"map": SampleDungeon.MAP_ID, "id": "avander", "path": [[8.5, 6.5]]}, "p_avander", Kit.PLAYER))
	assert_ok(Kit.run(d, WallModule.DOOR_TOGGLE, {"map": SampleDungeon.MAP_ID, "id": "hall_door"}, "p_avander", Kit.PLAYER))
	var fresh := Kit.store()
	var start := {"format": 1}
	TableModule.initial(start)
	assert_ok(fresh.replay(d.history, start))
	assert_eq(JsonUtil.stringify(fresh.state), JsonUtil.stringify(d.state), "reducers are deterministic")


func test_handlers_never_change_the_state_directly() -> void:
	# StateStore.strict catches handlers that write to the state; the whole dungeon build must pass it.
	var d := Kit.dungeon()
	assert_true(d.strict)
	assert_eq(TableData.items(Kit.map(d, SampleDungeon.MAP_ID), "tokens").size(), 6)
