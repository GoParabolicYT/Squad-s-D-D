class_name WorldMeshes
extends RefCounted
## Every procedural mesh and shared material of the overland world, built once on first use (main thread)
## and cached. Low-poly and stylised: soft crowns, faceted rocks, simple primitives for buildings. Each mesh
## is unit-sized (about 1 m, base at y = 0) and scaled per instance, so one MultiMesh draws them all.

static var _meshes: Dictionary[String, Mesh] = {}
static var _mats: Dictionary[String, Material] = {}
static var _noise: NoiseTexture2D


static func noise() -> NoiseTexture2D:
	if _noise == null:
		var n := FastNoiseLite.new()
		n.frequency = 0.02
		n.fractal_octaves = 4
		n.seed = 5
		_noise = NoiseTexture2D.new()
		_noise.width = 256
		_noise.height = 256
		_noise.seamless = true
		_noise.noise = n
	return _noise


static func shader_material(path: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(path) as Shader
	return m


## Shared materials by name: foliage, bark, bark_char, rock, crystal, building, flag, water, glow.
static func material(name: String) -> Material:
	if _mats.has(name):
		return _mats[name]
	var m: Material
	match name:
		"foliage":
			var sm := shader_material("res://world/shaders/foliage.gdshader")
			sm.set_shader_parameter("noise_tex", noise())
			m = sm
		"rock":
			var sm := shader_material("res://world/shaders/rock.gdshader")
			sm.set_shader_parameter("noise_tex", noise())
			m = sm
		"crystal":
			m = shader_material("res://world/shaders/crystal.gdshader")
		"building":
			var sm := shader_material("res://world/shaders/building.gdshader")
			sm.set_shader_parameter("noise_tex", noise())
			m = sm
		"cloth":
			var sm := shader_material("res://world/shaders/building.gdshader")
			sm.set_shader_parameter("noise_tex", noise())
			sm.set_shader_parameter("double_sided_cloth", true)
			m = sm
		"flag":
			var sm := shader_material("res://world/shaders/flag.gdshader")
			sm.set_shader_parameter("use_instance", true)
			m = sm
		"water":
			m = shader_material("res://world/shaders/waterfall.gdshader")
		"river":
			m = shader_material("res://world/shaders/river.gdshader")
		"tall_grass":
			m = shader_material("res://world/shaders/tall_grass.gdshader")
		"bark":
			var sm := StandardMaterial3D.new()
			sm.albedo_color = Color(0.42, 0.27, 0.13)
			sm.vertex_color_use_as_albedo = true
			sm.roughness = 0.9
			m = sm
		"bark_char":
			var sm := StandardMaterial3D.new()
			sm.albedo_color = Color(0.09, 0.075, 0.07)
			sm.vertex_color_use_as_albedo = true
			sm.roughness = 0.95
			m = sm
		"bark_birch":
			var sm := StandardMaterial3D.new()
			sm.albedo_color = Color(0.5, 0.42, 0.34)
			sm.vertex_color_use_as_albedo = true
			sm.roughness = 0.9
			m = sm
		"figure":
			m = shader_material("res://world/shaders/figure.gdshader")
		_:
			var sm := StandardMaterial3D.new()
			sm.albedo_color = Color(1, 0, 1)
			m = sm
	_mats[name] = m
	return m


## Makes every cached StandardMaterial3D build its shader now (WorldContent.setup), not on first use.
static func compile_materials() -> void:
	for key: String in _mats:
		_mats[key].get_rid()


## A cached mesh by kind (see the match below for the list).
static func get_mesh(kind: String) -> Mesh:
	if _meshes.has(kind):
		return _meshes[kind]
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(kind)
	var m: Mesh
	match kind:
		"broadleaf":
			m = _broadleaf(rng, false)
		"broadleaf_far":
			m = _broadleaf(rng, true)
		"pine":
			m = _pine(rng, false)
		"pine_far":
			m = _pine(rng, true)
		"willow":
			m = _willow(rng)
		"dead_tree":
			m = _dead_tree(rng, false)
		"spiky_dead":
			m = _dead_tree(rng, true)
		"dead_far":
			m = _dead_far(rng)
		"bush":
			m = _bush(rng)
		"rock":
			m = _rock(rng, 1)
		"boulder":
			m = _rock(rng, 2)
		"basalt":
			m = _basalt(rng)
		"crystal":
			m = _crystal_cluster(rng, 5)
		"crystal_single":
			m = _crystal_cluster(rng, 1)
		"path_tile":
			m = WorldPrimitives.build("box")
		"river":
			m = WorldPrimitives.build("plane")
		"tall_grass":
			m = _tall_grass(rng)
		"tall_grass_far":
			m = _tall_grass(rng, 9, 2, 1.8)
		"box", "cyl", "cone", "pyr", "prism", "sphere", "spire", "hull", "sail", "arch", "plane", "tent", "ring", "blade", "flagq", "ribbon", "dome", "wedge", "hex":
			m = WorldPrimitives.build(kind)
		_:
			push_error("WorldMeshes: unknown mesh kind %s" % kind)
			m = BoxMesh.new()
	_meshes[kind] = m
	return m


## The material a MultiMesh of this kind uses (null = the mesh's own surface materials).
static func material_for(kind: String) -> Material:
	match kind:
		"broadleaf", "broadleaf_far", "pine", "pine_far", "willow", "dead_tree", "spiky_dead", "dead_far":
			return null
		"bush":
			return material("foliage")
		"rock", "boulder", "basalt":
			return material("rock")
		"crystal", "crystal_single", "ring":
			return material("crystal")
		"sail", "tent":
			return material("cloth")
		"flagq":
			return material("flag")
		"ribbon":
			return material("water")
		"river":
			return material("river")
		"tall_grass", "tall_grass_far":
			return material("tall_grass")
	return material("building")


## A clump of tall meadow grass, 1 m tall (instances scale it): 26 tapered blades from a 0.6 m tuft, arching
## outward so a meadow reads as a thick sward from above as well as from the side. The far LOD
## ("tall_grass_far") is 9 wider blades of 2 segments: the same clump's mass at an eighth of the triangles.
## COLOR.a is the height along the blade (the shader's sway and shading), COLOR.rgb a per-blade tint.
static func _tall_grass(rng: RandomNumberGenerator, blades: int = 26, segs: int = 3, widen: float = 1.0) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for b: int in blades:
		var a := rng.randf() * TAU
		var r := sqrt(rng.randf()) * 0.3
		var base := Vector3(cos(a) * r, 0.0, sin(a) * r)
		var lean := Vector3(cos(a), 0.0, sin(a)) * rng.randf_range(0.16, 0.5) + Vector3(rng.randf_range(-0.08, 0.08), 0.0, rng.randf_range(-0.08, 0.08))
		var h := rng.randf_range(0.65, 1.0)
		var w := rng.randf_range(0.05, 0.085) * widen
		var face := Vector3(-sin(a + 0.6), 0.0, cos(a + 0.6))
		var tint := Color(rng.randf_range(0.85, 1.1), rng.randf_range(0.88, 1.08), rng.randf_range(0.8, 1.0))
		var prev_l := base - face * w
		var prev_r := base + face * w
		for k: int in range(1, segs + 1):
			var f := float(k) / segs
			var centre := base + lean * f * f + Vector3(0.0, h * f, 0.0)
			var half := w * (1.0 - f * 0.92)
			var nl := centre - face * half
			var nr := centre + face * half
			var n := face.cross(Vector3.UP).normalized()
			var f0 := float(k - 1) / segs
			for v: Array in [[prev_l, f0], [prev_r, f0], [nr, f], [prev_l, f0], [nr, f], [nl, f]]:
				st.set_color(Color(tint.r, tint.g, tint.b, float(v[1])))
				st.set_normal(n)
				st.add_vertex(v[0] as Vector3)
			prev_l = nl
			prev_r = nr
	return st.commit()


# ------------------------------------------------------------------------------------------------ helpers

## An icosphere (subdivided once) centred at `c` with radius `r` (x, y, z), lumpy by `lump`, into `st`.
## Normals point away from `soft_centre` (soft, painterly shading); vertex colour red = occlusion.
static func _blob(st: SurfaceTool, rng: RandomNumberGenerator, c: Vector3, r: Vector3, lump: float, soft_centre: Vector3, ao_low: float, sub: int = 1) -> void:
	var t := (1.0 + sqrt(5.0)) / 2.0
	var verts: Array[Vector3] = [Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0), Vector3(0, -1, t), Vector3(0, 1, t),
		Vector3(0, -1, -t), Vector3(0, 1, -t), Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1)]
	var faces: Array[Vector3i] = [Vector3i(0, 11, 5), Vector3i(0, 5, 1), Vector3i(0, 1, 7), Vector3i(0, 7, 10), Vector3i(0, 10, 11), Vector3i(1, 5, 9), Vector3i(5, 11, 4),
		Vector3i(11, 10, 2), Vector3i(10, 7, 6), Vector3i(7, 1, 8), Vector3i(3, 9, 4), Vector3i(3, 4, 2), Vector3i(3, 2, 6), Vector3i(3, 6, 8), Vector3i(3, 8, 9),
		Vector3i(4, 9, 5), Vector3i(2, 4, 11), Vector3i(6, 2, 10), Vector3i(8, 6, 7), Vector3i(9, 8, 1)]
	for i in verts.size():
		verts[i] = verts[i].normalized()
	for _s in sub:
		var cache: Dictionary[Vector2i, int] = {}
		var nf: Array[Vector3i] = []
		for f in faces:
			var a := _mid(verts, cache, f.x, f.y)
			var b := _mid(verts, cache, f.y, f.z)
			var cc := _mid(verts, cache, f.z, f.x)
			nf.append_array([Vector3i(f.x, a, cc), Vector3i(f.y, b, a), Vector3i(f.z, cc, b), Vector3i(a, b, cc)])
		faces = nf
	var pos: Array[Vector3] = []
	for v in verts:
		var k := 1.0 + rng.randf_range(-lump, lump)
		pos.append(c + Vector3(v.x * r.x, v.y * r.y, v.z * r.z) * k)
	for f in faces:
		# Godot's front faces wind clockwise seen from outside
		for vi: int in [f.x, f.z, f.y]:
			var p := pos[vi]
			var n := (p - soft_centre).normalized()
			var ao := lerpf(ao_low, 1.0, clampf((verts[vi].y + 1.0) * 0.5 + 0.15, 0.0, 1.0))
			st.set_color(Color(ao, ao, ao))
			st.set_normal(n)
			st.add_vertex(p)


