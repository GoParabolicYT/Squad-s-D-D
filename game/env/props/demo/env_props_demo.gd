extends Node3D
## env_props contact sheets and cost: every prop kind in game/env/data/props.json in a row, the table's shape-built
## version first, then each model variant built through EnvLibrary exactly as the table will build it.
##
##   Godot --path <copy> res://game/env/props/demo/env_props_demo.tscn -- --render=<dir> [--kinds=a,b] [--rows=4]
##       saves <dir>/props_<page>_front.jpg (three-quarter view) and props_<page>_side_<kind>.jpg (table height, for
##       daylight under anything floating), then quits
##   ... -- --perf=high|low --render=<dir> [--shapes=1]
##       every model variant at once from a tabletop camera (the shape-built versions too with --shapes=1);
##       prints and saves frame time, draw calls, primitives and memory
## Without arguments it just shows the grid (free camera: none; it is a viewer for screenshots).

const GAP := 0.9
const LABEL_PX := 0.0035

var _rows: Array[Dictionary] = []   # {"kind", "z", "width", "height"}
var _out_dir := ""
var _rows_per_page := 4
var _perf := ""
var _shapes_in_perf := false
var _cam: Camera3D
var _env: Environment
var _sun: DirectionalLight3D


func _ready() -> void:
	var args := _args()
	_out_dir = String(args.get("render", ""))
	_rows_per_page = int(args.get("rows", "4"))
	_perf = String(args.get("perf", ""))
	_shapes_in_perf = String(args.get("shapes", "0")) == "1"
	if _perf == "low":
		EnvLibrary.set_tier("low")
	var only: PackedStringArray = String(args.get("kinds", "")).split(",", false)
	_stage()
	_build(only)
	if _perf != "":
		await _measure()
		get_tree().quit(0)
	elif _out_dir != "":
		await _shoot()
		get_tree().quit(0)


func _args() -> Dictionary:
	var out: Dictionary = {}
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			out[a.substr(2, a.find("=") - 2)] = a.substr(a.find("=") + 1)
	return out


func _stage() -> void:
	DisplayServer.window_set_size(Vector2i(1600, 900))
	var we := WorldEnvironment.new()
	_env = Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.35, 0.45, 0.6)
	sm.sky_horizon_color = Color(0.7, 0.72, 0.75)
	sm.ground_bottom_color = Color(0.2, 0.18, 0.16)
	sm.ground_horizon_color = Color(0.55, 0.52, 0.5)
	sky.sky_material = sm
	_env.background_mode = Environment.BG_SKY
	_env.sky = sky
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_env.ambient_light_energy = 0.8
	_env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	_env.tonemap_mode = Environment.TONE_MAPPER_AGX
	_env.ssao_enabled = true
	_env.glow_enabled = true
	we.environment = _env
	add_child(we)
	_sun = DirectionalLight3D.new()
	_sun.rotation_degrees = Vector3(-48, -35, 0)
	_sun.light_energy = 1.6
	_sun.shadow_enabled = true
	_sun.directional_shadow_max_distance = 60.0
	add_child(_sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(1200, 1200)   # 78 rows run about 300 m deep
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.32, 0.29, 0.25)
	gm.roughness = 0.95
	ground.material_override = gm
	ground.name = "Ground"
	add_child(ground)
	_cam = Camera3D.new()
	_cam.fov = 45.0
	_cam.far = 1500.0
	add_child(_cam)
	_cam.make_current()


