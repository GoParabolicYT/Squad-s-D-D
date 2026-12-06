extends TestCase
## Tokens (Phase 7.6, 7.8): creating, permissions, moving, DM-approved moves, undo.

const Kit := preload("res://tests/unit/test_table_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()
	Kit.blank_map(s)


func test_tokens_are_cleaned_and_snapped_to_the_grid() -> void:
	assert_ok(Kit.token(s, "a", [3.2, 4.9], {"size": "huge?", "hp": {"cur": 5, "max": 9}, "light": "torch"}))
	var t := Kit.tok(s, "a")
	assert_eq(t["size"], "medium", "unknown sizes fall back to medium")
	assert_almost(float(t["x"]), 3.5)
	assert_almost(float(t["y"]), 4.5)
	assert_eq(int(t["hp"]["max"]), 9)
	assert_almost(float(t["light"]["dim"]), 40.0)
	assert_ok(Kit.token(s, "big", [5.2, 5.4], {"size": "large"}))
	assert_almost(float(Kit.tok(s, "big")["x"]), 5.0, 1e-6, "a Large token sits on a grid corner")
	assert_eq(TableData.footprint("large"), 2)
	assert_err(Kit.token(s, "far", [40, 40]), &"off_map")


func test_only_the_dm_creates_tokens_and_players_move_only_their_own() -> void:
	assert_err(Kit.run(s, TokenModule.CREATE, {"map": "m", "token": {"at": [1.5, 1.5]}}, "p1", Kit.PLAYER), &"dm_only")
	assert_ok(Kit.token(s, "mine", [1.5, 1.5], {"owner": "p1"}))
	assert_ok(Kit.token(s, "theirs", [3.5, 1.5], {"owner": "p2"}))
	var r := Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "theirs", "path": [[3.5, 2.5]]}, "p1", Kit.PLAYER)
	assert_err(r, &"not_yours")
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "mine", "path": [[1.5, 3.5]]}, "p1", Kit.PLAYER))
	assert_almost(float(Kit.tok(s, "mine")["y"]), 3.5)


func test_a_move_records_its_path_cost_and_facing_and_undo_walks_it_back() -> void:
	assert_ok(Kit.token(s, "a", [1.5, 1.5], {"owner": "p1"}))
	var r := Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "a", "path": [[4.5, 1.5], [4.5, 3.5]]}, "p1", Kit.PLAYER)
	assert_ok(r)
	var e: GameEvent = (r.value as Array)[0]
	assert_eq(e.type, TokenModule.MOVED)
	assert_eq((e.payload["path"] as Array).size(), 5)
	assert_almost(float(e.payload["cost_ft"]), 25.0)
	assert_almost(float(Kit.tok(s, "a")["moved_ft"]), 25.0)
	assert_almost(float(Kit.tok(s, "a")["facing"]), 90.0, 1e-3, "facing follows the last step (down the map)")
	assert_eq(s.registry.describe(e), "Moved a token 25 ft")
	assert_ok(Kit.run(s, StateStore.UNDO, {}, "p1", Kit.PLAYER))
	var t := Kit.tok(s, "a")
	assert_almost(float(t["x"]), 1.5)
	assert_almost(float(t["y"]), 1.5)
	assert_almost(float(t["moved_ft"]), 0.0)
	var back: GameEvent = s.history.back()
	assert_eq(back.type, TokenModule.MOVED)
	var last: Array = (back.payload["path"] as Array).back()
	assert_almost(float(last[0]), 1.5, 1e-6, "the undo path ends where the token started")


func test_players_only_change_facing_elevation_and_their_light() -> void:
	assert_ok(Kit.token(s, "a", [1.5, 1.5], {"owner": "p1"}))
	assert_ok(Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "a", "patch": {"facing": 45.0, "elevation": 10}}, "p1", Kit.PLAYER))
	assert_err(Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "a", "patch": {"hp": {"cur": 99, "max": 99}}}, "p1", Kit.PLAYER), &"dm_only")
	assert_err(Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "a", "patch": {"wings": true}}), &"bad_field")
	assert_ok(Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "a", "patch": {"conditions": ["prone", "prone", "poisoned"]}}))
	assert_eq(Kit.tok(s, "a")["conditions"], ["prone", "poisoned"])


