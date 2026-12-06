extends Node
## Building kit render harness (game/env/buildings): contact sheets of every recipe, the village buildings from
## several angles and times of day, their states (looted, burned, wet, snow, cut away, seeds), whole maps laid
## out from a buildings list, and what it all costs on a Graphics tier. Lit with LooksLibrary, on EnvGround
## when this PC has the ground textures (else a plain demo ground).
##
##   Godot --path <repo> res://game/env/buildings/demo/buildings_demo.tscn -- --render <absolute folder>
##   ... --sheets kinds,angles,states,checks,maps,perf   which sheets (default kinds,angles,states); JPG
##   ... --tier low|medium|high|ultra             (default high)
##   ... --cell 480x300                           one picture's size
##   ... --recipes a,b                            the rows of the angles sheet (default: the village set)
##   ... --list <path to a buildings list> --maps id,id   maps to lay out ({maps: {id: [entries]}, palisades})
##   ... --walkin-suffix _looted                  walk-in shells use <kind><suffix> when the catalogue has it
## Without --render it shows one cottage at dusk.

const MPC := 1.524
const REGION := "greenhaven"
const ANGLE_RECIPES: Array[String] = ["cottage_timber_thatch", "cottage_stone_thatch", "cottage_plaster_slate", "cottage_log",
	"cottage_looted", "cottage_looted_stone", "cottage_herbalist", "house_jetty", "barn_planks", "barn_looted", "well_shingle",
	"great_hall", "tavern_large", "watchtower_stone", "palisade_gate", "palisade_patched", "bridge_stone", "dock_timber",
	"stronghold_gate"]
## The columns of the angles sheet: [label, yaw degrees (0 = from the south), elevation, time, lit, cutaway, closeness].
const ANGLES: Array = [["street, south", 0.0, 7.0, "day", 0.0, 0.0, 0.78], ["three-quarter", 38.0, 24.0, "day", 0.0, 0.0, 0.85],
	["from the back", 205.0, 18.0, "day", 0.0, 0.0, 0.85], ["table view", 15.0, 58.0, "day", 0.0, 0.0, 0.9],
	["dawn", -35.0, 16.0, "dawn", 0.3, 0.0, 0.85], ["dusk, lit", 38.0, 20.0, "dusk", 1.0, 0.0, 0.85],
	["night, lit", 38.0, 20.0, "night", 1.0, 0.0, 0.85], ["cut away", 15.0, 58.0, "day", 0.0, 1.0, 0.9]]

var viewport: SubViewport
var env: Environment
var sun: DirectionalLight3D
var camera: Camera3D
var stage: Node3D
var ground: Node3D
var tier := "high"
var cell := Vector2i(480, 300)
var settle := 4
var _time := ""


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	tier = _arg(args, "--tier", "high")
	var c := _arg(args, "--cell", "")
	if c.contains("x"):
		cell = Vector2i(maxi(64, c.get_slice("x", 0).to_int()), maxi(64, c.get_slice("x", 1).to_int()))
	viewport = SubViewport.new()
	viewport.set_meta(&"gfx_ignore", true)
	viewport.own_world_3d = true
	viewport.size = cell
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_tier_viewport()
	add_child(viewport)
	var we := WorldEnvironment.new()
	we.set_meta(&"gfx_ignore", true)
	env = Environment.new()
	we.environment = env
	viewport.add_child(we)
	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 90.0
	sun.set_meta(&"gfx_ignore", true)
	viewport.add_child(sun)
	camera = Camera3D.new()
	camera.far = 900.0
	camera.fov = 40.0
	viewport.add_child(camera)
	camera.current = true
	stage = Node3D.new()
	stage.name = "Stage"
	viewport.add_child(stage)
	_make_ground(Rect2(-90, -90, 180, 180))
	var view := TextureRect.new()
	view.texture = viewport.get_texture()
	view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	view.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(view)
	var out := _arg(args, "--render", "")
	if out.is_empty():
		_light("dusk")
		var n := _place("cottage_timber_thatch", {}, 3)
		n.set_lit(1.0)
		_frame(_bounds(n), 38.0, 20.0, 0.85)
	else:
		_render_all.call_deferred(out)


