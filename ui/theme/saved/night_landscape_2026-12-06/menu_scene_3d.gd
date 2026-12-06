# class_name MenuScene3D  (left out of this saved copy so it never clashes with the live file: put it back when restoring)
extends Node3D
## The night scene behind the menus, in 3D and built in code (no imported models), laid out as the painted
## menu had it: a giant arcane circle hanging in the sky right of centre, turning slowly, a lantern burning
## at its heart and its warm glow on the air; far ridges; a castle standing on its own hill at the lower
## right, windows and beacon lit, with a village and a lamplit path on the slopes below it; a dark near ridge;
## mist between them; embers rising.
## Behind it all, a starry sky with a milky band, cloud wisps and the odd shooting star.
##
## Shot like a film: the lens focuses on the sky, so the circle and the stars stay sharp while the ground
## softens the nearer it is, and every lit window becomes a bokeh disc. (Depth of field follows Graphics'
## post-processing; the bokeh discs are drawn, so the lights stay soft even with it off.) Each distant light
## throws faint rays through the haze and wavers a little more the farther it is; the beacon's heat shimmers.
##
## The camera breathes and leans a little toward the pointer (`set_pointer`), so the ridges slide past one
## another. `still` holds everything (reduced motion, or a screen that only wants the picture). Graphics
## scales it like any 3D scene. Positions are given where they appear on a 16:9 view (`on_screen`), so the
## layout stays the painted one whatever the distances. Shaders: ui/theme/menu_scene/.

const SHADERS := "res://ui/theme/menu_scene/"
const SEED := 1974  # any constant works; it keeps the ridges and the village the same every time
const FOV := 40.0
const LAYOUT_ASPECT := 16.0 / 9.0  # wider windows see more sky at the sides
const CAMERA_AT := Vector3(0.0, 8.0, 0.0)
const PITCH := 6.0  # degrees, looking a little up
## (screen x, screen y, distance): the circle's centre, and where the castle stands.
const CIRCLE_AT := Vector3(0.70, 0.58, 2600.0)
const CIRCLE_SIZE := 0.36  # the outer ring's radius, as a fraction of the view's height
## The castle stands on a plateau of its own hill, a little wider than its walls on every side, on a stone
## base sunk into the rock, so no wall or tower ever hangs over the slope.
const CASTLE_AT := Vector3(0.855, 0.735, 640.0)
const CASTLE_SCALE := 2.4
const CASTLE_FLAT := Vector2(18.0, 15.0)  # the plateau's half-size, in the castle's own units (x, z)
const FOCUS := 900.0  # nearer than this softens, more the nearer; the circle, the sky and the castle stay sharp
const BLUR := 0.085
const WARM := Color(1.0, 0.62, 0.28)
const GOLD_LIGHT := Color(1.0, 0.74, 0.4)

var still := false: set = set_still
var camera: Camera3D
var circle: Node3D
var environment: Environment

var _time := 0.0
var _pointer := Vector2.ZERO
var _pointer_goal := Vector2.ZERO
var _circle_home := Vector3.ZERO
var _circle_radius := 1.0
var _spinners: Array[Dictionary] = []  # {"node", "axis", "speed"}
var _flames: Array[Dictionary] = []  # {"light", "energy", "seed", "amount"}
var _moving: Array[ShaderMaterial] = []  # every material with a "motion" uniform
var _particles: Array[GPUParticles3D] = []
var _ranges: Array[Dictionary] = []
var _hill: Dictionary = {}  # the castle's hill (the range with a "peak")
var _lights: Array[Transform3D] = []  # bokeh discs
var _light_data: Array[Color] = []
var _merlons: Array[Transform3D] = []
var _rng := RandomNumberGenerator.new()
var _sky: ShaderMaterial
var _spark: StandardMaterial3D


func _init() -> void:
	name = "MenuScene3D"
	_rng.seed = SEED
	_spark = _spark_material()
	_build_environment()
	_build_ranges()
	_build_castle()
	_build_village()
	_build_valley_lights()
	_build_instances()
	_build_mist()
	_build_circle()
	_build_embers()


func _process(delta: float) -> void:
	_time += delta
	_pointer = _pointer.lerp(_pointer_goal, 1.0 - exp(-delta * 1.4))
	var breathe := Vector3(sin(_time * 0.09) * 2.0, sin(_time * 0.065) * 0.8, 0.0)
	camera.transform = _camera_transform(CAMERA_AT + breathe + Vector3(_pointer.x * 7.0, -_pointer.y * 2.5, 0.0))
	var drift := _circle_radius / CIRCLE_SIZE  # the view's height at the circle
	circle.position = _circle_home + Vector3(sin(_time * 0.05) * 0.012 * drift, (sin(_time * 0.11) * 0.005 + sin(_time * 0.037) * 0.006) * drift, 0.0)
	for s: Dictionary in _spinners:
		var axis: Vector3 = s["axis"]
		(s["node"] as Node3D).rotate_object_local(axis, float(s["speed"]) * delta)
	for f: Dictionary in _flames:
		var jitter := float(f["seed"])
		var wobble := 0.6 * sin(_time * 7.3 + jitter) * sin(_time * 3.1 + jitter * 2.0) + 0.4 * sin(_time * 13.0 + jitter * 5.0)
		(f["light"] as OmniLight3D).light_energy = float(f["energy"]) * (1.0 + float(f["amount"]) * wobble)
	_sky.set_shader_parameter(&"glow_dir", (circle.position - camera.position).normalized())