func test_dm_approves_moves_mode_turns_moves_into_requests() -> void:
	assert_ok(Kit.token(s, "a", [1.5, 1.5], {"owner": "p1"}))
	assert_ok(Kit.run(s, TableModule.SETTINGS_UPDATE, {"patch": {"dm_approves_moves": true}}))
	var r := Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "a", "path": [[3.5, 1.5]]}, "p1", Kit.PLAYER)
	assert_ok(r)
	assert_almost(float(Kit.tok(s, "a")["x"]), 1.5, 1e-6, "nothing moves until the DM says yes")
	var reqs: Dictionary = TableData.root(s.state)["requests"]
	assert_eq(reqs.size(), 1)
	var rid: String = reqs.keys()[0]
	assert_err(Kit.run(s, TableModule.REQUEST_ANSWER, {"id": rid, "allow": true}, "p1", Kit.PLAYER), &"dm_only")
	assert_ok(Kit.run(s, TableModule.REQUEST_ANSWER, {"id": rid, "allow": true}))
	assert_almost(float(Kit.tok(s, "a")["x"]), 3.5)
	assert_true((TableData.root(s.state)["requests"] as Dictionary).is_empty())
	assert_ok(Kit.run(s, StateStore.UNDO, {}))
	assert_almost(float(Kit.tok(s, "a")["x"]), 1.5, 1e-6, "undoing the approval puts the token back")
	assert_eq((TableData.root(s.state)["requests"] as Dictionary).size(), 1, "...and the request is waiting again")


func test_the_dm_can_decline_and_players_can_withdraw() -> void:
	assert_ok(Kit.token(s, "a", [1.5, 1.5], {"owner": "p1"}))
	assert_ok(Kit.run(s, TableModule.SETTINGS_UPDATE, {"patch": {"dm_approves_moves": true}}))
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "a", "path": [[3.5, 1.5]]}, "p1", Kit.PLAYER))
	var rid: String = (TableData.root(s.state)["requests"] as Dictionary).keys()[0]
	assert_err(Kit.run(s, TableModule.REQUEST_WITHDRAW, {"id": rid}, "p2", Kit.PLAYER), &"not_yours")
	assert_ok(Kit.run(s, TableModule.REQUEST_WITHDRAW, {"id": rid}, "p1", Kit.PLAYER))
	assert_true((TableData.root(s.state)["requests"] as Dictionary).is_empty())
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "a", "path": [[3.5, 1.5]]}, "p1", Kit.PLAYER))
	rid = (TableData.root(s.state)["requests"] as Dictionary).keys()[0]
	assert_ok(Kit.run(s, TableModule.REQUEST_ANSWER, {"id": rid, "allow": false}))
	assert_almost(float(Kit.tok(s, "a")["x"]), 1.5)


func test_movement_can_be_enforced_and_reset_for_a_new_turn() -> void:
	assert_ok(Kit.token(s, "a", [0.5, 0.5], {"owner": "p1", "speed": 25}))
	assert_ok(Kit.run(s, TableModule.SETTINGS_UPDATE, {"patch": {"enforce_movement": true}}))
	var r := Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "a", "path": [[6.5, 0.5]]}, "p1", Kit.PLAYER)
	assert_err(r, &"too_far")
	assert_has(r.message, "25 ft")
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "a", "path": [[5.5, 0.5]]}, "p1", Kit.PLAYER))
	assert_almost(TableMovement.remaining_ft(Kit.tok(s, "a")), 0.0)
	assert_ok(Kit.run(s, TokenModule.RESET_MOVES, {"map": "m"}))
	assert_almost(TableMovement.remaining_ft(Kit.tok(s, "a")), 25.0)
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "a", "path": [[9.5, 0.5]]}), "the DM can always move tokens")


func test_flying_up_costs_movement() -> void:
	assert_ok(Kit.token(s, "a", [1.5, 1.5], {"owner": "p1"}))
	var r := Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "a", "path": [[2.5, 1.5]], "elevation": 15}, "p1", Kit.PLAYER)
	assert_ok(r)
	assert_almost(float(Kit.tok(s, "a")["elevation"]), 15.0)
	assert_almost(float(Kit.tok(s, "a")["moved_ft"]), 20.0)


func test_removed_tokens_come_back_with_undo() -> void:
	assert_ok(Kit.token(s, "a", [1.5, 1.5], {"name": "Goblin"}))
	assert_ok(Kit.run(s, TokenModule.DELETE, {"map": "m", "id": "a"}))
	assert_true(Kit.tok(s, "a").is_empty())
	assert_eq(s.registry.describe(s.history.back()), "Removed Goblin")
	assert_ok(Kit.run(s, StateStore.UNDO, {}))
	assert_eq(Kit.tok(s, "a")["name"], "Goblin")