func _arg(args: PackedStringArray, key: String, fallback: String) -> String:
	var i := args.find(key)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else fallback


func _tier_viewport() -> void:
	var low := tier == "low"
	viewport.msaa_3d = Viewport.MSAA_DISABLED if low else Viewport.MSAA_4X
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if low else Viewport.SCREEN_SPACE_AA_DISABLED
	viewport.use_debanding = true
	viewport.mesh_lod_threshold = 4.0 if low else 1.0
	viewport.anisotropic_filtering_level = Viewport.ANISOTROPY_2X if low else Viewport.ANISOTROPY_8X
	viewport.positional_shadow_atlas_size = 2048 if low else 4096
	RenderingServer.directional_shadow_atlas_set_size(2048 if low else 4096, true)
	var filter := RenderingServer.SHADOW_QUALITY_SOFT_LOW if low else RenderingServer.SHADOW_QUALITY_SOFT_HIGH
	RenderingServer.directional_soft_shadow_filter_set_quality(filter)
	RenderingServer.positional_soft_shadow_filter_set_quality(filter)


func _make_ground(rect: Rect2) -> void:
	if ground != null:
		ground.queue_free()
		ground = null
	if EnvGround.available("grass"):
		EnvGround.set_tier(tier)
		ground = EnvGround.build_for_map([], MPC, rect, {"cover": false, "tall_grass": false})
	if ground == null:
		var mi := MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.size = rect.size
		mi.mesh = plane
		mi.position = Vector3(rect.get_center().x, 0.0, rect.get_center().y)
		var m := ShaderMaterial.new()
		m.shader = load("res://game/looks/demo/demo_ground.gdshader") as Shader
		mi.material_override = m
		ground = Node3D.new()
		ground.add_child(mi)
	ground.name = "Ground"
	viewport.add_child(ground)


func _light(time: String) -> void:
	if time == _time:
		return
	_time = time
	LooksLibrary.apply(env, sun, LooksLibrary.preset(REGION, time, "clear", "outdoor"), tier)
	sun.shadow_enabled = true
	settle = 10 if env.sdfgi_enabled else 4


## A building of `recipe_id` on the stage at `at`, built with `params` and `seed_value`.
func _place(recipe_id: String, params: Dictionary, seed_value: int, at: Vector3 = Vector3.ZERO, yaw_deg: float = 0.0) -> BuildingNode:
	var ps := load("res://game/env/buildings/scenes/%s.tscn" % recipe_id) as PackedScene
	if ps == null:
		return null
	var n := ps.instantiate() as BuildingNode
	n.env_build(params, seed_value)
	n.position = at
	n.rotation_degrees.y = yaw_deg
	stage.add_child(n)
	return n


func _place_kind(kind: String, params: Dictionary, seed_value: int, at: Vector3, yaw_deg: float = 0.0) -> Node3D:
	var n := BuildingCatalog.build(kind, params, seed_value)
	if n == null:
		return null
	n.position = at
	n.rotation_degrees.y = yaw_deg
	stage.add_child(n)
	return n


func _clear() -> void:
	for c: Node in stage.get_children():
		stage.remove_child(c)
		c.queue_free()


static func _bounds(n: Node3D) -> AABB:
	var out := AABB()
	var first := true
	for c: Node in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh == null or mi.name == &"Far":
			continue
		var b := mi.global_transform * mi.mesh.get_aabb() if mi.is_inside_tree() else mi.mesh.get_aabb()
		out = b if first else out.merge(b)
		first = false
	return out


