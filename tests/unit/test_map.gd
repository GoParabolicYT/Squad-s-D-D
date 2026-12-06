extends TestCase
## Grid math and map alignment (Phase 7.2, 7.3): snapping, the ruler, detecting the cell size from a drag.

var grid := TableGrid.default_grid()


func test_medium_tokens_snap_to_cell_centres_and_large_ones_to_corners() -> void:
	assert_eq(TableGrid.snap(grid, Vector2(3.2, 4.9)), Vector2(3.5, 4.5))
	assert_eq(TableGrid.snap(grid, Vector2(3.2, 4.9), 2), Vector2(3, 5))
	assert_eq(TableGrid.snap(grid, Vector2(-0.2, 0.1)), Vector2(-0.5, 0.5))
	var free := {"type": "gridless"}
	assert_eq(TableGrid.snap(free, Vector2(3.2, 4.9)), Vector2(3.2, 4.9))


func test_the_ruler_follows_the_diagonal_rule() -> void:
	assert_almost(TableGrid.distance_ft(grid, Vector2(0.5, 0.5), Vector2(6.5, 3.5)), 30.0)
	var alt := {"type": "square", "diagonal": "alternate"}
	assert_almost(TableGrid.distance_ft(alt, Vector2(0.5, 0.5), Vector2(6.5, 3.5)), 35.0)
	var euclid := {"type": "square", "diagonal": "euclidean"}
	assert_almost(TableGrid.distance_ft(euclid, Vector2(0.5, 0.5), Vector2(3.5, 4.5)), 25.0)
	var ten := {"type": "square", "feet": 10}
	assert_almost(TableGrid.distance_ft(ten, Vector2(0.5, 0.5), Vector2(3.5, 0.5)), 30.0)


func test_dragging_across_grid_lines_detects_the_cell_size() -> void:
	assert_almost(TableGrid.detect_cell_px(Vector2(112, 40), Vector2(252, 44), 2), 70.0)
	assert_almost(TableGrid.detect_cell_px(Vector2(10, 10), Vector2(12, 150), 1), 140.0)
	var off := TableGrid.offset_for(Vector2(112, 40), 70.0)
	assert_almost(off.x, 42.0)
	assert_almost(off.y, 40.0)


func test_pixels_and_cells_convert_both_ways() -> void:
	var g := {"type": "square", "cell_px": 70.0, "offset_px": [42, 40]}
	var c := TableGrid.px_to_cells(g, Vector2(112, 110))
	assert_almost(c.x, 1.0)
	assert_almost(c.y, 1.0)
	assert_eq(TableGrid.cells_to_px(g, c), Vector2(112, 110))


func test_map_bounds_come_from_the_image_or_the_size() -> void:
	assert_eq(TableGrid.bounds({"cols": 12, "rows": 8}), Rect2(0, 0, 12, 8))
	var b := TableGrid.bounds({"image_size": [700, 350], "grid": {"cell_px": 70.0, "offset_px": [35, 0]}})
	assert_almost(b.position.x, -0.5)
	assert_almost(b.size.x, 10.0)
	assert_almost(b.size.y, 5.0)


func test_hexes_round_trip_and_measure() -> void:
	for q in range(-3, 4):
		for r in range(-3, 4):
			var h := Vector2i(q, r)
			assert_eq(TableGrid.hex_at(TableGrid.hex_center(h)), h)
	assert_eq(TableGrid.hex_distance(Vector2i(0, 0), Vector2i(2, -1)), 2)
	var hex := {"type": "hex"}
	assert_eq(TableGrid.snap(hex, TableGrid.hex_center(Vector2i(2, 3)) + Vector2(0.2, -0.1)), TableGrid.hex_center(Vector2i(2, 3)))


func test_the_data_files_load() -> void:
	assert_eq(TableData.footprint("huge"), 3)
	assert_eq(TableData.footprint("tiny"), 1)
	assert_true(TableData.load_json("grid_presets.json").has("presets"))
	assert_almost(float(TableData.light_preset("torch")["bright"]), 20.0)
