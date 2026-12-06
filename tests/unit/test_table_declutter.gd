extends TestCase
## Label declutter and the table camera's reach (game/table/label_declutter.gd, portals_view.gd, table_view.gd,
## table_camera.gd): signs and hidden names that crowd each other stack instead of printing on top of each other,
## and the camera can pull back far enough to see a whole big map while small maps keep the old limit.

const Kit := preload("res://tests/unit/test_table_kit.gd")
const Interiors := preload("res://tests/unit/test_interiors.gd")

var holder: Node3D


func before_each() -> void:
	holder = Node3D.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(holder)


func after_each() -> void:
	holder.queue_free()


func _two_doors(second: bool) -> StateStore:
	var s := Interiors.store_with_interiors()
	assert_ok(Kit.blank_map(s))
	assert_ok(Kit.run(s, TableModule.MAP_CREATE, {"id": "inn", "name": "Inn floor", "cols": 8, "rows": 8}))
	assert_ok(Kit.run(s, InteriorModule.SPACE_SET, {"map": "inn", "name": "The Copper Kettle", "kind": "tavern"}))
	assert_ok(Kit.run(s, InteriorModule.PORTAL_SET, {"portal": {"id": "front", "name": "the front door", "kind": "door",
		"a": {"space": "m", "at": [5, 4.5]}, "b": {"space": "inn", "at": [4, 7.5]}}}))
	if second:
		assert_ok(Kit.run(s, InteriorModule.PORTAL_SET, {"portal": {"id": "side", "name": "the side door", "kind": "door",
			"a": {"space": "m", "at": [6, 4.5]}, "b": {"space": "inn", "at": [3, 7.5]}}}))
	return s


func test_close_points_get_different_tiers_and_far_ones_stay_put() -> void:
	var pts: Array[Vector2] = [Vector2(0, 0), Vector2(1, 0), Vector2(2, 0), Vector2(50, 50)]
	var t := LabelDeclutter.tiers(pts, 6.0)
	assert_eq(t.size(), 4)
	assert_eq(t[0], 0, "the first sign stays")
	assert_ne(t[0], t[1], "a sign a metre away stacks")
	assert_ne(t[1], t[2])
	assert_ne(t[0], t[2])
	assert_eq(t[3], 0, "a far sign stays where it is")
	assert_eq(LabelDeclutter.offset_for(0), Vector2.ZERO)
	assert_ne(LabelDeclutter.offset_for(1), Vector2.ZERO)


func test_the_tiers_do_not_depend_on_the_order_the_points_arrive_in() -> void:
	var a: Array[Vector2] = [Vector2(0, 0), Vector2(1, 0), Vector2(3, 1)]
	var b: Array[Vector2] = [Vector2(3, 1), Vector2(0, 0), Vector2(1, 0)]
	var ta := LabelDeclutter.tiers(a, 6.0)
	var tb := LabelDeclutter.tiers(b, 6.0)
	assert_eq(ta[0], tb[1], "the same point gets the same tier")
	assert_eq(ta[1], tb[2])
	assert_eq(ta[2], tb[0])


func test_a_crowd_never_stacks_higher_than_the_top_tier() -> void:
	var pts: Array[Vector2] = []
	for i in 12:
		pts.append(Vector2(i * 0.1, 0))
	var t := LabelDeclutter.tiers(pts, 6.0)
	for v: int in t:
		assert_true(v >= 0 and v <= LabelDeclutter.MAX_TIER, "tier %d is in range" % v)


func test_no_points_and_one_point_are_fine() -> void:
	var none: Array[Vector2] = []
	assert_eq(LabelDeclutter.tiers(none, 6.0).size(), 0)
	var one: Array[Vector2] = [Vector2(4, 4)]
	assert_eq(LabelDeclutter.tiers(one, 6.0)[0], 0)


func test_two_doors_side_by_side_get_signs_at_different_heights() -> void:
	var s := _two_doors(true)
	var portals := PortalsView.new()
	holder.add_child(portals)
	portals.sync(s.state, "m", true, TableGrid.FEET_TO_M * 5.0)
	var labels := portals.find_children("*", "Label3D", true, false)
	assert_eq(labels.size(), 2, "one sign each")
	assert_ne((labels[0] as Label3D).offset, (labels[1] as Label3D).offset, "stacked, not printed on top of each other")


func test_a_lone_door_keeps_its_sign_where_it_was() -> void:
	var s := _two_doors(false)
	var portals := PortalsView.new()
	holder.add_child(portals)
	portals.sync(s.state, "m", true, TableGrid.FEET_TO_M * 5.0)
	var labels := portals.find_children("*", "Label3D", true, false)
	assert_eq(labels.size(), 1)
	assert_eq((labels[0] as Label3D).offset, Vector2.ZERO, "nothing near it: no change from before")


func test_the_camera_sees_a_whole_big_map_and_small_maps_keep_the_old_limit() -> void:
	var cam := TableCamera.new()
	holder.add_child(cam)
	cam.frame_rect(Rect2(0, 0, 122.0, 91.0))
	assert_true(cam.distance >= 122.0 * 0.95 - 0.01, "framed to fit an 80 x 60 map, not stopped at 70 m: %.1f" % cam.distance)
	cam.zoom_by(100.0)
	assert_true(cam.distance >= 122.0 * 0.95 - 0.01, "zooming out stays at or beyond the fit")
	assert_true(cam.distance <= 200.0, "and well inside the far plane: %.1f" % cam.distance)
	cam.frame_rect(Rect2(0, 0, 40.0, 26.0))
	assert_almost(cam.distance, 38.0, 0.01, "a small map is framed as before")
	cam.zoom_by(100.0)
	assert_almost(cam.distance, 70.0, 0.01, "and keeps the 70 m limit")
	cam.zoom_by(-100.0)
	assert_almost(cam.distance, 3.0, 0.01, "zooming in is unchanged")


func test_the_dms_hidden_names_stack_when_close_and_other_names_stay() -> void:
	var s := Interiors.store_with_interiors()
	assert_ok(Kit.blank_map(s, "dark", 20, 14))
	assert_ok(Kit.token(s, "scout_a", [5.5, 5.5], {"hidden": true}))
	assert_ok(Kit.token(s, "scout_b", [6.5, 5.5], {"hidden": true}))
	assert_ok(Kit.token(s, "scout_far", [18.5, 12.5], {"hidden": true}))
	assert_ok(Kit.token(s, "villager", [5.5, 6.5], {}))
	var view := TableView.new()
	holder.add_child(view)
	view.bind(TableLink.local(s, "dm", CommandContext.DM))
	view._sync()
	var a: TokenView = view.tokens["scout_a"]
	var b: TokenView = view.tokens["scout_b"]
	assert_ne(a.name_label.offset, b.name_label.offset, "two hidden scouts a square apart do not print over each other")
	assert_eq((view.tokens["scout_far"] as TokenView).name_label.offset, Vector2.ZERO, "a far one stays")
	assert_eq((view.tokens["villager"] as TokenView).name_label.offset, Vector2.ZERO, "a token that is not hidden is never moved")
	view.unbind()