## Points the camera at `box` from `yaw_deg` (0 = from the south, +z) and `elev_deg`, close enough to fill
## the picture (`closeness` < 1 crops tighter).
func _frame(box: AABB, yaw_deg: float, elev_deg: float, closeness: float) -> void:
	var yaw := deg_to_rad(yaw_deg)
	var el := deg_to_rad(elev_deg)
	var dir := Vector3(sin(yaw) * cos(el), sin(el), cos(yaw) * cos(el))
	var r := box.size.length() * 0.5
	var d := r / sin(deg_to_rad(camera.fov * 0.5)) * closeness
	var target := box.get_center() - Vector3(0, box.size.y * 0.08, 0)
	var eye := target + dir * d
	eye.y = maxf(eye.y, 1.2)
	camera.look_at_from_position(eye, target, Vector3.UP)
	sun.directional_shadow_max_distance = maxf(60.0, d + r * 2.0)


func _capture() -> Image:
	for i in settle:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	return viewport.get_texture().get_image()


# ------------------------------------------------------------------------------------------------ sheets

func _render_all(out: String) -> void:
	DirAccess.make_dir_recursive_absolute(out)
	var args := OS.get_cmdline_user_args()
	var kinds := _arg(args, "--sheets", "kinds,angles,states").split(",")
	if kinds.has("kinds"):
		await _sheet_kinds(out)
	if kinds.has("angles"):
		await _sheet_angles(out, args)
	if kinds.has("states"):
		await _sheet_states(out)
	if kinds.has("checks"):
		await _sheet_checks(out)
	if kinds.has("maps"):
		await _sheet_maps(out, args)
	if kinds.has("perf"):
		await _perf(out, args)
	print("buildings_demo: done")
	get_tree().quit()


func _sheet_kinds(out: String) -> void:
	_light("day")
	var cells: Array = []
	var labels: Array = []
	for rid: String in BuildingCatalog.recipes():
		if String(BuildingCatalog.recipe(rid).get("type", "")) == "model":
			continue
		_clear()
		var n := _place(rid, {}, 11)
		if n == null:
			continue
		await get_tree().process_frame
		_frame(_bounds(n), 38.0, 24.0, 0.85)
		cells.append(await _capture())
		labels.append("%s  (%d tris)" % [rid, n.triangle_count()])
	_clear()
	await _sheet(out.path_join("kinds_%s.png" % tier), "Every building recipe (day, seed 11)", cells, labels, 8)


func _sheet_angles(out: String, args: PackedStringArray) -> void:
	var rows: Array[String] = []
	var only := _arg(args, "--recipes", "")
	if only.is_empty():
		rows = ANGLE_RECIPES.duplicate()
	else:
		for r: String in only.split(","):
			rows.append(r)
	var per_sheet := 6
	var part := 0
	var i := 0
	while i < rows.size():
		var cells: Array = []
		var labels: Array = []
		for rid: String in rows.slice(i, i + per_sheet):
			_clear()
			var n := _place(rid, {}, 5)
			if n == null:
				continue
			await get_tree().process_frame
			var box := _bounds(n)
			for a: Array in ANGLES:
				_light(String(a[3]))
				n.set_lit(float(a[4]))
				n.set_cutaway(float(a[5]))
				_frame(box, float(a[1]), float(a[2]), float(a[6]))
				cells.append(await _capture())
				labels.append("%s: %s" % [rid, String(a[0])])
		await _sheet(out.path_join("angles_%d_%s.png" % [part, tier]), "Village buildings from every side, dawn to night, and cut away", cells, labels, ANGLES.size())
		part += 1
		i += per_sheet
	_clear()


