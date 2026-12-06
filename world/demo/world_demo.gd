extends Node3D
## Demo of the streamed overland world.
##
## WASD moves the party banner (Shift: fast), right-drag orbits, wheel zooms (3 m to 1500 km), M flies to
## the overview and back, 1-9 jump to places, C loads content around the camera too (DM scouting), F3 shows
## the debug overlay, Tab the 2D atlas. `-- --render <absolute folder>` renders world/data/demo_shots.json and
## quits. `-- --dm` is the DM view: hidden places and story routes from campaign/iknoxia_secrets.json, when the
## file exists (dashed on the atlas and from the air, trodden paths near the party).

const SHOTS_JSON := "res://world/data/demo_shots.json"

var streamer: WorldStreamer
var atmosphere: WorldAtmosphere
var data: WorldData
var cam: Camera3D
var marker: Node3D
var overlay: Label
var help: Label
var atlas: WorldAtlasView
var party_x := 0.0
var party_z := 0.0
var yaw := 0.0
var pitch := -0.35
var dist := 40.0
var dist_target := 40.0
var overview := 0.0  # 0 = following the party, 1 = map overview
var overview_target := 0.0
var _saved_dist := 40.0
var _dragging := false
var _jumps: Array[String] = []
var _render_dir := ""
var _dm := false
var _frame_ms := PackedFloat64Array()
var _overview_lock := false


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i] == "--render" and i + 1 < args.size():
			_render_dir = args[i + 1]
		if args[i] == "--dm":
			_dm = true
	if OS.get_cmdline_args().has("--dm"):
		_dm = true
	if _dm and _render_dir != "":
		# screenshots are for checking the public world; the DM view is never captured
		print("world_demo: --render is not available in the DM view")
		get_tree().quit(1)
		return
	if _render_dir != "":
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(1920, 1080)
	atmosphere = WorldAtmosphere.new()
	add_child(atmosphere)
	atmosphere.build()
	streamer = WorldStreamer.new()
	streamer.name = "World"
	add_child(streamer)
	if not streamer.setup(null, _dm):
		return
	data = streamer.data
	cam = Camera3D.new()
	cam.name = "Camera"
	add_child(cam)
	cam.current = true
	var attrs := CameraAttributesPractical.new()
	attrs.auto_exposure_enabled = false
	cam.attributes = attrs
	streamer.set_camera(cam)
	marker = _build_marker()
	add_child(marker)
	streamer.track(marker)
	for j: Variant in data.site_doc.get("demo_jumps", []):
		_jumps.append(String(j))
	_build_ui()
	var start := data.site("meadowbrook")
	_place_party(float(start.get("x", 250.0 * data.m_per_px)) + 260.0, float(start.get("z", 455.0 * data.m_per_px)) + 330.0)
	streamer.recentre(party_x, party_z)
	if _render_dir != "":
		_render_all.call_deferred()


func _place_party(x: float, z: float) -> void:
	party_x = clampf(x, 0.0, data.width_m)
	party_z = clampf(z, 0.0, data.depth_m)
	streamer.set_focus("party", party_x, party_z)


# ------------------------------------------------------------------------------------------------ marker

