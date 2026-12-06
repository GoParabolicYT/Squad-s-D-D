class_name WorldLife
extends Node3D
## Ambient life of one active site, the world's only "AI": villagers strolling between doors (a tiny crowd
## sim writing one MultiMesh), birds circling overhead, flickering fires and lanterns, turning windmill
## sails and a sweeping lighthouse lamp. It lives under the site's node, so it is freed with the site the
## moment no party is near.

const MAX_ROUTES_PER_FRAME := 3  ## new strolls planned per frame (each samples the ground every 8 m)
const MAX_STROLL_M := 140.0

static var _figure: ArrayMesh
static var _bird: ArrayMesh
## Shared materials, kept alive for the whole run: a StandardMaterial3D's shader is freed with the last
## material using it, so making these per site recompiled a shader (~15 ms) every time a site loaded.
static var _mats: Dictionary[String, StandardMaterial3D] = {}

var streamer: WorldStreamer
var site_root: Node3D
var rng := RandomNumberGenerator.new()
var doors: Array = []
var walkers: Array = []  # per villager: [from Vector3, to Vector3, dist, speed, wait, samples PackedFloat32Array, colour]
var crowd: MultiMeshInstance3D
var birds: MultiMeshInstance3D
var bird_state: Array = []  # [radius, height, speed, phase]
var bird_centre := Vector3.ZERO
var flicker: Array = []  # [OmniLight3D, base energy, phase]
var spinners: Array = []  # [Node3D, axis Vector3, speed]
var _buf := PackedFloat32Array()
var _t := 0.0


## A little villager, ~1.6 m: robe (red channel), head (green), hat (blue). The figure shader colours it.
static func figure_mesh() -> ArrayMesh:
	if _figure:
		return _figure
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_color(Color(1, 0, 0))
	var robe := CylinderMesh.new()
	robe.top_radius = 0.13
	robe.bottom_radius = 0.3
	robe.height = 1.15
	robe.radial_segments = 8
	robe.rings = 1
	_append_coloured(st, robe, Transform3D(Basis(), Vector3(0, 0.575, 0)), Color(1, 0, 0))
	var head := SphereMesh.new()
	head.radius = 0.17
	head.height = 0.34
	head.radial_segments = 8
	head.rings = 4
	_append_coloured(st, head, Transform3D(Basis(), Vector3(0, 1.32, 0)), Color(0, 1, 0))
	var hat := CylinderMesh.new()
	hat.top_radius = 0.02
	hat.bottom_radius = 0.2
	hat.height = 0.26
	hat.radial_segments = 8
	hat.rings = 1
	_append_coloured(st, hat, Transform3D(Basis(), Vector3(0, 1.55, 0)), Color(0, 0, 1))
	var arm := CylinderMesh.new()
	arm.top_radius = 0.06
	arm.bottom_radius = 0.05
	arm.height = 0.6
	arm.radial_segments = 5
	arm.rings = 1
	for s: float in [-1.0, 1.0]:
		_append_coloured(st, arm, Transform3D(Basis(Vector3.FORWARD, s * 0.25), Vector3(s * 0.2, 0.82, 0)), Color(1, 0, 0))
	_figure = st.commit()
	return _figure


static func _append_coloured(st: SurfaceTool, m: PrimitiveMesh, xf: Transform3D, c: Color) -> void:
	var arrays := m.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	for i: int in idx:
		st.set_color(c)
		st.set_normal((xf.basis * normals[i]).normalized())
		st.add_vertex(xf * verts[i])


## Creates the shared materials up front (WorldContent.setup), so no site load compiles a shader
## (get_rid() makes a StandardMaterial3D build its shader now instead of when it is first assigned).
static func warm() -> void:
	_material("bird", Color(0.12, 0.11, 0.13), 1.0, true).get_rid()
	_material("wood", Color(0.36, 0.24, 0.13), 0.85, false).get_rid()
	_material("canvas", Color(0.88, 0.84, 0.74), 0.9, true).get_rid()


static func _material(kind: String, c: Color, roughness: float, two_sided: bool) -> StandardMaterial3D:
	var key := "%s_%s" % [kind, c.to_html(false)]
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = roughness
	if two_sided:
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mats[key] = m
	return m


static func bird_mesh() -> ArrayMesh:
	if _bird:
		return _bird
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for v: Vector3 in [Vector3(0, 0, -0.25), Vector3(-0.7, 0.18, 0.1), Vector3(0, 0, 0.2), Vector3(0, 0, -0.25), Vector3(0, 0, 0.2), Vector3(0.7, 0.18, 0.1)]:
		st.set_normal(Vector3.UP)
		st.add_vertex(v)
	_bird = st.commit()
	return _bird


