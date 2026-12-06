extends Node
## Perf probe (stream perf): load time, first-use hitches, CPU (main thread, physics, render submission), GPU
## time, draw calls, primitives, VRAM and the frame-time distribution of one of Lantern's key scenes, after the
## Field Manual's benchmark protocol (pp.58-59: p50/p95/p99/worst, counts over 33/50/100 ms, CPU and GPU apart).
## Run it in a WINDOW on a private copy, one run at a time (other Godot windows on the same GPU distort it):
##
##   bash tools/dev/mirror_test.sh perf --with=assets,world,showcase,campaign \
##       --scene=res://tools/perf/perf_probe.tscn -- --profile=test-perf --target=table_crowd [options]
##
## Targets:  table        the sample dungeon with the five heroes and two monsters (game/table/demo)
##           table_crowd  the same plus a sixth hero and 20 monsters (campaign models where this PC has them)
##           interior     an interior map from the DM's interiors pack (--map=<map id>), six heroes on it
##           overland     the overland screen (ui/screens/overland/overland_preview.tscn)
##           dice         the dice board (game/dice/board_demo.tscn)
##           menu         the real app from boot: the cabin main menu (ui/app.tscn)
##           scene        any scene: --scene_path=res://...tscn
## Options:  --size=2560x1440  --settle=300 (frames)  --frames=900  --orbit (turn the table camera 12 deg/s)
##           --out=<absolute folder> (writes <label>.json and, with --png, <label>.png)  --label=<name>
##           (not --shot: the overland and loading previews read "--shot <folder>" and start their own
##           screenshot tour, whose PNG encoding on the main thread shows up as a 1.5 s frame)
##           --cap=0 (Engine.max_fps while measuring; 0 = uncapped, the cost; 60 = the owner's default cap)
##           --fx_sweep (after measuring: each environment effect and each kind of shadow turned off in turn,
##           GPU p50 sampled, turned back on: the effect's cost on this view, same run, same noise)
## Prints one line: PERF {json}. Names from the DM's story never appear in it unless --map names one; keep the
## raw output out of the public repo when it does (docs/qa/perf/ holds generic labels only).

const TABLE_DEMO := "res://game/table/demo/table_demo.tscn"
const SCENES := {
	"table": TABLE_DEMO, "table_crowd": TABLE_DEMO, "interior": TABLE_DEMO,
	"overland": "res://ui/screens/overland/overland_preview.tscn",
	"dice": "res://game/dice/board_demo.tscn",
	"menu": "res://ui/app.tscn",
}
const HERO_MODELS: Array[String] = ["avander", "itachi", "greythorn", "brisky", "vax"]

var _opts: Dictionary = {}
var _target := "table"
var _scene: Node = null
var _viewports: Array[RID] = []
var _pipelines_at_start := 0.0
var _result: Dictionary = {}


func _ready() -> void:
	_opts = _parse(OS.get_cmdline_user_args())
	_target = String(_opts.get("target", "table"))
	_run.call_deferred()


