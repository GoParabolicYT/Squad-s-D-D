extends Node
## Dice board look harness: renders the tray at a fixed size and quality tier, and measures frame time with
## eight players' dice on the felt. The 3D draws into a SubViewport of the asked size (like the Workshop
## preview), so the pictures don't depend on the window.
##
##   Godot --path <repo> res://game/dice/board_demo.tscn
##   ... -- --render <absolute folder>   writes the shots as PNGs there, then quits
##   ... -- --tier low|medium|high|ultra  (default high)
##   ... -- --size 2560x1440              (default 1366x768)
##   ... -- --perf                        8 sets x 5 dice; prints GPU/CPU/frame times (and writes them with --render)
##   ... -- --perf --rolling              the same while six players throw at once, again and again
##   ... -- --frames 720                  how many frames --perf measures (default 240)
##   ... -- --shots felt,macro            only these shots (default: all of SHOTS)
##   ... -- --roll <absolute folder>      six players throw at once; writes a frame sequence there, then quits
##   ... -- --roll-view tray|felt         where the camera is for --roll (default tray)
##   ... -- --upscaler fsr2               render through FSR 2 at 67 % scale (no MSAA), as players with it on see it
##   ... -- --no-pile / --no-glow / --no-screen-space / --no-ssil / --no-vignette   A/Bs (flat felt, no bloom, ...)
##   ... -- --audit <absolute folder>     every dice set's dice under the board's light: at the table's distance,
##                                        close, and three close frames a hair apart (swimming or flicker shows
##                                        as a difference between them); for the dice audit

const SHOTS: Array[String] = ["tray", "wide", "corner", "outside", "felt", "macro"]

var stage: DiceStage
var viewport: SubViewport
var tier := "high"
var size := Vector2i(1366, 768)
var out_dir := ""
var _held: Node3D


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	tier = _arg(args, "--tier", "high")
	var s := _arg(args, "--size", "")
	if s.contains("x"):
		size = Vector2i(maxi(64, s.get_slice("x", 0).to_int()), maxi(64, s.get_slice("x", 1).to_int()))
	out_dir = _arg(args, "--render", "")
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	viewport = SubViewport.new()
	viewport.set_meta(&"gfx_ignore", true)
	viewport.own_world_3d = true
	viewport.size = size
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	DiceBoard.library_enabled = not args.has("--no-library")   # A/B: procedural stand-ins only
	var profile := _apply_renderer()
	stage = DiceStage.new()
	stage.forced_tier = tier
	viewport.add_child(stage)
	stage.tray.board.still = not args.has("--perf")   # renders are repeatable: no flicker
	for light: DirectionalLight3D in [stage.key_light, stage.fill_light, stage.rim_light]:
		light.set_meta(&"gfx_ignore", true)
	stage.key_light.directional_shadow_max_distance *= float(profile["shadow_distance"])
	if args.has("--no-glow"):
		stage.env.glow_enabled = false
	if args.has("--no-vignette") and stage.vignette != null:
		stage.vignette.visible = false
	if args.has("--no-ssil"):
		stage.env.ssil_enabled = false
	if args.has("--no-screen-space"):
		stage.env.ssao_enabled = false
		stage.env.ssil_enabled = false
		stage.env.ssr_enabled = false
	var view := TextureRect.new()
	view.texture = viewport.get_texture()
	view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	view.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(view)
	_held = Node3D.new()
	_held.name = "ShownDice"
	stage.add_child(_held)
	if args.has("--perf"):
		_perf.call_deferred(args.has("--rolling"))
	elif not _arg(args, "--audit", "").is_empty():
		_audit.call_deferred(_arg(args, "--audit", ""))
	elif not _arg(args, "--roll", "").is_empty():
		_roll_sequence.call_deferred(_arg(args, "--roll", ""), _arg(args, "--roll-view", "tray"))
	elif not out_dir.is_empty():
		_render.call_deferred()
	else:
		_place_showcase()
		stage.frame_tray()


func _arg(args: PackedStringArray, key: String, fallback: String) -> String:
	var i := args.find(key)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else fallback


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
	var ssil := int(p["ssil_quality"]) as RenderingServer.EnvironmentSSILQuality
	RenderingServer.environment_set_ssil_quality(ssil, true, 0.5, 4, 50.0, 300.0)
	var fog: Vector2i = p["fog_volume"]
	RenderingServer.environment_set_volumetric_fog_volume_size(fog.x, fog.y)
	viewport.msaa_3d = Viewport.MSAA_8X if int(p["msaa"]) == 8 else Viewport.MSAA_4X
	if _arg(OS.get_cmdline_user_args(), "--upscaler", "off") == "fsr2":
		viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
		viewport.scaling_3d_scale = 0.67
		viewport.msaa_3d = Viewport.MSAA_DISABLED
		viewport.use_taa = false
	viewport.use_debanding = true
	viewport.anisotropic_filtering_level = int(p["anisotropy"]) as Viewport.AnisotropicFiltering
	viewport.positional_shadow_atlas_size = int(p["positional_atlas"])
	viewport.mesh_lod_threshold = float(p["lod_threshold"])
	viewport.texture_mipmap_bias = float(p["mip_bias"])
	return p


