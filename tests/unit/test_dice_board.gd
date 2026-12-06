extends TestCase
## The dice board (what the tray looks like): it builds headless, nothing you can see is inside the dice's
## collider box except the felt, styles and landing dents work, and the quality tiers switch the costly parts.

const W := 7.2
const D := 4.6
const WALL_H := 0.62
const WALL_T := 0.34
const LID := 3.4


func _board() -> DiceBoard:
	var board := DiceBoard.new()
	tree.root.add_child(board)
	board.build(W, D, WALL_H, WALL_T)
	return board


func _meshes(node: Node, out: Array[MeshInstance3D]) -> void:
	var mi := node as MeshInstance3D
	if mi != null:
		out.append(mi)
	for c: Node in node.get_children():
		_meshes(c, out)


func test_the_board_builds_headless() -> void:
	var board := _board()
	for part: String in ["Felt", "Rim", "Table", "Props", "Background"]:
		assert_not_null(board.get_node_or_null(part), part)
	var rim := board.get_node("Rim") as MeshInstance3D
	assert_eq(rim.mesh.get_surface_count(), 1)
	assert_true(board.candle_lights.size() >= 7, "candles and the lantern light the room")
	assert_true(board.background_lights.size() >= 5, "lights behind the tray for bokeh")
	assert_true(board.rim_profile().size() > 10, "a moulded profile, not a box")
	board.queue_free()
	await tree.process_frame


func test_nothing_visible_inside_the_dice_box_except_the_felt() -> void:
	var board := _board()
	var hw := W * 0.5
	var hd := D * 0.5
	var eps := 1e-3
	var inner := AABB(Vector3(-hw + eps, eps, -hd + eps), Vector3(W - 2.0 * eps, LID, D - 2.0 * eps))
	var meshes: Array[MeshInstance3D] = []
	_meshes(board, meshes)
	assert_true(meshes.size() > 20)
	var inside: Array[String] = []
	for mi: MeshInstance3D in meshes:
		if mi.name == "Felt":
			var box := mi.global_transform * mi.get_aabb()
			assert_almost(box.position.y, 0.0, 1e-4, "the felt lies at y = 0")
			assert_almost(box.size.y, 0.0, 1e-4)
			continue
		if mi.name == "Rim":
			# The rim surrounds the box, so check its vertices: each on or outside an inner wall plane, or below the felt.
			var verts: PackedVector3Array = mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			var bad := 0
			var on_plane := 0
			for v: Vector3 in verts:
				var outside := absf(v.x) >= hw - 1e-4 or absf(v.z) >= hd - 1e-4 or v.y <= 1e-4
				if not outside:
					bad += 1
				if absf(absf(v.z) - hd) < 1e-4 and absf(v.x) <= hw + 1e-4 and v.y > 0.1:
					on_plane += 1
			assert_eq(bad, 0, "rim vertices inside the dice box")
			assert_true(on_plane > 0, "the inner rim face sits on the collider plane")
			continue
		var aabb := mi.global_transform * mi.get_aabb()
		if aabb.intersects(inner):
			inside.append("%s %s" % [mi.get_path(), aabb])
	assert_eq(inside, [] as Array[String], "meshes inside the dice box")
	board.queue_free()
	await tree.process_frame


func test_the_rim_is_wound_for_front_faces_and_mitred() -> void:
	var board := _board()
	var rim := board.get_node("Rim") as MeshInstance3D
	var arrays := rim.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	assert_true(index.size() > 0, "indexed")
	var wrong := 0
	for i in range(0, index.size(), 3):
		var a := verts[index[i]]
		var b := verts[index[i + 1]]
		var c := verts[index[i + 2]]
		var n := normals[index[i]] + normals[index[i + 1]] + normals[index[i + 2]]
		# The engine's front faces are clockwise: cross(b - a, c - a) points away from the normal.
		if (b - a).cross(c - a).dot(n) > 1e-9:
			wrong += 1
	assert_eq(wrong, 0, "rim triangles facing inward")
	# Mitred: the outer corner of the rim top sits on the diagonal, |x| - W/2 == |z| - D/2.
	var corners := 0
	for v: Vector3 in verts:
		if absf(v.y - WALL_H) < 1e-4 and absf(absf(v.x) - W * 0.5 - (absf(v.z) - D * 0.5)) < 1e-4 and absf(v.x) > W * 0.5:
			corners += 1
	assert_true(corners >= 8, "mitred corners on the rim top (%d)" % corners)
	board.queue_free()
	await tree.process_frame