func _sheet_states(out: String) -> void:
	var cells: Array = []
	var labels: Array = []
	_light("day")
	# Variety: one recipe, eight seeds.
	for s in 8:
		_clear()
		var n := _place("cottage_timber_thatch", {}, 100 + s)
		await get_tree().process_frame
		_frame(_bounds(n), 38.0, 22.0, 0.85)
		cells.append(await _capture())
		labels.append("timber cottage, seed %d" % (100 + s))
	# States of one footprint, and the walk-in params.
	var fp := {"footprint_m": [10.668, 10.668], "doors": [{"side": "s", "at": 0.0, "w": 1.25, "id": "d"}]}
	var states: Array = [["intact", {}], ["looted", {"state": "looted"}], ["burned", {"state": "burned"}], ["repair", {"state": "repair"}],
		["walk-in, door open", {"interior": "none", "door_open": 1.0}], ["walk-in, cut away", {"interior": "none", "door_open": 1.0, "cut": 1.0}]]
	for st: Array in states:
		_clear()
		var params := fp.duplicate(true)
		params.merge(st[1] as Dictionary, true)
		var n := _place("cottage_stone_thatch", params, 7)
		await get_tree().process_frame
		_frame(_bounds(n), 25.0, 30.0 if float(params.get("cut", 0.0)) < 0.5 else 55.0, 0.85)
		cells.append(await _capture())
		labels.append("stone cottage, " + String(st[0]))
	# Weather on shared materials.
	for w: Array in [["dry", 0.0, 0.0], ["wet", 1.0, 0.0], ["snow", 0.2, 0.9]]:
		_clear()
		var n := _place("cottage_timber_shingle", {}, 4)
		BuildingMaterials.set_weather(float(w[1]), float(w[2]))
		await get_tree().process_frame
		_frame(_bounds(n), 38.0, 22.0, 0.85)
		cells.append(await _capture())
		labels.append("weather: " + String(w[0]))
	BuildingMaterials.set_weather(0.0, 0.0)
	# Doors.
	for amount: float in [0.0, 0.5, 1.0]:
		_clear()
		var n := _place("barn_planks", {}, 2)
		for id: String in n.door_ids():
			n.set_door_open(id, amount)
		await get_tree().process_frame
		_frame(_bounds(n), -70.0, 14.0, 0.8)
		cells.append(await _capture())
		labels.append("barn doors %d%% (west side)" % int(amount * 100.0))
	_clear()
	await _sheet(out.path_join("states_%s.png" % tier), "Seeds, states, weather and doors", cells, labels, 8)


## A small sheet of single checks (3 per row): barn doors swinging out, the door lantern at night, looted
## debris, and an abandoned house at dusk (no lit windows, no smoke).
func _sheet_checks(out: String) -> void:
	var cells: Array = []
	var labels: Array = []
	# [label, recipe, params, seed, time, lit, door amount (-1 = leave), yaw, elevation]
	var shots: Array = [["barn doors 0% (west)", "barn_planks", {}, 2, "day", 0.0, 0.0, -70.0, 14.0],
		["barn doors 100% (west)", "barn_planks", {}, 2, "day", 0.0, 1.0, -70.0, 14.0],
		["boards barn doors 60%", "barn_boards", {}, 3, "day", 0.0, 0.6, -70.0, 14.0],
		["tavern lantern, night", "tavern_large", {}, 5, "night", 1.0, -1.0, 20.0, 12.0],
		["looted cottage debris", "cottage_looted", {}, 9, "day", 0.0, -1.0, 25.0, 26.0],
		["abandoned cottage, dusk", "cottage_timber_thatch", {"lived_in": false}, 6, "dusk", 1.0, -1.0, 38.0, 20.0]]
	for s: Array in shots:
		_clear()
		_light(String(s[4]))
		var n := _place(String(s[1]), (s[2] as Dictionary).duplicate(true), int(s[3]))
		if n == null:
			continue
		n.set_lit(float(s[5]))
		if float(s[6]) >= 0.0:
			for id: String in n.door_ids():
				n.set_door_open(id, float(s[6]))
		await get_tree().process_frame
		_frame(_bounds(n), float(s[7]), float(s[8]), 0.8)
		cells.append(await _capture())
		labels.append(String(s[0]))
	_clear()
	_light("day")
	await _sheet(out.path_join("checks_%s.png" % tier), "Checks: doors, lantern, debris, abandoned", cells, labels, 3)


# ------------------------------------------------------------------------------------------------ maps

