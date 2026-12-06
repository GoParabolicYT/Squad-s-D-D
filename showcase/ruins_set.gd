extends RefCounted
## The showcase set: a moonlit ruined temple in a forest clearing. It combines Lantern's "Dark woods and ruins"
## and "Night" lighting identities (docs/ART_DIRECTION.md section 7).
##
## Front to back: the party's board on a stone dais, ringed by braziers. Stairs climb to a terrace with a
## colonnade, a great arch with the hanging lantern and banners, obelisks and ruined walls. Beyond that:
## pines, a distant treeline, mountains and a starry sky. Mist pools in the woods and fireflies drift.
## Everything is procedural (primitives, MultiMesh, shaders), so the repository needs no extra art and
## nothing to license.

const BOARD_R := 6.0
const GROUND_Y := -0.32
const TERRACE_Y := 1.3
const TERRACE_Z0 := -8.4
const ARCH_Z := -10.6
const ARCH_INNER := 2.0
const ARCH_PIER_H := 3.0

var world: Node3D
var flickers: Array = []  # [OmniLight3D, base energy, phase]
var rng := RandomNumberGenerator.new()
var noise_grey: NoiseTexture2D
var noise_nrm: NoiseTexture2D
var stone: ShaderMaterial
var rock: ShaderMaterial
var iron: StandardMaterial3D
var brass: StandardMaterial3D
var bark: StandardMaterial3D
var clearings: Array = []  # [Vector2 xz, radius]: keep trees away from camera spots


func build(w: Node3D) -> void:
	world = w
	rng.seed = 1977
	noise_grey = noise_tex(false, 0.02)
	noise_nrm = noise_tex(true, 0.03)
	stone = stone_mat(0.55, 0.0)
	rock = stone_mat(0.95, 0.55)
	iron = metal(Color(0.07, 0.065, 0.06), 0.55)
	brass = metal(Color(0.72, 0.52, 0.22), 0.32)
	bark = StandardMaterial3D.new()
	bark.albedo_color = Color(0.07, 0.05, 0.04)
	bark.roughness = 0.95
	_ground()
	_board()
	_dais()
	_stairs_and_terrace()
	_colonnade()
	_arch()
	_walls()
	_obelisks()
	_rubble()
	for p: Vector3 in [Vector3(-5.2, 0, 0.9), Vector3(4.7, 0, 2.2), Vector3(-4.0, 0, -3.7), Vector3(4.2, 0, -3.5)]:
		_brazier(p)
	_lantern_posts()
	_forest()
	_grass()
	_horizon()
	_mist()
	_fireflies()
	_motes()
	_wisps()


# ------------------------------------------------------------------------------------------------ helpers

func noise_tex(normal: bool, freq: float = 0.012) -> NoiseTexture2D:
	var n := FastNoiseLite.new()
	n.frequency = freq
	n.fractal_octaves = 5
	n.seed = 7 if normal else 3
	var t := NoiseTexture2D.new()
	t.width = 512
	t.height = 512
	t.seamless = true
	t.noise = n
	if normal:
		t.as_normal_map = true
		t.bump_strength = 6.0
	return t