## Where the pointer is, -1..1 across the view: the camera leans toward it a little.
func set_pointer(at: Vector2) -> void:
	_pointer_goal = at.clamp(-Vector2.ONE, Vector2.ONE)


func set_still(value: bool) -> void:
	still = value
	set_process(not value)
	for m: ShaderMaterial in _moving:
		m.set_shader_parameter(&"motion", 0.0 if value else 1.0)
	for p: GPUParticles3D in _particles:
		p.emitting = not value
		p.visible = not value
	if value and camera != null:
		camera.transform = _camera_transform(CAMERA_AT)
		circle.position = _circle_home
		for f: Dictionary in _flames:
			(f["light"] as OmniLight3D).light_energy = float(f["energy"])


## The point that appears at (x, y) of the resting camera's 16:9 view (fractions, from the top left), at
## `depth` along the ground.
static func on_screen(x: float, y: float, depth: float) -> Vector3:
	var tv := tan(deg_to_rad(FOV) * 0.5)
	var ray := _rest_basis() * Vector3((x - 0.5) * 2.0 * tv * LAYOUT_ASPECT, (0.5 - y) * 2.0 * tv, -1.0)
	return CAMERA_AT + ray * (depth / -ray.z)


static func _height_at(y: float, depth: float) -> float:
	return on_screen(0.5, y, depth).y


static func _rest_basis() -> Basis:
	return Basis(Vector3.RIGHT, deg_to_rad(PITCH))


static func _camera_transform(at: Vector3) -> Transform3D:
	return Transform3D(_rest_basis(), at)


# ------------------------------------------------------------------------------------------------ sky, light, lens

func _build_environment() -> void:
	_sky = _shader(&"menu_sky", true)
	var sky := Sky.new()
	sky.sky_material = _sky
	sky.radiance_size = Sky.RADIANCE_SIZE_32
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.17, 0.15, 0.28)
	env.ambient_light_energy = 0.55
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.1, 0.075, 0.15)
	env.fog_density = 0.00055
	env.fog_sky_affect = 0.0
	env.fog_sun_scatter = 0.045  # the circle's light warms the haze close around it, not the whole valley
	env.fog_height = -10.0
	env.fog_height_density = 0.004
	env.glow_enabled = true
	env.glow_intensity = 0.8
	env.glow_bloom = 0.03
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	env.glow_hdr_threshold = 0.9
	env.set_glow_level(1, 0.5)
	env.set_glow_level(3, 0.8)
	env.set_glow_level(5, 0.5)
	env.set_glow_level(6, 0.2)
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.05
	env.adjustment_saturation = 1.1
	var world := WorldEnvironment.new()
	world.environment = env
	add_child(world)
	environment = env

	camera = Camera3D.new()
	camera.name = "Camera"
	camera.fov = FOV
	camera.near = 1.0
	camera.far = 4500.0
	camera.current = true
	camera.transform = _camera_transform(CAMERA_AT)
	var lens := CameraAttributesPractical.new()
	lens.dof_blur_near_enabled = true
	lens.dof_blur_near_distance = FOCUS
	lens.dof_blur_near_transition = FOCUS - 40.0
	lens.dof_blur_amount = BLUR
	camera.attributes = lens
	add_child(camera)
	# The air's shimmer over the land (menu_haze.gdshader): a card on the lens, drawn before every other
	# see-through effect so the circle, the lights and the mist stay crisp.
	var air := QuadMesh.new()
	air.size = Vector2(2.0, 2.0)
	var haze := _shader(&"menu_haze", true)
	haze.render_priority = -100
	var card := _place(camera, air, Vector3(0, 0, -2.0), haze)
	card.name = "FogShimmer"  # not a solid object: the floating-object audit skips "fog"
	card.extra_cull_margin = 16384.0

	# A cool moon low in front of the ridges, off screen behind us: a faint fill on their faces.
	var moon := DirectionalLight3D.new()
	moon.name = "Moon"
	moon.light_color = Color(0.6, 0.68, 1.0)
	moon.light_energy = 0.22
	moon.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	moon.transform = Transform3D(Basis.looking_at(Vector3(0.35, -0.55, -0.75)), Vector3.ZERO)
	add_child(moon)


# ------------------------------------------------------------------------------------------------ ridges

