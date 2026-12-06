extends SceneTree
## Runtime glTF cost (stream perf): what a campaign model costs when it is read at run time with GLTFDocument,
## the way CampaignAssets and ModelShare read it (the DM's exported build, and every player's PC, which only
## ever gets campaign models over the network), against the imported, VRAM-compressed copy a development PC
## loads. Headless, on a private copy:
##
##   Godot --headless --path <copy> --script res://tools/perf/gltf_tex_bench.gd -- [--models=5] [--first=1]
##   ... -- --async [--models=5]   (run it WITHOUT --headless for real GPU uploads) sync vs worker reads
##
## Per model: the read time on the calling thread (append_from_buffer + generate_scene, textures embedded
## uncompressed as CampaignAssets does), the textures (size, format, mipmaps), the bytes they take on the GPU
## as read (RGB8 is kept as RGBA8), with mipmaps added, and VRAM-compressed (BC1 colour without alpha, BC3/BC7 with alpha, BC5
## normals; mipmaps on) for comparison; and the time generate_mipmaps() takes for them, which is all a
## release build can do at run time (export templates have no BC/ETC2/ASTC compressor). Prints GLTFTEX {json}.

const MIP := 4.0 / 3.0


func _initialize() -> void:
	var opts := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			opts[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var want := int(opts.get("models", "5"))
	var first := int(opts.get("first", "1"))
	if opts.has("async"):
		_async_compare.call_deferred(want, first)
		return
	var models: Array = []
	var tot := {"read_ms": 0.0, "as_read_mb": 0.0, "with_mips_mb": 0.0, "compressed_mb": 0.0, "mipmap_ms": 0.0, "textures": 0}
	for i in range(first, 40):
		if models.size() >= want:
			break
		var path := "res://campaign/monsters/monster_%02d/monster_%02d.glb" % [i, i]
		if not FileAccess.file_exists(path):
			continue
		var row := _measure(path, "monster_%02d" % i)
		models.append(row)
		for k: String in ["read_ms", "as_read_mb", "with_mips_mb", "compressed_mb", "mipmap_ms"]:
			tot[k] = float(tot[k]) + float(row[k])
		tot["textures"] = int(tot["textures"]) + int(row["textures"])
	for k: String in ["read_ms", "as_read_mb", "with_mips_mb", "compressed_mb", "mipmap_ms"]:
		tot[k] = snappedf(float(tot[k]), 0.1)
	print("GLTFTEX ", JSON.stringify({"models": models, "total": tot, "threads": OS.get_processor_count()}, "", false))
	quit(0)


## --async: CampaignAssets as the game uses it. Per model: the synchronous scene_from_glb() (one frozen frame),
## then scene_from_glb_async() with frames running meanwhile (the longest frame while the worker decodes) and
## scene_async_take() (packing, on the main thread). Prints GLTFASYNC {json}.
func _async_compare(want: int, first: int) -> void:
	var rows: Array = []
	for i in range(first, 40):
		if rows.size() >= want:
			break
		var path := "res://campaign/monsters/monster_%02d/monster_%02d.glb" % [i, i]
		if not FileAccess.file_exists(path):
			continue
		var bytes := FileAccess.get_file_as_bytes(path)
		var t0 := Time.get_ticks_usec()
		var sync_scene := CampaignAssets.scene_from_glb(bytes)
		var sync_ms := (Time.get_ticks_usec() - t0) / 1000.0
		var t1 := Time.get_ticks_usec()
		CampaignAssets.scene_from_glb_async("m%d" % i, bytes)
		var worst := 0.0
		var last := Time.get_ticks_usec()
		var frames := 0
		while not CampaignAssets.scene_async_ready("m%d" % i):
			await process_frame
			var now := Time.get_ticks_usec()
			worst = maxf(worst, (now - last) / 1000.0)
			last = now
			frames += 1
		var t2 := Time.get_ticks_usec()
		var scene := CampaignAssets.scene_async_take("m%d" % i)
		var take_ms := (Time.get_ticks_usec() - t2) / 1000.0
		rows.append({"model": "monster_%02d" % i, "sync_ms": snappedf(sync_ms, 0.1), "async_total_ms": snappedf((Time.get_ticks_usec() - t1) / 1000.0, 0.1),
			"async_worst_frame_ms": snappedf(worst, 0.1), "frames": frames, "take_pack_ms": snappedf(take_ms, 0.1),
			"ok": sync_scene != null and scene != null})
	print("GLTFASYNC ", JSON.stringify(rows, "", false))
	quit(0)


func _measure(path: String, label: String) -> Dictionary:
	var bytes := FileAccess.get_file_as_bytes(path)
	var t0 := Time.get_ticks_usec()
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image = GLTFState.HANDLE_BINARY_EMBED_AS_UNCOMPRESSED
	var err := doc.append_from_buffer(bytes, "", state)
	var t1 := Time.get_ticks_usec()
	var root: Node = doc.generate_scene(state) if err == OK else null
	var t2 := Time.get_ticks_usec()
	var row := {"model": label, "file_mb": snappedf(bytes.size() / 1048576.0, 0.1), "err": err,
		"parse_ms": snappedf((t1 - t0) / 1000.0, 0.1), "scene_ms": snappedf((t2 - t1) / 1000.0, 0.1),
		"read_ms": snappedf((t2 - t0) / 1000.0, 0.1)}
	var texs := {}
	var roles := {}
	if root != null:
		_collect(root, texs, roles)
		root.free()
	var as_read := 0.0
	var with_mips := 0.0
	var compressed := 0.0
	var mip_ms := 0.0
	var sizes: Array[String] = []
	for id: int in texs:
		var tex: Texture2D = texs[id]
		var img := tex.get_image()
		if img == null:
			continue
		var w := img.get_width()
		var h := img.get_height()
		var px := float(w * h)
		# the GPU keeps RGB8 as RGBA8 (Vulkan), so 4 bytes a pixel either way
		var gpu := float(img.get_data_size()) if img.is_compressed() else px * 4.0
		as_read += gpu * (MIP if img.has_mipmaps() else 1.0)
		with_mips += gpu * MIP
		var role := String(roles.get(id, "color"))
		var bc := 1.0 if role == "normal" or img.detect_alpha() != Image.ALPHA_NONE else 0.5
		compressed += px * bc * MIP
		sizes.append("%s %dx%d %s%s" % [role, w, h, img.get_format(), " mips" if img.has_mipmaps() else ""])
		var c := img.duplicate() as Image
		var tm := Time.get_ticks_usec()
		if not c.has_mipmaps():
			c.generate_mipmaps(role == "normal")
		mip_ms += (Time.get_ticks_usec() - tm) / 1000.0
	row["textures"] = texs.size()
	row["sizes"] = sizes
	row["as_read_mb"] = snappedf(as_read / 1048576.0, 0.1)
	row["with_mips_mb"] = snappedf(with_mips / 1048576.0, 0.1)
	row["compressed_mb"] = snappedf(compressed / 1048576.0, 0.1)
	row["mipmap_ms"] = snappedf(mip_ms, 0.1)
	return row


func _collect(n: Node, texs: Dictionary, roles: Dictionary) -> void:
	var mi := n as MeshInstance3D
	if mi != null and mi.mesh != null:
		for s in mi.mesh.get_surface_count():
			var m := mi.get_surface_override_material(s)
			if m == null:
				m = mi.mesh.surface_get_material(s)
			var bm := m as BaseMaterial3D
			if bm == null:
				continue
			for pair: Array in [["color", bm.albedo_texture], ["normal", bm.normal_texture], ["orm", bm.orm_texture],
					["rough", bm.roughness_texture], ["metal", bm.metallic_texture], ["emission", bm.emission_texture],
					["ao", bm.ao_texture]]:
				var t := pair[1] as Texture2D
				if t != null and not texs.has(t.get_instance_id()):
					texs[t.get_instance_id()] = t
					roles[t.get_instance_id()] = pair[0]
	for c in n.get_children():
		_collect(c, texs, roles)