func _run() -> void:
	# --set=key:value,key:value  settings for this run (e.g. display/window_mode:borderless,display/resolution:1080p)
	var settings := get_node_or_null("/root/Settings")
	if _opts.has("set") and settings != null:
		for pair: String in String(_opts["set"]).split(",", false):
			var kv := pair.split(":", true, 1)
			if kv.size() == 2:
				var v: Variant = kv[1]
				if kv[1] == "true" or kv[1] == "false":
					v = kv[1] == "true"
				elif kv[1].is_valid_float():
					v = kv[1].to_float()
				settings.call("set_value", kv[0], v)
	_window()
	for i in 10:
		await get_tree().process_frame
	var path := String(_opts.get("scene_path", SCENES.get(_target, TABLE_DEMO)))
	_result = {"target": _target, "label": String(_opts.get("label", _target)), "scene": path,
		"engine": Engine.get_version_info().get("string", ""), "cpu": OS.get_processor_name(),
		"threads": OS.get_processor_count(), "gpu": RenderingServer.get_video_adapter_name(),
		"thread_model": ProjectSettings.get_setting("rendering/driver/threads/thread_model", -1),
		"physics_thread": ProjectSettings.get_setting("physics/3d/run_on_separate_thread", false),
		"worker_max": ProjectSettings.get_setting("threading/worker_pool/max_threads", -1),
		"worker_low_ratio": ProjectSettings.get_setting("threading/worker_pool/low_priority_thread_ratio", 0.3)}
	var g := get_node_or_null("/root/Graphics")
	if g != null and g.has_method("profile"):
		var p: Dictionary = g.call("profile")
		_result["tier"] = String(p.get("tier", ""))
		_result["upscaler"] = String(p.get("upscaler", ""))
		_result["fsr"] = bool(p.get("fsr", false))
		_result["render_scale"] = float(p.get("render_scale", 1.0))
	_pipelines_at_start = _pipelines()
	var vram0 := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)
	# ---- load: the resource, the instance, its _ready, then until the scene says it is built
	var t0 := Time.get_ticks_usec()
	var ps := load(path) as PackedScene
	var t_loaded := Time.get_ticks_usec()
	_scene = ps.instantiate()
	var t_inst := Time.get_ticks_usec()
	add_child(_scene)
	var t_ready := Time.get_ticks_usec()
	var worst_load := 0.0
	var frames_to_built := 0
	var last := Time.get_ticks_usec()
	var built := false
	var long_frames := 0
	while not built and frames_to_built < 2400:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		var dt := float(now - last) / 1000.0
		worst_load = maxf(worst_load, dt)
		if dt > 50.0:
			long_frames += 1
		last = now
		frames_to_built += 1
		built = _is_built()
	var t_built := Time.get_ticks_usec()
	_result["load_resource_ms"] = _ms(t_loaded - t0)
	_result["instantiate_ms"] = _ms(t_inst - t_loaded)
	_result["enter_tree_ms"] = _ms(t_ready - t_inst)
	_result["to_built_ms"] = _ms(t_built - t0)
	_result["built"] = built
	# ---- the scenario's extra content (more tokens, an interior), timed as its own load
	var t_extra := Time.get_ticks_usec()
	await _stage()
	_result["stage_ms"] = _ms(Time.get_ticks_usec() - t_extra)
	# ---- first frames after everything is in: first-use pipeline compiles, texture uploads, lazy builds
	var settle := int(_opts.get("settle", "300"))
	_window()
	last = Time.get_ticks_usec()
	var worst_settle := 0.0
	for i in settle:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		var dt := float(now - last) / 1000.0
		worst_settle = maxf(worst_settle, dt)
		if dt > 50.0:
			long_frames += 1
		last = now
		if i == 60:
			_window()  # again: scenes and the settings service may resize or re-cap meanwhile
	# --drop=res://path/script.gd:var  empties a static cache once built (what would the scene cost without it?)
	if _opts.has("drop"):
		var spec := String(_opts["drop"]).rsplit(":", true, 1)
		var holder := load(spec[0]) as Script if spec.size() == 2 else null
		if holder != null:
			_result["texture_mb_before_drop"] = snappedf(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0, 0.1)
			var cache: Variant = holder.get(spec[1])
			if cache is Dictionary:
				(cache as Dictionary).clear()
			elif cache is Array:
				(cache as Array).clear()
			for _i in 30:
				await get_tree().process_frame
	_result["pipelines_by_kind_loading"] = _pipelines_by_kind()
	_result["worst_frame_loading_ms"] = snappedf(maxf(worst_load, worst_settle), 0.01)
	_result["frames_over_50ms_loading"] = long_frames
	_result["pipelines_compiled_loading"] = _pipelines() - _pipelines_at_start
	_result["vram_delta_mb"] = snappedf((Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) - vram0) / 1048576.0, 0.1)
	await _measure()
	if _opts.has("fx_sweep"):
		await _fx_sweep()
	if _opts.has("out"):
		var dir := String(_opts["out"])
		DirAccess.make_dir_recursive_absolute(dir)
		var f := FileAccess.open(dir.path_join(String(_result["label"]) + ".json"), FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(_result, " ", false))
			f.close()
		if _opts.has("png") or _opts.has("shot"):
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png(dir.path_join(String(_result["label"]) + ".png"))
	print("PERF ", JSON.stringify(_result, "", false))
	get_tree().quit(0)


