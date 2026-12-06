extends Node
## Cabin look harness (ui/theme/cabin/): builds the menu cabin at a fixed size and quality tier, and saves the room
## view, the middle of the glide and the table close-up; with --perf it measures frame times in the room and at
## the table, and how long the cabin takes to appear (and the longest frame while it does).
##   godot --path <mirror> res://ui/theme/cabin/cabin_demo.tscn -- --shot <absolute folder>
##       every tier in --tiers (default high,low) at every size in --sizes (default 1366x768,2560x1440), then quits
##   ... -- --perf [--shot <folder>] [--size 2560x1440] [--fsr]   frame times per tier (default 1366x768; --fsr
##       renders through FSR 2.2 at Quality), written to the folder as JSON too
##   ... -- --menu --shot <folder> [--sizes ...] [--tiers ...]   the real main menu with the cabin behind it (as
##       main_menu.gd will have it: CabinBackdrop, cinematic bars and all), shot in the room and at the table
##   ... -- --listen <folder> [--seconds 60]   the cabin with its sounds and the menu music for a minute, logging
##       when each sound starts and the mix's level each second to listen.json (run it with Godot's --write-movie
##       to keep the audio: the listening pass of docs/data/cabin_spec.json)
##   ... -- --tier high --size 1366x768     just shows the cabin (move the mouse; G glides, R returns)

const SHOTS: Array[String] = ["room", "glide", "table"]

var tier := "high"
var size := Vector2i(1366, 768)
var out_dir := ""
var viewport: SubViewport
var scene: CabinScene
var _view: TextureRect


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	tier = _arg(args, "--tier", "high")
	var s := _arg(args, "--size", "")
	if s.contains("x"):
		size = _parse_size(s)
	out_dir = _arg(args, "--shot", "")
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	viewport = SubViewport.new()
	viewport.set_meta(&"gfx_ignore", true)
	viewport.own_world_3d = true
	viewport.audio_listener_enable_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	_view = TextureRect.new()
	_view.texture = viewport.get_texture()
	_view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_view)
	if args.has("--listen"):
		out_dir = _arg(args, "--listen", "")
		_listen.call_deferred(args)
	elif args.has("--menu"):
		_render_menu.call_deferred(args)
	elif args.has("--perf"):
		_perf.call_deferred(args)
	elif not out_dir.is_empty():
		_render.call_deferred(args)
	else:
		_show(tier, size, false)


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or scene == null:
		return
	if key.keycode == KEY_G:
		scene.glide_to_table()
	elif key.keycode == KEY_R:
		scene.return_to_room()


func _process(_delta: float) -> void:
	if scene != null and not scene.still and _view.size.x > 0.0:
		scene.set_pointer(_view.get_local_mouse_position() / _view.size * 2.0 - Vector2.ONE)


func _arg(args: PackedStringArray, key: String, fallback: String) -> String:
	var i := args.find(key)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else fallback


static func _parse_size(s: String) -> Vector2i:
	return Vector2i(maxi(64, s.get_slice("x", 0).to_int()), maxi(64, s.get_slice("x", 1).to_int()))


## A fresh cabin at this tier and size (the old one freed). Returns once it is built.
func _show(t: String, at: Vector2i, still: bool) -> Dictionary:
	if scene != null:
		scene.queue_free()
		scene = null
		await get_tree().process_frame
	tier = t
	size = at
	viewport.size = at
	_apply_renderer()
	scene = CabinScene.new()
	scene.forced_tier = t
	scene.still = still
	scene.with_sound = false
	scene.reduce_motion_override = 0
	var started := Time.get_ticks_usec()
	var worst := 0.0
	var last := started
	viewport.add_child(scene)
	while not scene.built:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		worst = maxf(worst, (now - last) / 1000.0)
		last = now
		if (now - started) > 60 * 1000000:
			push_error("cabin_demo: the cabin did not build in 60 s")
			break
	# The first frames after the build compile what is new on screen: count them in the stall.
	for i in range(3):
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		worst = maxf(worst, (now - last) / 1000.0)
		last = now
	return {"load_ms": snappedf((Time.get_ticks_usec() - started) / 1000.0, 1.0), "worst_load_frame_ms": snappedf(worst, 0.1)}