func setup(s: WorldStreamer, root: Node3D, life: Dictionary, lights: Array, spin: Array) -> void:
	streamer = s
	site_root = root
	rng.seed = int(life.get("seed", 1))
	for l: OmniLight3D in lights:
		flicker.append([l, l.light_energy, rng.randf() * 10.0])
	for d: Dictionary in spin:
		_make_spinner(d)
	doors = life.get("doors", [])
	var n := int(life.get("villagers", 0))
	if n > 0 and doors.size() >= 2:
		var tunics: Array = life.get("tunics", [Color(0.4, 0.3, 0.2)])
		for i: int in n:
			var from: Vector3 = doors[rng.randi() % doors.size()]
			var c: Color = tunics[rng.randi() % tunics.size()]
			# everyone starts idling at a door; routes (height samples) are worked out a few per frame
			var w := [from, from, 0.0, rng.randf_range(1.0, 1.6), rng.randf_range(0.3, 9.0), PackedFloat32Array([from.y, from.y]), c * rng.randf_range(0.85, 1.15)]
			walkers.append(w)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = figure_mesh()
		mm.instance_count = n
		crowd = MultiMeshInstance3D.new()
		crowd.name = "Villagers"
		crowd.multimesh = mm
		crowd.material_override = WorldMeshes.material("figure")
		crowd.visibility_range_end = 400.0
		add_child(crowd)
		_buf.resize(n * 16)
	var nb := int(life.get("birds", 0))
	if nb > 0:
		var r := float(life.get("radius", 200.0))
		var g := streamer.data.height_at(float(site_root.get_meta("wx")), float(site_root.get_meta("wz")))
		bird_centre = Vector3(0, g, 0)
		for i: int in nb:
			bird_state.append([rng.randf_range(30.0, maxf(60.0, r * 0.4)), rng.randf_range(35.0, 90.0), rng.randf_range(0.12, 0.25) * (1.0 if rng.randf() < 0.7 else -1.0), rng.randf() * TAU])
		var bm := MultiMesh.new()
		bm.transform_format = MultiMesh.TRANSFORM_3D
		bm.mesh = bird_mesh()
		bm.instance_count = nb
		birds = MultiMeshInstance3D.new()
		birds.name = "Birds"
		birds.multimesh = bm
		birds.material_override = _material("bird", Color(0.12, 0.11, 0.13), 1.0, true)
		birds.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		birds.visibility_range_end = 900.0
		add_child(birds)


func _make_spinner(d: Dictionary) -> void:
	var pivot := Node3D.new()
	pivot.position = d.get("pos", Vector3.ZERO)
	if d.has("basis"):
		pivot.basis = d["basis"]
	add_child(pivot)
	if String(d.get("fx")) == "windmill":
		var size := float(d.get("size", 10.0))
		var hub := Node3D.new()
		pivot.add_child(hub)
		var wood := _material("wood", Color(0.36, 0.24, 0.13), 0.85, false)
		var canvas := _material("canvas", d.get("color", Color(0.88, 0.84, 0.74)) as Color, 0.9, true)
		for i: int in 4:
			var arm := Node3D.new()
			arm.rotation.z = TAU * i / 4.0
			hub.add_child(arm)
			var spar := MeshInstance3D.new()
			spar.mesh = WorldMeshes.get_mesh("box")
			spar.material_override = wood
			spar.scale = Vector3(0.25, size, 0.25)
			arm.add_child(spar)
			var sail := MeshInstance3D.new()
			sail.mesh = WorldMeshes.get_mesh("box")
			sail.material_override = canvas
			sail.scale = Vector3(size * 0.22, size * 0.75, 0.08)
			sail.position = Vector3(size * 0.13, size * 0.22, 0.12)
			arm.add_child(sail)
		spinners.append([hub, Vector3(0, 0, 1), 0.6])
	else:
		var beam := SpotLight3D.new()
		beam.light_color = Color(1.0, 0.9, 0.65)
		beam.light_energy = 12.0
		beam.spot_range = float(d.get("size", 60.0)) * 3.0
		beam.spot_angle = 9.0
		beam.light_volumetric_fog_energy = 2.0
		beam.rotation.x = -0.12
		pivot.add_child(beam)
		spinners.append([pivot, Vector3(0, 1, 0), 0.5])