## Is the target scene finished building (the table demo builds its view after painting the map)?
func _is_built() -> bool:
	if _scene == null:
		return true
	if _target == "menu":   # the cabin backdrop (when the settings choose it) builds over a few seconds
		if _scene.find_child("Banner", true, false) == null:
			return false   # the menu isn't up yet
		var cabin := _scene.find_child("CabinScene", true, false)
		return cabin == null or bool(cabin.get("built"))
	if _target in ["table", "table_crowd", "interior"]:
		var v: Variant = _scene.get("view")
		if v == null:
			return false
		var tokens: Variant = (v as Object).get("tokens")
		return tokens is Dictionary and not (tokens as Dictionary).is_empty()
	return true


## Extra content for a scenario, sent as ordinary DM commands (what the table does in a real session).
func _stage() -> void:
	var st: Variant = _scene.get("store") if _scene != null else null
	if st != null and _opts.has("nostrict"):
		(st as StateStore).strict = false  # what a release export does (OS.is_debug_build() is false there)
	if _target == "table_crowd":
		_crowd()
	elif _target == "interior":
		_interior()
	if _target in ["table", "table_crowd", "interior"]:
		for i in 30:
			await get_tree().process_frame
		_table_camera(0.0)
		# What every state change costs a PC that shows the table: TableView._sync (walls, lights, props, portals,
		# grass, fires, tokens, overlay, and for a player the fog redraw), as the DM and as a player
		var v: Variant = _scene.get("view")
		if v != null and (v as Object).has_method("_sync"):
			var dm_ms: Array[float] = []
			for i in 10:
				var t := Time.get_ticks_usec()
				(v as Object).call("_sync")
				dm_ms.append(float(Time.get_ticks_usec() - t) / 1000.0)
			_result["table_sync_dm_ms"] = _stats(dm_ms)
			var player := "p_avander" if _target != "interior" else "p_0"
			if (v as Object).has_method("set_view_as"):
				(v as Object).call("set_view_as", player)
				await get_tree().process_frame
				var pl_ms: Array[float] = []
				for i in 10:
					var t := Time.get_ticks_usec()
					(v as Object).call("_sync")
					pl_ms.append(float(Time.get_ticks_usec() - t) / 1000.0)
				_result["table_sync_player_ms"] = _stats(pl_ms)
				(v as Object).call("set_view_as", "")
				await get_tree().process_frame


func _crowd() -> void:
	var store: Variant = _scene.get("store")
	if store == null:
		return
	var map_id := SampleDungeon.MAP_ID
	# a sixth hero (the free seat uses a stand-in model until its own exists)
	_token(store, map_id, {"id": "seat6", "name": "Sixth", "owner": "p_seat6", "model": "avander", "color": "9fe0ff",
		"at": [3.5, 5.5], "size": "medium", "anim_set": "sword_shield", "hp_visible": "party", "hp": {"cur": 20, "max": 20}})
	var models := _monster_models()
	var spots: Array[Vector2] = []
	for y: float in [3.5, 5.5, 7.5]:
		for x: float in [15.5, 17.0, 18.5, 20.0, 21.5]:
			spots.append(Vector2(x, y))
	for x: float in [16.0, 17.5, 19.0, 20.5, 22.0]:
		spots.append(Vector2(x, 11.5))
	var n := int(_opts.get("monsters", "20"))
	for i in mini(n, spots.size()):
		var tok := {"id": "m%02d" % i, "name": "Monster %d" % (i + 1), "at": [spots[i].x, spots[i].y], "size": "medium",
			"facing": 270.0, "color": "c94f3c", "hp": {"cur": 13, "max": 13}, "hp_visible": "dm", "vision": {"darkvision": 60}}
		if not models.is_empty():
			tok["model"] = models[i % models.size()]
		_token(store, map_id, tok)
	_result["tokens_added"] = 1 + mini(n, spots.size())
	_result["monster_models"] = models.size()