# ------------------------------------------------------------------------------------------------ dice

func _clear_dice() -> void:
	for c: Node in _held.get_children():
		c.queue_free()


## A die resting on the felt at (x, z), showing `value`, turned by `yaw`.
func _die(kind: String, dice_set: Dictionary, value: int, x: float, z: float, yaw: float) -> DieVisual:
	var v := DieVisual.new()
	# Only the DM's dice glow (owner's rule), recognised the way DiceTray does it.
	var is_dm := String(dice_set.get("model", "")) == DicePackLibrary.DM_DEFAULT_SET
	v.setup(kind, dice_set, float(stage.tray.tunables.get("mm_to_world", 0.024)), is_dm)
	_held.add_child(v)
	var up_dir: Vector3 = v.table[0]["dir"]
	v.set_symmetry(DieGeometry.symmetry_to(v.table, value, up_dir))
	var b := Basis(Vector3.UP, yaw) * Basis(Quaternion(up_dir, Vector3.UP))
	v.global_transform = Transform3D(b, Vector3(x, -v.lowest_offset(b) + 0.002, z))
	return v


## A player's ivory set scattered as if just thrown, and the DM's set (glowing numbers) to the right.
func _place_showcase() -> void:
	_clear_dice()
	var ivory := DiceSet.preset("ivory_scholar")
	var dm := DiceSet.dm_default()
	var spots := [["d20", 17, -1.7, 0.55, 0.3], ["d12", 9, -0.75, 0.95, -0.5], ["d10", 7, -2.45, 1.15, 0.9], ["d100", 40, -1.35, 1.55, 0.2],
			["d8", 6, -0.3, 0.2, 1.1], ["d6", 5, -2.6, 0.15, -0.3], ["d4", 3, -1.0, -0.35, 0.6]]
	for s: Array in spots:
		_die(String(s[0]), ivory, int(s[1]), float(s[2]), float(s[3]), float(s[4]))
	var dm_spots := [["d20", 20, 1.25, 0.3, -0.4], ["d8", 8, 2.1, 0.75, 0.7], ["d6", 6, 0.75, 1.1, 0.25], ["d12", 11, 2.35, -0.45, -0.9]]
	for s: Array in dm_spots:
		_die(String(s[0]), dm, int(s[1]), float(s[2]), float(s[3]), float(s[4]))


## Eight players' sets of five dice, spread over the felt.
func _place_crowd() -> void:
	_clear_dice()
	var ids := DiceSet.preset_ids()
	var sets: Array[Dictionary] = [DiceSet.dm_default()]
	for id: String in ids:
		if sets.size() >= 8:
			break
		if not id.begins_with("pack:") and id != DiceSet.DM_DEFAULT_PRESET:
			sets.append(DiceSet.preset(id))
	var kinds: Array[String] = ["d20", "d12", "d10", "d8", "d6"]
	for p in range(sets.size()):
		for k in range(kinds.size()):
			var x := -3.0 + p * 0.86
			var z := -1.75 + k * 0.86 + (0.2 if p % 2 == 1 else 0.0)
			_die(kinds[k], sets[p], int(kinds[k].trim_prefix("d")), x, z, p * 0.7 + k * 1.3)


# ------------------------------------------------------------------------------------------------ shots

func _shot(shot: String) -> void:
	stage.set_orbit(0.0)
	var hw := stage.tray.tray_size().x * 0.5
	var hd := stage.tray.tray_size().y * 0.5
	match shot:
		"tray":
			stage.frame_tray()
		"wide":
			stage.frame_wide()
		"corner":
			# The felt and the far right corner: inner wall, rounded edge, brass inlay and cap.
			stage.frame_point(Vector3(hw - 0.9, 0.12, -hd + 0.55), 3.2, 30.0)
			stage.set_orbit(-0.42)
		"outside":
			# Low on the front left corner: outer face, plinth, brass angle, coins and the character sheet.
			stage.frame_point(Vector3(-hw - 0.1, -0.15, hd + 0.2), 3.6, 16.0)
			stage.set_orbit(-0.55)
		"felt":
			# Close on the ivory dice sitting in the felt: the pile round their feet, contact shadows, the sheen.
			stage.frame_point(Vector3(-1.45, 0.08, 0.75), 1.7, 30.0)
			stage.set_orbit(0.25)
		"macro":
			# A die's foot and the bare felt beside it, as close as the Workshop's zoom goes.
			stage.frame_point(Vector3(-0.85, 0.05, 1.05), 0.85, 24.0)
			stage.set_orbit(0.5)