## Far to near: where the crest runs (depth), how far the slopes run toward us and behind, width and
## centre, the crest's lowest and highest points, the valley floor, feature size, rock colour, snow line,
## rim light, and the grid.
func _range_specs() -> Array[Dictionary]:
	var castle := on_screen(CASTLE_AT.x, CASTLE_AT.y, CASTLE_AT.z)
	var specs: Array[Dictionary] = [
		{"depth": 1500.0, "front": 420.0, "back": 160.0, "width": 4400.0, "center": 500.0,
			"low": _height_at(0.665, 1500.0), "high": _height_at(0.575, 1500.0), "floor": -160.0, "freq": 0.0032,
			"rock": Color(0.055, 0.05, 0.085), "snow": _height_at(0.6, 1500.0), "rim": 0.0, "cols": 320, "rows": 6},
		{"depth": 900.0, "front": 420.0, "back": 140.0, "width": 2800.0, "center": 300.0,
			"low": _height_at(0.70, 900.0), "high": _height_at(0.615, 900.0), "floor": -130.0, "freq": 0.0055,
			"rock": Color(0.07, 0.056, 0.085), "snow": _height_at(0.6, 900.0), "rim": 0.0, "cols": 320, "rows": 12},
		# The castle's hill: a fine grid (2.5 by 5 units), so its plateau stays flat under every wall.
		{"depth": CASTLE_AT.z, "front": 300.0, "back": 220.0, "width": 1100.0, "center": castle.x + 160.0,
			"low": _height_at(0.80, CASTLE_AT.z), "high": _height_at(0.765, CASTLE_AT.z), "floor": -120.0, "freq": 0.006,
			"rock": Color(0.062, 0.05, 0.075), "snow": 9999.0, "rim": 0.0, "cols": 440, "rows": 104,
			"peak": castle, "peak_width": 170.0, "taper": true},
		{"depth": 150.0, "front": 140.0, "back": 60.0, "width": 760.0, "center": 80.0,
			"low": _height_at(0.85, 150.0), "high": _height_at(0.77, 150.0), "floor": _height_at(0.85, 150.0) - 30.0, "freq": 0.018,
			"rock": Color(0.042, 0.034, 0.055), "snow": 9999.0, "rim": 0.0, "cols": 240, "rows": 8},
	]
	return specs


func _build_ranges() -> void:
	for spec: Dictionary in _range_specs():
		var noise := FastNoiseLite.new()
		noise.seed = _rng.randi()
		noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		noise.fractal_type = FastNoiseLite.FRACTAL_RIDGED
		noise.fractal_octaves = 4
		noise.frequency = float(spec["freq"])
		spec["noise"] = noise
		_ranges.append(spec)
		if spec.has("peak"):
			_hill = spec
		var m := _shader(&"menu_terrain", false)
		var rock: Color = spec["rock"]
		m.set_shader_parameter(&"rock", rock)
		m.set_shader_parameter(&"rock_high", rock.lightened(0.07))
		m.set_shader_parameter(&"snow_line", float(spec["snow"]))
		m.set_shader_parameter(&"rim", float(spec["rim"]))
		_place(self, _range_mesh(spec), Vector3.ZERO, m).name = "Range%d" % _ranges.size()


## A range's height at (x, z): a ridged crest line between its low and high points (and, on the castle's
## hill, a peak with a flat top), falling away to the valley floor in front and steeply behind. A tapered
## range (the hill) sinks into the valley at its ends instead of stopping in a cliff.
func _height(r: Dictionary, x: float, z: float) -> float:
	var n: FastNoiseLite = r["noise"]
	var low := float(r["low"])
	var high := float(r["high"])
	var crest := lerpf(low, high, clampf(n.get_noise_1d(x) * 0.5 + 0.5, 0.0, 1.0))
	var has_peak := r.has("peak")
	var peak := Vector3.ZERO
	if has_peak:
		peak = r["peak"]
		var px := (x - peak.x) / float(r["peak_width"])
		crest = lerpf(crest, peak.y + (high - low) * 0.06 * n.get_noise_1d(x * 4.0), exp(-px * px))
	var dz := z + float(r["depth"])
	var t := dz / float(r["front"]) if dz >= 0.0 else -dz / float(r["back"])
	var fall := 1.0 - smoothstep(0.0, 1.0, clampf(t, 0.0, 1.0))
	if r.has("taper"):
		fall *= smoothstep(0.0, 0.2, 0.5 - absf(x - float(r["center"])) / float(r["width"]))
	var floor_h := float(r["floor"])
	var h := floor_h + (crest - floor_h) * pow(fall, 1.15) + n.get_noise_2d(x * 2.6, z * 2.6) * (high - low) * 0.12 * fall
	if has_peak:
		var ax := absf(x - peak.x) / CASTLE_SCALE
		var az := absf(z - peak.z) / CASTLE_SCALE
		var flat := (1.0 - smoothstep(CASTLE_FLAT.x, CASTLE_FLAT.x + 8.0, ax)) * (1.0 - smoothstep(CASTLE_FLAT.y, CASTLE_FLAT.y + 7.0, az))
		h = lerpf(h, peak.y, flat)
	return h


## The ground at (x, z): the highest range there, which is the one you see.
func _ground(x: float, z: float) -> float:
	var best := -INF
	for r: Dictionary in _ranges:
		if absf(x - float(r["center"])) > float(r["width"]) * 0.5:
			continue
		if z < -float(r["depth"]) - float(r["back"]) or z > -float(r["depth"]) + float(r["front"]):
			continue
		best = maxf(best, _height(r, x, z))
	return best if best > -INF else 0.0


