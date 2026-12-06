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
		var t := String(r.get("type", ""))
		assert_true(n.height > 0.3 or t == "stairs_down", "%s has no height" % rid)
		var b := _bounds(n)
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
	assert_true(n.find_children("*", "GPUParticles3D", true, false).size() >= 1, "a lived-in cottage smokes")
	n.free()
	var looted := _node("cottage_looted", {}, 5)
	assert_eq(looted.find_children("*", "GPUParticles3D", true, false).size(), 0, "an abandoned cottage doesn't smoke")
	tree.root.add_child(looted)
	looted.set_lit(1.0)
	assert_almost(float((looted.get_node("Lods/Body") as MeshInstance3D).get_instance_shader_parameter("lit")), 0.0, 0.001,
		"a looted cottage's windows stay dark")
	looted.free()
	var empty := _node("cottage_timber_thatch", {"lived_in": false}, 5)
	assert_eq(empty.find_children("*", "GPUParticles3D", true, false).size(), 0, "lived_in false: no smoke")
	empty.free()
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
	# A tavern's door lantern lights up with set_lit and is dark by day.
	var tav := _node("tavern_large", {}, 2)
	tree.root.add_child(tav)
	var lamps := tav.find_children("*", "OmniLight3D", true, false)
	assert_eq(lamps.size(), 1, "the tavern should have one door lantern")
	if lamps.size() == 1:
		var lamp := lamps[0] as OmniLight3D
		assert_false(lamp.visible)
		tav.set_lit(1.0)
		assert_true(lamp.visible and lamp.light_energy > 1.0)
	tav.queue_free()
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
	assert_almost(float((doors[0] as Dictionary)["at"]), 0.0, 0.001)
	assert_almost(float((doors[0] as Dictionary)["open"]), 1.0, 0.001)
	var wins: Array = p["windows"]
	assert_eq(String((wins[0] as Dictionary)["side"]), "e")
	# The window's middle is at y 15.5, one cell north of the middle (16.5): toward -z, so +1.524 along the east side.
	assert_almost(float((wins[0] as Dictionary)["at"]), 1.524, 0.001)
	assert_eq(BuildingFit.suggest_kind(rects[0], p), "cottage")
	var prop := {"def": "cottage", "x": 9.5, "y": 16.5, "size": [7, 7]}
	var pp := BuildingFit.params_for_prop(prop, {"walls": walls})
	assert_eq((pp["doors"] as Array).size(), 1)


func test_buildings_list_entries_become_params_and_kinds() -> void:
	var home := {"footprint": [48, 1, 54, 6], "doors": [{"side": "s", "along": 2.5, "width_cells": 1, "id": "d1", "locked": true, "open": false}],
		"windows": [{"side": "n", "along": 1.5, "width_cells": 1}], "name": "Private home", "interior": null, "walk_in": false}
	var p := BuildingFit.params_for_entry(home)
	assert_almost(float((p["footprint_m"] as Array)[0]), 9.144, 0.001)
	assert_almost(float((p["footprint_m"] as Array)[1]), 7.62, 0.001)
	var d: Dictionary = (p["doors"] as Array)[0]
	# Door middle at x 50.5, the footprint's middle at 51: half a cell west on the south side.
	assert_almost(float(d["at"]), -0.762, 0.001)
	assert_almost(float(d["open"]), 0.0, 0.001)
	assert_eq(String(p["interior"]), "dark")
	var w: Dictionary = (p["windows"] as Array)[0]
	assert_almost(float(w["at"]), 2.286, 0.001)   # x 49.5 on the north side: 1.5 cells west of the middle, +x from outside
	assert_eq(BuildingFit.centre_cells(home), Vector2(51, 3.5))
	assert_eq(BuildingFit.kind_for_entry(home), "cottage")
	var barn := {"footprint": [50, 42, 60, 50], "doors": [{"side": "w", "along": 4.0, "width_cells": 2, "id": "b", "open": true}],
		"name": "Barn", "interior": null, "walk_in": true}
	var bp := BuildingFit.params_for_entry(barn)
	assert_eq(String(bp["interior"]), "none")
	assert_true(bool(((bp["doors"] as Array)[0] as Dictionary)["double"]))
	assert_almost(float(((bp["doors"] as Array)[0] as Dictionary)["open"]), 1.0, 0.001)
	assert_eq(BuildingFit.kind_for_entry(barn), "barn")
	assert_eq(BuildingFit.kind_for_entry({"footprint": [0, 0, 5, 5], "interior": {"kind": "tower", "floors": ["ground", "upper", "top"]}}), "watchtower")
	var tav := {"footprint": [0, 0, 12, 8], "interior": {"kind": "tavern", "floors": ["ground", "cellar", "upstairs"]}, "doors": []}
	assert_eq(BuildingFit.kind_for_entry(tav), "tavern")
	assert_eq(int(BuildingFit.params_for_entry(tav).get("floors", 1)), 2)
	# Every entry builds through its kind with the list's footprint and door.
	var n := BuildingCatalog.build(BuildingFit.kind_for_entry(home), p, 3) as BuildingNode
	assert_true(n != null)
	if n != null:
		assert_almost(n.footprint.x, 9.144, 0.01)
		assert_has(n.door_ids(), "d1")
		n.free()
	# Through EnvLibrary (the table's path) the building is found again for cutaway, lights and doors.
	var wrapped := EnvLibrary.build("cottage", p, 3)
	assert_true(wrapped != null, "EnvLibrary doesn't build the cottage kind")
	if wrapped != null:
		var inner := BuildingFit.building_in(wrapped)
		assert_true(inner != null and inner.door_ids().has("d1"))
		wrapped.free()
	var fence := BuildingFit.palisade_pieces({"lines": [[[0, 0], [0, 6]]]}, 1.524, "", Vector2(INF, INF), 6.0, "fence")
	assert_eq(fence.size(), 2)
	assert_eq(String((fence[0] as Dictionary)["kind"]), "fence")


