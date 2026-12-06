extends Node
## Looks render harness (game/looks/looks_library.gd): one small test world (a meadow with trees, a cottage, rocks
## and a pond; a room with a south window; a torch-lit cave) rendered in every look, laid out as contact sheets.
##
##   Godot --path <repo> res://game/looks/demo/looks_demo.tscn
##   ... -- --render <absolute folder>   writes the sheets there, then quits
##   ... -- --sheets regions,settings,cycle   which sheets (default all three kinds)
##   ... -- --regions greenhaven,aranthor     which regions (default all)
##   ... -- --tier low|medium|high|ultra      (default high)
##   ... -- --cell 480x270                    one picture's size
##
## Sheets: region_<id>.png (rows dawn, day, dusk, night x columns clear, overcast, light rain, storm, fog, snow,
## outdoors), settings.png (every region indoors at each time and in a cave), cycle_<id>.png (the clock from 16:00
## to 23:00 through LooksLibrary.preset_at, to check the dusk-to-night ease). Rain and snow particles are the
## weather VFX's; these sheets show the light only.

const GROUND_SHADER := preload("res://game/looks/demo/demo_ground.gdshader")
const CYCLE_MINUTES: Array[int] = [960, 1020, 1080, 1110, 1140, 1170, 1200, 1230, 1260, 1290, 1320, 1380]

var viewport: SubViewport
var env: Environment
var sun: DirectionalLight3D
var camera: Camera3D
var sets: Dictionary = {}          # setting -> Node3D
var ground_material: ShaderMaterial
var lamp: OmniLight3D              # the room's candle
var torch: OmniLight3D             # the cave's torch
var extras: LooksExtras            # cloud shadows and the canopy's sunflecks (High and Ultra)
var tier := "high"
var cell := Vector2i(480, 270)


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
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	var we := WorldEnvironment.new()
	we.set_meta(&"gfx_ignore", true)
	env = Environment.new()
	we.environment = env
	viewport.add_child(we)
	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 70.0
	sun.set_meta(&"gfx_ignore", true)
	viewport.add_child(sun)
	camera = Camera3D.new()
	camera.far = 400.0
	viewport.add_child(camera)
	camera.current = true
	_build_outdoor()
	_build_interior()
	_build_cave()
	var view := TextureRect.new()
	view.texture = viewport.get_texture()
	view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	view.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(view)
	var out := _arg(args, "--render", "")
	if out.is_empty():
		show_look(LooksLibrary.preset(String(LooksLibrary.data().get("default_region", "greenhaven")), "dusk"))
	else:
		_render_all.call_deferred(out)


func _arg(args: PackedStringArray, key: String, fallback: String) -> String:
	var i := args.find(key)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else fallback


## Puts a look on the test world: its setting's set, the camera for it, the light, the ground's wetness and snow.
func show_look(p: Dictionary) -> void:
	var setting := String(p.get("setting", "outdoor"))
	for key: String in sets:
		(sets[key] as Node3D).visible = key == setting
	match setting:
		"interior":
			camera.fov = 62.0
			camera.look_at_from_position(Vector3(-1.4, 1.75, -3.3), Vector3(0.6, 0.9, 3.2), Vector3.UP)
		"cave":
			camera.fov = 60.0
			camera.look_at_from_position(Vector3(0.0, 1.7, 5.5), Vector3(0.0, 1.2, -4.0), Vector3.UP)
		_:
			camera.fov = 55.0
			camera.look_at_from_position(Vector3(0.0, 2.3, 10.0), Vector3(0.0, 2.6, -6.0), Vector3.UP)
	LooksLibrary.apply(env, sun, p, tier)
	sun.shadow_enabled = sun.visible
	ground_material.set_shader_parameter("wetness", float(p.get("wetness", 0.0)))
	ground_material.set_shader_parameter("snow", float(p.get("snow_cover", 0.0)))
	var night := bool(p.get("light_is_moon", false))
	lamp.light_energy = 2.4 if night else 1.2
	extras.apply(p if setting == "outdoor" else {}, tier)


# ------------------------------------------------------------------------------------------------ the sets

static func _mat(color: Color, roughness: float = 0.85) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	return m


