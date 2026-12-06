extends Node3D
## Environment demo and contact sheets (env_nature): shows EnvLibrary kinds, EnvGround and EnvWater, takes
## screenshots and measures frame time and video memory. Run in a private mirror (never the shared folder):
##   bash tools/dev/mirror_test.sh envnature --with=assets,campaign --scene=res://game/env/demo/env_demo.tscn -- \
##       --mode=kinds|map|water --map=res://campaign/interiors/<file>.scene.json --tier=high|low \
##       --light=day|night|golden --shot=<folder> --perf
## Writes JPGs (1920x1080 window, vsync off; --res=WxH) to --shot (default user://env_shots) and a perf line ("ENV_PERF ...") to the log, then quits.

const KINDS := ["tree_oak", "tree_pine", "bush", "log", "stump", "boulder", "rock_pile", "tall_grass", "flowers",
	"fern", "sapling", "mossy_rock", "fallen_tree", "undergrowth", "pool", "coast_rocks", "stalagmite", "crystal_cluster", "glow_mushrooms"]

var args: Dictionary = {}
var cam: Camera3D
var sun: DirectionalLight3D
var env: Environment
var shots: Array[Dictionary] = []   # {"name", "pos", "look"}
var frame := 0
var perf_frames: Array[float] = []
var _t0 := 0


func _ready() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	# a fixed 1920x1080 window with vsync off, so frame times are the real cost (not the monitor's refresh)
	var res := String(args.get("res", "1920x1080")).split("x")
	if res.size() == 2 and DisplayServer.get_name() != "headless":
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(Vector2i(int(res[0]), int(res[1])))
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 0
	var tier := String(args.get("tier", "high"))
	EnvLibrary.set_tier(tier)
	EnvGround.set_tier(tier)
	EnvLibrary.set_wind(Vector2(0.8, 0.6), float(args.get("wind", "1.0")), 1.0)
	_lights(String(args.get("light", "day")), tier)
	match String(args.get("mode", "kinds")):
		"kinds":
			_kinds_sheet()
		"map":
			_map(String(args.get("map", "")))
		"water":
			_water_demo()
	_t0 = Time.get_ticks_msec()


func _lights(kind: String, tier: String) -> void:
	var we := WorldEnvironment.new()
	env = Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sky.sky_material = sm
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.ssao_enabled = tier != "low"
	env.ssr_enabled = tier == "high" or tier == "ultra"
	env.ssil_enabled = tier == "high" or tier == "ultra"
	env.glow_enabled = true
	env.glow_intensity = 0.4
	env.fog_enabled = true
	env.fog_density = 0.002
	env.fog_sky_affect = 0.3
	we.environment = env
	add_child(we)
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 120.0
	add_child(sun)
	match kind:
		"night":
			sm.sky_top_color = Color(0.02, 0.03, 0.07)
			sm.sky_horizon_color = Color(0.06, 0.08, 0.14)
			sm.ground_horizon_color = Color(0.03, 0.04, 0.06)
			sm.ground_bottom_color = Color(0.01, 0.01, 0.02)
			sun.light_color = Color(0.55, 0.65, 1.0)
			sun.light_energy = 0.35
			sun.rotation_degrees = Vector3(-38, 30, 0)
			env.ambient_light_energy = 0.4
		"golden":
			sm.sky_top_color = Color(0.25, 0.38, 0.6)
			sm.sky_horizon_color = Color(0.95, 0.68, 0.42)
			sun.light_color = Color(1.0, 0.78, 0.52)
			sun.light_energy = 1.6
			sun.rotation_degrees = Vector3(-18, -60, 0)
		_:
			sm.sky_top_color = Color(0.3, 0.48, 0.78)
			sm.sky_horizon_color = Color(0.68, 0.76, 0.84)
			sun.light_energy = 1.25
			sun.rotation_degrees = Vector3(-48, -35, 0)
	cam = Camera3D.new()
	cam.fov = 45.0
	cam.far = 800.0
	add_child(cam)