func _range_mesh(r: Dictionary) -> ArrayMesh:
	var cols := int(r["cols"])
	var rows := int(r["rows"])
	var width := float(r["width"])
	var z0 := -float(r["depth"]) - float(r["back"])
	var z1 := -float(r["depth"]) + float(r["front"])
	var x0 := float(r["center"]) - width * 0.5
	var dx := width / cols
	var dz := (z1 - z0) / rows
	var stride := cols + 3  # one extra sample all round, for the normals
	var heights := PackedFloat32Array()
	heights.resize(stride * (rows + 3))
	for j in range(rows + 3):
		for i in range(stride):
			heights[j * stride + i] = _height(r, x0 + (i - 1) * dx, z0 + (j - 1) * dz)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	for j in range(rows + 1):
		for i in range(cols + 1):
			var k := (j + 1) * stride + i + 1
			verts.append(Vector3(x0 + i * dx, heights[k], z0 + j * dz))
			normals.append(Vector3((heights[k - 1] - heights[k + 1]) / (2.0 * dx), 1.0, (heights[k - stride] - heights[k + stride]) / (2.0 * dz)).normalized())
	var indices := PackedInt32Array()
	for j in range(rows):
		for i in range(cols):
			var a := j * (cols + 1) + i
			var c := a + cols + 1
			indices.append(a)
			indices.append(a + 1)
			indices.append(c)
			indices.append(a + 1)
			indices.append(c + 1)
			indices.append(c)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# ------------------------------------------------------------------------------------------------ the castle

func _build_castle() -> void:
	var peak: Vector3 = _hill["peak"]
	var castle := Node3D.new()
	castle.name = "Castle"
	castle.transform = Transform3D(Basis(Vector3.UP, -0.3) * Basis.from_scale(Vector3.ONE * CASTLE_SCALE), peak - Vector3(0, 0.3 * CASTLE_SCALE, 0))
	add_child(castle)
	var frame := castle.transform
	# Against the dark ridge behind it the castle needs its own light: pale stone, and a faint warm glow on
	# the walls from its own windows and the beacon, so its outline reads on the hill.
	var stone := _stone(Color(0.2, 0.172, 0.2))
	stone.emission_enabled = true
	stone.emission = Color(0.95, 0.6, 0.32)
	stone.emission_energy_multiplier = 0.06
	var roof := _stone(Color(0.12, 0.09, 0.13))
	var dark := _stone(Color(0.03, 0.025, 0.035))
	# The base: dressed rock sunk deep into the plateau, a little wider than the walls, so the castle sits
	# on the hill rather than on its own shadow.
	_cylinder(castle, 17.5, 9.0, Vector3(0, -4.2, 0), _stone(Color(0.085, 0.072, 0.09)), 12)
	_cylinder(castle, 19.5, 6.0, Vector3(0, -6.6, 0), _stone(Color(0.065, 0.052, 0.07)), 10)
	# Curtain walls and their battlements.
	_box(castle, Vector3(22, 5, 1.2), Vector3(0, 2.5, 7), stone)
	_box(castle, Vector3(22, 5, 1.2), Vector3(0, 2.5, -7), stone)
	_box(castle, Vector3(1.2, 5, 14), Vector3(-11, 2.5, 0), stone)
	_box(castle, Vector3(1.2, 5, 14), Vector3(11, 2.5, 0), stone)
	_battlements(frame, Vector3(-11, 5, 7), Vector3(11, 5, 7))
	_battlements(frame, Vector3(-11, 5, -7), Vector3(11, 5, -7))
	_battlements(frame, Vector3(-11, 5, -7), Vector3(-11, 5, 7))
	_battlements(frame, Vector3(11, 5, -7), Vector3(11, 5, 7))
	for corner: Vector2 in [Vector2(-11, 7), Vector2(11, 7), Vector2(-11, -7), Vector2(11, -7)]:
		_tower(castle, Vector3(corner.x, 0, corner.y), 1.9, 8.0, stone, roof)
		if corner.y > 0.0:
			_window(frame, Vector3(corner.x, 5.6, corner.y + 1.95), 0.9)
	# The keep, its tall tower and the great hall.
	_box(castle, Vector3(9, 13, 7.5), Vector3(-2.5, 6.5, -2), stone)
	_battlements(frame, Vector3(-7, 13, 1.75), Vector3(2, 13, 1.75))
	_tower(castle, Vector3(3.6, 0, -3.2), 2.3, 21.0, stone, roof)
	_box(castle, Vector3(6, 7, 4.5), Vector3(5.5, 3.5, 2.2), stone)
	_roof(castle, Vector3(6.6, 2.8, 5.1), Vector3(5.5, 8.4, 2.2), roof)
	# The gatehouse.
	_tower(castle, Vector3(-2.4, 0, 7.4), 1.35, 7.4, stone, roof)
	_tower(castle, Vector3(2.4, 0, 7.4), 1.35, 7.4, stone, roof)
	_box(castle, Vector3(2.6, 3.4, 0.4), Vector3(0, 1.7, 7.75), dark)
	_window(frame, Vector3(0, 1.8, 8.0), 1.1)
	# Lit windows: the keep's face, the tall tower climbing, the hall, the gate towers.
	for row in range(3):
		for col in range(3):
			if _rng.randf() < 0.7:
				_window(frame, Vector3(-5.8 + col * 2.6, 4.2 + row * 3.0, 1.8), _rng.randf_range(0.6, 1.1))
	for y: float in [8.5, 12.5, 16.0, 19.2]:
		var a := _rng.randf_range(-0.6, 0.6)
		_window(frame, Vector3(3.6 + 2.35 * sin(a), y, -3.2 + 2.35 * cos(a)), _rng.randf_range(0.7, 1.2))
	for x: float in [3.6, 5.5, 7.4]:
		_window(frame, Vector3(x, 3.8, 4.5), _rng.randf_range(0.7, 1.0))
	# The beacon burning on the keep, and light spilling into the courtyard.
	var brazier := Vector3(-5.6, 13.0, -1.0)
	_cylinder(castle, 0.55, 0.9, brazier + Vector3(0, 0.45, 0), dark, 8)
	_fire(frame * (brazier + Vector3(0, 1.0, 0)))
	_light(castle, Vector3(0, 6.5, 2.5), WARM, 4.5, 20.0 * CASTLE_SCALE, 0.12)
	_light(castle, Vector3(0, 2.5, 10.5), WARM, 1.6, 9.0 * CASTLE_SCALE, 0.2)


