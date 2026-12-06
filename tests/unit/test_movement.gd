extends TestCase
## Movement costs and paths (Phase 7.8): diagonal rules, difficult terrain, walls and doors.

const Kit := preload("res://tests/unit/test_table_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()
	Kit.blank_map(s)
	Kit.token(s, "a", [0.5, 0.5])


func plan(waypoints: Array[Vector2], id: String = "a") -> Result:
	return TableMovement.plan(Kit.map(s), Kit.tok(s, id), waypoints)


func test_5e_diagonals_cost_five_feet() -> void:
	var r := plan([Vector2(4.5, 4.5)])
	assert_ok(r)
	assert_almost(float(r.value["cost_ft"]), 20.0)
	assert_eq((r.value["path"] as Array).size(), 4)


func test_alternate_diagonals_cost_5_10_5() -> void:
	assert_ok(Kit.run(s, TableModule.MAP_UPDATE, {"map": "m", "patch": {"grid": {"type": "square", "diagonal": "alternate"}}}))
	var r := plan([Vector2(4.5, 4.5)])
	assert_almost(float(r.value["cost_ft"]), 30.0)
	assert_almost(TableGrid.distance_ft(Kit.map(s)["grid"], Vector2(0.5, 0.5), Vector2(3.5, 3.5)), 20.0, 1e-6, "ruler: 5+10+5")


func test_paths_go_diagonally_then_straight_through_waypoints() -> void:
	var r := plan([Vector2(3.5, 1.5), Vector2(3.5, 4.5)])
	var path: Array = r.value["path"]
	assert_eq(path[0], Vector2(1.5, 1.5))
	assert_eq(path[1], Vector2(2.5, 1.5))
	assert_eq(path.back(), Vector2(3.5, 4.5))
	assert_almost(float(r.value["cost_ft"]), 30.0)


func test_difficult_terrain_doubles_the_cost_of_squares_entered() -> void:
	assert_ok(Kit.run(s, WallModule.TERRAIN_CREATE, {"map": "m", "poly": [[2, 0], [4, 0], [4, 1], [2, 1]]}))
	var r := plan([Vector2(5.5, 0.5)])
	assert_almost(float(r.value["cost_ft"]), 35.0, 1e-6, "two of the five squares are difficult")


func test_walls_block_and_open_doors_let_you_through() -> void:
	assert_ok(Kit.wall(s, "w", [2, 0], [2, 10]))
	var r := plan([Vector2(4.5, 0.5)])
	assert_err(r, &"wall_in_way")
	assert_has(r.message, "door")
	assert_ok(Kit.run(s, WallModule.DELETE, {"map": "m", "id": "w"}))
	assert_ok(Kit.wall(s, "top", [2, 0], [2, 1], "door"))
	assert_err(plan([Vector2(4.5, 0.5)]), &"wall_in_way", "a closed door blocks")
	assert_ok(Kit.run(s, WallModule.DOOR_TOGGLE, {"map": "m", "id": "top"}))
	assert_ok(plan([Vector2(4.5, 0.5)]), "an open door doesn't")


func test_windows_block_movement_but_curtains_dont() -> void:
	assert_ok(Kit.wall(s, "win", [2, 0], [2, 10], "window"))
	assert_err(plan([Vector2(4.5, 0.5)]), &"wall_in_way")
	assert_ok(Kit.run(s, WallModule.UPDATE, {"map": "m", "id": "win", "patch": {"kind": "curtain"}}))
	assert_ok(plan([Vector2(4.5, 0.5)]))


func test_you_cant_squeeze_diagonally_between_two_walls_meeting_at_a_corner() -> void:
	assert_ok(Kit.wall(s, "v", [1, 0], [1, 1]))
	assert_ok(Kit.wall(s, "h", [0, 1], [1, 1]))
	assert_err(plan([Vector2(1.5, 1.5)]), &"wall_in_way")


func test_moves_off_the_map_are_refused() -> void:
	assert_err(plan([Vector2(12.5, 0.5)]), &"off_map")
	assert_err(plan([Vector2(NAN, 0.5)]), &"bad_position")


func test_gridless_maps_measure_true_distance() -> void:
	assert_ok(Kit.run(s, TableModule.MAP_UPDATE, {"map": "m", "patch": {"grid": {"type": "gridless"}}}))
	var r := plan([Vector2(3.5, 4.5)])
	assert_almost(float(r.value["cost_ft"]), 25.0, 1e-3)
	assert_eq((r.value["path"] as Array).size(), 1)


func test_hex_maps_count_hexes() -> void:
	assert_ok(Kit.run(s, TableModule.MAP_UPDATE, {"map": "m", "patch": {"grid": {"type": "hex"}}}))
	var grid: Dictionary = Kit.map(s)["grid"]
	var a := TableGrid.hex_center(Vector2i(1, 1))
	var b := TableGrid.hex_center(Vector2i(4, 1))
	assert_almost(TableGrid.distance_ft(grid, a, b), 15.0)
	var steps := TableGrid.steps(grid, a, b)
	assert_eq(steps.size(), 3)
	assert_eq(TableGrid.hex_at(steps.back()), Vector2i(4, 1))