## A sheet of every nature kind, three seeds each, on a strip of ground.
func _kinds_sheet() -> void:
	var gap := 6.0
	var rect := Rect2(-6.0, -6.0, gap * 3.0 + 12.0, gap * KINDS.size() + 12.0)
	var g := EnvGround.build_for_map([], 1.524, rect, {"cover": true, "tall_grass": false, "grid": {"visible": false}, "density": 0.5})
	if g != null:
		add_child(g)
	var row := 0
	for kind: String in KINDS:
		var found := EnvLibrary.has(kind)
		print("ENV_KIND %s available=%s" % [kind, found])
		for i in 3:
			var n := EnvLibrary.build(kind, {"footprint_m": _footprint(kind)}, 100 + i * 17)
			if n == null:
				continue
			n.position = Vector3(i * gap, 0.0, row * gap)
			add_child(n)
		shots.append({"name": "kind_%s" % kind, "pos": Vector3(gap * 1.0, 6.5, row * gap + 11.0), "look": Vector3(gap * 1.0, 1.4, row * gap)})
		row += 1
	shots.append({"name": "kinds_overview", "pos": Vector3(gap * 1.0 + 30.0, 45.0, row * gap * 0.5 + 10.0), "look": Vector3(gap, 0.0, row * gap * 0.5)})


func _footprint(kind: String) -> Vector2:
	var sizes := {"tree_oak": [1.6, 1.6], "tree_pine": [1.2, 1.2], "bush": [0.8, 0.8], "log": [1.6, 0.5], "stump": [0.5, 0.5],
		"boulder": [1.0, 1.0], "rock_pile": [1.0, 1.0], "tall_grass": [1.0, 1.0], "flowers": [1.0, 1.0], "pool": [2.0, 1.6]}
	var s: Array = sizes.get(kind, [1.0, 1.0])
	return Vector2(float(s[0]), float(s[1])) * 1.524


## A campaign map: ground, water and cover from its terrain, its props from EnvLibrary (or the table's
## primitive builder for kinds no catalog has yet).
func _map(path: String) -> void:
	var text := FileAccess.get_file_as_string(path)
	var data: Variant = JSON.parse_string(text)
	if not (data is Dictionary):
		print("ENV_DEMO cannot read ", path)
		return
	var d: Dictionary = data
	var m: Dictionary = d.get("map", {})
	var mpc := 1.524
	var rect := Rect2(0, 0, float(m.get("cols", 20)) * mpc, float(m.get("rows", 20)) * mpc)
	var t0 := Time.get_ticks_usec()
	var g := EnvGround.build_for_map(d.get("terrain", {}), mpc, rect, {"grid": {"visible": true}})
	print("ENV_GROUND built in %.0f ms" % ((Time.get_ticks_usec() - t0) / 1000.0))
	if g != null:
		add_child(g)
		print("ENV_GROUND layers=%s cover=%d" % [str(g.get_meta(&"env_ground_layers")), EnvGround.cover_count(g)])
	var props: Variant = d.get("props", {})
	var items: Array = (props as Dictionary).values() if props is Dictionary else props
	var env_n := 0
	var prim_n := 0
	t0 = Time.get_ticks_usec()
	for pv: Variant in items:
		var rec: Dictionary = pv
		var kind := String(rec.get("def", ""))
		var node: Node3D = null
		if kind == "pool" and EnvGround.is_water(d.get("terrain", {}), mpc, Vector2(float(rec.get("x", 0)), float(rec.get("y", 0))) * mpc):
			continue
		if EnvLibrary.has(kind):
			var sz: Array = rec.get("size", [1, 1])
			node = EnvLibrary.build(kind, {"footprint_m": Vector2(float(sz[0]), float(sz[1])) * 1.524, "tint": String(rec.get("color", ""))}, int(rec.get("seed", 0)))
			env_n += 1
		else:
			node = PropBuilder.build(kind, rec)["node"]
			prim_n += 1
		if node == null:
			continue
		node.position = Vector3(float(rec.get("x", 0.0)) * mpc, 0.0, float(rec.get("y", 0.0)) * mpc)
		node.rotation = Vector3(0, -deg_to_rad(float(rec.get("rot", 0.0))), 0)
		node.scale = Vector3.ONE * float(rec.get("scale", 1.0))
		add_child(node)
	print("ENV_PROPS env=%d primitive=%d built in %.0f ms" % [env_n, prim_n, (Time.get_ticks_usec() - t0) / 1000.0])
	var c := rect.get_center()
	var span := maxf(rect.size.x, rect.size.y)
	var tag := path.get_file().get_basename().get_basename()   # "<map>.scene.json" -> "<map>"
	shots.append({"name": tag + "_overview", "pos": Vector3(c.x, span * 0.85, c.y + span * 0.55), "look": Vector3(c.x, 0.0, c.y)})
	shots.append({"name": tag + "_close", "pos": Vector3(c.x - 6.0, 9.0, c.y + 14.0), "look": Vector3(c.x, 0.0, c.y)})
	var at: Variant = args.get("at", "")
	if String(at) != "":
		var xy := String(at).split(",")
		var p := Vector2(float(xy[0]), float(xy[1])) * mpc
		shots.append({"name": tag + "_at", "pos": Vector3(p.x - 4.0, 8.0, p.y + 11.0), "look": Vector3(p.x, 0.0, p.y)})