func _tower(parent: Node3D, base: Vector3, radius: float, height: float, stone: Material, roof: Material) -> void:
	_cylinder(parent, radius, height, base + Vector3(0, height * 0.5, 0), stone, 14)
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = radius * 1.25
	cone.height = radius * 2.3
	cone.radial_segments = 14
	_place(parent, cone, base + Vector3(0, height + cone.height * 0.5, 0), roof)


## A row of merlons along a wall top, from `from` to `to` (in the frame's coordinates).
func _battlements(frame: Transform3D, from: Vector3, to: Vector3) -> void:
	var along := (to - from).normalized()
	var count := int(from.distance_to(to) / 1.5)
	var shape := Basis(along * 0.75, Vector3.UP * 0.9, along.cross(Vector3.UP).normalized() * 1.3)
	for i in range(count):
		_merlons.append(frame * Transform3D(shape, from + along * (i + 0.5) * 1.5 + Vector3(0, 0.45, 0)))


## A castle window's light, out of focus.
func _window(frame: Transform3D, at: Vector3, bright: float) -> void:
	var p := frame * at
	_bokeh(p + (CAMERA_AT - p).normalized() * 3.0, 4.0, bright)


## A point of light drawn as a bokeh disc `size` across (world units).
func _bokeh(at: Vector3, size: float, bright: float) -> void:
	_lights.append(Transform3D(Basis.from_scale(Vector3.ONE * size), at))
	_light_data.append(Color(_rng.randf(), bright, _rng.randf_range(0.25, 0.7), 0.0))


# ------------------------------------------------------------------------------------------------ village, valley, cottages

## Houses on the slopes below the castle, and a lamplit path climbing to its gate.
func _build_village() -> void:
	var peak: Vector3 = _hill["peak"]
	var s := CASTLE_SCALE
	var placed := 0
	var tries := 0
	while placed < 22 and tries < 240:
		tries += 1
		var x := peak.x + _rng.randf_range(-62.0, 40.0) * s
		var z := peak.z + _rng.randf_range(24.0, 52.0) * s
		if absf(_ground(x + 2.0 * s, z) - _ground(x - 2.0 * s, z)) > 2.6 * s or absf(_ground(x, z + 2.0 * s) - _ground(x, z - 2.0 * s)) > 2.6 * s:
			continue  # too steep to build on
		_house(Vector3(x, 0, z), s, _rng.randi_range(0, 2), 4.0, Vector2(0.5, 1.0))
		placed += 1
	var turns: Array[Vector2] = [Vector2(-40, 64), Vector2(-8, 52), Vector2(-30, 40), Vector2(-5, 29), Vector2(-17, 19), Vector2(0, 11)]
	var wood := _stone(Color(0.07, 0.052, 0.045))
	var glass := _stone(Color(0.3, 0.18, 0.08))
	glass.emission_enabled = true
	glass.emission = Color(1.0, 0.62, 0.28)
	glass.emission_energy_multiplier = 1.6
	for i in range(turns.size() - 1):
		var steps := int(turns[i].distance_to(turns[i + 1]) / 6.0)
		for k in range(steps):
			var p := turns[i].lerp(turns[i + 1], float(k) / steps)
			_lamp(peak.x + p.x * s, peak.z + p.y * s, wood, glass)
	_light(self, Vector3(peak.x - 14.0 * s, peak.y - 6.0 * s, peak.z + 40.0 * s), WARM, 1.6, 40.0 * s, 0.1)


