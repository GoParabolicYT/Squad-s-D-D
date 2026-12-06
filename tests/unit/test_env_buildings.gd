extends TestCase
## The building kit (game/env/buildings, catalog game/env/data/buildings.json): every kind and recipe
## builds, stands on the ground, is deterministic per seed and varies across seeds, shares its materials,
## fits a map's wall rectangles and doors, and has its levels of detail, cutaway and door controls.

const OWNED_PROPS := ["well", "fountain", "pillar", "broken_column", "ruin_wall", "arch", "palisade", "fence",
	"stairs_up", "stairs_down", "spiral_stairs", "scaffolding"]
const BUILDINGS := ["cottage", "cottage_looted", "cottage_burned", "herbalist_cottage", "house", "tavern", "barn", "barn_looted",
	"shed", "great_hall", "great_hall_repair", "watchtower", "timber_watchtower", "palisade_gate", "stronghold_gate",
	"bridge_stone", "bridge_timber", "dock", "stone_wall_low"]


func after_each() -> void:
	BuildingNode.clear_cache()


func _node(recipe_id: String, params: Dictionary = {}, seed_value: int = 1) -> BuildingNode:
	var ps := load("res://game/env/buildings/scenes/%s.tscn" % recipe_id) as PackedScene
	assert_true(ps != null, "no scene for %s" % recipe_id)
	if ps == null:
		return null
	var n := ps.instantiate() as BuildingNode
	n.env_build(params, seed_value)
	return n


static func _bounds(n: Node) -> AABB:
	var out := AABB()
	var first := true
	for c: Node in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh == null or mi.name == "Far":
			continue
		var xf := Transform3D.IDENTITY
		var p: Node = mi
		while p != null and p != n:
			if p is Node3D:
				xf = (p as Node3D).transform * xf
			p = p.get_parent()
		var b := xf * mi.mesh.get_aabb()
		out = b if first else out.merge(b)
		first = false
	return out


func test_the_catalogue_has_the_owned_prop_kinds_and_the_buildings() -> void:
	for k: String in OWNED_PROPS + BUILDINGS:
		assert_true(BuildingCatalog.has(k), "%s missing from buildings.json" % k)
		for v: Variant in BuildingCatalog.variants(k):
			var vd: Dictionary = v
			assert_true(ResourceLoader.exists(String(vd["scene"])), "%s: %s missing" % [k, vd["scene"]])
			assert_false(BuildingCatalog.recipe(String(vd["recipe"])).is_empty(), "%s: no recipe %s" % [k, vd["recipe"]])
			assert_eq((vd["footprint_m"] as Array).size(), 2)
	for k: String in OWNED_PROPS:
		assert_eq(String(BuildingCatalog.kind(k).get("replaces_prop", "")), k)


func test_every_recipe_builds_and_stands_on_the_ground() -> void:
	var below_ok := ["bridge_stone", "bridge_timber", "dock", "stairs_down"]
	for rid: String in BuildingCatalog.recipes():
		var r := BuildingCatalog.recipe(rid)
		if String(r.get("type", "")) == "model":
			continue
		var n := _node(rid)
		if n == null:
			continue
		assert_true(n.triangle_count() > 20, "%s built almost nothing" % rid)
		assert_true(n.height > 0.3, "%s has no height" % rid)
		var b := _bounds(n)
		var t := String(r.get("type", ""))
		if not below_ok.has(t):
			assert_true(b.position.y <= 0.02, "%s floats: lowest point %.3f" % [rid, b.position.y])
			assert_true(b.position.y >= -0.05, "%s sinks: lowest point %.3f" % [rid, b.position.y])
		n.free()


func test_the_same_seed_gives_the_same_building_and_seeds_vary() -> void:
	var a := _node("cottage_timber_thatch", {}, 7)
	var b := _node("cottage_timber_thatch", {}, 7)
	assert_eq(a.triangle_count(), b.triangle_count())
	assert_true(_bounds(a).is_equal_approx(_bounds(b)))
	var shapes: Dictionary = {}
	for s in 6:
		var n := _node("cottage_timber_thatch", {}, 100 + s)
		shapes["%d|%.2f" % [n.triangle_count(), n.height]] = true
		n.free()
	assert_true(shapes.size() >= 3, "six seeds gave only %d different cottages" % shapes.size())
	a.free()
	b.free()


func test_materials_are_shared_not_cloned() -> void:
	var first := _node("cottage_stone_thatch", {}, 3)
	var count := BuildingMaterials.material_count()
	for s in 5:
		var n := _node("cottage_stone_thatch", {}, 3)
		n.free()
	assert_eq(BuildingMaterials.material_count(), count, "building copies made new materials")
	var body := first.get_node("Lods/Body") as MeshInstance3D
	var again := _node("cottage_stone_thatch", {}, 3)
	assert_true((again.get_node("Lods/Body") as MeshInstance3D).mesh == body.mesh, "copies should share one mesh")
	first.free()
	again.free()