## A river crossing a bank, a pond and a pool prop, for the water look.
func _water_demo() -> void:
	var mpc := 1.524
	var terrain := [{"kind": "river", "poly": [[0, 8], [14, 8], [14, 13], [0, 13]]}, {"kind": "river", "poly": [[17, 8], [30, 8], [30, 13], [17, 13]]},
		{"kind": "mud", "poly": [[0, 7], [30, 7], [30, 8], [0, 8]]}, {"kind": "road", "poly": [[14, 0], [17, 0], [17, 20], [14, 20]]},
		{"kind": "pond", "poly": [[3, 15], [9, 14], [11, 18], [5, 19.5], [2, 18]]}, {"kind": "tall_grass", "poly": [[20, 14], [29, 14], [29, 20], [20, 20]]},
		{"kind": "undergrowth", "poly": [[0, 0], [10, 0], [10, 6], [0, 6]]}]
	var rect := Rect2(0, 0, 30 * mpc, 20 * mpc)
	var g := EnvGround.build_for_map(terrain, mpc, rect, {})
	if g != null:
		add_child(g)
	var p := EnvLibrary.build("pool", {"footprint_m": Vector2(2.0, 1.6) * mpc}, 3)
	if p != null:
		p.position = Vector3(24 * mpc, 0, 4 * mpc)
		add_child(p)
	for i in 4:
		var t := EnvLibrary.build("tree_oak" if i % 2 == 0 else "tree_pine", {"footprint_m": Vector2(1.6, 1.6) * mpc}, i)
		if t != null:
			t.position = Vector3((3 + i * 6) * mpc, 0, 3.5 * mpc)
			add_child(t)
	var r := EnvLibrary.build("boulder", {"footprint_m": Vector2(1.0, 1.0) * mpc}, 5)
	if r != null:
		r.position = Vector3(8 * mpc, 0, 10.5 * mpc)
		add_child(r)
	shots.append({"name": "water_river", "pos": Vector3(10 * mpc, 7.0, 17 * mpc), "look": Vector3(12 * mpc, 0.0, 10.5 * mpc)})
	shots.append({"name": "water_overview", "pos": Vector3(15 * mpc, 30.0, 32 * mpc), "look": Vector3(15 * mpc, 0.0, 10 * mpc)})
	shots.append({"name": "water_pond", "pos": Vector3(6 * mpc, 6.0, 24 * mpc), "look": Vector3(6 * mpc, 0.0, 16.5 * mpc)})


func _process(delta: float) -> void:
	frame += 1
	if frame > 30:
		perf_frames.append(delta * 1000.0)
	if shots.is_empty():
		if frame > 5:
			get_tree().quit()
		return
	var s: Dictionary = shots[0]
	cam.position = s["pos"]
	cam.look_at(s["look"], Vector3.UP)
	# let the textures stream in and the frame settle, then take the shot
	if frame >= int(args.get("settle", "150")):
		var img := get_viewport().get_texture().get_image()
		var dir := String(args.get("shot", "user://env_shots"))
		DirAccess.make_dir_recursive_absolute(dir)
		var path := dir.path_join("%s_%s_%s_%s.jpg" % [String(args.get("mode", "kinds")), s["name"],
			String(args.get("light", "day")), String(args.get("tier", "high"))])
		img.save_jpg(path, 0.88)
		print("ENV_SHOT ", ProjectSettings.globalize_path(path))
		_perf(String(s["name"]))
		shots.pop_front()
		frame = 0
		perf_frames.clear()
		_t0 = Time.get_ticks_msec()


func _perf(name: String) -> void:
	var avg := 0.0
	var worst := 0.0
	for f in perf_frames:
		avg += f
		worst = maxf(worst, f)
	avg /= maxf(perf_frames.size(), 1)
	var vram := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0
	var tex := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0
	var prims := Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
	var draws := Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	print("ENV_PERF %s tier=%s frames=%d avg_ms=%.2f worst_ms=%.2f vram_mb=%.0f tex_mb=%.0f prims=%d draws=%d" % [name,
		String(args.get("tier", "high")), perf_frames.size(), avg, worst, vram, tex, prims, draws])