func stone_mat(moss: float, displace: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://showcase/shaders/stone.gdshader")
	m.set_shader_parameter("noise_tex", noise_grey)
	m.set_shader_parameter("noise_nrm", noise_nrm)
	m.set_shader_parameter("moss", moss)
	m.set_shader_parameter("displace", displace)
	return m


func shader_mat(path: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(path)
	m.set_shader_parameter("noise_tex", noise_grey)
	m.set_shader_parameter("noise_nrm", noise_nrm)
	return m


func emissive(c: Color, energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c * 0.3
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = energy
	return m


func metal(c: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.metallic = 0.9
	m.roughness = rough
	return m


func particle_mat(energy: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://showcase/shaders/additive_particle.gdshader")
	m.set_shader_parameter("energy", energy)
	return m


static func grad(stops: Array) -> GradientTexture1D:
	var g := Gradient.new()
	var offs := PackedFloat32Array()
	var cols := PackedColorArray()
	for s: Array in stops:
		offs.append(s[0])
		cols.append(s[1])
	g.offsets = offs
	g.colors = cols
	var t := GradientTexture1D.new()
	t.gradient = g
	return t


static func curve(points: Array) -> CurveTexture:
	var c := Curve.new()
	for p: Vector2 in points:
		c.add_point(p)
	var t := CurveTexture.new()
	t.curve = c
	return t


func mesh(m: Mesh, mat: Material, pos: Vector3, rot_deg := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = m
	mi.material_override = mat
	world.add_child(mi)
	mi.position = pos
	mi.rotation_degrees = rot_deg
	return mi


func box(size: Vector3, mat: Material, pos: Vector3, rot_deg := Vector3.ZERO) -> MeshInstance3D:
	var b := BoxMesh.new()
	b.size = size
	return mesh(b, mat, pos, rot_deg)


func cyl(top_r: float, bottom_r: float, h: float, segs: int, mat: Material, pos: Vector3, rot_deg := Vector3.ZERO) -> MeshInstance3D:
	var c := CylinderMesh.new()
	c.top_radius = top_r
	c.bottom_radius = bottom_r
	c.height = h
	c.radial_segments = segs
	c.rings = 1
	return mesh(c, mat, pos, rot_deg)


## Many copies of one mesh as a single draw: [Transform3D, ...] (+ optional per-instance custom Color).
func multi(m: Mesh, mat: Material, xforms: Array, custom: Array = [], shadows := true) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = custom.size() > 0
	mm.mesh = m
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
		if custom.size() > 0:
			mm.set_instance_custom_data(i, custom[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	if mat:
		mmi.material_override = mat
	if not shadows:
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	world.add_child(mmi)
	return mmi


func _light(pos: Vector3, color: Color, energy: float, rng_m: float, shadows: bool, fog: float, flicker := false) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.light_color = color
	l.light_energy = energy
	l.omni_range = rng_m
	l.omni_attenuation = 1.4
	l.shadow_enabled = shadows
	l.light_size = 0.12
	# A strong light right inside fire lights the fog froxels unevenly (blocky halos), so fire lights keep
	# their fog contribution low; the moon and the hanging lantern carry the shafts.
	l.light_volumetric_fog_energy = fog
	world.add_child(l)
	l.position = pos
	if flicker:
		flickers.append([l, energy, rng.randf() * 10.0])
	return l


# -------------------------------------------------------------------------------------------- the ground

func _ground() -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(240, 240)
	mesh(plane, shader_mat("res://showcase/shaders/ground.gdshader"), Vector3(0, GROUND_Y, 0))


func _board() -> void:
	var fm := shader_mat("res://showcase/shaders/flagstone_grid.gdshader")
	cyl(BOARD_R, BOARD_R + 0.08, 0.34, 128, fm, Vector3(0, -0.17, 0))
	var trim := TorusMesh.new()
	trim.inner_radius = BOARD_R - 0.03
	trim.outer_radius = BOARD_R + 0.17
	trim.rings = 160
	trim.ring_segments = 12
	mesh(trim, brass, Vector3(0, 0.0, 0)).scale = Vector3(1, 0.35, 1)


func _dais() -> void:
	cyl(BOARD_R + 0.55, BOARD_R + 0.6, 0.3, 96, stone, Vector3(0, -0.25, 0))
	cyl(BOARD_R + 1.15, BOARD_R + 1.2, 0.2, 96, stone, Vector3(0, -0.31, 0))


func _stairs_and_terrace() -> void:
	var depth := 7.2
	box(Vector3(29.0, TERRACE_Y - GROUND_Y, depth), stone, Vector3(0, (TERRACE_Y + GROUND_Y) * 0.5, TERRACE_Z0 - depth * 0.5))
	# coping slabs along the terrace edge
	var x := -14.4
	while x < 14.4:
		var wdt := rng.randf_range(0.9, 1.6)
		if absf(x + wdt * 0.5) > 4.1:
			box(Vector3(wdt - 0.05, 0.2, 0.7), stone, Vector3(x + wdt * 0.5, TERRACE_Y + 0.1, TERRACE_Z0 - 0.3), Vector3(rng.randf_range(-1.5, 1.5), rng.randf_range(-2, 2), rng.randf_range(-1, 1)))
		x += wdt
	# stairs: stacked full-depth steps
	var steps := 6
	for k in range(1, steps + 1):
		var top := lerpf(0.0, TERRACE_Y, float(k) / steps)
		var front := -6.75 - 0.28 * (k - 1)
		var d := front - TERRACE_Z0
		box(Vector3(7.4 - k * 0.04, top - GROUND_Y, d), stone, Vector3(rng.randf_range(-0.03, 0.03), (top + GROUND_Y) * 0.5, (front + TERRACE_Z0) * 0.5))
	# cheek walls
	for s: float in [-1.0, 1.0]:
		box(Vector3(0.7, TERRACE_Y + 0.55 - GROUND_Y, 2.1), stone, Vector3(s * 4.05, (TERRACE_Y + 0.55 + GROUND_Y) * 0.5, -7.55))


func _column(base: Vector3, h: float, broken: bool) -> float:
	box(Vector3(1.25, 0.32, 1.25), stone, base + Vector3(0, 0.16, 0))
	cyl(0.47, 0.57, 0.22, 24, stone, base + Vector3(0, 0.43, 0))
	var shaft_h := h - 0.54 - (0.0 if broken else 0.55)
	cyl(0.39, 0.44, shaft_h, 20, stone, base + Vector3(0, 0.54 + shaft_h * 0.5, 0))
	var top := base.y + 0.54 + shaft_h
	if broken:
		cyl(0.26, 0.38, 0.32, 20, stone, Vector3(base.x + 0.06, top + 0.1, base.z), Vector3(rng.randf_range(-14, 14), 0, rng.randf_range(10, 20)))
		return top
	cyl(0.6, 0.4, 0.25, 24, stone, Vector3(base.x, top + 0.125, base.z))
	box(Vector3(1.32, 0.3, 1.32), stone, Vector3(base.x, top + 0.4, base.z))
	return top + 0.55


func _colonnade() -> void:
	var z := -9.55
	var tops := {}
	for spec: Array in [[-4.3, 4.8, false], [4.3, 4.8, false], [-6.7, 4.8, false], [6.7, 4.8, false], [-9.1, 2.3, true], [9.1, 3.2, true], [-11.5, 4.8, false], [11.5, 1.5, true]]:
		tops[spec[0]] = _column(Vector3(spec[0], TERRACE_Y, z), spec[1], spec[2])
	# entablature over the intact pairs
	for s: float in [-1.0, 1.0]:
		var y: float = tops[4.3 * s]
		box(Vector3(3.55, 0.55, 1.15), stone, Vector3(5.5 * s, y + 0.275, z), Vector3(0, 0, rng.randf_range(-0.6, 0.6)))
		box(Vector3(3.75, 0.2, 1.35), stone, Vector3(5.5 * s, y + 0.65, z))
	# the beam that once ran from 9.1 to 11.5 has fallen onto the terrace
	box(Vector3(3.3, 0.55, 1.1), stone, Vector3(-10.1, TERRACE_Y + 0.33, -10.9), Vector3(4, 24, -8))
	cyl(0.4, 0.42, 0.95, 20, stone, Vector3(-8.2, TERRACE_Y + 0.42, -8.9), Vector3(90, 30, 0))
	cyl(0.4, 0.42, 1.1, 20, stone, Vector3(9.9, TERRACE_Y + 0.42, -8.95), Vector3(90, -60, 0))


func _arch() -> void:
	var px := ARCH_INNER + 0.65
	for s: float in [-1.0, 1.0]:
		box(Vector3(1.65, 0.42, 1.85), stone, Vector3(s * px, TERRACE_Y + 0.21, ARCH_Z))
		box(Vector3(1.3, ARCH_PIER_H, 1.5), stone, Vector3(s * px, TERRACE_Y + ARCH_PIER_H * 0.5, ARCH_Z))
		box(Vector3(1.55, 0.22, 1.72), stone, Vector3(s * px, TERRACE_Y + ARCH_PIER_H + 0.11, ARCH_Z))
	var spring := TERRACE_Y + ARCH_PIER_H + 0.22
	var thick := 0.8
	var rm := ARCH_INNER + thick * 0.5
	var n := 13
	for k in n:
		var th := PI * (k + 0.5) / n
		var key := k == n / 2
		var b := BoxMesh.new()
		b.size = Vector3(PI * rm / n - 0.04, thick * (1.2 if key else 1.0), 1.5 * (1.1 if key else 1.0))
		var mi := mesh(b, stone, Vector3(cos(th) * rm, spring + sin(th) * rm + (0.06 if key else 0.0), ARCH_Z))
		mi.rotation = Vector3(0, 0, th - PI * 0.5)
	# a carved rune on the keystone
	var q := QuadMesh.new()
	q.size = Vector2(0.34, 0.5)
	var rm2 := ShaderMaterial.new()
	rm2.shader = load("res://showcase/shaders/rune_strip.gdshader")
	rm2.set_shader_parameter("rows", 1.0)
	rm2.set_shader_parameter("energy", 2.4)
	mesh(q, rm2, Vector3(0, spring + rm + 0.06, ARCH_Z + 0.84))
	# banners on the piers
	for s: float in [-1.0, 1.0]:
		cyl(0.03, 0.03, 1.4, 8, iron, Vector3(s * px, TERRACE_Y + 2.85, ARCH_Z + 0.85), Vector3(0, 0, 90))
		var bq := QuadMesh.new()
		bq.size = Vector2(1.1, 2.7)
		bq.subdivide_width = 6
		bq.subdivide_depth = 24
		var bm := ShaderMaterial.new()
		bm.shader = load("res://showcase/shaders/banner.gdshader")
		bm.set_shader_parameter("size_m", Vector2(1.1, 2.7))
		bm.set_shader_parameter("phase", s * 1.7)
		mesh(bq, bm, Vector3(s * px, TERRACE_Y + 2.85 - 1.35, ARCH_Z + 0.88))
	_hanging_lantern(Vector3(0, spring + ARCH_INNER - 2.05, ARCH_Z), spring + ARCH_INNER)


func _hanging_lantern(c: Vector3, hook_y: float) -> void:
	var chain_top := hook_y
	var chain_bottom := c.y + 0.52
	var links := int((chain_top - chain_bottom) / 0.11)
	for i in links:
		var t := TorusMesh.new()
		t.inner_radius = 0.022
		t.outer_radius = 0.04
		t.rings = 10
		t.ring_segments = 6
		mesh(t, iron, Vector3(c.x, chain_top - (i + 0.5) * 0.11, c.z), Vector3(90, 90.0 * (i % 2), 0)).scale = Vector3(1, 1, 1.6)
	cyl(0.05, 0.3, 0.22, 6, iron, c + Vector3(0, 0.39, 0))
	var ring := TorusMesh.new()
	ring.inner_radius = 0.04
	ring.outer_radius = 0.065
	mesh(ring, iron, c + Vector3(0, 0.52, 0), Vector3(90, 0, 0))
	var glass := cyl(0.22, 0.2, 0.5, 6, emissive(Color(1.0, 0.66, 0.3), 3.5), c)
	glass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for i in 6:
		var a := TAU * i / 6.0
		var bar := box(Vector3(0.028, 0.52, 0.028), iron, c + Vector3(cos(a) * 0.215, 0, sin(a) * 0.215))
		bar.rotation.y = -a
	cyl(0.24, 0.12, 0.12, 6, iron, c - Vector3(0, 0.31, 0))
	_light(c, Color(1.0, 0.7, 0.4), 4.2, 15.0, true, 0.9, true)


func _wall(x0: float, x1: float, z: float, max_h: float, seed_v: int) -> void:
	var prof := FastNoiseLite.new()
	prof.seed = seed_v
	prof.frequency = 0.22
	var course := 0.46
	var xforms := []
	var courses := int(max_h / course) + 1
	for c in courses:
		var y := TERRACE_Y + c * course + course * 0.5
		var x := x0 - (0.0 if c % 2 == 0 else 0.4)
		while x < x1:
			var ln := rng.randf_range(0.75, 1.35)
			var cx := clampf(x + ln * 0.5, x0 + 0.3, x1 - 0.3)
			var top := max_h * (0.5 + 0.5 * prof.get_noise_1d(cx))
			top = maxf(top, 0.9)
			var rel := y - TERRACE_Y + course * 0.5
			if rel <= top and rng.randf() > 0.05:
				var loose := smoothstep(top - 1.0, top, rel)
				var b := Basis.from_euler(Vector3(rng.randf_range(-1, 1) * loose * 0.06, rng.randf_range(-1, 1) * (0.02 + loose * 0.12), rng.randf_range(-1, 1) * loose * 0.08))
				b = b * Basis.from_scale(Vector3(ln - 0.035, course - 0.03, 0.9 + rng.randf_range(-0.05, 0.05)))
				xforms.append(Transform3D(b, Vector3(cx, y, z + rng.randf_range(-0.04, 0.04) + loose * rng.randf_range(-0.1, 0.1))))
			x += ln
	multi(BoxMesh.new(), stone, xforms)


func _walls() -> void:
	_wall(-13.6, -3.4, -11.7, 5.3, 11)
	_wall(3.4, 13.6, -11.7, 5.0, 23)
	# return walls toward the front, low and broken
	var xf := []
	for s: float in [-1.0, 1.0]:
		var z := -11.2
		while z < -8.9:
			var ln := rng.randf_range(0.7, 1.2)
			var hcount := rng.randi_range(1, 4)
			for c in hcount:
				var b := Basis(Vector3.UP, PI * 0.5 + rng.randf_range(-0.05, 0.05)) * Basis.from_scale(Vector3(ln - 0.04, 0.43, 0.85))
				xf.append(Transform3D(b, Vector3(s * 13.9, TERRACE_Y + 0.23 + c * 0.46, z + ln * 0.5)))
			z += ln
	multi(BoxMesh.new(), stone, xf)


func _obelisks() -> void:
	for s: float in [-1.0, 1.0]:
		var p := Vector3(s * 4.75, GROUND_Y, -7.2)
		box(Vector3(1.25, 0.55, 1.25), stone, p + Vector3(0, 0.27, 0))
		cyl(0.33, 0.47, 3.5, 4, stone, p + Vector3(0, 0.55 + 1.75, 0), Vector3(0, 45, 0))
		cyl(0.0, 0.35, 0.45, 4, stone, p + Vector3(0, 0.55 + 3.5 + 0.22, 0), Vector3(0, 45, 0))
		var q := QuadMesh.new()
		q.size = Vector2(0.3, 2.5)
		var rm := ShaderMaterial.new()
		rm.shader = load("res://showcase/shaders/rune_strip.gdshader")
		rm.set_shader_parameter("rows", 7.0)
		rm.set_shader_parameter("energy", 1.6)
		mesh(q, rm, p + Vector3(0, 0.55 + 1.75, 0.29), Vector3(-1.7, 0, 0))
		_light(p + Vector3(0, 2.2, 0.8), Color(0.35, 0.65, 1.0), 0.45, 3.2, false, 0.2)


func _rubble() -> void:
	var xf := []
	# loose blocks at the foot of the walls, on the terrace and in front of it
	for i in 70:
		var p: Vector3
		var r := rng.randf()
		if r < 0.45:
			p = Vector3(rng.randf_range(-13.0, 13.0), TERRACE_Y, rng.randf_range(-11.2, -10.2))
			if absf(p.x) < 3.6:
				continue
		elif r < 0.75:
			p = Vector3(rng.randf_range(-13.5, 13.5), GROUND_Y, rng.randf_range(-8.2, -6.9))
			if absf(p.x) < 5.6:
				continue
		else:
			var a := rng.randf() * TAU
			var d := rng.randf_range(7.6, 12.0)
			p = Vector3(cos(a) * d, GROUND_Y, sin(a) * d)
		var s := Vector3(rng.randf_range(0.35, 1.0), rng.randf_range(0.25, 0.5), rng.randf_range(0.35, 0.8))
		var b := Basis.from_euler(Vector3(rng.randf_range(-0.25, 0.25), rng.randf() * TAU, rng.randf_range(-0.25, 0.25))) * Basis.from_scale(s)
		xf.append(Transform3D(b, p + Vector3(0, s.y * 0.4, 0)))
	multi(BoxMesh.new(), stone, xf)
	# mossy boulders
	var rx := []
	var sph := SphereMesh.new()
	sph.radius = 0.5
	sph.height = 1.0
	sph.radial_segments = 14
	sph.rings = 8
	for i in 46:
		var a := rng.randf() * TAU
		var d := rng.randf_range(7.8, 16.0)
		var p := Vector3(cos(a) * d, GROUND_Y, sin(a) * d)
		if p.z < -6.5 and absf(p.x) < 14.6 and p.z > -15.5:
			continue
		var sc := rng.randf_range(0.35, 1.4)
		var b := Basis.from_euler(Vector3(0, rng.randf() * TAU, 0)) * Basis.from_scale(Vector3(sc * rng.randf_range(0.9, 1.5), sc * rng.randf_range(0.5, 0.85), sc))
		rx.append(Transform3D(b, p + Vector3(0, sc * 0.18, 0)))
	multi(sph, rock, rx)


# -------------------------------------------------------------------------------------------------- fire

func _brazier(pos: Vector3) -> void:
	for i in 3:
		var a := TAU * i / 3.0 + 0.3
		var leg := cyl(0.022, 0.034, 1.15, 8, iron, pos + Vector3(cos(a) * 0.2, 0.56, sin(a) * 0.2))
		leg.basis = Basis(Vector3(-sin(a), 0, cos(a)), deg_to_rad(12.0))
	var brace := TorusMesh.new()
	brace.inner_radius = 0.17
	brace.outer_radius = 0.2
	mesh(brace, iron, pos + Vector3(0, 0.42, 0))
	cyl(0.42, 0.16, 0.3, 24, iron, pos + Vector3(0, 1.12, 0))
	var rim := TorusMesh.new()
	rim.inner_radius = 0.39
	rim.outer_radius = 0.46
	rim.rings = 32
	mesh(rim, brass, pos + Vector3(0, 1.27, 0)).scale = Vector3(1, 0.6, 1)
	cyl(0.37, 0.37, 0.03, 24, emissive(Color(1.0, 0.3, 0.05), 3.0), pos + Vector3(0, 1.25, 0))
	var at := pos + Vector3(0, 1.3, 0)
	world.add_child(_flames(at, 22, 0.5, 0.17, 0.12, [[0.0, Color(1.0, 0.8, 0.42, 1.0)], [0.4, Color(1.0, 0.6, 0.2, 0.8)], [1.0, Color(1.0, 0.35, 0.06, 0.0)]], 0.8, 0.55))
	world.add_child(_flames(at, 40, 0.85, 0.32, 0.19, [[0.0, Color(1.0, 0.7, 0.28, 0.9)], [0.3, Color(1.0, 0.42, 0.08, 0.75)], [0.7, Color(0.75, 0.16, 0.03, 0.4)], [1.0, Color(0.2, 0.04, 0.02, 0.0)]], 0.6, 0.9))
	world.add_child(_embers(at + Vector3(0, 0.15, 0)))
	world.add_child(_smoke(at + Vector3(0, 0.5, 0)))
	_light(pos + Vector3(0, 1.75, 0), Color(1.0, 0.56, 0.24), 3.2, 9.0, true, 0.0, true)


func _flames(at: Vector3, amount: int, life: float, size: float, radius: float, ramp: Array, energy: float, speed: float) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = life
	p.preprocess = 2.0
	p.position = at
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = radius
	pm.direction = Vector3.UP
	pm.spread = 10.0
	pm.initial_velocity_min = 0.5 * speed
	pm.initial_velocity_max = 1.1 * speed
	pm.gravity = Vector3(0, 1.2, 0)
	pm.damping_min = 0.5
	pm.damping_max = 1.0
	pm.scale_min = 0.8
	pm.scale_max = 1.5
	pm.scale_curve = curve([Vector2(0, 0.6), Vector2(0.25, 1.0), Vector2(1, 0.1)])
	pm.color_ramp = grad(ramp)
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.6
	pm.turbulence_noise_scale = 3.0
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	p.draw_pass_1 = q
	p.material_override = particle_mat(energy)
	p.visibility_aabb = AABB(Vector3(-2, -1, -2), Vector3(4, 5, 4))
	return p


func _embers(at: Vector3) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = 30
	p.lifetime = 3.2
	p.preprocess = 4.0
	p.position = at
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.25
	pm.direction = Vector3.UP
	pm.spread = 25.0
	pm.initial_velocity_min = 0.4
	pm.initial_velocity_max = 1.4
	pm.gravity = Vector3(0, 0.3, 0)
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 1.6
	pm.color_ramp = grad([[0.0, Color(1.0, 0.75, 0.35, 1.0)], [0.6, Color(1.0, 0.4, 0.1, 0.8)], [1.0, Color(0.6, 0.1, 0.02, 0.0)]])
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.035, 0.035)
	p.draw_pass_1 = q
	p.material_override = particle_mat(6.0)
	p.visibility_aabb = AABB(Vector3(-3, -1, -3), Vector3(6, 7, 6))
	return p


func _smoke(at: Vector3) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = 18
	p.lifetime = 4.0
	p.preprocess = 5.0
	p.position = at
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.15
	pm.direction = Vector3.UP
	pm.spread = 8.0
	pm.initial_velocity_min = 0.35
	pm.initial_velocity_max = 0.6
	pm.gravity = Vector3(0.08, 0.1, 0)
	pm.scale_min = 0.8
	pm.scale_max = 1.3
	pm.scale_curve = curve([Vector2(0, 0.4), Vector2(1, 1.0)])
	pm.color_ramp = grad([[0.0, Color(0.08, 0.07, 0.07, 0.0)], [0.15, Color(0.09, 0.08, 0.08, 0.5)], [1.0, Color(0.12, 0.12, 0.14, 0.0)]])
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.5
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.7, 0.7)
	p.draw_pass_1 = q
	var m := ShaderMaterial.new()
	m.shader = load("res://showcase/shaders/smoke_particle.gdshader")
	m.set_shader_parameter("density", 0.45)
	p.material_override = m
	p.visibility_aabb = AABB(Vector3(-3, -1, -3), Vector3(6, 8, 6))
	return p


func _lantern_posts() -> void:
	var spots := [[Vector3(-1.95, GROUND_Y, 13.5), 1.0], [Vector3(1.9, GROUND_Y, 13.5), -1.0], [Vector3(-1.4, GROUND_Y, 17.6), 1.0], [Vector3(2.45, GROUND_Y, 17.6), -1.0],
		[Vector3(-3.75, TERRACE_Y, -9.0), 1.0], [Vector3(3.75, TERRACE_Y, -9.0), -1.0]]
	for s: Array in spots:
		var p: Vector3 = s[0]
		var side: float = s[1]
		cyl(0.045, 0.065, 2.4, 8, iron, p + Vector3(0, 1.2, 0))
		box(Vector3(0.55, 0.05, 0.05), iron, p + Vector3(side * 0.25, 2.32, 0))
		var lc := p + Vector3(side * 0.48, 1.98, 0)
		cyl(0.0, 0.13, 0.12, 6, iron, lc + Vector3(0, 0.17, 0))
		var g := cyl(0.11, 0.1, 0.24, 6, emissive(Color(1.0, 0.68, 0.32), 3.0), lc)
		g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		cyl(0.11, 0.07, 0.05, 6, iron, lc - Vector3(0, 0.14, 0))
		_light(lc, Color(1.0, 0.68, 0.36), 1.1, 5.5, false, 0.15, true)


# ------------------------------------------------------------------------------------------------ nature

func _cone(st: SurfaceTool, base_y: float, h: float, r: float, segs: int, rot: float, apex_shade: float) -> void:
	var apex := Vector3(0, base_y + h, 0)
	var ring: Array[Vector3] = []
	for i in segs:
		var a := rot + TAU * i / segs
		var rr := r * rng.randf_range(0.85, 1.12)
		ring.append(Vector3(cos(a) * rr, base_y - rng.randf_range(0.0, 0.035), sin(a) * rr))
	for i in segs:
		var p0 := ring[i]
		var p1 := ring[(i + 1) % segs]
		var n0 := (Vector3(p0.x, 0, p0.z).normalized() * h + Vector3(0, r, 0)).normalized()
		var n1 := (Vector3(p1.x, 0, p1.z).normalized() * h + Vector3(0, r, 0)).normalized()
		st.set_color(Color(1, 1, 1))
		st.set_normal(n0)
		st.add_vertex(p0)
		st.set_color(Color(apex_shade, apex_shade, apex_shade))
		st.set_normal((n0 + n1).normalized())
		st.add_vertex(apex)
		st.set_color(Color(1, 1, 1))
		st.set_normal(n1)
		st.add_vertex(p1)
		# underside, dark, so tiers read as solid from low angles
		st.set_color(Color(0.4, 0.4, 0.4))
		st.set_normal(Vector3.DOWN)
		st.add_vertex(p0)
		st.set_color(Color(0.4, 0.4, 0.4))
		st.set_normal(Vector3.DOWN)
		st.add_vertex(p1)
		st.set_color(Color(0.1, 0.1, 0.1))
		st.set_normal(Vector3.DOWN)
		st.add_vertex(Vector3(0, base_y + 0.07, 0))


func _pine_mesh(needles: Material) -> ArrayMesh:
	var am := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tiers := 6
	for i in tiers:
		var t := float(i) / (tiers - 1)
		_cone(st, 0.15 + t * 0.63, lerpf(0.36, 0.22, t), lerpf(0.34, 0.1, t), 11, rng.randf() * TAU, 0.85 if i == tiers - 1 else 0.0)
	st.commit(am)
	var st2 := SurfaceTool.new()
	st2.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.015
	trunk.bottom_radius = 0.045
	trunk.height = 0.55
	trunk.radial_segments = 7
	trunk.rings = 1
	st2.append_from(trunk, 0, Transform3D(Basis(), Vector3(0, 0.27, 0)))
	st2.commit(am)
	am.surface_set_material(0, needles)
	am.surface_set_material(1, bark)
	return am


func _forest() -> void:
	var needles := shader_mat("res://showcase/shaders/foliage.gdshader")
	var pine := _pine_mesh(needles)
	var spots: Array[Vector2] = []
	var tries := 0
	while spots.size() < 360 and tries < 30000:
		tries += 1
		var a := rng.randf() * TAU
		var d := 14.5 + pow(rng.randf(), 0.85) * 33.0
		var p := Vector2(cos(a) * d, sin(a) * d)
		if p.y < -6.0 and p.y > -18.0 and absf(p.x) < 16.0:
			continue  # the temple terrace
		if absf(p.x) < 3.2 and p.y > 6.0:
			continue  # the path
		var clear := false
		for c: Array in clearings:
			if p.distance_to(c[0]) < c[1]:
				clear = true
		if clear:
			continue
		var ok := true
		for s in spots:
			if p.distance_squared_to(s) < 4.6:
				ok = false
				break
		if ok:
			spots.append(p)
	var xf := []
	var tint := []
	for p in spots:
		var h := rng.randf_range(7.0, 12.5) * (1.0 + clampf((p.length() - 18.0) / 40.0, 0.0, 0.35))
		var wd := h * rng.randf_range(0.55, 0.75)
		xf.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(Vector3(wd, h, wd)), Vector3(p.x, GROUND_Y - 0.1, p.y)))
		tint.append(Color(rng.randf_range(0.8, 1.15), rng.randf_range(0.85, 1.15), rng.randf_range(0.8, 1.1)))
	multi(pine, null, xf, tint)


func _grass() -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2(1, 1)
	quad.center_offset = Vector3(0, 0.5, 0)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(quad, 0, Transform3D.IDENTITY)
	st.append_from(quad, 0, Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3.ZERO))
	var clump := st.commit()
	var gm := ShaderMaterial.new()
	gm.shader = load("res://showcase/shaders/grass.gdshader")
	var xf := []
	var cd := []
	var tries := 0
	while xf.size() < 9000 and tries < 40000:
		tries += 1
		var a := rng.randf() * TAU
		var d := 7.35 + pow(rng.randf(), 0.7) * 24.0
		var p := Vector2(cos(a) * d, sin(a) * d)
		if p.y < -6.4 and p.y > -15.6 and absf(p.x) < 14.6:
			continue
		if absf(p.x + sin(p.y * 0.25) * 0.6) < 1.15 and p.y > 6.5:
			continue
		var wd := rng.randf_range(0.45, 0.85)
		var ht := rng.randf_range(0.3, 0.6) * (1.0 + clampf((d - 9.0) / 14.0, 0.0, 0.7))
		xf.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(Vector3(wd, ht, wd)), Vector3(p.x, GROUND_Y, p.y)))
		cd.append(Color(pow(rng.randf(), 2.0) * 0.7, rng.randf(), 0, 0))
	var mmi := multi(clump, gm, xf, cd, false)
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED


func _band(radius: float, y0: float, y1: float, segs: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in segs:
		var u0 := float(i) / segs
		var u1 := float(i + 1) / segs
		var a0 := Vector3(cos(u0 * TAU) * radius, 0, sin(u0 * TAU) * radius)
		var a1 := Vector3(cos(u1 * TAU) * radius, 0, sin(u1 * TAU) * radius)
		for v: Array in [[u0, 1.0, a0, y0], [u1, 1.0, a1, y0], [u1, 0.0, a1, y1], [u0, 1.0, a0, y0], [u1, 0.0, a1, y1], [u0, 0.0, a0, y1]]:
			st.set_uv(Vector2(v[0], v[1]))
			st.add_vertex(v[2] + Vector3(0, v[3], 0))
	return st.commit()


func _horizon() -> void:
	var mtn := ShaderMaterial.new()
	mtn.shader = load("res://showcase/shaders/ridge.gdshader")
	mtn.set_shader_parameter("ridge_low", 0.22)
	mtn.set_shader_parameter("ridge_high", 0.95)
	mtn.set_shader_parameter("freq", 2.4)
	mtn.set_shader_parameter("base_color", Color(0.03, 0.036, 0.07))
	mtn.set_shader_parameter("rim_color", Color(0.2, 0.25, 0.42))
	mtn.set_shader_parameter("haze_color", Color(0.06, 0.062, 0.11))
	mtn.set_shader_parameter("seed", 4.0)
	var far := mesh(_band(118.0, GROUND_Y - 2.0, 46.0, 256), mtn, Vector3.ZERO)
	var trees := ShaderMaterial.new()
	trees.shader = load("res://showcase/shaders/ridge.gdshader")
	trees.set_shader_parameter("ridge_low", 0.5)
	trees.set_shader_parameter("ridge_high", 0.85)
	trees.set_shader_parameter("freq", 4.0)
	trees.set_shader_parameter("spikes", 340.0)
	trees.set_shader_parameter("base_color", Color(0.012, 0.018, 0.022))
	trees.set_shader_parameter("rim_color", Color(0.07, 0.1, 0.14))
	trees.set_shader_parameter("haze_color", Color(0.03, 0.035, 0.06))
	trees.set_shader_parameter("seed", 9.0)
	var near := mesh(_band(62.0, GROUND_Y - 1.0, 17.0, 512), trees, Vector3.ZERO)
	for m: MeshInstance3D in [far, near]:
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		m.gi_mode = GeometryInstance3D.GI_MODE_DISABLED


# ---------------------------------------------------------------------------------------------- atmosphere

func _mist() -> void:
	var fm := FogMaterial.new()
	fm.density = 0.35
	fm.albedo = Color(0.62, 0.68, 0.86)
	fm.height_falloff = 1.6
	fm.edge_fade = 0.8
	var n := FastNoiseLite.new()
	n.frequency = 0.11
	n.fractal_octaves = 3
	var n3 := NoiseTexture3D.new()
	n3.width = 64
	n3.height = 32
	n3.depth = 64
	n3.seamless = true
	n3.noise = n
	fm.density_texture = n3
	for spec: Array in [[Vector3(0, 0.3, -21.0), Vector3(46, 2.4, 12)], [Vector3(-21.0, 0.15, 0), Vector3(12, 1.8, 36)], [Vector3(21.0, 0.15, 0), Vector3(12, 1.8, 36)],
			[Vector3(0, 0.15, 19.0), Vector3(40, 1.8, 12)], [Vector3(0, TERRACE_Y + 0.3, -13.6), Vector3(26, 1.2, 4)]]:
		var fv := FogVolume.new()
		fv.size = spec[1]
		fv.shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
		fv.material = fm
		world.add_child(fv)
		fv.position = spec[0]


func _fireflies() -> void:
	for spec: Array in [[Vector3(0, 1.1, -17.5), Vector3(17, 1.1, 3.5)], [Vector3(-15.5, 0.9, 1.0), Vector3(3, 0.9, 12)], [Vector3(15.5, 0.9, 1.0), Vector3(3, 0.9, 12)], [Vector3(0, 0.9, 14.5), Vector3(12, 0.9, 3)]]:
		var p := GPUParticles3D.new()
		p.amount = 60
		p.lifetime = 7.0
		p.preprocess = 7.0
		p.position = spec[0]
		var pm := ParticleProcessMaterial.new()
		pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		pm.emission_box_extents = spec[1]
		pm.direction = Vector3.UP
		pm.spread = 180.0
		pm.initial_velocity_min = 0.05
		pm.initial_velocity_max = 0.22
		pm.gravity = Vector3.ZERO
		pm.turbulence_enabled = true
		pm.turbulence_noise_strength = 0.6
		pm.turbulence_noise_scale = 2.0
		var c := Color(0.75, 1.0, 0.32)
		pm.color_ramp = grad([[0.0, Color(c, 0.0)], [0.12, Color(c, 1.0)], [0.3, Color(c, 0.1)], [0.5, Color(c, 0.9)], [0.68, Color(c, 0.05)], [0.85, Color(c, 0.85)], [1.0, Color(c, 0.0)]])
		p.process_material = pm
		var q := QuadMesh.new()
		q.size = Vector2(0.04, 0.04)
		p.draw_pass_1 = q
		p.material_override = particle_mat(9.0)
		p.visibility_aabb = AABB(-spec[1] - Vector3.ONE * 2.0, spec[1] * 2.0 + Vector3.ONE * 4.0)
		world.add_child(p)


func _motes() -> void:
	var p := GPUParticles3D.new()
	p.amount = 320
	p.lifetime = 14.0
	p.preprocess = 14.0
	p.position = Vector3(0, 2.0, -0.5)
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(7.5, 2.4, 6.5)
	pm.direction = Vector3.UP
	pm.spread = 180.0
	pm.initial_velocity_min = 0.01
	pm.initial_velocity_max = 0.07
	pm.gravity = Vector3(0, 0.005, 0)
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.25
	pm.color_ramp = grad([[0.0, Color(1, 0.93, 0.8, 0.0)], [0.2, Color(1, 0.93, 0.8, 0.5)], [0.8, Color(1, 0.93, 0.8, 0.5)], [1.0, Color(1, 0.93, 0.8, 0.0)]])
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.018, 0.018)
	p.draw_pass_1 = q
	p.material_override = particle_mat(1.2)
	p.visibility_aabb = AABB(Vector3(-9, -4, -9), Vector3(18, 9, 18))
	world.add_child(p)


func _wisps() -> void:
	# a few will-o'-wisps among the trees: out of focus they become soft bokeh discs
	for i in 18:
		var a := rng.randf() * TAU
		var d := rng.randf_range(11.5, 17.0)
		var pos := Vector3(cos(a) * d, rng.randf_range(0.6, 2.6), sin(a) * d)
		var c := Color(0.45, 0.75, 1.0) if i % 3 == 0 else Color(1.0, 0.72, 0.38)
		var orb := SphereMesh.new()
		orb.radius = rng.randf_range(0.035, 0.06)
		orb.height = orb.radius * 2.0
		var m := mesh(orb, emissive(c, rng.randf_range(10.0, 16.0)), pos)
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if i % 4 == 0:
			_light(pos, c, 0.6, 3.0, false, 0.3)