## A lamp on the castle path (the grounding rule, docs/data/grounding_rules.json): a post planted in the hill,
## its base at the lowest ground under its footprint so no side of it floats on the slope, a lantern sitting
## on its top, and the lantern's light as a bokeh disc just in front of it.
func _lamp(x: float, z: float, wood: Material, glass: Material) -> void:
	var s := CASTLE_SCALE
	var radius := 0.16 * s
	var height := 1.4 * s
	var low := INF
	for c: Vector2 in [Vector2.ZERO, Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		low = minf(low, _ground(x + c.x * radius, z + c.y * radius))
	var base := low - 0.04  # planted 4 cm
	_cylinder(self, radius, height, Vector3(x, base + height * 0.5, z), wood, 6).name = "LampPost"
	var lantern := Vector3(x, base + height + 0.22 * s, z)
	_box(self, Vector3(0.36, 0.44, 0.36) * s, lantern, glass).name = "LampHead"
	_bokeh(lantern + (CAMERA_AT - lantern).normalized() * 1.2 * s, 2.4, _rng.randf_range(0.5, 0.8))


## Farms and inns scattered over the valley slopes: small dark houses, each with a lit window or two.
func _build_valley_lights() -> void:
	for i in range(14):
		var p := on_screen(_rng.randf_range(0.42, 1.02), 0.7, _rng.randf_range(700.0, 880.0))
		_house(p, CASTLE_SCALE * 0.9, _rng.randi_range(1, 2), 3.6, Vector2(0.4, 0.8))


## A house at (at.x, at.z): walls on a foundation sunk into the slope (never floating), a pitched roof, and
## `windows` lit windows drawn as bokeh discs just in front of its face.
func _house(at: Vector3, s: float, windows: int, disc: float, bright: Vector2, dark: bool = false) -> void:
	var size := Vector3(_rng.randf_range(2.4, 3.8), _rng.randf_range(2.0, 2.8), _rng.randf_range(2.2, 3.0))
	var half := Vector2(size.x, size.z) * 0.5 * s
	var ground := INF
	for corner: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1), Vector2.ZERO]:
		ground = minf(ground, _ground(at.x + corner.x * half.x, at.z + corner.y * half.y))
	var yaw := _rng.randf_range(-0.45, 0.3)
	var frame := Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3.ONE * s), Vector3(at.x, ground, at.z))
	var house := Node3D.new()
	house.transform = frame
	add_child(house)
	var walls := _stone(Color(0.16, 0.13, 0.13))
	# Lamplight on the plaster: just enough that a house reads as a house on the dark slope.
	walls.emission_enabled = true
	walls.emission = Color(0.95, 0.58, 0.3)
	walls.emission_energy_multiplier = 0.09 if not dark else 0.0
	var roofs := _stone(Color(0.07, 0.05, 0.055))
	var sunk := 3.0  # the foundation goes this far into the slope
	_box(house, Vector3(size.x, size.y + sunk, size.z), Vector3(0, (size.y - sunk) * 0.5, 0), walls)
	_roof(house, Vector3(size.x + 0.4, size.y * 0.55, size.z + 0.4), Vector3(0, size.y * 1.275, 0), roofs)
	if _rng.randf() < 0.5:
		_box(house, Vector3(0.45, 1.2, 0.45), Vector3(size.x * 0.25, size.y * 1.45, -size.z * 0.15), roofs)  # a chimney
	for w in range(windows):
		var window := frame * Vector3((w - (windows - 1) * 0.5) * size.x * 0.42, size.y * 0.42, size.z * 0.5)
		_bokeh(window + (CAMERA_AT - window).normalized() * disc * 0.6, disc, _rng.randf_range(bright.x, bright.y))


func _build_instances() -> void:
	_multi("Battlements", BoxMesh.new(), _merlons, [], _stone(Color(0.13, 0.115, 0.15)))
	var disc := QuadMesh.new()
	_multi("Lights", disc, _lights, _light_data, _shader(&"menu_bokeh", true))


func _multi(node_name: String, mesh: Mesh, transforms: Array[Transform3D], data: Array[Color], mat: Material) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = not data.is_empty()
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in range(transforms.size()):
		mm.set_instance_transform(i, transforms[i])
		if not data.is_empty():
			mm.set_instance_custom_data(i, data[i])
	var node := MultiMeshInstance3D.new()
	node.name = node_name
	node.multimesh = mm
	node.material_override = mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	return node


# ------------------------------------------------------------------------------------------------ air

func _build_mist() -> void:
	var glow_x := CIRCLE_AT.x
	# [screen x, screen y, distance, width, height, density]
	var banks: Array[Array] = [
		[0.6, 0.655, 1150.0, 3400.0, 170.0, 0.2],
		[0.62, 0.745, 520.0, 1800.0, 90.0, 0.24],
		[0.66, 0.915, 70.0, 220.0, 15.0, 0.24],
	]
	for i in range(banks.size()):
		var b: Array = banks[i]
		var at := on_screen(float(b[0]), float(b[1]), float(b[2]))
		var width := float(b[3])
		var quad := QuadMesh.new()
		quad.size = Vector2(width, float(b[4]))
		var m := _shader(&"menu_mist", true)
		m.set_shader_parameter(&"density", float(b[5]))
		m.set_shader_parameter(&"seed", float(i) * 1.7)
		m.set_shader_parameter(&"drift", 0.25 + 0.1 * i)
		m.set_shader_parameter(&"warm_x", (on_screen(glow_x, float(b[1]), float(b[2])).x - (at.x - width * 0.5)) / width)
		m.set_shader_parameter(&"warmth", 0.16 - 0.05 * i)
		_place(self, quad, at, m).name = "Mist%d" % i


func _build_embers() -> void:
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1, 0.8, 0.5, 0.0))
	ramp.set_color(1, Color(1, 0.45, 0.2, 0.0))
	ramp.add_point(0.12, Color(1, 0.75, 0.42, 0.85))
	ramp.add_point(0.7, Color(1, 0.55, 0.25, 0.35))
	var m := _process_material(Vector3(34, 2, 22), Vector2(2.0, 4.0), 20.0, Vector3(0, 0.15, 0), ramp)
	m.turbulence_enabled = true
	m.turbulence_noise_strength = 1.0
	m.turbulence_noise_scale = 6.0
	m.turbulence_influence_min = 0.04
	m.turbulence_influence_max = 0.1
	_sparks(self, on_screen(0.7, 1.08, 62.0), 60, 13.0, 0.4, m, AABB(Vector3(-60, -10, -50), Vector3(120, 80, 100))).name = "Embers"