func _build(only: PackedStringArray) -> void:
	var kinds := EnvProps.kinds()
	var ids: Array[String] = []
	for k: String in kinds:
		if only.is_empty() or only.has(k):
			ids.append(k)
	ids.sort_custom(func(a: String, b: String) -> bool:
		var ca := String((kinds[a] as Dictionary).get("category", ""))
		var cb := String((kinds[b] as Dictionary).get("category", ""))
		return a < b if ca == cb else ca < cb)
	var z := 0.0
	for k: String in ids:
		var size: Array = PropBuilder.def(k).get("size", [1, 1])
		var fp := Vector2(float(size[0]), float(size[1])) * 1.524
		var vs: Array = (kinds[k] as Dictionary).get("variants", [])
		var row_d := fp.y
		var x := 0.0
		var height := 0.5
		var nodes: Array[Node3D] = []
		if _perf.is_empty() or _shapes_in_perf:
			# the table's shape-built version first, for comparison (a cost run measures the models alone
			# unless --shapes=1)
			var shapes: Node3D = PropBuilder.build(k, {"seed": 1})["node"]
			shapes.position = Vector3(x + fp.x * 0.5, 0, z)
			add_child(shapes)
			nodes.append(shapes)
			nodes.append(_label("%s\n(shapes)" % k, Vector3(x + fp.x * 0.5, 0, z), shapes))
			x += maxf(fp.x, 1.0) + GAP
		for i in vs.size():
			var v: Dictionary = vs[i]
			var n: Node3D = null
			if EnvProps.deps_ok(String(v.get("scene", ""))):
				n = EnvLibrary.build(k, {"footprint_m": fp, "variant": i}, 3)
			if n == null:
				continue
			var es: Vector3 = n.get_meta(&"env_size", Vector3.ONE)
			n.position = Vector3(x + maxf(es.x, fp.x) * 0.5, 0, z)
			add_child(n)
			_lights(n)
			nodes.append(n)
			nodes.append(_label("%s/%s" % [k, String(v.get("id", i))], n.position, n))
			height = maxf(height, es.y)
			row_d = maxf(row_d, es.z)
			x += maxf(maxf(es.x, fp.x), 1.0) + GAP
		for n: Node3D in nodes:   # each row centred on x = 0, so one camera frames every row of a page
			n.position.x -= x * 0.5
		_rows.append({"kind": k, "z": z, "width": x, "height": height, "nodes": nodes})
		z += row_d + GAP * 2.0


## Shows only the given rows (the others would stand in front of the camera).
func _only(rows: Array) -> void:
	for r: Dictionary in _rows:
		var on := rows.has(r)
		for n: Variant in (r["nodes"] as Array):
			(n as Node3D).visible = on


func _label(text: String, at: Vector3, n: Node3D) -> Label3D:
	var top := 0.0
	for c: Node in n.find_children("*", "GeometryInstance3D", true, false):
		var gi := c as GeometryInstance3D
		if gi.is_inside_tree():
			top = maxf(top, (gi.global_transform * gi.get_aabb()).end.y)
	var l := Label3D.new()
	l.text = text
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.pixel_size = LABEL_PX
	l.font_size = 48
	l.outline_size = 12
	l.position = Vector3(at.x, top + 0.35, at.z)
	add_child(l)
	return l


## A warm light and a small glowing bead at every flame, so the fire anchors can be checked by eye.
func _lights(n: Node3D) -> void:
	for f: Vector3 in EnvProps.flames(n):
		var o := OmniLight3D.new()
		o.light_color = Color(1.0, 0.65, 0.35)
		o.omni_range = 3.0
		o.light_energy = 1.4
		o.position = f
		n.add_child(o)
		var bead := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 0.04
		sm.height = 0.08
		bead.mesh = sm
		var m := StandardMaterial3D.new()
		m.emission_enabled = true
		m.emission = Color(1.0, 0.5, 0.15)
		m.emission_energy_multiplier = 4.0
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Color(1.0, 0.6, 0.2)
		bead.material_override = m
		bead.position = f
		bead.set_meta(&"not_solid", true)
		n.add_child(bead)