## Lays one map of a buildings list out on the stage (x east, z south, 1 cell = MPC metres, the map's top-left
## corner at the origin). Returns the map's rectangle in metres.
func _layout_map(list: Dictionary, map_id: String, walkin_suffix: String) -> Rect2:
	_clear()
	var entries: Array = (list.get("maps", {}) as Dictionary).get(map_id, [])
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	var sum := Vector2.ZERO
	for v: Variant in entries:
		var e: Dictionary = v
		var kind := BuildingFit.kind_for_entry(e)
		var params := BuildingFit.params_for_entry(e, MPC)
		if bool(e.get("walk_in", false)) and not walkin_suffix.is_empty() and BuildingCatalog.has(kind + walkin_suffix):
			kind += walkin_suffix
		var c := BuildingFit.centre_cells(e)
		sum += c
		var r := BuildingFit.rect_of(e.get("footprint"))
		lo = Vector2(minf(lo.x, r.position.x), minf(lo.y, r.position.y))
		hi = Vector2(maxf(hi.x, r.end.x), maxf(hi.y, r.end.y))
		var n := _place_kind(kind, params, String(e.get("id", "")).hash(), Vector3(c.x * MPC, 0.0, c.y * MPC))
		if n != null and bool(e.get("walk_in", false)):
			n.set_meta(&"walk_in", true)
	var pal: Dictionary = (list.get("palisades", {}) as Dictionary).get(map_id, {})
	if not pal.is_empty():
		var inside := sum / maxf(1.0, float(entries.size())) if not entries.is_empty() else Vector2(INF, INF)
		var gate_kind := "palisade_gate" if entries.size() > 0 else "stronghold_gate"
		for pc: Dictionary in BuildingFit.palisade_pieces(pal, MPC, gate_kind, inside):
			var c: Vector2 = pc["centre_cells"]
			_place_kind(String(pc["kind"]), pc["params"], String(pc["id"]).hash(), Vector3(c.x * MPC, 0.0, c.y * MPC), float(pc["rot_deg"]))
			lo = Vector2(minf(lo.x, c.x - 2.0), minf(lo.y, c.y - 2.0))
			hi = Vector2(maxf(hi.x, c.x + 2.0), maxf(hi.y, c.y + 2.0))
	var st: Dictionary = (list.get("structures", {}) as Dictionary).get(map_id, {})
	for pc: Dictionary in BuildingFit.structure_pieces(st, MPC):
		var c: Vector2 = pc["centre_cells"]
		_place_kind(String(pc["kind"]), pc["params"], int(pc.get("seed", 0)), Vector3(c.x * MPC, 0.0, c.y * MPC), float(pc["rot_deg"]))
		lo = Vector2(minf(lo.x, c.x - 2.0), minf(lo.y, c.y - 2.0))
		hi = Vector2(maxf(hi.x, c.x + 2.0), maxf(hi.y, c.y + 2.0))
	if not is_finite(lo.x):
		return Rect2()
	return Rect2(lo * MPC, (hi - lo) * MPC)


func _sheet_maps(out: String, args: PackedStringArray) -> void:
	var path := _arg(args, "--list", "")
	var r := JsonUtil.read_file(path)
	if not r.ok or not (r.value is Dictionary):
		push_warning("buildings_demo: no buildings list at %s" % path)
		return
	var list: Dictionary = r.value
	var ids: Array[String] = []
	var only := _arg(args, "--maps", "")
	for id: String in ((list.get("maps", {}) as Dictionary).keys() if only.is_empty() else Array(only.split(","))):
		ids.append(id)
	var suffix := _arg(args, "--walkin-suffix", "")
	var old_cell := cell
	cell = Vector2i(960, 600)
	viewport.size = cell
	for id: String in ids:
		var rect := _layout_map(list, id, suffix)
		if rect.size.x <= 0.0:
			continue
		_make_ground(rect.grow(30.0))
		await get_tree().process_frame
		var box := AABB(Vector3(rect.position.x, 0.0, rect.position.y), Vector3(rect.size.x, 8.0, rect.size.y))
		var cells: Array = []
		var labels: Array = []
		for v: Array in [["overview", 30.0, 42.0, "day", 0.78], ["top down (the table's grid)", 0.0, 79.0, "day", 0.66],
				["low, from the south-west", -40.0, 14.0, "day", 0.6], ["top down, walk-ins cut away", 0.0, 89.5, "day", 0.62], ["dusk, lit", 30.0, 30.0, "dusk", 0.7]]:
			_light(String(v[3]))
			var top := float(v[2]) > 80.0
			for c: Node in stage.get_children():
				if c is BuildingNode:
					(c as BuildingNode).set_lit(1.0 if String(v[3]) == "dusk" else 0.0)
					# Walk-in shells cut away in the top-down view, as the table shows them with tokens inside.
					(c as BuildingNode).set_cutaway(1.0 if top and c.has_meta(&"walk_in") else 0.0)
			_frame(box, float(v[1]), float(v[2]), float(v[4]))
			cells.append(await _capture())
			labels.append("%s: %s" % [id, String(v[0])])
		await _sheet(out.path_join("map_%s_%s.png" % [id, tier]), "%s laid out from its buildings list" % id, cells, labels, 2)
	_clear()
	cell = old_cell
	viewport.size = cell
	_make_ground(Rect2(-90, -90, 180, 180))