func test_tray_styles_and_landing_dents() -> void:
	var board := _board()
	board.set_tray_style({"surface": "velvet", "color": "#5a1830"})
	assert_eq(int(board.floor_material.get_shader_parameter("surface")), 1)
	assert_eq(board.floor_material.get_shader_parameter("base_color"), Color("5a1830"))
	board.set_tray_style({"surface": "nonsense", "color": "not a colour"})
	assert_eq(int(board.floor_material.get_shader_parameter("surface")), 0, "unknown linings fall back to felt")
	assert_eq(board.floor_material.get_shader_parameter("base_color"), Color("1d3b2c"))
	board.mark_landing(Vector3(0.5, 0.0, -0.3), 0.8)
	assert_eq(board.landing_count(), 1)
	var marks: PackedVector4Array = board.floor_material.get_shader_parameter("landings")
	assert_eq(marks.size(), DiceBoard.MAX_LANDINGS)
	assert_almost(marks[0].x, 0.5, 1e-5)
	assert_almost(marks[0].y, -0.3, 1e-5)
	assert_true(marks[0].z > 0.5, "a fresh dent is strong")
	board.mark_landing(Vector3.ZERO, 0.0)
	assert_eq(board.landing_count(), 1, "zero strength leaves no mark")
	for i in range(12):
		board.mark_landing(Vector3(i * 0.1, 0, 0), 0.5)
	assert_eq(board.landing_count(), DiceBoard.MAX_LANDINGS, "only the newest marks are kept")
	board.step(0.75)
	marks = board.floor_material.get_shader_parameter("landings")
	assert_true(marks[0].z > 0.0 and marks[0].z < 0.5, "dents fade")
	board.step(1.0)
	assert_eq(board.landing_count(), 0, "gone after about 1.5 s")
	board.queue_free()
	await tree.process_frame


func test_quality_tiers_switch_the_costly_parts() -> void:
	var board := _board()
	board.set_quality("low")
	assert_eq(float(board.floor_material.get_shader_parameter("fibre_detail")), 0.0, "no fibre micro-normals on Low")
	for l: OmniLight3D in board.background_lights:
		assert_false(l.visible, "background lights off on Low")
		assert_false(l.shadow_enabled)
	for l: OmniLight3D in board.candle_lights:
		assert_false(l.shadow_enabled, "no candle shadows on Low")
	board.set_quality("ultra")
	for l: OmniLight3D in board.background_lights:
		assert_true(l.visible)
		assert_false(l.shadow_enabled, "background lights never cast shadows")
	board.set_quality("bogus")
	assert_eq(board.quality, "high")
	board.queue_free()
	await tree.process_frame


func test_low_stage_turns_off_depth_of_field_and_haze() -> void:
	var stage := DiceStage.new()
	stage.forced_tier = "low"
	tree.root.add_child(stage)
	assert_eq(stage.quality, "low")
	assert_false(stage.attributes.dof_blur_far_enabled, "no depth of field on Low")
	assert_false(stage.env.volumetric_fog_enabled, "no haze on Low")
	assert_almost(stage.lamp.light_volumetric_fog_energy, 0.0)
	for l: OmniLight3D in stage.tray.board.background_lights:
		assert_false(l.visible or l.shadow_enabled, "background lights off on Low")
	stage.forced_tier = "high"
	stage.apply_quality()
	assert_true(stage.attributes.dof_blur_far_enabled, "bokeh on High")
	assert_true(stage.env.volumetric_fog_enabled)
	assert_true(stage.attributes.dof_blur_far_distance > 5.0, "focus is past the tray")
	stage.frame_wide()
	stage.frame_closeup()
	stage.frame_point(Vector3(1, 0, 1))
	stage.set_orbit(0.4)
	stage.frame_tray()
	stage.queue_free()
	await tree.process_frame


func test_the_stage_follows_the_graphics_tier_when_not_forced() -> void:
	var gfx := tree.root.get_node_or_null("Graphics")
	var stage := DiceStage.new()
	tree.root.add_child(stage)
	var want := String(gfx.call("tier")) if gfx != null else "high"
	assert_eq(stage.quality, want)
	assert_eq(stage.tray.board.quality, want, "the board gets the same tier")
	stage.queue_free()
	await tree.process_frame


func test_no_nodes_left_behind() -> void:
	await tree.process_frame
	var before := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var stage := DiceStage.new()
	stage.forced_tier = "ultra"
	tree.root.add_child(stage)
	stage.tray.board.mark_landing(Vector3.ZERO, 1.0)
	await tree.process_frame
	stage.queue_free()
	await tree.process_frame
	await tree.process_frame
	assert_eq(int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)), before, "every node freed")