## The party: a little banner on a bronze base, like a miniature on the table.
func _build_marker() -> Node3D:
	var root := Node3D.new()
	root.name = "PartyBanner"
	var bronze := StandardMaterial3D.new()
	bronze.albedo_color = Color(0.55, 0.38, 0.18)
	bronze.metallic = 0.85
	bronze.roughness = 0.35
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.3, 0.19, 0.1)
	wood.roughness = 0.8
	var base := CylinderMesh.new()
	base.top_radius = 0.42
	base.bottom_radius = 0.48
	base.height = 0.1
	base.radial_segments = 24
	var b := MeshInstance3D.new()
	b.mesh = base
	b.material_override = bronze
	b.position = Vector3(0, 0.05, 0)
	root.add_child(b)
	var pole := CylinderMesh.new()
	pole.top_radius = 0.025
	pole.bottom_radius = 0.035
	pole.height = 2.3
	pole.radial_segments = 8
	var p := MeshInstance3D.new()
	p.mesh = pole
	p.material_override = wood
	p.position = Vector3(0, 1.2, 0)
	root.add_child(p)
	var knob := SphereMesh.new()
	knob.radius = 0.07
	knob.height = 0.14
	var k := MeshInstance3D.new()
	k.mesh = knob
	k.material_override = bronze
	k.position = Vector3(0, 2.38, 0)
	root.add_child(k)
	var flag := QuadMesh.new()
	flag.size = Vector2(0.95, 0.6)
	flag.center_offset = Vector3(0.475, 0, 0)
	flag.subdivide_width = 8
	flag.subdivide_depth = 2
	var fm := ShaderMaterial.new()
	fm.shader = load("res://world/shaders/flag.gdshader") as Shader
	fm.set_shader_parameter("cloth", Color(0.55, 0.08, 0.1))
	var f := MeshInstance3D.new()
	f.mesh = flag
	f.material_override = fm
	f.position = Vector3(0.03, 1.95, 0)
	root.add_child(f)
	var ring := TorusMesh.new()
	ring.inner_radius = 0.55
	ring.outer_radius = 0.62
	ring.rings = 32
	var glow := StandardMaterial3D.new()
	glow.albedo_color = Color(1.0, 0.85, 0.4)
	glow.emission_enabled = true
	glow.emission = Color(1.0, 0.75, 0.3)
	glow.emission_energy_multiplier = 1.5
	var r := MeshInstance3D.new()
	r.mesh = ring
	r.material_override = glow
	r.scale = Vector3(1, 0.2, 1)
	r.position = Vector3(0, 0.03, 0)
	r.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(r)
	return root


# ------------------------------------------------------------------------------------------------ UI

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	overlay = Label.new()
	overlay.position = Vector2(16, 12)
	overlay.add_theme_color_override("font_color", Color(1, 0.96, 0.86))
	overlay.add_theme_color_override("font_outline_color", Color(0.05, 0.04, 0.08))
	overlay.add_theme_constant_override("outline_size", 6)
	overlay.add_theme_font_size_override("font_size", 15)
	overlay.visible = false
	layer.add_child(overlay)
	help = Label.new()
	help.text = "WASD move (Shift fast) - right-drag orbit - wheel zoom - M overview - Tab atlas - 1-9 places - C scout - F3 debug"
	help.add_theme_color_override("font_color", Color(1, 0.96, 0.86, 0.85))
	help.add_theme_color_override("font_outline_color", Color(0.05, 0.04, 0.08))
	help.add_theme_constant_override("outline_size", 5)
	help.add_theme_font_size_override("font_size", 14)
	help.anchor_top = 1.0
	help.anchor_bottom = 1.0
	help.position = Vector2(16, -30)
	layer.add_child(help)
	help.visible = _render_dir == ""
	atlas = WorldAtlasView.new()
	atlas.set_anchors_preset(Control.PRESET_FULL_RECT)
	atlas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	atlas.visible = false
	layer.add_child(atlas)
	atlas.setup(data, streamer.secrets, _dm)


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_dragging = mb.pressed
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			dist_target = maxf(_min_dist(), dist_target / 1.18)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			dist_target = minf(_max_dist(), dist_target * 1.18)
	elif e is InputEventMouseMotion and _dragging:
		var mm := e as InputEventMouseMotion
		yaw -= mm.relative.x * 0.005
		pitch = clampf(pitch - mm.relative.y * 0.004, -1.5, 0.35)
	elif e is InputEventKey and (e as InputEventKey).pressed and not (e as InputEventKey).echo:
		var k := e as InputEventKey
		match k.keycode:
			KEY_F3:
				overlay.visible = not overlay.visible
			KEY_M:
				_toggle_overview()
			KEY_C:
				streamer.scout_camera = not streamer.scout_camera
			KEY_TAB:
				atlas.visible = not atlas.visible
				atlas.set_marker("party", Vector2(data.m_to_px(party_x), data.m_to_px(party_z)))
			_:
				if k.keycode >= KEY_1 and k.keycode <= KEY_9:
					_jump(k.keycode - KEY_1)


func _min_dist() -> float:
	return float((data.tune.get("camera", {}) as Dictionary).get("min_distance_m", 3.0))


func _max_dist() -> float:
	return float((data.tune.get("camera", {}) as Dictionary).get("max_distance_m", 1500000.0))


