extends Node3D
## Cave growths for EnvLibrary, built from a seed when EnvLibrary.build() calls env_build(): a cluster of
## stalagmites (lathed, wobbly, wet rock: Poly Haven rock_ground mapped triplanar), glowing crystals
## (faceted prisms with a cold inner glow) or glowing mushrooms (stems and caps with luminous gills).
## No library has these, so they are made here (asset_quality: procedural passes when it looks at least as
## good as a library model would). Everything stands on y = 0; the glow is a material, the prop's light (if
## any) comes from the table's props.json.

@export_enum("stalagmite", "crystal", "mushroom") var growth := "stalagmite"

const ROCK := "res://assets/hq/polyhaven/rock_ground/"
static var _mats: Dictionary = {}


func env_build(params: Dictionary, seed: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%s:%d" % [growth, seed])
	match growth:
		"crystal":
			_crystals(rng, params)
		"mushroom":
			_mushrooms(rng, params)
		_:
			_stalagmites(rng, params)


func _stalagmites(rng: RandomNumberGenerator, _params: Dictionary) -> void:
	var n := rng.randi_range(3, 6)
	for i in n:
		var h := rng.randf_range(0.5, 1.7) * (1.0 if i == 0 else rng.randf_range(0.45, 0.9))
		var r := h * rng.randf_range(0.16, 0.24)
		var at := Vector2.ZERO if i == 0 else Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(0.18, 0.42)
		var mi := MeshInstance3D.new()
		mi.mesh = _lathe(rng, h, r, 14, 10, 0.12)
		mi.material_override = _rock()
		mi.position = Vector3(at.x, 0.0, at.y)
		mi.rotation.y = rng.randf() * TAU
		add_child(mi)


func _crystals(rng: RandomNumberGenerator, _params: Dictionary) -> void:
	var n := rng.randi_range(5, 9)
	var hue := rng.randf_range(0.48, 0.62)
	for i in n:
		var h := rng.randf_range(0.35, 1.1) * (1.0 if i == 0 else rng.randf_range(0.4, 0.85))
		var r := h * rng.randf_range(0.1, 0.16)
		var mi := MeshInstance3D.new()
		mi.mesh = _prism(h, r, 6)
		mi.material_override = _crystal(hue + rng.randf_range(-0.03, 0.03))
		var at := Vector2.ZERO if i == 0 else Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(0.08, 0.3)
		mi.position = Vector3(at.x, -0.02, at.y)
		# lean outward from the cluster's heart; the base stays sunk in the rock
		var lean := Vector3(at.x, 0.0, at.y).normalized() if at.length() > 0.01 else Vector3.ZERO
		mi.rotation = Vector3(lean.z * rng.randf_range(0.2, 0.5), rng.randf() * TAU, -lean.x * rng.randf_range(0.2, 0.5))
		add_child(mi)
	var base := MeshInstance3D.new()
	base.mesh = _lathe(rng, 0.16, 0.34, 12, 4, 0.25)
	base.material_override = _rock()
	add_child(base)


func _mushrooms(rng: RandomNumberGenerator, _params: Dictionary) -> void:
	var n := rng.randi_range(5, 9)
	var glow := Color.from_hsv(rng.randf_range(0.45, 0.55), 0.7, 1.0)
	for i in n:
		var h := rng.randf_range(0.08, 0.32) * (1.0 if i < 2 else rng.randf_range(0.5, 0.9))
		var at := Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(0.0, 0.32)
		var stem := MeshInstance3D.new()
		var sm := CylinderMesh.new()
		sm.top_radius = h * 0.09
		sm.bottom_radius = h * 0.13
		sm.height = h
		sm.radial_segments = 10
		stem.mesh = sm
		stem.material_override = _stem()
		stem.position = Vector3(at.x, h * 0.5, at.y)
		add_child(stem)
		var cap := MeshInstance3D.new()
		var cm := SphereMesh.new()
		cm.radius = h * rng.randf_range(0.32, 0.45)
		cm.height = cm.radius * 1.1
		cm.is_hemisphere = true
		cm.radial_segments = 16
		cm.rings = 6
		cap.mesh = cm
		cap.material_override = _cap(glow)
		cap.position = Vector3(at.x, h * 0.96, at.y)
		cap.scale = Vector3(1.0, rng.randf_range(0.55, 0.8), 1.0)
		cap.rotation = Vector3(rng.randf_range(-0.2, 0.2), 0.0, rng.randf_range(-0.2, 0.2))
		cap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(cap)


## A lathed spike: rings of wobbly radius tapering to a point, wider at the root.
func _lathe(rng: RandomNumberGenerator, h: float, r: float, sides: int, rings: int, wobble: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pts: Array[PackedVector3Array] = []
	var phase := rng.randf() * TAU
	for j in rings + 1:
		var t := float(j) / rings
		var ring := PackedVector3Array()
		var rr := r * pow(1.0 - t, 1.25) * (1.0 + 0.35 * (1.0 - t) * (1.0 - t))
		var off := Vector2(sin(t * 3.0 + phase), cos(t * 2.3 + phase)) * r * 0.25 * t
		for i in sides:
			var a := TAU * i / sides
			var w := 1.0 + wobble * (sin(a * 3.0 + phase + t * 4.0) * 0.6 + rng.randf_range(-0.4, 0.4))
			ring.append(Vector3(cos(a) * rr * w + off.x, t * h - (0.02 if j == 0 else 0.0), sin(a) * rr * w + off.y))
		pts.append(ring)
	for j in rings:
		for i in sides:
			var a := pts[j][i]
			var b := pts[j][(i + 1) % sides]
			var c := pts[j + 1][(i + 1) % sides]
			var d := pts[j + 1][i]
			for v: Vector3 in [a, c, b, a, d, c]:
				st.add_vertex(v)
	st.generate_normals()
	return st.commit()


## A six-sided crystal: a prism with a pointed tip, flat-shaded facets.
func _prism(h: float, r: float, sides: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var body := h * 0.78
	var tip := Vector3(0, h, 0)
	for i in sides:
		var a0 := TAU * i / sides
		var a1 := TAU * (i + 1) / sides
		var p0 := Vector3(cos(a0) * r, 0, sin(a0) * r)
		var p1 := Vector3(cos(a1) * r, 0, sin(a1) * r)
		var q0 := p0 * 0.92 + Vector3(0, body, 0)
		var q1 := p1 * 0.92 + Vector3(0, body, 0)
		for v: Vector3 in [p0, q1, p1, p0, q0, q1, q0, tip, q1]:
			st.add_vertex(v)
	st.generate_normals()
	return st.commit()


func _rock() -> Material:
	if _mats.has("rock"):
		return _mats["rock"]
	var m := StandardMaterial3D.new()
	var alb := ROCK + "diff_4k.jpg"
	if ResourceLoader.exists(alb):
		m.albedo_texture = load(alb) as Texture2D
		m.normal_enabled = true
		m.normal_texture = load(ROCK + "nor_gl_4k.jpg") as Texture2D
		var arm := load(ROCK + "arm_4k.jpg") as Texture2D
		m.roughness_texture = arm
		m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
		m.ao_enabled = true
		m.ao_texture = arm
		m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	m.albedo_color = Color(0.86, 0.82, 0.76)   # rock_ground is a dark set; limestone spikes read paler
	m.uv1_triplanar = true
	m.uv1_world_triplanar = false
	m.uv1_scale = Vector3.ONE * 0.9
	m.roughness = 0.55   # damp cave rock
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_mats["rock"] = m
	return m


func _crystal(hue: float) -> Material:
	var key := "crystal%.2f" % hue
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = Color.from_hsv(hue, 0.45, 0.75)
	m.roughness = 0.08
	m.metallic_specular = 0.9
	m.emission_enabled = true
	m.emission = Color.from_hsv(hue, 0.8, 1.0)
	m.emission_energy_multiplier = 1.6
	m.rim_enabled = true
	m.rim = 0.6
	m.rim_tint = 0.8
	m.clearcoat_enabled = true
	m.clearcoat = 0.8
	_mats[key] = m
	return m


func _stem() -> Material:
	if _mats.has("stem"):
		return _mats["stem"]
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.82, 0.8, 0.7)
	m.roughness = 0.7
	m.subsurf_scatter_enabled = true
	m.subsurf_scatter_strength = 0.4
	m.backlight_enabled = true
	m.backlight = Color(0.4, 0.5, 0.45)
	_mats["stem"] = m
	return m


func _cap(glow: Color) -> Material:
	var key := "cap" + glow.to_html(false)
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = glow.darkened(0.55)
	m.roughness = 0.4
	m.emission_enabled = true
	m.emission = glow
	m.emission_energy_multiplier = 2.2
	m.rim_enabled = true
	m.rim = 0.4
	_mats[key] = m
	return m
