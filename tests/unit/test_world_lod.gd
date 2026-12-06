extends TestCase
## The overland's level-of-detail rules (world/scripts): far trees get a whole-cell batch (HLOD) that holds
## exactly the sub-cell pieces' trees, far terrain levels draw a coarser grid, and meadow grass has a far LOD
## that takes over where the near one ends, with no gap. Skipped without the world folder.

const SCRIPTS := "res://world/scripts/"

static var _world: Variant = null


func has_world() -> bool:
	return ResourceLoader.exists(SCRIPTS + "world_data.gd") and FileAccess.file_exists("res://world/iknoxia.json")


func cls(file: String) -> Variant:
	return load(SCRIPTS + file + ".gd")


func world() -> Variant:
	if _world == null:
		_world = cls("world_data").new()
		_world.load_world()
	return _world


func constant(file: String, name: String) -> Variant:
	return (cls(file) as GDScript).get_script_constant_map()[name]


func test_a_cells_far_trees_merge_into_one_batch_with_the_same_trees() -> void:
	if not has_world():
		return
	var w: Variant = world()
	var cb: Variant = cls("world_cell_builder")
	var styles: Dictionary = cb.parse_styles(w)
	# a wooded cell: try a few around the first public site until one has far trees
	var s: Dictionary = (w.sites as Array)[0]
	var r: Dictionary = {}
	var merged: Dictionary = {}
	for k: int in 12:
		r = cb.build(w, styles, floori((float(s["x"]) + 900.0 * k) / 512.0), floori((float(s["z"]) + 700.0) / 512.0))
		merged = cb.merge_subcells(r["batches"], constant("world_cell_builder", "HLOD_KINDS"), 512.0, 128.0)
		if not merged.is_empty():
			break
	assert_false(merged.is_empty(), "a cell with far trees")
	for kind: String in merged:
		var expect: Array[Vector3] = []
		for key: String in r["batches"]:
			if key.get_slice("#", 0) != kind:
				continue
			var off: Vector3 = cb.sub_offset(key, 512.0, 128.0)
			var buf: PackedFloat32Array = r["batches"][key]
			for i: int in range(0, buf.size(), 16):
				expect.append(Vector3(buf[i + 3] + off.x, buf[i + 7], buf[i + 11] + off.z))
		var got: PackedFloat32Array = merged[kind]
		assert_eq(floori(got.size() / 16.0), expect.size(), "%s: every far tree once" % kind)
		for i: int in mini(expect.size(), 200):
			var p := Vector3(got[i * 16 + 3], got[i * 16 + 7], got[i * 16 + 11])
			assert_true(p.distance_to(expect[i]) < 0.01, "%s tree %d stays where it stood" % [kind, i])
			assert_true(absf(p.x) <= 256.5 and absf(p.z) <= 256.5, "relative to the cell centre")


func test_far_terrain_levels_draw_a_coarser_grid() -> void:
	if not has_world():
		return
	var terrain: Node3D = cls("world_terrain").new()
	terrain.set("level_grids", PackedInt32Array([48, 48, 48, 32, 24]))
	assert_eq(int(terrain.call("grid_for", 0)), 48)
	assert_eq(int(terrain.call("grid_for", 3)), 32)
	assert_eq(int(terrain.call("grid_for", 9)), 24, "every level above the list uses its last entry")
	var fine: ArrayMesh = cls("world_terrain").call("build_grid_mesh", 48)
	var coarse: ArrayMesh = cls("world_terrain").call("build_grid_mesh", 24)
	assert_true(coarse.surface_get_array_index_len(0) * 3 < fine.surface_get_array_index_len(0), "about a quarter of the triangles")
	terrain.free()


func test_meadow_grass_hands_over_to_its_far_lod_without_a_gap() -> void:
	if not has_world():
		return
	var kinds: Dictionary = constant("world_sites", "SITE_KINDS")
	var near: Array = (kinds["tall_grass"] as Dictionary)["range"]
	var far: Array = (kinds["tall_grass_far"] as Dictionary)["range"]
	assert_eq(float(near[0]), 0.0)
	assert_true(float(far[0]) < float(near[1]), "the far LOD starts before the near one ends")
	assert_false(bool((kinds["tall_grass"] as Dictionary)["shadow"]), "grass casts no sun shadows")
	assert_true("tall_grass_far" in (constant("world_sites", "MESH_KINDS") as Array))


func test_a_terrain_nodes_tight_bounds_hold_its_ground() -> void:
	if not has_world():
		return
	var w: Variant = world()
	var terrain: Node3D = cls("world_terrain").new()
	terrain.set("data", w)
	terrain.call("measure_detail")
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var checked := 0
	# nodes of each tight level around the first few public sites (hills, coasts and plains)
	for s: Variant in (w.sites as Array).slice(0, 6):
		for level: int in 6:
			var size := 128.0 * float(1 << level)
			var key := Vector3i(level, floori(float((s as Dictionary)["x"]) / size), floori(float((s as Dictionary)["z"]) / size))
			var b: AABB = terrain.call("node_bounds", key)
			assert_true(b.size.y < 3000.0, "a small node's bounds are tight (%.0f m tall)" % b.size.y)
			for i: int in 40:
				var x := key.y * size + rng.randf() * size
				var z := key.z * size + rng.randf() * size
				var h: float = w.height_at(x, z)
				assert_true(h >= b.position.y and h <= b.end.y, "the ground at %.0f, %.0f (%.1f m) is inside its node's bounds" % [x, z, h])
				checked += 1
	assert_true(checked > 500)
	terrain.free()