func _toggle_overview() -> void:
	if overview_target < 0.5:
		_saved_dist = dist_target
		overview_target = 1.0
		dist_target = float((data.tune.get("camera", {}) as Dictionary).get("overview_distance_m", 1250000.0))
	else:
		overview_target = 0.0
		dist_target = _saved_dist


func _jump(i: int) -> void:
	if i >= _jumps.size():
		return
	var s := data.site(_jumps[i])
	if s.is_empty():
		return
	var r := float(s.get("radius_m", 200.0))
	_place_party(float(s["x"]), float(s["z"]) + r + 120.0)
	overview_target = 0.0
	overview = 0.0
	dist_target = clampf(r * 0.9, 30.0, 1500.0)
	dist = dist_target
	yaw = 0.0
	pitch = -0.3
	streamer.recentre(party_x, party_z)


# ------------------------------------------------------------------------------------------------ frame

func _process(delta: float) -> void:
	if data == null:
		return
	_frame_ms.append(delta * 1000.0)
	if _frame_ms.size() > 120:
		_frame_ms.remove_at(0)
	if _render_dir == "":
		_move_party(delta)
	var k := 1.0 - exp(-6.0 * delta)
	dist = exp(lerpf(log(dist), log(dist_target), k))
	overview = lerpf(overview, overview_target, 1.0 - exp(-3.0 * delta)) if not _overview_lock else overview_target
	_update_camera()
	var mp := streamer.to_local_pos(party_x, party_z)
	marker.position = mp
	var ms := maxf(1.0, dist / 45.0)
	marker.scale = Vector3(ms, ms, ms)
	marker.visible = dist < 60000.0
	if overlay.visible:
		_update_overlay()


func _move_party(delta: float) -> void:
	var v := Vector2.ZERO
	if Input.is_key_pressed(KEY_W):
		v.y -= 1.0
	if Input.is_key_pressed(KEY_S):
		v.y += 1.0
	if Input.is_key_pressed(KEY_A):
		v.x -= 1.0
	if Input.is_key_pressed(KEY_D):
		v.x += 1.0
	if v == Vector2.ZERO:
		return
	var c: Dictionary = data.tune.get("camera", {})
	var speed := float(c.get("walk_speed_mps", 6.0)) * maxf(1.0, dist / 25.0)
	if Input.is_key_pressed(KEY_SHIFT):
		speed *= float(c.get("fast_multiplier", 12.0))
	v = v.normalized().rotated(-yaw) * speed * delta
	_place_party(party_x + v.x, party_z + v.y)


func _update_camera() -> void:
	var tx := lerpf(party_x, data.width_m * 0.5, overview)
	var tz := lerpf(party_z, data.depth_m * 0.52, overview)
	var ty := data.height_at(party_x, party_z) * (1.0 - overview) + 1.2
	# far away the view tips down toward a map view
	var far := smoothstep(log(4000.0), log(500000.0), log(dist))
	var p := lerpf(pitch, -1.5, far)
	var y := lerpf(yaw, 0.0, far * overview)
	var off_x := sin(y) * cos(p) * dist
	var off_z := cos(y) * cos(p) * dist
	var off_y := -sin(p) * dist
	var cx := tx + off_x
	var cz := tz + off_z
	var cy := ty + off_y
	var ground := data.height_at(cx, cz)
	cy = maxf(cy, ground + 1.6 + dist * 0.015)
	cam.global_position = Vector3(cx - streamer.origin_x, cy, cz - streamer.origin_z)
	var target := Vector3(tx - streamer.origin_x, ty, tz - streamer.origin_z)
	if cam.global_position.distance_to(target) > 0.01:
		cam.look_at(target, Vector3.UP if absf(p) < 1.49 else Vector3(0, 0, -1))
	atmosphere.follow_altitude(cam, cy - ground)


