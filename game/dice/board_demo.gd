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

const SHOTS: Array[String] = ["tray", "wide", "corner", "outside"]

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
	var profile := _apply_renderer()
	stage = DiceStage.new()
	stage.forced_tier = tier
	viewport.add_child(stage)
	stage.tray.board.still = not args.has("--perf")   # renders are repeatable: no flicker
	for light: DirectionalLight3D in [stage.key_light, stage.fill_light, stage.rim_light]:
		light.set_meta(&"gfx_ignore", true)
	stage.key_light.directional_shadow_max_distance *= float(profile["shadow_distance"])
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
		_perf.call_deferred()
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
	var fog: Vector2i = p["fog_volume"]
	RenderingServer.environment_set_volumetric_fog_volume_size(fog.x, fog.y)
	viewport.msaa_3d = Viewport.MSAA_8X if int(p["msaa"]) == 8 else Viewport.MSAA_4X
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
	v.setup(kind, dice_set, float(stage.tray.tunables.get("mm_to_world", 0.024)))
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


func _render() -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	_place_showcase()
	var board := stage.tray.board
	for shot: String in SHOTS:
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


func _perf() -> void:
	_place_crowd()
	stage.frame_tray()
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
	var report := {
		"tier": tier, "size": "%dx%d" % [size.x, size.y], "dice": _held.get_child_count(),
		"gpu_ms": snappedf(gpu / frames, 0.01), "render_cpu_ms": snappedf(cpu / frames, 0.01),
		"frame_ms": snappedf(frame_ms, 0.01), "worst_frame_ms": snappedf(worst, 0.01),
		"video_mem_mb": snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 0.1),
		"texture_mem_mb": snappedf(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0, 0.1),
		"adapter": RenderingServer.get_video_adapter_name(),
	}
	print("board_demo perf: ", JSON.stringify(report))
	if not out_dir.is_empty():
		DirAccess.make_dir_recursive_absolute(out_dir)
		var f := FileAccess.open(out_dir.path_join("perf_%s_%dx%d.json" % [tier, size.x, size.y]), FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(report, "  "))
			f.close()
		await RenderingServer.frame_post_draw
		viewport.get_texture().get_image().save_png(out_dir.path_join("perf_%s_%dx%d.png" % [tier, size.x, size.y]))
	get_tree().quit()