func _render() -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	_place_showcase()
	var board := stage.tray.board
	await _wait_for_pile()
	var only := _arg(OS.get_cmdline_user_args(), "--shots", "")
	for shot: String in SHOTS:
		if not only.is_empty() and not only.split(",").has(shot):
			continue
		_shot(shot)
		for i in range(40):
			if shot == "corner" and i == 34:
				board.mark_landing(Vector3(2.6, 0, -1.45), 1.0)
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := viewport.get_texture().get_image()
		var path := out_dir.path_join("%s_%dx%d_%s.png" % [tier, size.x, size.y, shot])
		img.save_png(path)
		print("board_demo: wrote ", path)
	get_tree().quit()


## The felt's fibre map is baked on the GPU in the first frames; shots wait for it (at most ~10 s).
func _wait_for_pile() -> void:
	var board := stage.tray.board
	if int(board.tier_settings().get("pile_shells", 0)) <= 0:
		return
	var ready := false
	for i in range(600):
		if board.pile_layers() > 0:
			print("board_demo: felt pile ready after %d frames (%d layers); fibre bake %.0f ms over 16 frames, longest piece readback %.0f ms" % [i, board.pile_layers(), DiceBoard.fibre_bake_ms, DiceBoard.fibre_readback_ms])
			ready = true
			break
		await get_tree().process_frame
	if not ready:
		print("board_demo: felt pile not ready")
	if OS.get_cmdline_user_args().has("--no-pile"):
		board.pile.visible = false


## Six players' throws at once (d20 + 2d6 + d8 each), every roller in their lane.
func _throw_six(round_index: int) -> void:
	var ids: Array[String] = []
	for p in range(6):
		ids.append("p%d" % p)
	stage.tray.set_lanes(ids)
	for p in range(6):
		var faces: Array = [{"sides": 20, "value": 1 + (p * 7 + round_index * 3) % 20, "kept": true},
			{"sides": 6, "value": 1 + (p + round_index) % 6, "kept": true}, {"sides": 6, "value": 1 + (p * 5 + round_index) % 6, "kept": true},
			{"sides": 8, "value": 1 + (p * 3 + round_index) % 8, "kept": true}]
		var dice_set := DiceSet.dm_default() if p == 0 else DiceSet.player_default(p - 1)
		stage.tray.throw_for(ids[p], faces, dice_set, {"label": "Player %d" % (p + 1), "glows": p == 0, "seed": 101 + p * 13 + round_index * 977})


func _audit(folder: String) -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	_clear_dice()
	await _wait_for_pile()
	var n := 0
	for id: String in DiceSet.preset_ids():
		var dice_set := DiceSet.preset(id)
		if dice_set.is_empty():
			continue
		stage.tray.show_display(dice_set)
		var safe := id.replace(":", "_")
		for view: String in ["table", "close", "orbit0", "orbit1", "orbit2"]:
			if view == "table":
				# The live table's dice overlay camera (game/dice/dice_tray_overlay.gd).
				stage.frame_point(Vector3(0, 0, 0.2), 6.9, 52.0)
				stage.set_orbit(0.0)
			else:
				stage.frame_closeup(2.6, 30.0)
				stage.set_orbit(0.0 if view == "close" else 0.35 + 0.004 * float(view.right(1).to_int()))
			for i in range(8):
				await get_tree().process_frame
			await RenderingServer.frame_post_draw
			viewport.get_texture().get_image().save_jpg(folder.path_join("%s_%s_%s.jpg" % [tier, safe, view]), 0.9)
			n += 1
	print("board_demo: audit wrote %d pictures to %s" % [n, folder])
	get_tree().quit()


func _roll_sequence(folder: String, view: String) -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	_clear_dice()
	await _wait_for_pile()
	if view == "felt":
		stage.frame_point(Vector3(0.0, 0.1, 0.4), 3.4, 32.0)
	else:
		stage.frame_tray()
	for i in range(20):
		await get_tree().process_frame
	_throw_six(0)
	var start := Time.get_ticks_msec()
	var next := 0
	var n := 0
	while Time.get_ticks_msec() - start < 6500:
		await RenderingServer.frame_post_draw
		var t := Time.get_ticks_msec() - start
		if t >= next:
			var img := viewport.get_texture().get_image()
			img.save_jpg(folder.path_join("%s_%s_%03d.jpg" % [tier, view, n]), 0.92)
			n += 1
			next = t + 100
		await get_tree().process_frame
	print("board_demo: wrote %d frames to %s" % [n, folder])
	get_tree().quit()