func _update_overlay() -> void:
	var st := streamer.stats()
	var avg := 0.0
	for f: float in _frame_ms:
		avg += f
	avg /= maxf(1.0, _frame_ms.size())
	var lv: PackedInt32Array = st["terrain_levels"]
	var lv_txt := ""
	for i in lv.size():
		if lv[i] > 0:
			lv_txt += "%d:%d " % [i, lv[i]]
	var o: PackedFloat64Array = st["origin"]
	var region := data.region_at(party_x, party_z)
	overlay.text = "\n".join(PackedStringArray([
		"FPS %d (%.2f ms avg)   draw calls %d   primitives %d" % [Engine.get_frames_per_second(), avg,
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)],
		"terrain nodes %d  [%s]" % [st["terrain_nodes"], lv_txt],
		"active cells %d  building %d  sites %d  instances %d" % [st.get("cells", 0), st.get("building", 0), st.get("sites", 0), st.get("instances", 0)],
		"origin %.0f, %.0f m   camera %.0f m from the party" % [o[0], o[1], dist],
		"party %.1f, %.1f mi   %s   ground %.0f m" % [WorldData.m_to_miles(party_x), WorldData.m_to_miles(party_z), data.region_name(region) if region != "" else "the sea", data.height_at(party_x, party_z)],
		"scout around camera: %s" % ("on" if streamer.scout_camera else "off"),
	]))


# ------------------------------------------------------------------------------------------------ render

func _render_all() -> void:
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(SHOTS_JSON))
	var shots: Array = (doc as Dictionary).get("shots", []) if doc is Dictionary else []
	DirAccess.make_dir_recursive_absolute(_render_dir)
	var report := PackedStringArray()
	var i := 0
	for s: Variant in shots:
		i += 1
		var shot: Dictionary = s
		await _set_shot(shot)
		var img := get_viewport().get_texture().get_image()
		var path := _render_dir.path_join("%02d_%s.png" % [i, String(shot.get("name", "shot"))])
		img.save_png(path)
		var m: Dictionary = await _measure(90)
		var ms := float(m["frame"])
		var st := streamer.stats()
		var line := "%s: %.2f ms/frame (%.0f fps; gpu %.2f, render cpu %.2f), %d draw calls, %d primitives, terrain nodes %d, cells %d, instances %d" % [shot.get("name", ""), ms, 1000.0 / ms,
			float(m["gpu"]), float(m["cpu"]),
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
			st["terrain_nodes"], st.get("cells", 0), st.get("instances", 0)]
		print(line)
		report.append(line)
	var f := FileAccess.open(_render_dir.path_join("report.txt"), FileAccess.WRITE)
	if f:
		f.store_string("\n".join(report) + "\n" + "\n".join(streamer.content.hitch_report()) + "\n")
		f.close()
	get_tree().quit()


func _set_shot(shot: Dictionary) -> void:
	var x := 0.0
	var z := 0.0
	if shot.has("site"):
		var s := data.site(String(shot["site"]))
		x = float(s.get("x", 0.0))
		z = float(s.get("z", 0.0))
	elif shot.has("pos_px"):
		var p: Array = shot["pos_px"]
		x = float(p[0]) * data.m_per_px
		z = float(p[1]) * data.m_per_px
	var off: Array = shot.get("offset_m", [0, 0])
	_place_party(x + float(off[0]), z + float(off[1]))
	yaw = deg_to_rad(float(shot.get("yaw_deg", 0.0)))
	pitch = deg_to_rad(float(shot.get("pitch_deg", -20.0)))
	dist = float(shot.get("dist_m", 30.0))
	dist_target = dist
	overview_target = 1.0 if shot.get("overview", false) else 0.0
	overview = overview_target
	_overview_lock = true
	streamer.recentre(party_x, party_z)
	marker.visible = true
	atlas.visible = bool(shot.get("atlas", false))
	atlas.set_marker("party", Vector2(data.m_to_px(party_x), data.m_to_px(party_z)))
	for f in 20:
		await get_tree().process_frame
	var waited := 0
	while not streamer.content.is_idle() and waited < 1800:
		await get_tree().process_frame
		waited += 1
	for f in 90:
		await get_tree().process_frame


## Average frame time over `frames`, with the GPU and render-thread CPU times.
func _measure(frames: int) -> Dictionary:
	var vp := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	await get_tree().process_frame
	var gpu := 0.0
	var cpu := 0.0
	var t0 := Time.get_ticks_usec()
	for f in frames:
		await get_tree().process_frame
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
		cpu += RenderingServer.viewport_get_measured_render_time_cpu(vp)
	var frame := float(Time.get_ticks_usec() - t0) / 1000.0 / frames
	return {"frame": frame, "gpu": gpu / frames, "cpu": cpu / frames}