## What Graphics would do for this tier (the demo pins the tier, so it does it itself).
func _apply_renderer() -> Dictionary:
	var values := SettingsSchema.defaults()
	values["graphics/quality"] = {"low": "low", "medium": "medium"}.get(tier, "high")
	values["graphics/post"] = "low" if tier == "low" else "high"
	values["graphics/upscaler"] = "off"
	var p := GraphicsProfile.compute(values, size, size)
	RenderingServer.directional_shadow_atlas_set_size(int(p["shadow_atlas"]), true)
	var filter := int(p["shadow_filter"]) as RenderingServer.ShadowQuality
	RenderingServer.directional_soft_shadow_filter_set_quality(filter)
	RenderingServer.positional_soft_shadow_filter_set_quality(filter)
	var ssao := int(p["ssao_quality"]) as RenderingServer.EnvironmentSSAOQuality
	RenderingServer.environment_set_ssao_quality(ssao, true, 0.5, 2, 50.0, 300.0)
	var fog: Vector2i = p["fog_volume"]
	RenderingServer.environment_set_volumetric_fog_volume_size(fog.x, fog.y)
	viewport.msaa_3d = Viewport.MSAA_8X if int(p["msaa"]) == 8 else Viewport.MSAA_4X
	viewport.use_debanding = true
	viewport.anisotropic_filtering_level = int(p["anisotropy"]) as Viewport.AnisotropicFiltering
	viewport.positional_shadow_atlas_size = int(p["positional_atlas"])
	viewport.mesh_lod_threshold = float(p["lod_threshold"])
	viewport.texture_mipmap_bias = float(p["mip_bias"])
	return p


# ------------------------------------------------------------------------------------------------ shots

func _pose(shot: String) -> void:
	match shot:
		"room":
			scene.snap_to(false)
		"glide":
			scene.pose_glide(0.5)
		"table":
			scene.snap_to(true)


func _render(args: PackedStringArray) -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	var tiers := _arg(args, "--tiers", "high,low").split(",", false)
	var sizes := _arg(args, "--sizes", "1366x768,2560x1440").split(",", false)
	for t: String in tiers:
		for sz: String in sizes:
			var info: Dictionary = await _show(t, _parse_size(sz), true)
			print("cabin_demo: built %s %s in %s ms (longest frame %s ms), build steps %s ms" % [t, sz, info["load_ms"], info["worst_load_frame_ms"], scene.stage_ms])
			for shot: String in SHOTS:
				_pose(shot)
				for i in range(50):
					await get_tree().process_frame
				await RenderingServer.frame_post_draw
				var img := viewport.get_texture().get_image()
				var path := out_dir.path_join("%s_%dx%d_%s.png" % [t, size.x, size.y, shot])
				img.save_png(path)
				print("cabin_demo: wrote ", path)
	scene.queue_free()
	scene = null
	await get_tree().process_frame
	get_tree().quit()


## The main menu as players will see it: MainMenu with its night backdrop swapped for the cabin.
func _render_menu(args: PackedStringArray) -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	var tiers := _arg(args, "--tiers", "high").split(",", false)
	var sizes := _arg(args, "--sizes", "1366x768,1920x1080").split(",", false)
	for t: String in tiers:
		for sz: String in sizes:
			var at := _parse_size(sz)
			tier = t
			size = at
			var ui := SubViewport.new()
			ui.set_meta(&"gfx_ignore", true)
			ui.size = at
			ui.render_target_update_mode = SubViewport.UPDATE_ALWAYS
			add_child(ui)
			_view.texture = ui.get_texture()
			_apply_renderer()
			var shell := Control.new()
			shell.theme = ThemeFactory.build(false)
			shell.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			shell.size = Vector2(at)
			ui.add_child(shell)
			var menu := MainMenu.new()
			for c: Node in menu.get_children():
				if c is MenuBackdrop:
					menu.remove_child(c)
					c.free()
			var cabin := CabinBackdrop.new()
			cabin.scene.forced_tier = t
			cabin.scene.with_sound = false
			cabin.scene.reduce_motion_override = 0
			menu.add_child(cabin)
			menu.move_child(cabin, 0)
			shell.add_child(menu)
			menu.on_enter()
			var waited := 0
			while not cabin.scene.built and waited < 3600:
				await get_tree().process_frame
				waited += 1
			cabin.scene.still = true
			for i in range(90):
				await get_tree().process_frame
			await RenderingServer.frame_post_draw
			ui.get_texture().get_image().save_png(out_dir.path_join("menu_%s_%dx%d_room.png" % [t, at.x, at.y]))
			cabin.scene.snap_to(true)
			for i in range(40):
				await get_tree().process_frame
			await RenderingServer.frame_post_draw
			ui.get_texture().get_image().save_png(out_dir.path_join("menu_%s_%dx%d_table.png" % [t, at.x, at.y]))
			print("cabin_demo: menu shots %s %s" % [t, sz])
			ui.queue_free()
			await get_tree().process_frame
	get_tree().quit()