## Up to five distinct monster models from the DM's campaign folder (generic: the probe prints only a count).
func _monster_models() -> Array[String]:
	var out: Array[String] = []
	var want := int(_opts.get("models", "5"))
	for i in range(1, 20):
		var p := "res://campaign/monsters/monster_%02d/monster_%02d.glb" % [i, i]
		if ResourceLoader.exists(p):
			out.append(p)
		if out.size() >= want:
			break
	return out


func _interior() -> void:
	var store: Variant = _scene.get("store")
	var map_id := String(_opts.get("map", ""))
	if store == null or map_id.is_empty() or not InteriorPack.has_campaign_pack():
		_result["interior_error"] = "no map or no interiors pack"
		return
	var iid := map_id.split("__")[0]
	var r := InteriorPack.load_dir(InteriorPack.campaign_dir(), [iid], {})
	if not r.ok:
		_result["interior_error"] = r.message
		return
	var sent := 0
	for c: Dictionary in r.value["commands"]:
		var d: Result = (store as StateStore).dispatch(Command.create(StringName(c["type"]), c["payload"], "dm"), CommandContext.new("dm", CommandContext.DM, 1000))
		if d.ok:
			sent += 1
	_result["interior_commands"] = sent
	var a: Result = (store as StateStore).dispatch(Command.create(TableModule.MAP_ACTIVATE, {"map": map_id}, "dm"), CommandContext.new("dm", CommandContext.DM, 1000))
	_result["interior_active"] = a.ok
	# the party on the floor: six heroes near the middle of the map
	var m: Dictionary = TableData.maps((store as StateStore).state).get(map_id, {})
	var grid: Dictionary = m.get("grid", {})
	var size: Array = m.get("image_size", [2048, 2048])
	var cell := float(grid.get("cell_px", 128.0))
	var cx := float(size[0]) / cell * 0.5
	var cy := float(size[1]) / cell * 0.5
	var i := 0
	var six: Array[String] = HERO_MODELS.duplicate()
	six.append("avander")
	for h: String in six:
		_token(store, map_id, {"id": "h%d" % i, "name": "Hero %d" % i, "owner": "p_%d" % i, "model": h, "color": "e3ac5c",
			"at": [cx - 1.5 + float(i % 3), cy - 0.5 + float(i >= 3)], "size": "small" if h == "brisky" else "medium",
			"anim_set": "adventure", "hp_visible": "party", "hp": {"cur": 20, "max": 20}})
		i += 1


func _token(store: Variant, map_id: String, tok: Dictionary) -> void:
	var r: Result = (store as StateStore).dispatch(Command.create(TokenModule.CREATE, {"map": map_id, "token": tok}, "dm"), CommandContext.new("dm", CommandContext.DM, 1000))
	if not r.ok:
		push_warning("perf probe: token %s refused: %s" % [String(tok.get("id", "")), r.message])


## The table camera: the angled diorama view the table demo uses, or the whole board for an interior.
func _table_camera(yaw_extra: float) -> void:
	var v: Variant = _scene.get("view")
	if v == null:
		return
	var cam: TableCamera = (v as TableView).camera
	cam.set_tactical(false)
	cam.set_photo(false)
	if _target == "interior":
		cam.frame_rect((v as TableView).board.world_rect)
		cam.pitch = -46.0
		cam.yaw = 18.0 + yaw_extra
	else:
		cam.target = (v as TableView).world_of(Vector2(13.5, 7.5))
		cam.yaw = 18.0 + yaw_extra
		cam.pitch = -44.0
		cam.distance = 26.0
	cam.snap_now()


