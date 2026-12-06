extends TestCase
## The dice board (what the tray looks like): it builds headless, nothing you can see is inside the dice's
## collider box except the felt and its pile, styles and landing dents work, the quality tiers switch the costly
## parts (the pile's layers, SSIL, SSR), nothing floats, the owner's locked lighting stays as it was picked, and
## scanned textures respect the 4K world cap.

const W := 7.2
const D := 4.6
const WALL_H := 0.62
const WALL_T := 0.34
const LID := 3.4
const MAX_GAP := 0.02    # docs/data/grounding_rules.json
const MAX_SINK := 0.05
const MAX_PILE := 0.05    # the felt's fur is at most 2 mm (1 unit = 40 mm)
## The lighting the owner picked (2026-12-06, the High shot with the room sky and the reflection probe). Locked:
## change dice_board.json "lighting" only together with a re-render that still matches the reference renders.
const LOCKED := {
	"environment": {"ambient_energy": 0.38, "exposure": 1.1, "white": 8.0, "agx_contrast": 1.3},
	"sky": {"lamp_energy": 6.0, "candle_energy": 1.2, "window_energy": 0.5},
	"key": {"energy": 1.45, "pitch": -54.0, "yaw": -36.0},
	"fill": {"energy": 0.28, "specular": 0.3, "pitch": -35.0, "yaw": 50.0},
	"rim": {"energy": 0.75, "specular": 1.4, "pitch": -18.0, "yaw": 172.0},
	"lamp": {"energy": 7.0, "angle": 36.0, "attenuation": 2.4},
	"candles": {"prop_energy": 1.6, "background_energy": 1.2, "range": 4.5, "attenuation": 1.4},
}
const LOCKED_HIGH := {"key_shadow_blur": 1.4, "key_angular": 2.4, "haze": true, "reflection_probe": true, "dof": true, "dof_amount": 0.16}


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
		if mi.name == "FeltPile":
			# The felt's fur: a few layers just above the cloth, exactly over the floor (dice sink into it a little).
			if mi.mesh != null:
				var pile_box := mi.global_transform * mi.get_aabb()
				assert_true(pile_box.position.y > 0.0 and pile_box.end.y <= MAX_PILE, "the pile is a thin layer on the felt")
				assert_true(pile_box.position.x >= -hw - 1e-4 and pile_box.end.x <= hw + 1e-4, "the pile stays inside the walls")
				assert_true(pile_box.position.z >= -hd - 1e-4 and pile_box.end.z <= hd + 1e-4, "the pile stays inside the walls")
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


## The felt's fur: shell layers on Medium (4) and up (12 on High, 16 on Ultra), none on Low (the flat cloth keeps its
## sheen and fibre normals), only for felt and velvet linings, never casting shadows, and shown only once the
## fibre map is baked (there's nothing to bake with on the headless runner).
func test_the_felt_has_a_pile_on_medium_and_up() -> void:
	var board := _board()
	var want := {"low": 0, "medium": 4, "high": 12, "ultra": 16}
	for tier: String in want:
		board.set_quality(tier)
		var layers := int(want[tier])
		assert_eq(int(board.tier_settings().get("pile_shells", -1)), layers, "%s pile layers" % tier)
		if layers == 0:
			assert_null(board.pile.mesh, "no pile on %s" % tier)
		else:
			var verts: PackedVector3Array = board.pile.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			assert_eq(verts.size(), layers * 4, "one quad per layer on %s" % tier)
	assert_eq(board.pile.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "the pile never casts shadows")
	board.set_quality("high")
	board.set_tray_style({"surface": "leather", "color": "#5a3520"})
	assert_null(board.pile.mesh, "no pile on leather")
	assert_eq(board.pile_layers(), 0)
	board.set_tray_style({"surface": "velvet", "color": "#4a1426"})
	assert_not_null(board.pile.mesh, "velvet has a pile")
	assert_almost(float(board.pile_material.get_shader_parameter("velvet")), 1.0, 1e-6)
	var has_map := board.pile_material.get_shader_parameter("fibres") != null
	assert_eq(board.pile.visible, has_map, "the pile shows exactly when its fibre map is here")
	board.mark_landing(Vector3(0.4, 0, 0.2), 1.0)
	var marks: PackedVector4Array = board.pile_material.get_shader_parameter("landings")
	assert_almost(marks[0].x, 0.4, 1e-5, "a landing presses the pile too")
	board.queue_free()
	await tree.process_frame


func test_low_stage_turns_off_depth_of_field_and_haze() -> void:
	var stage := DiceStage.new()
	stage.forced_tier = "low"
	tree.root.add_child(stage)
	assert_eq(stage.quality, "low")
	assert_false(stage.attributes.dof_blur_far_enabled, "no depth of field on Low")
	assert_false(stage.env.volumetric_fog_enabled, "no haze on Low")
	assert_false(stage.env.ssil_enabled or stage.env.ssr_enabled, "no SSIL or SSR on Low")
	assert_not_null(stage.vignette, "a gentle vignette on every tier")
	assert_almost(stage.lamp.light_volumetric_fog_energy, 0.0)
	for l: OmniLight3D in stage.tray.board.background_lights:
		assert_false(l.visible or l.shadow_enabled, "background lights off on Low")
	stage.forced_tier = "high"
	stage.apply_quality()
	assert_true(stage.attributes.dof_blur_far_enabled, "bokeh on High")
	assert_true(stage.env.volumetric_fog_enabled)
	assert_true(stage.env.ssao_enabled and stage.env.ssil_enabled and stage.env.ssr_enabled, "SSAO, SSIL and SSR on High")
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