func _box(parent: Node3D, size: Vector3, at: Vector3, mat: Material, yaw: float = 0.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = size
	mi.mesh = b
	mi.material_override = mat
	mi.position = at
	mi.rotation.y = yaw
	parent.add_child(mi)
	return mi


func _tree(parent: Node3D, at: Vector3, height: float, leaf: Material, bark: Material) -> void:
	var trunk := MeshInstance3D.new()
	var t := CylinderMesh.new()
	t.top_radius = 0.12 * height / 5.0
	t.bottom_radius = 0.2 * height / 5.0
	t.height = height * 0.45
	trunk.mesh = t
	trunk.material_override = bark
	trunk.position = at + Vector3(0, height * 0.225, 0)
	parent.add_child(trunk)
	for i in range(3):
		var cone := MeshInstance3D.new()
		var c := CylinderMesh.new()
		c.top_radius = 0.0
		c.bottom_radius = height * (0.3 - i * 0.06)
		c.height = height * 0.42
		c.radial_segments = 12
		cone.mesh = c
		cone.material_override = leaf
		cone.position = at + Vector3(0, height * (0.42 + i * 0.17), 0)
		parent.add_child(cone)


func _build_outdoor() -> void:
	var root := Node3D.new()
	root.name = "Outdoor"
	viewport.add_child(root)
	sets["outdoor"] = root
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(160, 160)
	plane.subdivide_width = 4
	plane.subdivide_depth = 4
	ground.mesh = plane
	ground_material = ShaderMaterial.new()
	ground_material.shader = GROUND_SHADER
	ground.material_override = ground_material
	root.add_child(ground)
	extras = LooksExtras.new()
	extras.name = "Extras"
	root.add_child(extras)
	extras.area = AABB(Vector3(-30, -2, -45), Vector3(60, 16, 60))
	var leaf := _mat(Color(0.13, 0.25, 0.1))
	var bark := _mat(Color(0.25, 0.17, 0.1))
	for spot: Array in [[-7.0, -6.0, 6.0], [-10.0, -14.0, 8.0], [-4.5, -18.0, 7.0], [8.0, -9.0, 6.5], [11.0, -17.0, 9.0], [5.0, -24.0, 8.0], [-14.0, -4.0, 5.5], [15.0, -5.0, 7.0]]:
		_tree(root, Vector3(float(spot[0]), 0, float(spot[1])), float(spot[2]), leaf, bark)
	# A cottage: whitewashed walls, a dark roof, a door and a warm window.
	var walls := _mat(Color(0.78, 0.74, 0.66))
	_box(root, Vector3(4.0, 2.6, 3.2), Vector3(3.2, 1.3, -9.0), walls, 0.3)
	var roof := MeshInstance3D.new()
	var prism := PrismMesh.new()
	prism.size = Vector3(4.6, 1.8, 3.8)
	roof.mesh = prism
	roof.material_override = _mat(Color(0.32, 0.12, 0.08), 0.7)
	roof.position = Vector3(3.2, 3.5, -9.0)
	roof.rotation.y = 0.3
	root.add_child(roof)
	var glow := _mat(Color(1.0, 0.7, 0.35))
	glow.emission_enabled = true
	glow.emission = Color(1.0, 0.62, 0.28)
	glow.emission_energy_multiplier = 2.0
	_box(root, Vector3(0.7, 0.6, 0.05), Vector3(2.35, 1.5, -7.33), glow, 0.3)
	_box(root, Vector3(0.9, 1.7, 0.05), Vector3(3.75, 0.85, -7.5), _mat(Color(0.2, 0.12, 0.07)), 0.3)
	# Rocks, a standing stone, and a pond that mirrors the sky.
	var rock := _mat(Color(0.45, 0.44, 0.41), 0.95)
	for r: Array in [[-2.5, 1.5, 0.7], [-3.4, 2.4, 0.4], [4.5, 3.0, 0.5], [-6.0, -2.0, 0.9]]:
		var mi := MeshInstance3D.new()
		var s := SphereMesh.new()
		s.radius = float(r[2])
		s.height = float(r[2]) * 1.3
		mi.mesh = s
		mi.material_override = rock
		mi.position = Vector3(float(r[0]), float(r[2]) * 0.35, float(r[1]))
		root.add_child(mi)
	_box(root, Vector3(0.8, 3.2, 0.6), Vector3(-2.0, 1.6, -5.0), rock, 0.5)
	var pond := MeshInstance3D.new()
	var water := PlaneMesh.new()
	water.size = Vector2(7.0, 4.0)
	pond.mesh = water
	var wm := _mat(Color(0.04, 0.08, 0.1), 0.04)
	wm.metallic_specular = 0.8
	pond.material_override = wm
	pond.position = Vector3(-5.5, 0.03, -10.0)
	root.add_child(pond)


func _build_interior() -> void:
	var root := Node3D.new()
	root.name = "Interior"
	viewport.add_child(root)
	sets["interior"] = root
	var plaster := _mat(Color(0.7, 0.64, 0.55))
	var wood := _mat(Color(0.36, 0.23, 0.13), 0.7)
	# A room 8 x 3.2 x 8 with a window in the south wall (+z), where the sun is.
	_box(root, Vector3(8.4, 0.2, 8.4), Vector3(0, -0.1, 0), wood)
	_box(root, Vector3(8.4, 0.2, 8.4), Vector3(0, 3.3, 0), plaster)
	_box(root, Vector3(0.2, 3.2, 8.4), Vector3(-4.1, 1.6, 0), plaster)
	_box(root, Vector3(0.2, 3.2, 8.4), Vector3(4.1, 1.6, 0), plaster)
	_box(root, Vector3(8.4, 3.2, 0.2), Vector3(0, 1.6, -4.1), plaster)
	# South wall around a 1.8 x 1.5 window, sill at 0.9.
	_box(root, Vector3(3.3, 3.2, 0.25), Vector3(-2.55, 1.6, 4.1), plaster)
	_box(root, Vector3(3.3, 3.2, 0.25), Vector3(2.55, 1.6, 4.1), plaster)
	_box(root, Vector3(1.8, 0.9, 0.25), Vector3(0, 0.45, 4.1), plaster)
	_box(root, Vector3(1.8, 0.8, 0.25), Vector3(0, 2.8, 4.1), plaster)
	_box(root, Vector3(0.08, 1.5, 0.08), Vector3(0, 1.65, 4.1), wood)
	_box(root, Vector3(1.8, 0.08, 0.08), Vector3(0, 1.65, 4.1), wood)
	# A table with a candle, a bench, a shelf.
	_box(root, Vector3(2.2, 0.08, 1.2), Vector3(0.4, 0.8, 0.6), wood)
	for x: float in [-0.6, 1.4]:
		for z: float in [0.1, 1.1]:
			_box(root, Vector3(0.08, 0.8, 0.08), Vector3(x, 0.4, z), wood)
	_box(root, Vector3(2.0, 0.45, 0.4), Vector3(0.4, 0.22, -0.4), wood)
	_box(root, Vector3(0.4, 1.8, 2.4), Vector3(-3.7, 0.9, -1.5), wood)
	var wax := _mat(Color(0.95, 0.9, 0.8))
	_box(root, Vector3(0.07, 0.22, 0.07), Vector3(0.9, 0.95, 0.5), wax)
	lamp = OmniLight3D.new()
	lamp.light_color = Color(1.0, 0.66, 0.34)
	lamp.omni_range = 6.0
	lamp.shadow_enabled = true
	lamp.position = Vector3(0.9, 1.15, 0.5)
	root.add_child(lamp)


func _build_cave() -> void:
	var root := Node3D.new()
	root.name = "Cave"
	viewport.add_child(root)
	sets["cave"] = root
	var rock := _mat(Color(0.3, 0.28, 0.26), 0.95)
	rock.cull_mode = BaseMaterial3D.CULL_FRONT
	var shell := MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = 1.0
	s.height = 2.0
	s.radial_segments = 48
	s.rings = 24
	shell.mesh = s
	shell.material_override = rock
	shell.scale = Vector3(7.0, 4.0, 11.0)
	shell.position = Vector3(0, 1.2, -1.0)
	root.add_child(shell)
	var floor_rock := _mat(Color(0.26, 0.24, 0.22), 0.9)
	_box(root, Vector3(16, 0.2, 24), Vector3(0, -0.1, -1), floor_rock)
	var spike := _mat(Color(0.34, 0.31, 0.28), 0.9)
	for st: Array in [[-2.5, -4.0, 1.6], [2.8, -6.0, 2.2], [1.2, -2.0, 0.9], [-3.6, 0.5, 1.2], [3.5, 1.5, 1.0]]:
		var mi := MeshInstance3D.new()
		var c := CylinderMesh.new()
		c.top_radius = 0.0
		c.bottom_radius = float(st[2]) * 0.35
		c.height = float(st[2])
		mi.mesh = c
		mi.material_override = spike
		mi.position = Vector3(float(st[0]), float(st[2]) * 0.5, float(st[1]))
		root.add_child(mi)
	var flame := _mat(Color(1.0, 0.6, 0.25))
	flame.emission_enabled = true
	flame.emission = Color(1.0, 0.55, 0.2)
	flame.emission_energy_multiplier = 6.0
	_box(root, Vector3(0.06, 0.9, 0.06), Vector3(-1.6, 0.45, -1.0), _mat(Color(0.2, 0.13, 0.08)))
	_box(root, Vector3(0.14, 0.2, 0.14), Vector3(-1.6, 1.0, -1.0), flame)
	torch = OmniLight3D.new()
	torch.light_color = Color(1.0, 0.6, 0.3)
	torch.light_energy = 3.0
	torch.omni_range = 11.0
	torch.shadow_enabled = true
	torch.position = Vector3(-1.6, 1.25, -1.0)
	root.add_child(torch)


# ------------------------------------------------------------------------------------------------ rendering

func _capture(p: Dictionary) -> Image:
	show_look(p)
	for i in range(14):
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	return viewport.get_texture().get_image()


func _render_all(out: String) -> void:
	DirAccess.make_dir_recursive_absolute(out)
	var args := OS.get_cmdline_user_args()
	var kinds := _arg(args, "--sheets", "regions,settings,cycle").split(",")
	var regions := LooksLibrary.regions()
	var only := _arg(args, "--regions", "")
	if not only.is_empty():
		var keep: Array[String] = []
		for r: String in only.split(","):
			if regions.has(r):
				keep.append(r)
		regions = keep
	if kinds.has("regions"):
		for region: String in regions:
			var cells: Array = []
			for time: String in LooksLibrary.TIMES:
				for weather: String in LooksLibrary.WEATHERS:
					cells.append(await _capture(LooksLibrary.preset(region, time, weather, "outdoor")))
			var title := "%s: %s" % [LooksLibrary.region_info(region)["name"], LooksLibrary.region_info(region)["identity"]]
			await _sheet(out.path_join("region_%s_%s.png" % [region, tier]), title, cells, LooksLibrary.WEATHERS, LooksLibrary.TIMES)
	if kinds.has("settings"):
		var cells: Array = []
		var cols: Array[String] = []
		for time: String in LooksLibrary.TIMES:
			cols.append("indoors, " + time)
		cols.append("cave")
		var rows: Array[String] = []
		for region: String in regions:
			rows.append(region)
			for time: String in LooksLibrary.TIMES:
				cells.append(await _capture(LooksLibrary.preset(region, time, "clear", "interior")))
			cells.append(await _capture(LooksLibrary.preset(region, "night", "clear", "cave")))
		await _sheet(out.path_join("settings_%s.png" % tier), "Indoors (window to the south) and in a cave", cells, cols, rows)
	if kinds.has("cycle"):
		for region: String in regions:
			var cells: Array = []
			var cols: Array[String] = []
			for m: int in CYCLE_MINUTES:
				cols.append("%02d:%02d" % [m / 60, m % 60])
				cells.append(await _capture(LooksLibrary.preset_at(region, float(m), "clear")))
			await _sheet(out.path_join("cycle_%s_%s.png" % [region, tier]), "%s: the clock from late afternoon to night (preset_at)" % region, cells, cols, ["clear"], 6)
	print("looks_demo: done")
	get_tree().quit()


## Lays the pictures out in a labelled grid (a Control tree drawn into its own SubViewport) and saves it.
func _sheet(path: String, title: String, cells: Array, cols: Array, rows: Array, wrap: int = 0) -> void:
	var per_row := wrap if wrap > 0 else cols.size()
	var row_count := ceili(float(cells.size()) / per_row)
	var label_w := 110 if wrap == 0 else 0
	var head := 40
	var cap := 22
	var size := Vector2i(label_w + per_row * cell.x, head + row_count * (cell.y + cap))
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
	for i in range(cells.size()):
		var col := i % per_row
		var row := i / per_row
		var x := label_w + col * cell.x
		var y := head + row * (cell.y + cap)
		var tr := TextureRect.new()
		tr.texture = ImageTexture.create_from_image(cells[i] as Image)
		tr.position = Vector2(x, y + cap)
		tr.size = Vector2(cell)
		vp.add_child(tr)
		var l := Label.new()
		l.text = String(cols[col if wrap == 0 else i % cols.size()]) if wrap == 0 or i < cols.size() else ""
		if wrap > 0:
			l.text = String(cols[i])
		l.position = Vector2(x + 6, y + 1)
		l.add_theme_font_size_override("font_size", 14)
		vp.add_child(l)
		if wrap == 0 and col == 0:
			var rl := Label.new()
			rl.text = String(rows[row])
			rl.position = Vector2(8, y + cap + cell.y * 0.45)
			rl.add_theme_font_size_override("font_size", 16)
			vp.add_child(rl)
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png(path)
	print("looks_demo: wrote ", path)
	vp.queue_free()