func _measure() -> void:
	var frames := int(_opts.get("frames", "900"))
	_viewports.clear()
	_viewports.append(get_viewport().get_viewport_rid())
	for sv: Node in _all(get_tree().root, "SubViewport"):
		_viewports.append((sv as SubViewport).get_viewport_rid())
	for rid in _viewports:
		RenderingServer.viewport_set_measure_render_time(rid, true)
	_window()
	for i in 20:
		await get_tree().process_frame
	var interval: Array[float] = []
	var process: Array[float] = []
	var physics: Array[float] = []
	var cpu_render: Array[float] = []
	var gpu: Array[float] = []
	var draws: Array[float] = []
	var prims: Array[float] = []
	var objs: Array[float] = []
	var pipe0 := _pipelines()
	var orbit := _opts.has("orbit")
	# --moves=N: every N frames the DM moves a hero one square and back (what QA's soak does every 0.5 s):
	# the command's own cost, and the frames that follow it, against the frames that don't
	var move_every := int(_opts.get("moves", "0"))
	var store: Variant = _scene.get("store") if _scene != null else null
	var move_ms: Array[float] = []
	var after_move: Array[float] = []
	var quiet: Array[float] = []
	var since_move := 1000
	var flip := false
	var last := Time.get_ticks_usec()
	for i in frames:
		if move_every > 0 and store != null and i % move_every == 0:
			flip = not flip
			var tm := Time.get_ticks_usec()
			var mover := "avander" if _target != "interior" else "h0"
			var map_id := SampleDungeon.MAP_ID if _target != "interior" else String(_opts.get("map", ""))
			var tok: Dictionary = TableData.item(TableData.map_of((store as StateStore).state, map_id), "tokens", mover)
			var at := TableData.token_pos(tok)
			var to := at + (Vector2(1, 0) if flip else Vector2(-1, 0))
			(store as StateStore).dispatch(Command.create(TokenModule.MOVE, {"map": map_id, "id": mover, "path": [[at.x, at.y], [to.x, to.y]]}, "dm"), CommandContext.new("dm", CommandContext.DM, Time.get_ticks_msec()))
			move_ms.append(float(Time.get_ticks_usec() - tm) / 1000.0)
			since_move = 0
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		interval.append(float(now - last) / 1000.0)
		if move_every > 0:
			if since_move <= 2:
				after_move.append(float(now - last) / 1000.0)
			else:
				quiet.append(float(now - last) / 1000.0)
			since_move += 1
		last = now
		process.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
		physics.append(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
		var c := RenderingServer.get_frame_setup_time_cpu()
		var gg := 0.0
		for rid in _viewports:
			c += RenderingServer.viewport_get_measured_render_time_cpu(rid)
			gg += RenderingServer.viewport_get_measured_render_time_gpu(rid)
		cpu_render.append(c)
		gpu.append(gg)
		draws.append(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
		prims.append(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
		objs.append(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
		if orbit and _target in ["table", "table_crowd", "interior"]:
			_table_camera(float(i) * 0.2)
	var win := get_window().size
	_result["window"] = "%dx%d" % [win.x, win.y]
	_result["screen"] = "%dx%d" % [DisplayServer.screen_get_size().x, DisplayServer.screen_get_size().y]
	# every viewport that draws: its size, 3D scale and the 3D size that results (what Resolution + FSR give)
	var vps: Array = []
	for vp: Viewport in [get_viewport() as Viewport] + _subviewports():
		# pixels: a Window's own size (its visible rect is in canvas units when the UI is scaled), a SubViewport's size
		var size := Vector2((vp as Window).size) if vp is Window else Vector2((vp as SubViewport).size)
		vps.append({"name": String(vp.name), "size": "%dx%d" % [int(size.x), int(size.y)],
			"scale_3d": snappedf(vp.scaling_3d_scale, 0.001), "mode_3d": vp.scaling_3d_mode,
			"render_3d": "%dx%d" % [roundi(size.x * vp.scaling_3d_scale), roundi(size.y * vp.scaling_3d_scale)],
			"msaa_3d": vp.msaa_3d, "update": (vp as SubViewport).render_target_update_mode if vp is SubViewport else -1})
	_result["viewports"] = vps
	_result["vsync"] = DisplayServer.window_get_vsync_mode()
	_result["max_fps"] = Engine.max_fps
	_result["frames"] = frames
	_result["frame_ms"] = _stats(interval)
	_result["fps_avg"] = snappedf(1000.0 / maxf(_mean(interval), 0.001), 0.1)
	_result["over_33ms"] = _count_over(interval, 33.3)
	_result["over_50ms"] = _count_over(interval, 50.0)
	_result["over_100ms"] = _count_over(interval, 100.0)
	_result["main_process_ms"] = _stats(process)
	_result["physics_ms"] = _stats(physics)
	_result["render_cpu_ms"] = _stats(cpu_render)
	_result["gpu_ms"] = _stats(gpu)
	_result["draw_calls"] = _stats(draws)
	_result["primitives"] = _stats(prims)
	_result["objects"] = _stats(objs)
	_result["pipelines_compiled_measuring"] = _pipelines() - pipe0
	if move_every > 0:
		_result["moves"] = move_ms.size()
		_result["move_dispatch_ms"] = _stats(move_ms)
		_result["frame_ms_after_move"] = _stats(after_move)
		_result["frame_ms_quiet"] = _stats(quiet)
		_result["store_strict"] = bool((store as StateStore).strict) if store != null else false
	_result["vram_mb"] = snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 0.1)
	_result["texture_mb"] = snappedf(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0, 0.1)
	_result["buffer_mb"] = snappedf(Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0, 0.1)
	_result["ram_static_mb"] = snappedf(Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0, 0.1)
	_result["nodes"] = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	_result["physics_active"] = int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS))
	_result["viewports_measured"] = _viewports.size()
	_result["scene_makeup"] = _makeup(get_tree().root)


func _pipelines() -> float:
	return Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_CANVAS) \
		+ Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_MESH) \
		+ Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_SURFACE) \
		+ Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_DRAW) \
		+ Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_SPECIALIZATION)