func _perf(rolling: bool = false) -> void:
	if rolling:
		_clear_dice()
		_throw_six(0)
	else:
		_place_crowd()
	stage.frame_tray()
	await _wait_for_pile()
	var rid := viewport.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	for i in range(90):
		await get_tree().process_frame
	var gpu := 0.0
	var cpu := 0.0
	var frames := maxi(int(_arg(OS.get_cmdline_user_args(), "--frames", "240")), 30)
	var start := Time.get_ticks_usec()
	var worst := 0.0
	var last := start
	var times: Array[float] = []
	var gpus: Array[float] = []
	var round_index := 0
	var thrown_at := start
	var throw_ms := 0.0                    # the longest _throw_six call (building six players' dice)
	var throws: Array[float] = []          # every _throw_six call's time (ms)
	var hitches: Array[String] = []        # frames over 50 ms: "at s / ms after the last throw / ms"
	var physics_ms: Array[float] = []      # the engine's own process and physics time per frame (CPU)
	var process_ms: Array[float] = []
	for i in range(frames):
		if rolling and Time.get_ticks_usec() - thrown_at > 3500000:
			round_index += 1
			var t0 := Time.get_ticks_usec()
			_throw_six(round_index)
			thrown_at = Time.get_ticks_usec()
			throw_ms = maxf(throw_ms, (thrown_at - t0) / 1000.0)
			throws.append(snappedf((thrown_at - t0) / 1000.0, 0.1))
		await get_tree().process_frame
		var g := RenderingServer.viewport_get_measured_render_time_gpu(rid)
		gpu += g
		gpus.append(g)
		cpu += RenderingServer.viewport_get_measured_render_time_cpu(rid)
		var now := Time.get_ticks_usec()
		worst = maxf(worst, (now - last) / 1000.0)
		times.append((now - last) / 1000.0)
		physics_ms.append(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
		process_ms.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
		if (now - last) / 1000.0 > 50.0 and hitches.size() < 40:
			hitches.append("%.1f s / %d ms / %d ms" % [(now - start) / 1000000.0, (now - thrown_at) / 1000.0, (now - last) / 1000.0])
		last = now
	var frame_ms := (Time.get_ticks_usec() - start) / 1000.0 / frames
	times.sort()
	gpus.sort()
	physics_ms.sort()
	process_ms.sort()
	var dice := _held.get_child_count()
	if rolling:
		dice = 0
		for r: String in stage.tray.rollers():
			dice += stage.tray.dice_of(r).size()
	var report := {
		"tier": tier, "size": "%dx%d" % [size.x, size.y], "dice": dice, "rolling": rolling, "pile_layers": stage.tray.board.pile_layers(),
		"gpu_p95_ms": snappedf(gpus[int(gpus.size() * 0.95)], 0.01), "frame_p95_ms": snappedf(times[int(times.size() * 0.95)], 0.01),
		"frame_p99_ms": snappedf(times[int(times.size() * 0.99)], 0.01),
		"gpu_ms": snappedf(gpu / frames, 0.01), "render_cpu_ms": snappedf(cpu / frames, 0.01),
		"frame_ms": snappedf(frame_ms, 0.01), "worst_frame_ms": snappedf(worst, 0.01),
		"physics_p95_ms": snappedf(physics_ms[int(physics_ms.size() * 0.95)], 0.01), "physics_max_ms": snappedf(physics_ms[-1], 0.01),
		"process_p95_ms": snappedf(process_ms[int(process_ms.size() * 0.95)], 0.01), "process_max_ms": snappedf(process_ms[-1], 0.01),
		"throw_ms": snappedf(throw_ms, 0.01), "throws_ms": throws, "hitches": hitches,
		"video_mem_mb": snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 0.1),
		"texture_mem_mb": snappedf(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0, 0.1),
		"adapter": RenderingServer.get_video_adapter_name(),
	}
	print("board_demo perf: ", JSON.stringify(report))
	if not out_dir.is_empty():
		DirAccess.make_dir_recursive_absolute(out_dir)
		var tag := "_rolling" if rolling else ""
		var f := FileAccess.open(out_dir.path_join("perf_%s_%dx%d%s.json" % [tier, size.x, size.y, tag]), FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(report, "  "))
			f.close()
		await RenderingServer.frame_post_draw
		viewport.get_texture().get_image().save_png(out_dir.path_join("perf_%s_%dx%d%s.png" % [tier, size.x, size.y, tag]))
	get_tree().quit()
