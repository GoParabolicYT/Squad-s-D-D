extends TestCase
## EnvLibrary (game/env/env_library.gd): catalogs load, unknown or missing kinds give null, a model is picked
## by seed, scaled to its footprint, turned to match it and stands on its measured lowest point (the grounding
## rule); scatters are MultiMeshes grounded per instance; wind kinds get the foliage shader.

const KIND := "test_block_kind"
const SCENE := "res://game/env/demo/test_block.tscn"


func before_each() -> void:
	EnvLibrary.reload()
	EnvLibrary.add_kind(KIND, {"category": "test", "wind": true, "yaw": "none",
		"variants": [{"scene": SCENE, "scale": 1.0, "collision": "box"}]})


func _lowest(root: Node3D) -> float:
	var low := INF
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		var mi := n as MeshInstance3D
		if mi != null and mi.mesh != null:
			var xf := EnvLibrary._rel(mi, root)
			for si in mi.mesh.get_surface_count():
				var verts: PackedVector3Array = mi.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]
				for v: Vector3 in verts:
					low = minf(low, (xf * v).y)
		for c in n.get_children():
			stack.append(c)
	return low


func test_catalogs_load_and_unknown_kinds_are_absent() -> void:
	assert_true(EnvLibrary.kinds().has(KIND))
	assert_false(EnvLibrary.has("no_such_kind"))
	assert_null(EnvLibrary.build("no_such_kind", {}, 1))
	assert_null(EnvLibrary.scatter("no_such_kind", [Vector3.ZERO], {}))


func test_missing_files_mean_not_available() -> void:
	EnvLibrary.add_kind("ghost_kind", {"category": "test", "variants": [{"scene": "res://nowhere/none.glb"}]})
	assert_false(EnvLibrary.has("ghost_kind"))
	assert_null(EnvLibrary.build("ghost_kind", {}, 0))


func test_build_grounds_fits_and_turns_to_the_footprint() -> void:
	assert_true(EnvLibrary.has(KIND))
	var n := EnvLibrary.build(KIND, {"footprint_m": [1.0, 4.0]}, 7)
	assert_not_null(n)
	var low := _lowest(n)
	assert_true(low <= 0.0 and low >= -EnvLibrary.MAX_SINK, "lowest point %f must touch the ground" % low)
	var size: Vector3 = n.get_meta(&"env_size")
	assert_almost(size.x, 1.0, 0.01, "turned to the footprint's long side")
	assert_almost(size.z, 4.0, 0.01)
	assert_almost(size.y, 2.0, 0.01)
	assert_not_null(n.get_node_or_null("Collision"), "box collision")
	n.free()


func test_build_is_stable_per_seed_and_uses_foliage_shader() -> void:
	var a := EnvLibrary.build(KIND, {}, 3)
	var b := EnvLibrary.build(KIND, {}, 3)
	assert_eq(a.get_meta(&"env_variant"), b.get_meta(&"env_variant"))
	var mi: MeshInstance3D = null
	for m: MeshInstance3D in EnvLibrary._meshes(a):
		mi = m
	assert_not_null(mi)
	var mat := mi.get_surface_override_material(0) as ShaderMaterial
	assert_not_null(mat, "wind kinds get the foliage shader")
	assert_eq(mat.shader.resource_path, EnvLibrary.LEAF_SHADER, "a two-sided alpha material is a leaf")
	a.free()
	b.free()


func test_scatter_grounds_every_instance_and_chunks() -> void:
	var pts: Array = []
	for i in 40:
		pts.append(Vector3(float(i) * 1.5, 0.25, 0.0))
	var mmi := EnvLibrary.scatter(KIND, pts, {"seed": 4, "height_m": [1.0, 1.0], "chunk_m": 20.0})
	assert_not_null(mmi)
	var count := EnvLibrary.scatter_count(mmi)
	assert_true(count > 10 and count <= 40, "kept %d of 40 at this tier" % count)
	assert_true(mmi.get_child_count() >= 1, "60 m of points over 20 m chunks makes several MultiMeshes")
	mmi.free()
	# the plan is what the MultiMeshes hold (the headless renderer doesn't keep MultiMesh transforms)
	var plan := EnvLibrary.scatter_plan(KIND, pts, {"seed": 4, "height_m": [1.0, 1.0], "chunk_m": 20.0})
	var meshes: Dictionary = plan["meshes"]
	var groups: Dictionary = plan["groups"]
	for key: String in groups:
		var mesh: Mesh = (meshes[int(key.get_slice("|", 0))] as Dictionary)["mesh"]
		for xf: Transform3D in (groups[key] as Array):
			var low := INF
			for si in mesh.get_surface_count():
				for v: Vector3 in (mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
					low = minf(low, (xf * v).y)
			assert_true(low <= 0.25 and low >= 0.25 - EnvLibrary.MAX_SINK, "instance stands on its point (%f)" % low)


func test_wind_reaches_registered_materials() -> void:
	var m := ShaderMaterial.new()
	EnvLibrary.register_wind_material(m)
	EnvLibrary.set_wind(Vector2(0.0, 2.0), 1.5, 0.5)
	var w: Vector4 = m.get_shader_parameter(&"wind")
	assert_almost(w.y, 1.0, 0.001)
	assert_almost(w.z, 1.5, 0.001)
	EnvLibrary.set_wind(Vector2(0.8, 0.6), 1.0, 1.0)


func test_self_building_scenes_build_from_params_then_ground() -> void:
	EnvLibrary.add_kind("test_self_build", {"category": "test",
		"variants": [{"scene": "res://game/env/demo/test_self_build.tscn"}]})
	var n := EnvLibrary.build("test_self_build", {"height": 5.0}, 1)
	assert_not_null(n)
	var size: Vector3 = n.get_meta(&"env_size")
	assert_almost(size.y, 5.0, 0.01, "built from the params before measuring")
	var low := _lowest(n)
	assert_true(low <= 0.0 and low >= -EnvLibrary.MAX_SINK, "grounded after building (%f)" % low)
	n.free()


func test_patch_kinds_scatter_inside_the_footprint() -> void:
	EnvLibrary.add_kind("test_patch", {"category": "test", "variants": [{"patch": {"kind": KIND, "per_m2": 4, "height_m": [0.5, 0.5]}}]})
	assert_true(EnvLibrary.has("test_patch"))
	var n := EnvLibrary.build("test_patch", {"footprint_m": [2.0, 2.0]}, 9)
	assert_not_null(n)
	var mmi := n.get_child(0) as MultiMeshInstance3D
	assert_not_null(mmi)
	var count := EnvLibrary.scatter_count(mmi)
	assert_true(count >= 10 and count <= 22, "about 4 per square metre over 4 m2: %d" % count)
	n.free()


func test_fit_params_scenes_stay_exactly_as_built() -> void:
	EnvLibrary.add_kind("test_fit_params", {"category": "test", "scale_jitter": 0.2,
		"variants": [{"scene": "res://game/env/demo/test_self_build.tscn", "fit": "params", "footprint_m": [1.0, 1.0]}]})
	var n := EnvLibrary.build("test_fit_params", {"height": 4.0, "footprint_m": [6.0, 3.0]}, 2)
	assert_not_null(n)
	var size: Vector3 = n.get_meta(&"env_size")
	assert_almost(size.x, 2.0, 0.001, "not scaled to the footprint")
	assert_almost(size.y, 4.0, 0.001)
	assert_almost(_lowest(n), 0.25, 0.001, "not re-grounded: the scene placed itself")
	n.free()