func _pipelines_by_kind() -> Dictionary:
	return {"canvas": Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_CANVAS),
		"mesh": Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_MESH),
		"surface": Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_SURFACE),
		"draw": Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_DRAW),
		"specialization": Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_SPECIALIZATION)}


## What the scene is made of: the counts that decide draw calls (per-part meshes, shadowed lights, labels).
static func _makeup(root: Node) -> Dictionary:
	var out := {"mesh_instances": 0, "multimesh_instances": 0, "multimesh_instances_total": 0, "shadow_casting_meshes": 0,
		"omni": 0, "omni_shadow": 0, "spot": 0, "spot_shadow": 0, "directional": 0, "particles": 0, "label3d": 0,
		"distinct_meshes": 0, "distinct_materials": 0}
	var meshes := {}
	var mats := {}
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		var gi := n as GeometryInstance3D
		if gi != null and gi.is_visible_in_tree():
			if gi.material_override != null:
				mats[gi.material_override.get_rid()] = true
			if gi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				out["shadow_casting_meshes"] = int(out["shadow_casting_meshes"]) + 1
		var mi := n as MeshInstance3D
		if mi != null and mi.is_visible_in_tree():
			out["mesh_instances"] = int(out["mesh_instances"]) + 1
			if mi.mesh != null:
				meshes[mi.mesh.get_rid()] = true
		var mm := n as MultiMeshInstance3D
		if mm != null and mm.is_visible_in_tree():
			out["multimesh_instances"] = int(out["multimesh_instances"]) + 1
			if mm.multimesh != null:
				var count := mm.multimesh.visible_instance_count if mm.multimesh.visible_instance_count >= 0 else mm.multimesh.instance_count
				out["multimesh_instances_total"] = int(out["multimesh_instances_total"]) + count
		var light := n as Light3D
		if light != null and light.is_visible_in_tree():
			var key := "omni" if light is OmniLight3D else ("spot" if light is SpotLight3D else "directional")
			out[key] = int(out[key]) + 1
			if light.shadow_enabled and key != "directional":
				out[key + "_shadow"] = int(out[key + "_shadow"]) + 1
		if (n is GPUParticles3D or n is CPUParticles3D) and (n as Node3D).is_visible_in_tree():
			out["particles"] = int(out["particles"]) + 1
		if n is Label3D and (n as Node3D).is_visible_in_tree():
			out["label3d"] = int(out["label3d"]) + 1
	out["distinct_meshes"] = meshes.size()
	out["distinct_materials"] = mats.size()
	return out


func _window() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = int(_opts.get("cap", "0"))
	var s := String(_opts.get("size", "2560x1440"))
	if s.contains("x"):
		var wh := s.split("x")
		var want := Vector2i(int(wh[0]), int(wh[1]))
		if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		if DisplayServer.window_get_size() != want:
			DisplayServer.window_set_size(want)
			DisplayServer.window_set_position(Vector2i(0, 0))