func _new_target(w: Array) -> void:
	var from: Vector3 = w[1]
	var to: Vector3 = doors[rng.randi() % doors.size()]
	if from.distance_to(to) > MAX_STROLL_M:
		to = from.lerp(to, MAX_STROLL_M / from.distance_to(to))
	w[0] = from
	w[1] = to
	w[2] = 0.0
	var length := Vector2(to.x - from.x, to.z - from.z).length()
	var n := maxi(2, int(length / 8.0) + 1)
	var samples := PackedFloat32Array()
	var data := streamer.data
	var wx := float(site_root.get_meta("wx"))
	var wz := float(site_root.get_meta("wz"))
	for i: int in n:
		var t := float(i) / (n - 1)
		samples.append(data.height_at(wx + lerpf(from.x, to.x, t), wz + lerpf(from.z, to.z, t)))
	w[5] = samples


func _process(delta: float) -> void:
	_t += delta
	for f: Array in flicker:
		var l: OmniLight3D = f[0]
		var ph: float = f[2]
		l.light_energy = float(f[1]) * (0.82 + 0.18 * sin(_t * 9.0 + ph) * sin(_t * 4.3 + ph * 2.0))
	for s: Array in spinners:
		var n: Node3D = s[0]
		n.rotate_object_local(s[1] as Vector3, float(s[2]) * delta)
	if crowd:
		_walk(delta)
	if birds:
		var mm := birds.multimesh
		for i: int in bird_state.size():
			var b: Array = bird_state[i]
			var a := float(b[3]) + _t * float(b[2])
			var r := float(b[0])
			var pos := bird_centre + Vector3(cos(a) * r, float(b[1]) + sin(_t * 0.7 + i) * 3.0, sin(a) * r)
			var heading := Vector3(-sin(a), 0, cos(a)) * signf(float(b[2]))
			var flap := 1.0 + 0.6 * sin(_t * 9.0 + i * 1.7)
			var basis := Basis.looking_at(heading, Vector3.UP) * Basis.from_scale(Vector3(1.6, 1.6 * flap, 1.6))
			mm.set_instance_transform(i, Transform3D(basis, pos))


func _walk(delta: float) -> void:
	var cam_local := Vector3.ZERO
	if streamer.camera:
		cam_local = streamer.camera.global_position - site_root.global_position
	var routed := 0
	for i: int in walkers.size():
		var w: Array = walkers[i]
		var from: Vector3 = w[0]
		var to: Vector3 = w[1]
		var length := Vector2(to.x - from.x, to.z - from.z).length()
		var walking := false
		if float(w[4]) > 0.0:
			w[4] = float(w[4]) - delta
		elif float(w[2]) >= length and routed >= MAX_ROUTES_PER_FRAME:
			w[4] = 0.05  # arrived; plans the next stroll on a later frame (keeps the frame cheap)
		else:
			w[2] = float(w[2]) + float(w[3]) * delta
			walking = true
			if float(w[2]) >= length:
				w[4] = rng.randf_range(2.0, 12.0)
				walking = false
				routed += 1
				_new_target(w)
				from = w[0]
				to = w[1]
				length = Vector2(to.x - from.x, to.z - from.z).length()
		var t := clampf(float(w[2]) / maxf(length, 0.01), 0.0, 1.0)
		var samples: PackedFloat32Array = w[5]
		var st := t * (samples.size() - 1)
		var si := mini(int(st), samples.size() - 2)
		var y := lerpf(samples[si], samples[si + 1], st - si)
		var pos := Vector3(lerpf(from.x, to.x, t), y, lerpf(from.z, to.z, t))
		var dir := Vector3(to.x - from.x, 0, to.z - from.z)
		var yaw := atan2(dir.x, dir.z) if dir.length() > 0.01 else 0.0
		var b := Basis(Vector3.UP, yaw)
		var c: Color = w[6]
		var o := i * 16
		_buf[o] = b.x.x
		_buf[o + 1] = b.y.x
		_buf[o + 2] = b.z.x
		_buf[o + 3] = pos.x
		_buf[o + 4] = b.x.y
		_buf[o + 5] = b.y.y
		_buf[o + 6] = b.z.y
		_buf[o + 7] = pos.y - 0.03
		_buf[o + 8] = b.x.z
		_buf[o + 9] = b.y.z
		_buf[o + 10] = b.z.z
		_buf[o + 11] = pos.z
		_buf[o + 12] = c.r
		_buf[o + 13] = c.g
		_buf[o + 14] = c.b
		_buf[o + 15] = fposmod(float(w[2]) * 0.55, 1.0) + 0.0001 if walking else 0.0
	crowd.multimesh.buffer = _buf
