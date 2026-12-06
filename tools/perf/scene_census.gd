extends SceneTree
## Scene census (stream perf): what a 3D scene is made of, heaviest first: triangles per mesh (MultiMeshes
## count every instance), which of them cast shadows, and the textures its materials use (size, file). Use it
## when the probe's primitive count or VRAM jumps between two runs, to find the mesh or texture set that did it.
## Headless, on a private copy (never the live folder):
##
##   Godot --headless --path <copy> --script res://tools/perf/scene_census.gd -- --cabin [--top=25]
##   Godot --headless --path <copy> --script res://tools/perf/scene_census.gd -- --scene=res://x.tscn [--top=25] [--frames=30]
##
## --cabin builds the main menu's cabin (CabinScene) and waits for it to finish loading (up to 120 s).
## Prints CENSUS {json}: totals, the top meshes (node, mesh file, triangles, instances, shadow), the top
## textures by size, and triangles per mesh file.

const WAIT_S := 120.0

var _top := 25


func _initialize() -> void:
	var opts := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			opts[kv[0]] = kv[1] if kv.size() > 1 else "1"
	_top = int(opts.get("top", "25"))
	_run.call_deferred(opts)


func _run(opts: Dictionary) -> void:
	var root_node: Node = null
	var t0 := Time.get_ticks_msec()
	if opts.has("cabin"):
		var script: GDScript = load("res://ui/theme/cabin/cabin_scene.gd")
		root_node = script.new() as Node
		root.add_child(root_node)
		while not bool(root_node.get("built")) and Time.get_ticks_msec() - t0 < WAIT_S * 1000.0:
			await process_frame
	elif opts.has("scene"):
		var ps := load(String(opts["scene"])) as PackedScene
		if ps != null:
			root_node = ps.instantiate()
			root.add_child(root_node)
			for _i in int(opts.get("frames", "30")):
				await process_frame
	if root_node == null:
		print("CENSUS {\"error\": \"nothing to count\"}")
		quit(1)
		return
	var rows: Array[Dictionary] = []
	var textures := {}
	_walk(root_node, rows, textures)
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["tris"]) > int(b["tris"]))
	var total := 0
	var shadow := 0
	var by_file := {}
	for r: Dictionary in rows:
		total += int(r["tris"])
		if bool(r["shadow"]):
			shadow += int(r["tris"])
		var f := String(r["file"])
		by_file[f] = int(by_file.get(f, 0)) + int(r["tris"])
	var files: Array = by_file.keys()
	files.sort_custom(func(a: Variant, b: Variant) -> bool: return int(by_file[a]) > int(by_file[b]))
	var file_rows: Array = []
	for f: Variant in files.slice(0, _top):
		file_rows.append({"file": f, "tris": by_file[f]})
	var tex_rows: Array = textures.values()
	tex_rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["px"]) > int(b["px"]))
	var tex_mb := 0.0
	for t: Dictionary in tex_rows:
		tex_mb += float(t["est_mb"])
	print("CENSUS ", JSON.stringify({
		"load_s": snappedf((Time.get_ticks_msec() - t0) / 1000.0, 0.1), "meshes": rows.size(),
		"tris_total": total, "tris_casting_shadows": shadow, "textures": tex_rows.size(),
		"texture_est_mb": snappedf(tex_mb, 1.0), "top_meshes": rows.slice(0, _top), "top_files": file_rows,
		"top_textures": tex_rows.slice(0, _top)}, "", false))
	quit(0)