func _shoot() -> void:
	DirAccess.make_dir_recursive_absolute(_out_dir)
	var page := 0
	var i := 0
	while i < _rows.size():
		var chunk := _rows.slice(i, i + _rows_per_page)
		var z0 := float(chunk[0]["z"])
		var z1 := float(chunk[chunk.size() - 1]["z"])
		var w := 0.0
		var h := 0.0
		for r: Dictionary in chunk:
			w = maxf(w, float(r["width"]))
			h = maxf(h, float(r["height"]))
		var centre := Vector3(0.0, h * 0.25, (z0 + z1) * 0.5)
		# the horizontal field of view at 16:9 and fov 45 is about 73 degrees: distance ~0.68 x the width,
		# measured to the nearest row
		var dist := maxf(w * 0.5 + (z1 - z0) * 0.5, (z1 - z0 + 2.0) * 1.1) + 1.0
		_only(chunk)
		_cam.position = centre + Vector3(0.0, dist * 0.5, dist * 0.87)
		_cam.look_at(centre)
		await _save("%s/props_%02d_front.png" % [_out_dir, page])
		# side views at table height, one row alone: daylight under a prop is a grounding bug
		for r: Dictionary in chunk:
			_only([r])
			var rz := float(r["z"])
			var rw := float(r["width"])
			var rh := float(r["height"])
			var d := maxf(rw * 0.7, rh * 1.4) + 0.8
			_cam.position = Vector3(0.0, 0.3 + rh * 0.12, rz + d)
			_cam.look_at(Vector3(0.0, rh * 0.32, rz))
			await _save("%s/props_%02d_side_%s.png" % [_out_dir, page, String(r["kind"])])
		_only(_rows)
		page += 1
		i += _rows_per_page
	print("RENDERED %d page(s) of %d kinds into %s" % [page, _rows.size(), _out_dir])


func _save(path: String) -> void:
	for _f in 8:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	# contact sheets are 1080p JPG (disk rule 2026-12-06): a 4K PNG page is 5-10 MB
	var img := get_viewport().get_texture().get_image()
	if img.get_width() > 1920:
		img.resize(1920, int(1920.0 * img.get_height() / img.get_width()), Image.INTERPOLATE_LANCZOS)
	img.save_jpg(path.get_basename() + ".jpg", 0.85)


func _measure() -> void:
	# uncapped: the settings autoload caps the frame rate (display/max_fps 60, vsync) at start-up
	await get_tree().process_frame
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var vp := get_viewport()
	if _perf == "low":
		_sun.shadow_enabled = false
		_env.ssao_enabled = false
		_env.glow_enabled = false
		vp.scaling_3d_scale = 0.67
		vp.mesh_lod_threshold = 4.0
		vp.msaa_3d = Viewport.MSAA_DISABLED
	else:
		vp.msaa_3d = Viewport.MSAA_2X
		vp.mesh_lod_threshold = 1.0
	var w := 0.0
	var zmax := 0.0
	for r: Dictionary in _rows:
		w = maxf(w, float(r["width"]))
		zmax = maxf(zmax, float(r["z"]))
	var centre := Vector3(0.0, 0.0, zmax * 0.5)
	# a tabletop camera over the whole set: high and oblique, as the DM sees a busy map
	_cam.position = centre + Vector3(0, maxf(w, zmax) * 0.55, maxf(w, zmax) * 0.45)
	_cam.look_at(centre)
	# warm up by time as well as frames: pipeline compiles and texture streaming finish in the first seconds
	var warm := Time.get_ticks_msec()
	var wf := 0
	while wf < 120 or Time.get_ticks_msec() - warm < 5000:
		await get_tree().process_frame
		wf += 1
	var times: Array[float] = []
	var t0 := Time.get_ticks_usec()
	for _f in 300:
		await get_tree().process_frame
		var t1 := Time.get_ticks_usec()
		times.append(float(t1 - t0) / 1000.0)
		t0 = t1
	times.sort()
	var avg := 0.0
	for t: float in times:
		avg += t
	avg /= float(times.size())
	var res := {
		"tier": _perf, "kinds": _rows.size(), "frame_ms_avg": snappedf(avg, 0.01),
		"frame_ms_p95": snappedf(times[int(times.size() * 0.95)], 0.01), "fps_avg": snappedf(1000.0 / avg, 0.1),
		"frame_ms_median": snappedf(times[times.size() / 2], 0.01),
		"draw_calls": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		"primitives": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		"texture_mem_mb": snappedf(float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)) / 1048576.0, 0.1),
		"video_mem_mb": snappedf(float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED)) / 1048576.0, 0.1),
		"gpu": RenderingServer.get_video_adapter_name(),
		"window": [DisplayServer.window_get_size().x, DisplayServer.window_get_size().y],
	}
	print("PERF ", JSON.stringify(res))
	if _out_dir != "":
		DirAccess.make_dir_recursive_absolute(_out_dir)
		var f := FileAccess.open("%s/perf_%s.json" % [_out_dir, _perf], FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(res, " "))
		await _save("%s/perf_%s.png" % [_out_dir, _perf])
