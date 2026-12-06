extends Node
## Tool run (headless) for the env_props build: measures model scenes exactly (every vertex, through every
## node transform), so the catalog builder can centre, turn, scale and ground each variant by numbers, not
## by eye (docs/data/grounding_rules.json). Also counts triangles, surfaces and textures for the cost table.
##
##   Godot --headless --path <copy> res://game/env/props/demo/env_props_measure.tscn
##   env MEASURE_LIST  a text file with one res:// scene path per line
##   env MEASURE_OUT   where to write the JSON result (an OS path)


func _ready() -> void:
	var list_path := OS.get_environment("MEASURE_LIST")
	var out_path := OS.get_environment("MEASURE_OUT")
	var result: Dictionary = {}
	if list_path.is_empty() or out_path.is_empty():
		print("MEASURE: set MEASURE_LIST and MEASURE_OUT")
		get_tree().quit(2)
		return
	for line: String in FileAccess.get_file_as_string(list_path).split("\n"):
		var path := line.strip_edges()
		if path.is_empty():
			continue
		result[path] = _measure(path)
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(result, " "))
		f.close()
	print("MEASURE done: %d scene(s)" % result.size())
	get_tree().quit(0)


func _measure(path: String) -> Dictionary:
	if not ResourceLoader.exists(path):
		return {"error": "missing"}
	var ps := load(path) as PackedScene
	if ps == null:
		return {"error": "not a scene"}
	var root := ps.instantiate() as Node3D
	if root == null:
		return {"error": "not 3D"}
	var lo := Vector3(INF, INF, INF)
	var hi := Vector3(-INF, -INF, -INF)
	var tris := 0
	var surfaces := 0
	var meshes: Array = []
	var textures: Dictionary = {}
	var stack: Array[Array] = [[root, Transform3D.IDENTITY]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var n: Node = item[0]
		var xf: Transform3D = item[1]
		for c: Node in n.get_children():
			var c3 := c as Node3D
			if c3 == null:
				continue
			var cx := xf * c3.transform
			var mi := c3 as MeshInstance3D
			if mi != null and mi.mesh != null and mi.visible:
				var mlo := Vector3(INF, INF, INF)
				var mhi := Vector3(-INF, -INF, -INF)
				var mats: Array = []
				for s in mi.mesh.get_surface_count():
					surfaces += 1
					var arrays := mi.mesh.surface_get_arrays(s)
					var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
					var idx_v: Variant = arrays[Mesh.ARRAY_INDEX]   # null for a mesh without an index buffer
					var idx: PackedInt32Array = idx_v if idx_v is PackedInt32Array else PackedInt32Array()
					tris += floori(float(idx.size() if idx.size() > 0 else verts.size()) / 3.0)
					for p: Vector3 in verts:
						var w := cx * p
						mlo = mlo.min(w)
						mhi = mhi.max(w)
					var m := mi.get_active_material(s)
					mats.append(m.resource_name if m != null else "")
					var bm := m as BaseMaterial3D
					if bm != null:
						for t: Texture2D in [bm.albedo_texture, bm.normal_texture, bm.roughness_texture, bm.metallic_texture, bm.ao_texture]:
							if t != null:
								textures[t.resource_path if not t.resource_path.is_empty() else str(t.get_rid())] = [t.get_width(), t.get_height()]
				if not mi.has_meta(&"not_solid"):
					lo = lo.min(mlo)
					hi = hi.max(mhi)
				meshes.append({"name": String(mi.name), "path": String(root.get_path_to(mi)) if mi.is_inside_tree() else _rel(root, mi),
					"lo": _a(mlo), "hi": _a(mhi), "materials": mats})
			stack.append([c3, cx])
	root.free()
	if not is_finite(lo.x):
		return {"error": "no meshes"}
	return {"lo": _a(lo), "hi": _a(hi), "size": _a(hi - lo), "tris": tris, "surfaces": surfaces, "meshes": meshes,
		"textures": textures}


func _rel(root: Node, n: Node) -> String:
	var parts: PackedStringArray = []
	var c := n
	while c != null and c != root:
		parts.insert(0, String(c.name))
		c = c.get_parent()
	return "/".join(parts)


func _a(v: Vector3) -> Array:
	return [snappedf(v.x, 0.0001), snappedf(v.y, 0.0001), snappedf(v.z, 0.0001)]