# ------------------------------------------------------------------------------------------------ the arcane circle

func _build_circle() -> void:
	_circle_home = on_screen(CIRCLE_AT.x, CIRCLE_AT.y, CIRCLE_AT.z)
	var along := (_circle_home - CAMERA_AT).dot(_rest_basis() * Vector3.FORWARD)
	_circle_radius = CIRCLE_SIZE * 2.0 * tan(deg_to_rad(FOV) * 0.5) * along
	var r := _circle_radius
	circle = Node3D.new()
	circle.name = "Circle"
	circle.position = _circle_home
	add_child(circle)
	var facing := Node3D.new()
	facing.basis = Basis.looking_at(_circle_home - CAMERA_AT)  # +z, the quads' front, toward the camera
	circle.add_child(facing)
	# Its glow: a wide warm wash on the air (as painted), then the lantern's flame at its heart.
	_glow(circle, r * 5.8, Color(0.89, 0.67, 0.36), 0.12, 2.0, 0.04)
	_glow(circle, r * 1.3, Color(0.95, 0.6, 0.3), 0.35, 2.2, 0.06)
	_glow(circle, r * 0.3, Color(1.0, 0.8, 0.5), 1.6, 3.0, 0.12)
	var core := SphereMesh.new()
	core.radius = r * 0.03
	core.height = r * 0.06
	var hot := StandardMaterial3D.new()
	hot.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	hot.albedo_color = Color(5.0, 3.6, 1.9)
	hot.disable_fog = true
	_place(circle, core, Vector3.ZERO, hot)
	# The circle itself, and the smaller one inside it turning the other way (as painted).
	_rune_disc(facing, r, 0.025 / TAU, 12.0, 7.0, 0.9, 1.0)
	_rune_disc(facing, r * 0.2 / 0.36, -0.04 / TAU, 8.0, 6.0, 0.75, 2.0)
	# Three thin gilded rings around it on their own axes, each carrying a bead: they give it depth.
	var gilt := StandardMaterial3D.new()
	gilt.albedo_color = Color(0.3, 0.22, 0.1)
	gilt.metallic = 0.9
	gilt.roughness = 0.3
	gilt.emission_enabled = true
	gilt.emission = Color(1.0, 0.72, 0.36)
	gilt.emission_energy_multiplier = 0.55
	gilt.disable_fog = true
	var rings: Array[Array] = [
		[0.8, Vector3(deg_to_rad(74), 0, deg_to_rad(16)), 0.05],
		[0.72, Vector3(deg_to_rad(-52), deg_to_rad(40), 0), -0.04],
	]
	for spec: Array in rings:
		var radius := float(spec[0]) * r
		var tilt: Vector3 = spec[1]
		var pivot := Node3D.new()
		pivot.rotation = tilt
		facing.add_child(pivot)
		var torus := TorusMesh.new()
		torus.inner_radius = radius - r * 0.0022
		torus.outer_radius = radius + r * 0.0022
		torus.rings = 160
		torus.ring_segments = 6
		_place(pivot, torus, Vector3.ZERO, gilt)
		var bead := SphereMesh.new()
		bead.radius = r * 0.012
		bead.height = r * 0.024
		bead.radial_segments = 10
		bead.rings = 5
		_place(pivot, bead, Vector3(radius, 0, 0), hot)
		_spinners.append({"node": pivot, "axis": Vector3.UP, "speed": float(spec[2])})
	# Its light, from behind the ridges: it warms the haze close around it (fog sun scatter).
	var light := DirectionalLight3D.new()
	light.name = "CircleLight"
	light.light_color = GOLD_LIGHT
	light.light_energy = 0.18
	light.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	light.transform = Transform3D(Basis.looking_at(CAMERA_AT - _circle_home), Vector3.ZERO)
	add_child(light)
	# Motes of gold drifting around it.
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1, 0.85, 0.55, 0.0))
	ramp.set_color(1, Color(1, 0.7, 0.35, 0.0))
	ramp.add_point(0.25, Color(1, 0.85, 0.5, 0.9))
	var motes := _process_material(Vector3.ZERO, Vector2(r * 0.004, r * 0.014), 180.0, Vector3.ZERO, ramp)
	motes.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	motes.emission_sphere_radius = r * 0.95
	_sparks(circle, Vector3.ZERO, 70, 7.0, r * 0.012, motes, AABB(-Vector3.ONE * r * 1.3, Vector3.ONE * r * 2.6)).name = "Motes"


func _rune_disc(parent: Node3D, radius: float, spin: float, glyphs: float, star: float, energy: float, pattern: float) -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * radius * 2.0
	var m := _shader(&"menu_runes", true)
	m.set_shader_parameter(&"spin", spin)
	m.set_shader_parameter(&"glyph_count", glyphs)
	m.set_shader_parameter(&"star_points", star)
	m.set_shader_parameter(&"energy", energy)
	m.set_shader_parameter(&"seed", pattern)
	_place(parent, quad, Vector3.ZERO, m)