func test_levels_of_detail_collision_and_occluder() -> void:
	var n := _node("cottage_plaster_slate", {}, 5)
	var body := n.get_node("Lods/Body") as MeshInstance3D
	var far := n.get_node("Lods/Far") as MeshInstance3D
	var det := n.get_node("Lods/Detail") as MeshInstance3D
	assert_true(body.visibility_range_end > 50.0)
	assert_almost(far.visibility_range_begin, body.visibility_range_end, 0.01)
	assert_true(det.visibility_range_end < body.visibility_range_end)
	assert_eq(det.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_true(n.get_node_or_null("Collision") != null)
	assert_true(n.get_node_or_null("Occluder") != null)
	n.free()
	var none := _node("cottage_plaster_slate", {"collision": "none"}, 5)
	assert_true(none.get_node_or_null("Collision") == null)
	none.free()


func test_footprint_doors_and_anchors_follow_params() -> void:
	var n := _node("cottage_timber_thatch", {"footprint_m": [10.668, 10.668], "doors": [{"side": "s", "at": -0.762, "w": 1.524, "id": "home1_door"}], "interior": "none"}, 2)
	assert_almost(n.footprint.x, 10.668, 0.001)
	var anchor := n.get_node_or_null("Anchor_home1_door") as Marker3D
	assert_true(anchor != null, "no anchor for the door")
	if anchor != null:
		assert_almost(anchor.position.x, -0.762, 0.01)
		assert_true(anchor.position.z > 10.668 * 0.5, "the anchor should be outside the south wall")
	assert_has(n.door_ids(), "home1_door")
	n.set_door_open("home1_door", 1.0)
	var pivot := n.get_node("Lods/Door0") as Node3D
	assert_true(absf(pivot.basis.get_euler().y) > 1.0, "the door didn't swing")
	n.free()


func test_cutaway_and_lit_windows_use_instance_uniforms() -> void:
	var n := _node("house_jetty", {}, 4)
	tree.root.add_child(n)
	var body := n.get_node("Lods/Body") as MeshInstance3D
	assert_true(float(body.get_instance_shader_parameter("cut_y")) > 1000.0)
	n.set_cutaway(1.0)
	assert_almost(float(body.get_instance_shader_parameter("cut_y")), BuildingNode.CUT_H, 0.01)
	n.set_lit(1.0)
	assert_almost(float(body.get_instance_shader_parameter("lit")), 1.0, 0.001)
	assert_false((n.get_node("Occluder") as OccluderInstance3D).visible)
	n.queue_free()
	await tree.process_frame


func test_wall_rectangles_and_doors_are_found() -> void:
	var walls := [
		{"a": [6, 13], "b": [13, 13], "kind": "wall", "id": "w3"},
		{"a": [6, 20], "b": [9, 20], "kind": "wall", "id": "w7"},
		{"a": [9, 20], "b": [10, 20], "kind": "door", "door": {"open": true}, "id": "home1_door"},
		{"a": [10, 20], "b": [13, 20], "kind": "wall", "id": "w9"},
		{"a": [6, 13], "b": [6, 20], "kind": "wall", "id": "w25"},
		{"a": [13, 13], "b": [13, 15], "kind": "wall", "id": "w27a"},
		{"a": [13, 15], "b": [13, 16], "kind": "window", "id": "win"},
		{"a": [13, 16], "b": [13, 20], "kind": "wall", "id": "w27b"},
		{"a": [30, 0], "b": [30, 5], "kind": "invisible", "id": "edge"},
	]
	var rects := BuildingFit.rects_from_walls(walls)
	assert_eq(rects.size(), 1)
	assert_eq(rects[0], Rect2i(6, 13, 7, 7))
	var p := BuildingFit.params_for_rect(walls, rects[0], 1.524)
	assert_almost(float((p["footprint_m"] as Array)[0]), 10.668, 0.001)
	var doors: Array = p["doors"]
	assert_eq(doors.size(), 1)
	assert_eq(String((doors[0] as Dictionary)["side"]), "s")
	assert_almost(float((doors[0] as Dictionary)["at"]), -0.762, 0.001)
	assert_almost(float((doors[0] as Dictionary)["open"]), 1.0, 0.001)
	var wins: Array = p["windows"]
	assert_eq(String((wins[0] as Dictionary)["side"]), "e")
	assert_almost(float((wins[0] as Dictionary)["at"]), 0.0, 0.001)
	assert_eq(BuildingFit.suggest_kind(rects[0], p), "cottage")
	var prop := {"def": "cottage", "x": 9.5, "y": 16.5, "size": [7, 7]}
	var pp := BuildingFit.params_for_prop(prop, {"walls": walls})
	assert_eq((pp["doors"] as Array).size(), 1)


func test_triangle_budgets() -> void:
	var budgets := {"cottage_timber_thatch": 20000, "tavern_large": 45000, "great_hall": 45000, "watchtower_stone": 30000,
		"palisade_patched": 4000, "bridge_stone": 12000, "well_shingle": 4000, "barn_planks": 25000}
	for rid: String in budgets:
		var n := _node(rid)
		assert_true(n.triangle_count() < int(budgets[rid]), "%s: %d triangles (budget %d)" % [rid, n.triangle_count(), budgets[rid]])
		var far := n.get_node_or_null("Lods/Far") as MeshInstance3D
		if far != null:
			var tris := 0
			for si in far.mesh.get_surface_count():
				tris += far.mesh.surface_get_array_len(si) / 3
			assert_true(tris < 200, "%s far LOD has %d triangles" % [rid, tris])
		n.free()


func test_weather_reaches_every_material() -> void:
	var n := _node("cottage_stone_thatch", {}, 9)
	BuildingMaterials.set_weather(0.6, 0.3)
	var body := n.get_node("Lods/Body") as MeshInstance3D
	for si in body.mesh.get_surface_count():
		var m := body.mesh.surface_get_material(si) as ShaderMaterial
		assert_almost(float(m.get_shader_parameter("wetness")), 0.6, 0.001)
		assert_almost(float(m.get_shader_parameter("snow")), 0.3, 0.001)
	BuildingMaterials.set_weather(0.0, 0.0)
	n.free()
