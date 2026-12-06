extends TestCase
## NavGrid (core/interiors/nav_grid.gd): walking paths around walls, doors, solid props and creatures that
## TableMovement.plan always accepts, at the same cost.

const Kit := preload("res://tests/unit/test_table_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()
	Kit.blank_map(s)


func _prop(def: String, at: Array, size: Array, blocks: bool = true) -> void:
	assert_ok(Kit.run(s, PropModule.CREATE, {"map": "m", "prop": {"def": def, "at": at, "size": size, "blocks_move": blocks}}))


## Finds a path and checks the host would accept it, at the same cost.
func _path(id: String, goal: Vector2, opts: Dictionary = {}) -> Dictionary:
	var r := NavGrid.find(Kit.map(s), Kit.tok(s, id), goal, opts)
	assert_ok(r)
	if not r.ok:
		return {}
	var out: Dictionary = r.value
	var wps: Array[Vector2] = out["waypoints"]
	if not wps.is_empty() and (out["doors"] as PackedStringArray).is_empty():
		var plan := TableMovement.plan(Kit.map(s), Kit.tok(s, id), wps)
		assert_ok(plan, "the host accepts the path")
		if plan.ok:
			assert_almost(float((plan.value as Dictionary)["cost_ft"]), float(out["cost_ft"]), 0.01, "same cost as the host")
	return out


func test_an_open_room_gives_the_straight_path() -> void:
	assert_ok(Kit.token(s, "a", [1.5, 1.5], {"owner": "p1"}))
	var p := _path("a", Vector2(6.5, 1.5))
	assert_true(bool(p["reached"]))
	assert_eq((p["waypoints"] as Array).size(), 5)
	assert_almost(float(p["cost_ft"]), 25.0)
	var diag := _path("a", Vector2(4.5, 4.5))
	assert_almost(float(diag["cost_ft"]), 15.0, 0.01, "5e: every diagonal costs 5 ft")


func test_it_walks_around_a_wall_the_host_would_refuse_to_cross() -> void:
	assert_ok(Kit.token(s, "a", [1.5, 4.5], {"owner": "p1"}))
	assert_ok(Kit.wall(s, "w", [4, 0], [4, 8]))
	var straight: Array[Vector2] = [Vector2(6.5, 4.5)]
	assert_err(TableMovement.plan(Kit.map(s), Kit.tok(s, "a"), straight), &"wall_in_way")
	var p := _path("a", Vector2(6.5, 4.5))
	assert_true(bool(p["reached"]))
	var wps: Array = p["waypoints"]
	var under := false
	for w: Vector2 in wps:
		if w.y > 8.0:
			under = true
	assert_true(under, "the path goes round the end of the wall")


func test_closed_doors_block_unless_the_path_may_open_them_and_locked_ones_always_block() -> void:
	assert_ok(Kit.token(s, "a", [1.5, 4.5], {"owner": "p1"}))
	assert_ok(Kit.wall(s, "w1", [4, 0], [4, 4]))
	assert_ok(Kit.wall(s, "d", [4, 4], [4, 5], "door"))
	assert_ok(Kit.wall(s, "w2", [4, 5], [4, 10]))
	assert_err(NavGrid.find(Kit.map(s), Kit.tok(s, "a"), Vector2(6.5, 4.5), {"closest": false}), &"no_path")
	var r := NavGrid.find(Kit.map(s), Kit.tok(s, "a"), Vector2(6.5, 4.5), {"open_doors": true})
	assert_ok(r)
	assert_eq(Array((r.value as Dictionary)["doors"]), ["d"], "it names the door to open first")
	assert_almost(float((r.value as Dictionary)["cost_ft"]), 25.0)
	assert_ok(Kit.run(s, WallModule.DOOR_LOCK, {"map": "m", "id": "d", "locked": true}))
	assert_err(NavGrid.find(Kit.map(s), Kit.tok(s, "a"), Vector2(6.5, 4.5), {"open_doors": true, "closest": false}), &"no_path")


func test_no_squeezing_diagonally_between_two_crates() -> void:
	assert_ok(Kit.token(s, "a", [1.5, 1.5], {"owner": "p1"}))
	_prop("crate", [2.5, 1.5], [1, 1])
	_prop("crate", [1.5, 2.5], [1, 1])
	var p := _path("a", Vector2(2.5, 2.5))
	assert_true(bool(p["reached"]))
	assert_true((p["waypoints"] as Array).size() > 1, "it can't slip through the gap between the crates")


func test_allies_can_be_passed_but_not_stood_on_and_enemies_block() -> void:
	assert_ok(Kit.token(s, "a", [1.5, 1.5], {"owner": "p1"}))
	assert_ok(Kit.wall(s, "top", [0, 1], [5, 1]))
	assert_ok(Kit.wall(s, "bottom", [0, 2], [5, 2]))
	assert_ok(Kit.token(s, "friend", [3.5, 1.5], {"owner": "p2"}))
	var p := _path("a", Vector2(4.5, 1.5))
	assert_true(bool(p["reached"]), "through a friend in a corridor")
	var onto := NavGrid.find(Kit.map(s), Kit.tok(s, "a"), Vector2(3.5, 1.5), {"closest": false})
	assert_err(onto, &"blocked_goal")
	assert_ok(Kit.token(s, "orc", [2.5, 1.5]))
	assert_err(NavGrid.find(Kit.map(s), Kit.tok(s, "a"), Vector2(4.5, 1.5), {"closest": false}), &"no_path")


func test_a_hidden_monster_never_shapes_a_players_path() -> void:
	assert_ok(Kit.token(s, "a", [1.5, 1.5], {"owner": "p1"}))
	assert_ok(Kit.wall(s, "top", [0, 1], [6, 1]))
	assert_ok(Kit.wall(s, "bottom", [0, 2], [6, 2]))
	assert_ok(Kit.token(s, "lurker", [3.5, 1.5], {"hidden": true}))
	var player := NavGrid.find(Kit.map(s), Kit.tok(s, "a"), Vector2(5.5, 1.5))
	assert_ok(player)
	assert_true(bool((player.value as Dictionary)["reached"]), "the player's planner doesn't know it's there")
	var dm := NavGrid.find(Kit.map(s), Kit.tok(s, "a"), Vector2(5.5, 1.5), {"dm": true, "closest": false})
	assert_err(dm, &"no_path")


func test_clicking_on_furniture_walks_up_to_it() -> void:
	assert_ok(Kit.token(s, "a", [1.5, 1.5], {"owner": "p1"}))
	_prop("table", [6.5, 6.5], [1, 1])
	var p := _path("a", Vector2(6.5, 6.5))
	assert_false(bool(p["reached"]))
	var end: Vector2 = p["end"]
	assert_true(end.distance_to(Vector2(6.5, 6.5)) < 1.5, "it stops next to the table")


func test_max_ft_goes_as_far_as_the_speed_allows() -> void:
	assert_ok(Kit.token(s, "a", [0.5, 0.5], {"owner": "p1"}))
	var p := _path("a", Vector2(9.5, 0.5), {"max_ft": 30.0})
	assert_false(bool(p["reached"]))
	assert_almost(float(p["cost_ft"]), 30.0)
	assert_eq(p["end"], Vector2(6.5, 0.5))


func test_a_large_creature_does_not_fit_through_a_one_square_gap() -> void:
	assert_ok(Kit.token(s, "ogre", [2.0, 5.0], {"size": "large"}))
	assert_ok(Kit.wall(s, "w1", [5, 0], [5, 4]))
	assert_ok(Kit.wall(s, "w2", [5, 5], [5, 10]))
	assert_err(NavGrid.find(Kit.map(s), Kit.tok(s, "ogre"), Vector2(8.0, 5.0), {"closest": false}), &"no_path")
	assert_ok(Kit.token(s, "kid", [2.5, 7.5], {"owner": "p1", "size": "small"}))
	var p := _path("kid", Vector2(8.5, 4.5))
	assert_true(bool(p["reached"]), "a small hero slips through")


func test_alternate_diagonals_and_difficult_terrain_cost_what_the_host_charges() -> void:
	assert_ok(Kit.run(s, TableModule.MAP_UPDATE, {"map": "m", "patch": {"grid": {"type": "square", "diagonal": "alternate"}}}))
	assert_ok(Kit.token(s, "a", [0.5, 0.5], {"owner": "p1"}))
	var p := _path("a", Vector2(4.5, 4.5))
	assert_almost(float(p["cost_ft"]), 30.0, 0.01, "5 + 10 + 5 + 10")
	assert_ok(Kit.run(s, WallModule.TERRAIN_CREATE, {"map": "m", "poly": [[2, 0], [3, 0], [3, 3], [2, 3]]}))
	assert_ok(Kit.token(s, "b", [0.5, 1.5], {"owner": "p2"}))
	var around := _path("b", Vector2(5.5, 1.5))
	assert_true(bool(around["reached"]))


func test_reachable_lists_every_square_within_the_budget() -> void:
	assert_ok(Kit.token(s, "a", [4.5, 4.5], {"owner": "p1"}))
	var r := NavGrid.reachable(Kit.map(s), Kit.tok(s, "a"), 5.0)
	assert_eq(r.size(), 9, "the start and its 8 neighbours")
	assert_ok(Kit.wall(s, "w", [5, 0], [5, 10]))
	var r2 := NavGrid.reachable(Kit.map(s), Kit.tok(s, "a"), 5.0)
	assert_eq(r2.size(), 6, "nothing beyond the wall")


func test_free_spot_spreads_arrivals_and_never_lands_behind_a_wall() -> void:
	assert_ok(Kit.token(s, "x", [5.5, 5.5]))
	var tok := {"id": "new", "size": "medium"}
	var first := NavGrid.free_spot(Kit.map(s), tok, Vector2(5.5, 5.5))
	assert_ne(first, Vector2(5.5, 5.5), "not on top of someone")
	var taken: Array[Vector2] = [first]
	var second := NavGrid.free_spot(Kit.map(s), tok, Vector2(5.5, 5.5), taken)
	assert_ne(second, first)
	assert_ok(Kit.wall(s, "box_t", [0, 2], [3, 2]))
	assert_ok(Kit.wall(s, "box_r", [3, 0], [3, 2]))
	assert_ok(Kit.token(s, "y", [1.5, 1.5]))
	var inside := NavGrid.free_spot(Kit.map(s), tok, Vector2(1.5, 1.5))
	assert_true(inside.x < 3.0 and inside.y < 2.0, "the first free square inside the same room")


func test_hex_maps_say_how_to_move_instead() -> void:
	assert_ok(Kit.run(s, TableModule.MAP_UPDATE, {"map": "m", "patch": {"grid": {"type": "hex"}}}))
	assert_ok(Kit.token(s, "a", [1.5, 1.5], {"owner": "p1"}))
	assert_err(NavGrid.find(Kit.map(s), Kit.tok(s, "a"), Vector2(4.5, 4.5)), &"not_square")