func _walk(n: Node, rows: Array[Dictionary], textures: Dictionary) -> void:
	var gi := n as GeometryInstance3D
	if gi != null and gi.is_visible_in_tree():
		var mesh: Mesh = null
		var count := 1
		var mi := n as MeshInstance3D
		var mmi := n as MultiMeshInstance3D
		if mi != null:
			mesh = mi.mesh
		elif mmi != null and mmi.multimesh != null:
			mesh = mmi.multimesh.mesh
			count = mmi.multimesh.visible_instance_count if mmi.multimesh.visible_instance_count >= 0 else mmi.multimesh.instance_count
		if mesh != null:
			var tris := _tris(mesh) * count
			rows.append({"node": _short_path(n), "file": mesh.resource_path.get_slice("::", 0), "tris": tris,
				"instances": count, "shadow": gi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
				"surfaces": mesh.get_surface_count()})
			for s in mesh.get_surface_count():
				var m: Material = mi.get_active_material(s) if mi != null else mesh.surface_get_material(s)
				_textures_of(m, textures)
		_textures_of(gi.material_override, textures)
	for c in n.get_children():
		_walk(c, rows, textures)


func _tris(mesh: Mesh) -> int:
	var t := 0
	var am := mesh as ArrayMesh
	if am != null:
		for s in am.get_surface_count():
			var idx := am.surface_get_array_index_len(s)
			t += floori((idx if idx > 0 else am.surface_get_array_len(s)) / 3.0)
		return t
	var pm := mesh as PrimitiveMesh
	if pm != null:
		var arrays := pm.get_mesh_arrays()
		if arrays.size() > Mesh.ARRAY_INDEX:
			var ind: Variant = arrays[Mesh.ARRAY_INDEX]
			if ind is PackedInt32Array and (ind as PackedInt32Array).size() > 0:
				return floori((ind as PackedInt32Array).size() / 3.0)
			var v: Variant = arrays[Mesh.ARRAY_VERTEX]
			if v is PackedVector3Array:
				return floori((v as PackedVector3Array).size() / 3.0)
	return t


func _textures_of(m: Material, textures: Dictionary) -> void:
	var bm := m as BaseMaterial3D
	if bm != null:
		for tex: Texture2D in [bm.albedo_texture, bm.normal_texture, bm.orm_texture, bm.roughness_texture,
				bm.metallic_texture, bm.emission_texture, bm.ao_texture, bm.heightmap_texture]:
			_add_tex(tex, textures)
	var sm := m as ShaderMaterial
	if sm != null and sm.shader != null:
		for u: Dictionary in sm.shader.get_shader_uniform_list():
			var v: Variant = sm.get_shader_parameter(StringName(u["name"]))
			if v is Texture2D:
				_add_tex(v as Texture2D, textures)
			elif v is TextureLayered:
				_add_layered(v as TextureLayered, textures)
	if m != null and m.next_pass != null:
		_textures_of(m.next_pass, textures)


func _add_tex(tex: Texture2D, textures: Dictionary) -> void:
	if tex == null or textures.has(tex.get_instance_id()):
		return
	var w := tex.get_width()
	var h := tex.get_height()
	# estimate: 1 byte a pixel (BC7/BC5/BC3) with mipmaps; files imported lossless or uncompressed cost 4x
	textures[tex.get_instance_id()] = {"file": tex.resource_path, "size": "%dx%d" % [w, h], "px": w * h,
		"est_mb": snappedf(w * h * 4.0 / 3.0 / 1048576.0, 0.1)}


## Texture arrays and 3D-like layered textures (terrain layers): size x layers.
func _add_layered(tex: TextureLayered, textures: Dictionary) -> void:
	if tex == null or textures.has(tex.get_instance_id()):
		return
	var w := tex.get_width()
	var h := tex.get_height()
	var n := tex.get_layers()
	textures[tex.get_instance_id()] = {"file": tex.resource_path, "size": "%dx%d x%d layers" % [w, h, n], "px": w * h * n,
		"est_mb": snappedf(w * h * n * 4.0 / 3.0 / 1048576.0, 0.1)}


func _short_path(n: Node) -> String:
	var parts: Array[String] = []
	var cur := n
	while cur != null and cur != root and parts.size() < 4:
		parts.push_front(String(cur.name))
		cur = cur.get_parent()
	return "/".join(parts)