static func _mid(verts: Array[Vector3], cache: Dictionary[Vector2i, int], a: int, b: int) -> int:
	var key := Vector2i(mini(a, b), maxi(a, b))
	if cache.has(key):
		return cache[key]
	verts.append(((verts[a] + verts[b]) * 0.5).normalized())
	cache[key] = verts.size() - 1
	return verts.size() - 1


## A tapered n-sided tube from a to b (radius ra at a, rb at b) with vertex colour shading.
static func _tube(st: SurfaceTool, a: Vector3, b: Vector3, ra: float, rb: float, sides: int, shade_a: float = 0.6, shade_b: float = 1.0) -> void:
	var axis := (b - a).normalized()
	var side := axis.cross(Vector3.FORWARD if absf(axis.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT).normalized()
	var up := side.cross(axis).normalized()
	for i in sides:
		var a0 := TAU * i / sides
		var a1 := TAU * (i + 1) / sides
		var d0 := side * cos(a0) + up * sin(a0)
		var d1 := side * cos(a1) + up * sin(a1)
		var p00 := a + d0 * ra
		var p01 := a + d1 * ra
		var p10 := b + d0 * rb
		var p11 := b + d1 * rb
		for q: Array in [[p00, d0, shade_a], [p10, d0, shade_b], [p11, d1, shade_b], [p00, d0, shade_a], [p11, d1, shade_b], [p01, d1, shade_a]]:
			var s: float = q[2]
			st.set_color(Color(s, s, s))
			st.set_normal(q[1] as Vector3)
			st.add_vertex(q[0] as Vector3)


static func _cone_tier(st: SurfaceTool, rng: RandomNumberGenerator, base_y: float, h: float, r: float, segs: int, droop: float, underside: bool = true) -> void:
	var apex := Vector3(0, base_y + h, 0)
	var ring: Array[Vector3] = []
	var rot := rng.randf() * TAU
	for i in segs:
		var a := rot + TAU * i / segs
		var rr := r * rng.randf_range(0.85, 1.12)
		ring.append(Vector3(cos(a) * rr, base_y - rng.randf_range(0.0, droop), sin(a) * rr))
	for i in segs:
		var p0 := ring[i]
		var p1 := ring[(i + 1) % segs]
		var n0 := (Vector3(p0.x, 0, p0.z).normalized() * h + Vector3(0, r, 0)).normalized()
		var n1 := (Vector3(p1.x, 0, p1.z).normalized() * h + Vector3(0, r, 0)).normalized()
		st.set_color(Color(1, 1, 1))
		st.set_normal(n0)
		st.add_vertex(p0)
		st.set_color(Color(0.9, 0.9, 0.9))
		st.set_normal((n0 + n1).normalized())
		st.add_vertex(apex)
		st.set_color(Color(1, 1, 1))
		st.set_normal(n1)
		st.add_vertex(p1)
		if not underside:
			continue
		# underside: shaded by occlusion but lit like the outside, so tiers don't read as dark discs
		var nd0 := (n0 * 0.6 + Vector3.DOWN * 0.4).normalized()
		var nd1 := (n1 * 0.6 + Vector3.DOWN * 0.4).normalized()
		st.set_color(Color(0.62, 0.62, 0.62))
		st.set_normal(nd0)
		st.add_vertex(p0)
		st.set_color(Color(0.62, 0.62, 0.62))
		st.set_normal(nd1)
		st.add_vertex(p1)
		st.set_color(Color(0.3, 0.3, 0.3))
		st.set_normal(Vector3.DOWN)
		st.add_vertex(Vector3(0, base_y + h * 0.3, 0))


static func _two_surfaces(crown: SurfaceTool, trunk: SurfaceTool, crown_mat: Material, trunk_mat: Material) -> ArrayMesh:
	var am := ArrayMesh.new()
	crown.commit(am)
	trunk.commit(am)
	am.surface_set_material(0, crown_mat)
	am.surface_set_material(1, trunk_mat)
	return am


# ------------------------------------------------------------------------------------------------ plants

## Round broadleaf tree, 1 m tall (crown from ~0.35 to 1.0). Far version: one coarse blob.
static func _broadleaf(rng: RandomNumberGenerator, far: bool) -> ArrayMesh:
	var crown := SurfaceTool.new()
	crown.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk := SurfaceTool.new()
	trunk.begin(Mesh.PRIMITIVE_TRIANGLES)
	var centre := Vector3(0, 0.66, 0)
	if far:
		_blob(crown, rng, centre, Vector3(0.36, 0.33, 0.36), 0.08, centre - Vector3(0, 0.1, 0), 0.5, 0)
		_tube(trunk, Vector3(0, -0.05, 0), Vector3(0, 0.45, 0), 0.035, 0.025, 3)
	else:
		_blob(crown, rng, centre, Vector3(0.33, 0.3, 0.33), 0.06, centre - Vector3(0, 0.12, 0), 0.45)
		for i in 4:
			var a := TAU * i / 4.0 + rng.randf() * 0.6
			var c := Vector3(cos(a) * 0.2, 0.58 + rng.randf() * 0.08, sin(a) * 0.2)
			_blob(crown, rng, c, Vector3(0.2, 0.18, 0.2), 0.08, centre - Vector3(0, 0.12, 0), 0.45, 1 if i % 2 == 0 else 0)
		_blob(crown, rng, Vector3(0.03, 0.86, -0.02), Vector3(0.19, 0.15, 0.19), 0.08, centre - Vector3(0, 0.1, 0), 0.6, 0)
		_tube(trunk, Vector3(0, -0.05, 0), Vector3(0, 0.5, 0), 0.04, 0.026, 6)
		_tube(trunk, Vector3(0, 0.36, 0), Vector3(0.14, 0.55, 0.04), 0.016, 0.01, 4)
		_tube(trunk, Vector3(0, 0.4, 0), Vector3(-0.12, 0.58, -0.05), 0.014, 0.009, 4)
	return _two_surfaces(crown, trunk, material("foliage"), material("bark"))


## Conifer: stacked drooping cone tiers on a thin trunk, 1 m tall.
static func _pine(rng: RandomNumberGenerator, far: bool) -> ArrayMesh:
	var crown := SurfaceTool.new()
	crown.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk := SurfaceTool.new()
	trunk.begin(Mesh.PRIMITIVE_TRIANGLES)
	if far:
		_cone_tier(crown, rng, 0.12, 0.55, 0.3, 6, 0.0, false)
		_cone_tier(crown, rng, 0.48, 0.52, 0.2, 6, 0.0, false)
		_tube(trunk, Vector3(0, -0.05, 0), Vector3(0, 0.2, 0), 0.03, 0.025, 3)
	else:
		var tiers := 5
		for i in tiers:
			var t := float(i) / (tiers - 1)
			_cone_tier(crown, rng, 0.14 + t * 0.6, lerpf(0.36, 0.26, t), lerpf(0.31, 0.1, t), 9, 0.07)
		_tube(trunk, Vector3(0, -0.05, 0), Vector3(0, 0.6, 0), 0.03, 0.012, 6)
	return _two_surfaces(crown, trunk, material("foliage"), material("bark"))


## Weeping willow: a low dome with a hanging curtain of leaves.
static func _willow(rng: RandomNumberGenerator) -> ArrayMesh:
	var crown := SurfaceTool.new()
	crown.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk := SurfaceTool.new()
	trunk.begin(Mesh.PRIMITIVE_TRIANGLES)
	var centre := Vector3(0, 0.72, 0)
	_blob(crown, rng, centre, Vector3(0.42, 0.24, 0.42), 0.06, centre - Vector3(0, 0.2, 0), 0.5)
	var segs := 14
	for i in segs:
		var a0 := TAU * i / segs
		var a1 := TAU * (i + 1) / segs
		var r0 := 0.4 * rng.randf_range(0.92, 1.05)
		var r1 := 0.4 * rng.randf_range(0.92, 1.05)
		var top0 := Vector3(cos(a0) * r0 * 0.9, 0.74, sin(a0) * r0 * 0.9)
		var top1 := Vector3(cos(a1) * r1 * 0.9, 0.74, sin(a1) * r1 * 0.9)
		var bot0 := Vector3(cos(a0) * r0 * 1.12, 0.22 + rng.randf() * 0.12, sin(a0) * r0 * 1.12)
		var bot1 := Vector3(cos(a1) * r1 * 1.12, 0.22 + rng.randf() * 0.12, sin(a1) * r1 * 1.12)
		var n0 := Vector3(cos(a0), 0.2, sin(a0)).normalized()
		var n1 := Vector3(cos(a1), 0.2, sin(a1)).normalized()
		for q: Array in [[top0, n0, 0.9], [top1, n1, 0.9], [bot1, n1, 0.55], [top0, n0, 0.9], [bot1, n1, 0.55], [bot0, n0, 0.55]]:
			var s: float = q[2]
			crown.set_color(Color(s, s, s))
			crown.set_normal(q[1] as Vector3)
			crown.add_vertex(q[0] as Vector3)
	_tube(trunk, Vector3(0, -0.05, 0), Vector3(0, 0.62, 0), 0.05, 0.03, 6)
	_tube(trunk, Vector3(0, 0.4, 0), Vector3(0.18, 0.66, 0.05), 0.02, 0.012, 4)
	var am := _two_surfaces(crown, trunk, material("foliage"), material("bark"))
	return am


## Dead or burnt tree: a gnarled trunk with bare branches; `spiky` makes the black thorned Drakonian kind.
static func _dead_tree(rng: RandomNumberGenerator, spiky: bool) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tube(st, Vector3(0, -0.05, 0), Vector3(0.02, 0.62, 0.01), 0.045, 0.018, 6, 0.5, 0.9)
	_tube(st, Vector3(0.02, 0.6, 0.01), Vector3(-0.03, 0.95, 0.02), 0.018, 0.004, 4, 0.8, 1.0)
	var count := 9 if spiky else 5
	for i in count:
		var y := rng.randf_range(0.3, 0.8)
		var a := rng.randf() * TAU
		var l := rng.randf_range(0.18, 0.34) * (0.7 if spiky else 1.0)
		var up := rng.randf_range(0.25, 0.7) if not spiky else rng.randf_range(0.5, 1.1)
		var from := Vector3(0.01, y, 0.0)
		var to := from + Vector3(cos(a) * l, up * l, sin(a) * l)
		_tube(st, from, to, 0.014 if not spiky else 0.012, 0.003, 4, 0.7, 1.0)
		if not spiky and rng.randf() < 0.6:
			var mid := from.lerp(to, 0.6)
			_tube(st, mid, mid + Vector3(cos(a + 0.8) * l * 0.4, l * 0.35, sin(a + 0.8) * l * 0.4), 0.007, 0.002, 3, 0.7, 1.0)
	var am := st.commit()
	am.surface_set_material(0, material("bark_char"))
	return am


static func _dead_far(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tube(st, Vector3(0, -0.05, 0), Vector3(0, 0.9, 0), 0.04, 0.008, 3)
	for i in 3:
		var a := TAU * i / 3.0 + rng.randf()
		_tube(st, Vector3(0, 0.5, 0), Vector3(cos(a) * 0.2, 0.75, sin(a) * 0.2), 0.012, 0.004, 3)
	var am := st.commit()
	am.surface_set_material(0, material("bark_char"))
	return am


static func _bush(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var c := Vector3(0, 0.42, 0)
	_blob(st, rng, c, Vector3(0.5, 0.42, 0.5), 0.1, c - Vector3(0, 0.25, 0), 0.45)
	_blob(st, rng, Vector3(0.3, 0.32, 0.12), Vector3(0.3, 0.27, 0.3), 0.1, c - Vector3(0, 0.25, 0), 0.45, 0)
	_blob(st, rng, Vector3(-0.25, 0.3, -0.18), Vector3(0.28, 0.25, 0.28), 0.1, c - Vector3(0, 0.25, 0), 0.45, 0)
	return st.commit()


## A faceted rock, 1 m across, extending down to y = -0.45 so it always beds into slopes.
static func _rock(rng: RandomNumberGenerator, variant: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var c := Vector3(0, 0.05, 0)
	var r := Vector3(0.5, 0.5, 0.5) if variant == 1 else Vector3(0.5, 0.62, 0.45)
	_blob_faceted(st, rng, c, r, 0.22)
	st.generate_normals()
	return st.commit()


static func _blob_faceted(st: SurfaceTool, rng: RandomNumberGenerator, c: Vector3, r: Vector3, lump: float) -> void:
	var tmp := SurfaceTool.new()
	tmp.begin(Mesh.PRIMITIVE_TRIANGLES)
	_blob(tmp, rng, c, r, lump, c, 0.5, 1)
	var arrays := tmp.commit_to_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	for i in verts.size():
		var v := verts[i]
		v.y = maxf(v.y, c.y - 0.45 * r.y * 2.0) if v.y < c.y else v.y * 0.85 + c.y * 0.15
		st.set_color(cols[i])
		st.add_vertex(v)


## Basalt: a cluster of hexagonal columns.
static func _basalt(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 7:
		var a := TAU * i / 7.0
		var d := 0.0 if i == 0 else 0.3
		var p := Vector3(cos(a) * d, 0, sin(a) * d)
		var h := rng.randf_range(0.5, 1.1) if i > 0 else 1.2
		_hex_column(st, p, 0.17, -0.4, h)
	st.generate_normals()
	return st.commit()


static func _hex_column(st: SurfaceTool, p: Vector3, r: float, y0: float, y1: float) -> void:
	for i in 6:
		var a0 := TAU * i / 6.0
		var a1 := TAU * (i + 1) / 6.0
		var b0 := p + Vector3(cos(a0) * r, y0, sin(a0) * r)
		var b1 := p + Vector3(cos(a1) * r, y0, sin(a1) * r)
		var t0 := p + Vector3(cos(a0) * r, y1, sin(a0) * r)
		var t1 := p + Vector3(cos(a1) * r, y1, sin(a1) * r)
		for v: Vector3 in [b0, t0, t1, b0, t1, b1]:
			st.set_color(Color(0.8, 0.8, 0.8) if v.y > 0.0 else Color(0.5, 0.5, 0.5))
			st.add_vertex(v)
		for v: Vector3 in [p + Vector3(0, y1 + r * 0.15, 0), t1, t0]:
			st.set_color(Color(1, 1, 1))
			st.add_vertex(v)


## Crystals: `count` hexagonal prisms with pointed tips, leaning outward; 1 m tall.
static func _crystal_cluster(rng: RandomNumberGenerator, count: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in count:
		var a := TAU * i / maxf(1.0, count) + rng.randf() * 0.5
		var lean := 0.0 if i == 0 else rng.randf_range(0.25, 0.6)
		var h := 1.0 if i == 0 else rng.randf_range(0.4, 0.75)
		var r := 0.12 if i == 0 else rng.randf_range(0.06, 0.1)
		var base := Vector3(cos(a), 0, sin(a)) * (0.0 if i == 0 else 0.12)
		var axis := Vector3(cos(a) * lean, 1.0, sin(a) * lean).normalized()
		var side := axis.cross(Vector3.FORWARD).normalized()
		var up := side.cross(axis).normalized()
		var bottom := base - axis * 0.25
		var top := base + axis * h * 0.8
		var tip := base + axis * h
		for k in 6:
			var a0 := TAU * k / 6.0
			var a1 := TAU * (k + 1) / 6.0
			var d0 := side * cos(a0) + up * sin(a0)
			var d1 := side * cos(a1) + up * sin(a1)
			for v: Vector3 in [bottom + d0 * r, top + d0 * r, top + d1 * r, bottom + d0 * r, top + d1 * r, bottom + d1 * r, top + d0 * r, tip, top + d1 * r]:
				st.set_uv(Vector2(0, (v - bottom).dot(axis) / h))
				st.add_vertex(v)
	st.generate_normals()
	return st.commit()