# ------------------------------------------------------------------------------------------------ cost

## Builds a village (a map of the list, or a 5 x 5 street of the village set), then measures it from the
## table's camera and from the street: draw calls, primitives, objects, GPU/CPU ms (average of 120 frames,
## the frame without buildings subtracted), memory, and how long each recipe takes to generate.
func _perf(out: String, args: PackedStringArray) -> void:
	_light("day")
	cell = Vector2i(1920, 1080)
	viewport.size = cell
	var rid := viewport.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var report := {"tier": tier, "resolution": [cell.x, cell.y]}
	# Generation time per recipe (nothing cached).
	var gen: Dictionary = {}
	for recipe_id: String in BuildingCatalog.recipes():
		if String(BuildingCatalog.recipe(recipe_id).get("type", "")) == "model":
			continue
		BuildingNode.clear_cache()
		var t0 := Time.get_ticks_usec()
		var n := _place(recipe_id, {}, 1)
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		if n != null:
			gen[recipe_id] = {"ms": snappedf(ms, 0.1), "tris": n.triangle_count()}
		_clear()
	report["generate_ms"] = gen
	await get_tree().process_frame
	var list_path := _arg(args, "--list", "")
	var map_id := _arg(args, "--maps", "").get_slice(",", 0)
	var rect := Rect2()
	var lr: Result = null
	if not list_path.is_empty():
		lr = JsonUtil.read_file(list_path)
	if lr != null and lr.ok and lr.value is Dictionary and not map_id.is_empty():
		rect = _layout_map(lr.value, map_id, _arg(args, "--walkin-suffix", ""))
		for c: Node in stage.get_children():
			if c is BuildingNode:
				(c as BuildingNode).set_cutaway(0.0)
		report["village"] = map_id
	else:
		var k := 0
		for gx in 5:
			for gz in 5:
				var recipe_id := ANGLE_RECIPES[k % ANGLE_RECIPES.size()]
				_place(recipe_id, {}, k, Vector3(gx * 22.0 - 44.0, 0.0, gz * 22.0 - 44.0), float((k * 37) % 4) * 90.0)
				k += 1
		rect = Rect2(-55, -55, 110, 110)
		report["village"] = "25 buildings on a 5 x 5 street"
	_make_ground(rect.grow(40.0))
	var count := 0
	var tris := 0
	for c: Node in stage.get_children():
		if c is BuildingNode:
			count += 1
			tris += (c as BuildingNode).triangle_count()
	report["buildings"] = count
	report["building_triangles_near"] = tris
	var box := AABB(Vector3(rect.position.x, 0.0, rect.position.y), Vector3(rect.size.x, 8.0, rect.size.y))
	var views: Dictionary = {}
	for v: Array in [["table", 20.0, 55.0, 0.75], ["street", 0.0, 4.0, 0.35]]:
		_frame(box, float(v[1]), float(v[2]), float(v[3]))
		if String(v[0]) == "street":
			camera.look_at_from_position(Vector3(rect.get_center().x, 1.7, rect.end.y + 4.0), Vector3(rect.get_center().x, 2.0, rect.position.y), Vector3.UP)
		stage.visible = false
		var empty: Dictionary = await _measure(rid)
		stage.visible = true
		var full: Dictionary = await _measure(rid)
		var d := full.duplicate()
		d["gpu_ms_buildings"] = snappedf(float(full["gpu_ms"]) - float(empty["gpu_ms"]), 0.01)
		d["draw_calls_buildings"] = int(full["draw_calls"]) - int(empty["draw_calls"])
		views[String(v[0])] = d
		var img: Image = await _capture()
		img.save_jpg(out.path_join("perf_%s_%s.jpg" % [String(v[0]), tier]), 0.88)
	report["views"] = views
	report["video_mem_mb"] = snappedf(float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED)) / 1048576.0, 0.1)
	report["texture_mem_mb"] = snappedf(float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)) / 1048576.0, 0.1)
	report["buffer_mem_mb"] = snappedf(float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED)) / 1048576.0, 0.1)
	report["materials"] = BuildingMaterials.material_count()
	var f := FileAccess.open(out.path_join("perf_%s.json" % tier), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(report, "  "))
		f.close()
	print("buildings_demo perf: ", JSON.stringify(report))
	_clear()


