extends TestCase
## Areas of effect (Phase 7.9): each 5e shape, the automatic target list, and placing templates.

const Kit := preload("res://tests/unit/test_table_kit.gd")

var s: StateStore
var grid := TableGrid.default_grid()


func before_each() -> void:
	s = Kit.store()
	Kit.blank_map(s, "bright", 20, 20)


func test_a_20_ft_sphere_covers_four_squares_each_way() -> void:
	var tpl := {"shape": "sphere", "x": 10.0, "y": 10.0, "size": 20}
	assert_true(AreaTemplate.contains(grid, tpl, Vector2(13.5, 10.5)))
	assert_false(AreaTemplate.contains(grid, tpl, Vector2(14.5, 10.5)))
	assert_false(AreaTemplate.contains(grid, tpl, Vector2(10.5, 10.5), 25.0), "a sphere is 3D: 25 ft up is outside")
	assert_eq(AreaTemplate.cells(Kit.map(s), tpl).size(), 52, "squares whose centre is within 4 squares")


func test_a_cone_is_as_wide_as_it_is_long() -> void:
	var tpl := {"shape": "cone", "x": 5.0, "y": 10.0, "dir": 0.0, "size": 15}
	assert_true(AreaTemplate.contains(grid, tpl, Vector2(7.9, 10.0)))
	assert_true(AreaTemplate.contains(grid, tpl, Vector2(7.9, 11.4)), "at 3 squares out it's 3 squares wide")
	assert_false(AreaTemplate.contains(grid, tpl, Vector2(6.0, 11.0)), "but only half a square wide at 1 square")
	assert_false(AreaTemplate.contains(grid, tpl, Vector2(4.5, 10.0)), "nothing behind the caster")


func test_cubes_and_lines_extend_from_their_origin() -> void:
	var cube := {"shape": "cube", "x": 5.0, "y": 5.0, "dir": 90.0, "size": 10}
	assert_true(AreaTemplate.contains(grid, cube, Vector2(5.5, 6.5)))
	assert_false(AreaTemplate.contains(grid, cube, Vector2(5.5, 7.5)))
	var line := {"shape": "line", "x": 0.0, "y": 5.0, "dir": 0.0, "size": 60, "width": 5}
	assert_true(AreaTemplate.contains(grid, line, Vector2(11.5, 5.4)))
	assert_false(AreaTemplate.contains(grid, line, Vector2(11.5, 5.6)))
	assert_false(AreaTemplate.contains(grid, line, Vector2(12.5, 5.0)))


func test_cylinders_have_a_height() -> void:
	var cyl := {"shape": "cylinder", "x": 10.0, "y": 10.0, "size": 10, "height": 40}
	assert_true(AreaTemplate.contains(grid, cyl, Vector2(11.5, 10.5), 35.0))
	assert_false(AreaTemplate.contains(grid, cyl, Vector2(11.5, 10.5), 45.0))


func test_placing_a_template_builds_the_target_list() -> void:
	Kit.token(s, "near", [10.5, 10.5])
	Kit.token(s, "edge", [13.5, 10.5])
	Kit.token(s, "far", [16.5, 10.5])
	Kit.token(s, "big", [7.0, 7.0], {"size": "large"})
	var r := Kit.run(s, TableModule.TEMPLATE_CREATE, {"map": "m", "id": "fireball", "template": {"shape": "sphere", "x": 10.0, "y": 10.0, "size": 20}}, "p1", Kit.PLAYER)
	assert_ok(r)
	var tpl: Dictionary = TableData.item(Kit.map(s), "templates", "fireball")
	assert_eq(tpl["targets"], ["big", "edge", "near"], "a Large creature is hit when any of its squares is")
	assert_err(Kit.run(s, TableModule.TEMPLATE_CREATE, {"map": "m", "template": {"shape": "blob", "x": 1, "y": 1, "size": 5}}), &"bad_shape")
	assert_ok(Kit.run(s, TableModule.TEMPLATE_DELETE, {"map": "m", "id": "fireball"}, "p1", Kit.PLAYER))


func test_outlines_close_around_the_area() -> void:
	for shape: String in AreaTemplate.SHAPES:
		var o := AreaTemplate.outline(grid, {"shape": shape, "x": 5.0, "y": 5.0, "dir": 30.0, "size": 15})
		assert_true(o.size() >= 3, "%s has an outline" % shape)