func _glow(parent: Node3D, size: float, color: Color, energy: float, falloff: float, flicker: float) -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	var m := _shader(&"menu_glow", true)
	m.set_shader_parameter(&"color", color)
	m.set_shader_parameter(&"energy", energy)
	m.set_shader_parameter(&"falloff", falloff)
	m.set_shader_parameter(&"flicker", flicker)
	_place(parent, quad, Vector3.ZERO, m)


## The beacon's fire on the keep (`at` in world space): flames rising, a glow and a flickering light.
func _fire(at: Vector3) -> void:
	var s := CASTLE_SCALE
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1, 0.92, 0.6, 0.95))
	ramp.set_color(1, Color(0.6, 0.15, 0.05, 0.0))
	ramp.add_point(0.45, Color(1, 0.5, 0.15, 0.7))
	var m := _process_material(Vector3.ZERO, Vector2(1.2 * s, 2.4 * s), 12.0, Vector3(0, 1.5 * s, 0), ramp)
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = 0.3 * s
	var shrink := Curve.new()
	shrink.add_point(Vector2(0, 1))
	shrink.add_point(Vector2(1, 0.1))
	var curve := CurveTexture.new()
	curve.curve = shrink
	m.scale_curve = curve
	_sparks(self, at, 26, 0.8, 0.9 * s, m, AABB(Vector3(-3, -1, -3) * s, Vector3(6, 8, 6) * s)).name = "Beacon"
	var halo := Node3D.new()
	halo.position = at + Vector3(0, 0.6 * s, 0)
	add_child(halo)
	_glow(halo, 12.0 * s, WARM, 0.9, 2.2, 0.35)
	_light(self, at + Vector3(0, 1.2 * s, 0), Color(1.0, 0.55, 0.22), 5.0, 26.0 * s, 0.25, 9.0 * s)


# ------------------------------------------------------------------------------------------------ helpers

func _shader(file: StringName, moving: bool) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(SHADERS + String(file) + ".gdshader") as Shader
	if moving:
		_moving.append(m)
	return m


func _stone(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.92
	return m


func _place(parent: Node3D, mesh: Mesh, at: Vector3, mat: Material) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.position = at
	node.material_override = mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(node)
	return node


func _box(parent: Node3D, size: Vector3, at: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	return _place(parent, mesh, at, mat)


func _cylinder(parent: Node3D, radius: float, height: float, at: Vector3, mat: Material, sides: int) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = sides
	mesh.rings = 1
	return _place(parent, mesh, at, mat)


## A pitched roof whose ridge runs along x: `size` is (length, height, depth).
func _roof(parent: Node3D, size: Vector3, at: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := PrismMesh.new()
	mesh.size = Vector3(size.z, size.y, size.x)
	var node := _place(parent, mesh, at, mat)
	node.rotation.y = PI * 0.5
	return node


## A warm light. Only a light given a `haze` size (the beacon) gets Graphics' heat shimmer: the others are
## fills hanging in the air over the courtyard and the village, where shimmer would float in mid-air.
func _light(parent: Node3D, at: Vector3, color: Color, energy: float, reach: float, flicker: float, haze: float = 0.0) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.position = at
	l.light_color = color
	l.light_energy = energy
	l.omni_range = reach
	l.shadow_enabled = false
	if haze > 0.0:
		l.set_meta(&"haze_size", haze)
	else:
		l.set_meta(&"no_haze", true)
	parent.add_child(l)
	if flicker > 0.0:
		_flames.append({"light": l, "energy": energy, "seed": _rng.randf() * 10.0, "amount": flicker})
	return l


func _process_material(extents: Vector3, speed: Vector2, spread: float, gravity: Vector3, ramp: Gradient) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	m.emission_box_extents = extents
	m.direction = Vector3.UP
	m.spread = spread
	m.initial_velocity_min = speed.x
	m.initial_velocity_max = speed.y
	m.gravity = gravity
	m.scale_min = 0.5
	m.scale_max = 1.4
	var tex := GradientTexture1D.new()
	tex.gradient = ramp
	m.color_ramp = tex
	return m


## GPU particles (never CPUParticles: in Godot 4.7.2 they stop drawing once a view uses FSR 2 or TAA).
func _sparks(parent: Node3D, at: Vector3, amount: int, lifetime: float, size: float, process: ParticleProcessMaterial, bounds: AABB) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.position = at
	p.amount = amount
	p.lifetime = lifetime
	p.preprocess = lifetime
	p.local_coords = false
	p.process_material = process
	p.visibility_aabb = bounds
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	quad.material = _spark
	p.draw_pass_1 = quad
	parent.add_child(p)
	_particles.append(p)
	return p


## A soft glowing dot, additive and always facing the camera, tinted by each particle's colour.
static func _spark_material() -> StandardMaterial3D:
	var g := Gradient.new()
	g.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.35), Color(1, 1, 1, 0)])
	g.offsets = PackedFloat32Array([0.0, 0.3, 1.0])
	var dot := GradientTexture2D.new()
	dot.gradient = g
	dot.fill = GradientTexture2D.FILL_RADIAL
	dot.fill_from = Vector2(0.5, 0.5)
	dot.fill_to = Vector2(1.0, 0.5)
	dot.width = 64
	dot.height = 64
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = dot
	m.albedo_color = Color(2.6, 1.8, 1.0)
	m.disable_fog = true
	return m