func test_named_kinds_fireplaces_and_structures() -> void:
	var e := {"footprint": [0, 0, 7, 7], "env_kind": "cottage_looted", "chimney_side": "w", "ground_h": 3.2, "walk_in": true,
		"doors": [{"side": "s", "along": 3.5, "width_cells": 1, "id": "d"}]}
	assert_eq(BuildingFit.kind_for_entry(e), "cottage_looted")
	assert_eq(BuildingFit.kind_for_entry({"footprint": [0, 0, 7, 7], "env_kind": "no_such_kind"}), "cottage")
	var p := BuildingFit.params_for_entry(e)
	assert_eq(String(p["chimney_side"]), "w")
	assert_almost(float(p["ground_h"]), 3.2, 0.001)
	var n := BuildingCatalog.build("cottage_looted", p, 4) as BuildingNode
	assert_true(n != null and n.get_node_or_null("Collision") == null, "a walk-in shell has no solid box")
	if n != null:
		n.free()
	var st := {"bridges": [{"a": [40, 31], "b": [40, 36], "width_cells": 4}],
		"docks": [{"footprint": [16, 36, 25, 37], "water_side": "n"}],
		"fences": {"lines": [{"a": [26, 11], "b": [28, 11], "kind": "fence", "label": "Garden fence"},
			{"a": [38.15, 32], "b": [38.15, 34], "kind": "fence", "label": "Bridge rail"}]},
		"walls": {"lines": [{"a": [13, 1], "b": [13, 3], "kind": "ruin_wall", "label": "Low dry-stone wall"}]}}
	var pieces := BuildingFit.structure_pieces(st)
	var kinds: Array[String] = []
	for pc: Dictionary in pieces:
		kinds.append(String(pc["kind"]))
	var want: Array[String] = ["bridge_stone", "dock", "fence", "stone_wall_low"]
	assert_eq(kinds, want, "the bridge rail on the deck is dropped")
	var bridge: Dictionary = pieces[0]
	assert_almost(float(bridge["rot_deg"]), 0.0, 0.01)   # spans along +z (south)
	assert_almost(float((bridge["params"] as Dictionary)["width"]), 6.096, 0.001)
	var dock: Dictionary = pieces[1]
	assert_almost(float(dock["rot_deg"]), 90.0, 0.01)
	assert_almost(float((dock["params"] as Dictionary)["length"]), 13.716, 0.001)
	for pc: Dictionary in pieces:
		var b := BuildingCatalog.build(String(pc["kind"]), pc["params"], int(pc["seed"]))
		assert_true(b != null, "%s didn't build" % pc["kind"])
		if b != null:
			b.free()


func test_palisade_lines_and_gates_become_pieces() -> void:
	var pal := {"lines": [[[11, 0], [11, 19]], [[11, 23], [11, 31]]], "gates": [{"id": "west_gate", "a": [11, 19], "b": [11, 23], "open": true}]}
	var pieces := BuildingFit.palisade_pieces(pal, 1.524, "palisade_gate", Vector2(40, 15))
	var gate: Dictionary = pieces[0]
	assert_eq(String(gate["kind"]), "palisade_gate")
	assert_eq(gate["centre_cells"], Vector2(11, 21))
	assert_almost(float((gate["params"] as Dictionary)["opening"]), 6.096, 0.001)
	# The gate's outside faces west, away from the village to the east.
	var yaw := deg_to_rad(float(gate["rot_deg"]))
	assert_true(sin(yaw) < -0.99, "the gate should face west, faces (%.2f, %.2f)" % [sin(yaw), cos(yaw)])
	var total := 0.0
	for pc: Dictionary in pieces.slice(1):
		assert_eq(String(pc["kind"]), "palisade")
		total += float((pc["params"] as Dictionary)["length"])
		assert_true(float((pc["params"] as Dictionary)["length"]) <= 12.0)
	# 27 cells of wall less the room for the two gate posts.
	assert_almost(total, 27.0 * 1.524 - 2.0 * 0.62, 0.01)
	var g := BuildingCatalog.build("palisade_gate", gate["params"], 0) as BuildingNode
	assert_true(g != null and g.triangle_count() > 100)
	if g != null:
		g.free()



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