func _perf(args: PackedStringArray) -> void:
	var tiers := _arg(args, "--tiers", "high,low").split(",", false)
	var at := _parse_size(_arg(args, "--size", "1366x768"))
	# --fsr: FSR 2.2 at Quality (2/3 of the size in each direction), as the spec's 1440p budget is set.
	var fsr := args.has("--fsr")
	if fsr:
		viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
		viewport.scaling_3d_scale = 1.0 / 1.5
	var all: Array[Dictionary] = []
	for t: String in tiers:
		var info: Dictionary = await _show(t, at, false)
		var row := {"tier": t, "size": "%dx%d" % [at.x, at.y], "fsr2_quality": fsr, "adapter": RenderingServer.get_video_adapter_name()}
		row.merge(info)
		for shot: String in ["room", "table"]:
			_pose(shot)
			var m: Dictionary = await _measure()
			for k: String in m:
				row["%s_%s" % [shot, k]] = m[k]
		row["video_mem_mb"] = snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 1.0)
		row["texture_mem_mb"] = snappedf(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0, 1.0)
		print("cabin_demo perf: ", JSON.stringify(row))
		all.append(row)
	if not out_dir.is_empty():
		DirAccess.make_dir_recursive_absolute(out_dir)
		var f := FileAccess.open(out_dir.path_join("perf_%dx%d%s.json" % [at.x, at.y, "_fsr" if fsr else ""]), FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(all, "  "))
			f.close()
	scene.queue_free()
	scene = null
	await get_tree().process_frame
	get_tree().quit()


func _measure() -> Dictionary:
	var rid := viewport.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	for i in range(90):
		await get_tree().process_frame
	var gpu := 0.0
	var cpu := 0.0
	var frames := 240
	var start := Time.get_ticks_usec()
	var worst := 0.0
	var last := start
	for i in range(frames):
		await get_tree().process_frame
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(rid)
		cpu += RenderingServer.viewport_get_measured_render_time_cpu(rid)
		var now := Time.get_ticks_usec()
		worst = maxf(worst, (now - last) / 1000.0)
		last = now
	var frame_ms := (Time.get_ticks_usec() - start) / 1000.0 / frames
	return {"gpu_ms": snappedf(gpu / frames, 0.01), "render_cpu_ms": snappedf(cpu / frames, 0.01),
		"frame_ms": snappedf(frame_ms, 0.01), "fps": snappedf(1000.0 / maxf(frame_ms, 0.01), 0.1), "worst_frame_ms": snappedf(worst, 0.01)}


## The listening pass: the cabin as the menu shows it, sounds on, the menu music on the radio. Logs every sound's
## start (which, where, how loud) and the mix's peak each second.
func _listen(args: PackedStringArray) -> void:
	var seconds := float(_arg(args, "--seconds", "60"))
	viewport.size = Vector2i(640, 360)
	scene = CabinScene.new()
	scene.forced_tier = "high"
	scene.with_sound = true
	scene.reduce_motion_override = 0
	viewport.add_child(scene)
	while not scene.built:
		await get_tree().process_frame
	scene.set_active(true)
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null and audio.has_method(&"set_music"):
		audio.call(&"set_music", &"menu")
	var snd := scene.sound
	var players: Array[AudioStreamPlayer3D] = [snd.radio, snd.fire, snd.crickets, snd.wind, snd.owl, snd.accent_table, snd.accent_hearth, snd.accent_room, snd.accent_outside]
	var was: Dictionary = {}
	var events: Array[Dictionary] = []
	var levels: Array[float] = []
	var t := 0.0   # game time (a movie-maker run is not real time)
	var peak := -80.0
	var next_second := 1.0
	var master := AudioServer.get_bus_index(&"Master")
	while true:
		await get_tree().process_frame
		t += get_process_delta_time()
		for p: AudioStreamPlayer3D in players:
			var on := p.playing
			if on and not bool(was.get(p.name, false)):
				var what := "?"
				if p.stream != null:
					what = p.stream.resource_path.get_file() if not p.stream.resource_path.is_empty() else "%s (made in code, %.1f s)" % [p.stream.get_class(), p.stream.get_length()]
				events.append({"t": snappedf(t, 0.01), "player": String(p.name), "sound": what, "db": snappedf(p.volume_db, 0.1),
					"metres_from_camera": snappedf(p.global_position.distance_to(scene.camera.global_position) / CabinScene.UNIT, 0.01)})
			was[p.name] = on
		if master >= 0:
			peak = maxf(peak, maxf(AudioServer.get_bus_peak_volume_left_db(master, 0), AudioServer.get_bus_peak_volume_right_db(master, 0)))
		if t >= next_second:
			levels.append(snappedf(peak, 0.1))
			peak = -80.0
			next_second += 1.0
		if t >= seconds:
			break
	var report := {"seconds": seconds, "music_track": String(audio.call(&"music_track")) if audio != null and audio.has_method(&"music_track") else "",
		"radio_follows_director": snd.follows_director, "events": events, "master_peak_db_per_second": levels}
	DirAccess.make_dir_recursive_absolute(out_dir)
	var f := FileAccess.open(out_dir.path_join("listen.json"), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(report, "  "))
		f.close()
	print("cabin_demo listen: %d sound starts in %.0f s" % [events.size(), seconds])
	scene.queue_free()
	scene = null
	await get_tree().process_frame
	get_tree().quit()