## --fx_sweep: what each effect costs on this view. Every Environment in the scene has the effect turned off,
## 30 frames pass, 150 are sampled, then it is turned back on; shadows the same per kind of light. "base" is
## sampled first and again last, so drift shows.
func _fx_sweep() -> void:
	var envs: Array[Environment] = []
	for n: Node in _all(get_tree().root, "WorldEnvironment"):
		var e := (n as WorldEnvironment).environment
		if e != null and not envs.has(e):
			envs.append(e)
	for n: Node in _all(get_tree().root, "Camera3D"):
		var e := (n as Camera3D).environment
		if e != null and not envs.has(e):
			envs.append(e)
	var out := {"environments": envs.size(), "base": await _gpu_sample()}
	for fx: String in ["ssao", "ssil", "ssr", "sdfgi", "volumetric_fog", "glow", "fog"]:
		var prop := fx + "_enabled"
		var was: Array[bool] = []
		var any := false
		for e: Environment in envs:
			var v := bool(e.get(prop))
			was.append(v)
			any = any or v
		if not any:
			out[fx] = "off already"
			continue
		for e: Environment in envs:
			e.set(prop, false)
		out[fx] = await _gpu_sample()
		for k in envs.size():
			envs[k].set(prop, was[k])
	for kind: String in ["OmniLight3D", "SpotLight3D", "DirectionalLight3D"]:
		var lit: Array[Light3D] = []
		for n: Node in _all(get_tree().root, kind):
			if (n as Light3D).shadow_enabled and (n as Light3D).is_visible_in_tree():
				lit.append(n as Light3D)
		if lit.is_empty():
			continue
		for l: Light3D in lit:
			l.shadow_enabled = false
		var r := await _gpu_sample()
		r["lights"] = lit.size()
		out["shadows_" + kind] = r
		for l: Light3D in lit:
			l.shadow_enabled = true
	out["base_again"] = await _gpu_sample()
	_result["fx_sweep"] = out


func _gpu_sample() -> Dictionary:
	for i in 30:
		await get_tree().process_frame
	var gpu: Array[float] = []
	var frame: Array[float] = []
	var draws: Array[float] = []
	var last := Time.get_ticks_usec()
	for i in 150:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		frame.append(float(now - last) / 1000.0)
		last = now
		var gg := 0.0
		for rid in _viewports:
			gg += RenderingServer.viewport_get_measured_render_time_gpu(rid)
		gpu.append(gg)
		draws.append(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var g := _stats(gpu)
	return {"gpu_p50": g["p50"], "gpu_p95": g["p95"], "frame_p50": _stats(frame)["p50"], "draws": _stats(draws)["p50"]}


func _subviewports() -> Array:
	var out: Array = []
	for n: Node in _all(get_tree().root, "SubViewport"):
		out.append(n)
	return out


static func _all(n: Node, cls: String) -> Array[Node]:
	var out: Array[Node] = []
	if n.is_class(cls):
		out.append(n)
	for c in n.get_children():
		out.append_array(_all(c, cls))
	return out


static func _stats(values: Array[float]) -> Dictionary:
	if values.is_empty():
		return {}
	var s := values.duplicate()
	s.sort()
	return {"avg": snappedf(_mean(values), 0.01), "p50": snappedf(_pct(s, 0.5), 0.01), "p95": snappedf(_pct(s, 0.95), 0.01),
		"p99": snappedf(_pct(s, 0.99), 0.01), "max": snappedf(float(s[s.size() - 1]), 0.01)}


static func _mean(values: Array[float]) -> float:
	var t := 0.0
	for v in values:
		t += v
	return t / maxf(values.size(), 1)


static func _pct(sorted: Array, p: float) -> float:
	return float(sorted[clampi(int(ceil(p * sorted.size())) - 1, 0, sorted.size() - 1)])


static func _count_over(values: Array[float], limit: float) -> int:
	var n := 0
	for v in values:
		if v > limit:
			n += 1
	return n


static func _ms(usec: int) -> float:
	return snappedf(float(usec) / 1000.0, 0.1)


static func _parse(args: PackedStringArray) -> Dictionary:
	var out := {}
	for a in args:
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			out[kv[0]] = kv[1] if kv.size() > 1 else "1"
	return out