func _measure(rid: RID) -> Dictionary:
	for i in 20:
		await get_tree().process_frame
	var gpu := 0.0
	var cpu := 0.0
	var frames := 120
	for i in frames:
		await RenderingServer.frame_post_draw
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(rid)
		cpu += RenderingServer.viewport_get_measured_render_time_cpu(rid)
	var vis := Viewport.RENDER_INFO_TYPE_VISIBLE
	var sh := Viewport.RENDER_INFO_TYPE_SHADOW
	return {"gpu_ms": snappedf(gpu / frames, 0.01), "cpu_ms": snappedf(cpu / frames, 0.01),
		"draw_calls": viewport.get_render_info(vis, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME),
		"shadow_draw_calls": viewport.get_render_info(sh, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME),
		"primitives": viewport.get_render_info(vis, Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME),
		"shadow_primitives": viewport.get_render_info(sh, Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME),
		"objects": viewport.get_render_info(vis, Viewport.RENDER_INFO_OBJECTS_IN_FRAME)}


# ------------------------------------------------------------------------------------------------ contact sheet

## Lays the pictures out in a labelled grid (a Control tree drawn into its own SubViewport) and saves it.
func _sheet(path: String, title: String, cells: Array, labels: Array, per_row: int) -> void:
	if cells.is_empty():
		return
	var first := cells[0] as Image
	var cw := first.get_width()
	var ch := first.get_height()
	var rows := ceili(float(cells.size()) / per_row)
	var head := 40
	var cap := 22
	var size := Vector2i(per_row * cw, head + rows * (ch + cap))
	var vp := SubViewport.new()
	vp.size = size
	vp.transparent_bg = false
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(vp)
	var bg := ColorRect.new()
	bg.color = Color(0.07, 0.065, 0.08)
	bg.size = Vector2(size)
	vp.add_child(bg)
	var t := Label.new()
	t.text = title
	t.position = Vector2(10, 8)
	t.add_theme_font_size_override("font_size", 20)
	vp.add_child(t)
	for i in cells.size():
		var x := (i % per_row) * cw
		var y := head + (i / per_row) * (ch + cap)
		var tr := TextureRect.new()
		tr.texture = ImageTexture.create_from_image(cells[i] as Image)
		tr.position = Vector2(x, y + cap)
		tr.size = Vector2(cw, ch)
		vp.add_child(tr)
		var l := Label.new()
		l.text = String(labels[i]) if i < labels.size() else ""
		l.position = Vector2(x + 6, y + 1)
		l.add_theme_font_size_override("font_size", 14)
		vp.add_child(l)
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	# Sheets are written as JPG (a tenth of the PNG size); a ".png" name becomes ".jpg".
	var jpg := path.get_basename() + ".jpg" if path.get_extension() == "png" else path
	vp.get_texture().get_image().save_jpg(jpg, 0.88)
	print("buildings_demo: wrote ", jpg)
	vp.queue_free()