## Grounding: every prop and background piece stands on the table (its measured lowest point within 2 cm above or
## 5 cm into it), coins lie on the table or on the coin below, and the tray itself sits on the table.
func test_nothing_floats() -> void:
	var board := _board()
	var floating: Array[String] = []
	for group: String in ["Props", "Background"]:
		for c: Node in board.get_node(group).get_children():
			var item := c as Node3D
			if item == null or item.name == "Coins":
				continue
			var bottom := DiceBoard.bounds_of(item).position.y
			if bottom - DiceBoard.TABLE_Y > MAX_GAP or DiceBoard.TABLE_Y - bottom > MAX_SINK:
				floating.append("%s/%s base %.3f" % [group, item.name, bottom])
	var coins := board.get_node("Props/Coins") as Node3D
	var tops: Array[float] = [DiceBoard.TABLE_Y]
	var bases: Array[float] = []
	for c: Node in coins.get_children():
		var box := DiceBoard.bounds_of(c as Node3D)
		tops.append(coins.position.y + box.end.y)
		bases.append(coins.position.y + box.position.y)
	assert_eq(bases.size(), 11, "nine stacked coins and two strays")
	for base: float in bases:
		var resting := false
		for top: float in tops:
			if base - top <= MAX_GAP and top - base <= MAX_SINK and absf(base - top) <= MAX_GAP:
				resting = true
		if not resting:
			floating.append("a coin at %.3f" % base)
	assert_eq(floating, [] as Array[String], "floating or sunken props")
	assert_almost(DiceBoard.bounds_of(board.get_node("Rim") as Node3D).position.y, DiceBoard.TABLE_Y, MAX_GAP, "the tray stands on the table")
	board.queue_free()
	await tree.process_frame


## The locked lighting: the data file still holds the picked numbers, and the stage really uses them on High.
func test_the_lighting_is_locked() -> void:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DiceBoard.CONFIG_PATH))
	var lighting: Dictionary = cfg.get("lighting", {})
	assert_eq(lighting.get("locked"), true, "the lighting block says it is locked")
	for section: String in LOCKED:
		var want: Dictionary = LOCKED[section]
		var have: Dictionary = lighting.get(section, {})
		for key: String in want:
			assert_almost(float(have.get(key, -999.0)), float(want[key]), 1e-6, "lighting.%s.%s is locked" % [section, key])
	var high: Dictionary = (cfg.get("tiers", {}) as Dictionary).get("high", {})
	for key: String in LOCKED_HIGH:
		assert_eq(high.get(key), LOCKED_HIGH[key], "tiers.high.%s is locked" % key)
	var stage := DiceStage.new()
	stage.forced_tier = "high"
	tree.root.add_child(stage)
	assert_almost(stage.key_light.light_energy, 1.45, 1e-5)
	assert_almost(rad_to_deg(stage.key_light.rotation.x), -54.0, 1e-3)
	assert_almost(rad_to_deg(stage.key_light.rotation.y), -36.0, 1e-3)
	assert_almost(stage.key_light.light_angular_distance, 2.4, 1e-5, "soft contact-hardening shadows on High")
	assert_almost(stage.key_light.shadow_blur, 1.4, 1e-5)
	assert_almost(stage.fill_light.light_energy, 0.28, 1e-5)
	assert_almost(stage.rim_light.light_specular, 1.4, 1e-5)
	assert_almost(stage.lamp.light_energy, 7.0, 1e-5)
	assert_almost(stage.env.tonemap_exposure, 1.1, 1e-5)
	assert_almost(stage.env.ambient_light_energy, 0.38, 1e-5)
	assert_eq(stage.env.background_mode, Environment.BG_SKY, "the room sky is the background")
	assert_eq(stage.env.reflected_light_source, Environment.REFLECTION_SOURCE_SKY)
	assert_true(stage.probe.visible, "the reflection probe is on at High")
	assert_true(stage.env.volumetric_fog_enabled, "lamp haze at High")
	var sky := stage.env.sky.sky_material as ShaderMaterial
	assert_almost(float(sky.get_shader_parameter("lamp_energy")), 6.0, 1e-5)
	assert_almost(float(sky.get_shader_parameter("candle_energy")), 1.2, 1e-5)
	stage.queue_free()
	await tree.process_frame


## Scanned textures: game-world surfaces are capped at 4K (docs/data/asset_quality.json), and the board uses the
## maps exactly when the files are on this machine (the procedural wood stands in otherwise).
func test_scanned_wood_respects_the_world_cap() -> void:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DiceBoard.CONFIG_PATH))
	var board := _board()
	for part: Array in [["rim", board.wood_material], ["table", board.table_material]]:
		var maps: Dictionary = (cfg.get(part[0], {}) as Dictionary).get("maps", {})
		var present := true
		for key: String in ["albedo", "normal", "arm"]:
			var path := String(maps.get(key, ""))
			assert_true(path.begins_with("res://assets/hq/"), "%s %s map comes from the library" % [part[0], key])
			assert_false(path.contains("_8k") or path.contains("_16k"), "%s %s map above the 4K world cap" % [part[0], key])
			present = present and ResourceLoader.exists(path)
		assert_eq(board.uses_maps(part[1]), present, "%s uses its scans exactly when they are here" % part[0])
	board.queue_free()
	await tree.process_frame
