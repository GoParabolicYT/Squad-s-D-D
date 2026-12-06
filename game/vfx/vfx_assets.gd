class_name VfxAssets
extends RefCounted
## The VFX library's shared resources: generated noise textures, procedural meshes (shards, ice crystals,
## rock chunks, the slash arc, an arrow) and the few shader materials every effect draws with. Built once
## per VfxPlayer; nothing ships on disk except the shaders: the two 2K noise textures are generated on the
## first launch and cached in user://vfx_cache/. Sprite shapes (flames, smoke, sparks, flakes, shards) are
## drawn analytically in the shaders, so they stay sharp at any resolution (asset_quality.json: <= 4K world cap).
##
## Materials are shared: particle colours travel in the particle buffer and per-use mesh values in instance
## uniforms, so a 10-target fireball reuses the same handful of pipelines (see VfxPlayer.warm_up).

const NOISE_SIZE := 2048
const CACHE_DIR := "user://vfx_cache/"
const CACHE_VERSION := 1

const SHADER_PROCESS := preload("res://game/vfx/shaders/vfx_process.gdshader")
const SHADER_SPRITE_ADD := preload("res://game/vfx/shaders/vfx_sprite_add.gdshader")
const SHADER_SPRITE_MIX := preload("res://game/vfx/shaders/vfx_sprite_mix.gdshader")
const SHADER_MESH_ADD := preload("res://game/vfx/shaders/vfx_mesh_add.gdshader")
const SHADER_MESH_MIX := preload("res://game/vfx/shaders/vfx_mesh_mix.gdshader")
const SHADER_DISTORT := preload("res://game/vfx/shaders/vfx_distort.gdshader")
const SHADER_DISSOLVE := preload("res://game/vfx/shaders/vfx_dissolve.gdshader")

const MODE_RING := 0
const MODE_SHELL := 1
const MODE_BEAM := 2
const MODE_ARC := 3
const MODE_SHAFT := 4
const MODE_FLASH := 5
const MODE_BOLT := 6
const MODE_TRAIL := 7
const MODE_ORB := 8
const MIX_DECAL := 0
const MIX_TENDRIL := 1

var noise: ImageTexture
var cells: ImageTexture
var quad: QuadMesh
var ground: PlaneMesh
var sphere: SphereMesh
var cylinder: CylinderMesh
var cone: CylinderMesh
var beam: CylinderMesh
var arc: ArrayMesh
var shard: ArrayMesh
var chunk: ArrayMesh
var crystal: ArrayMesh
var arrow: ArrayMesh
var arrow_material: StandardMaterial3D
var flask_material: StandardMaterial3D
var bomb_material: StandardMaterial3D
var dissolve: ShaderMaterial
var built := false

var _sprites: Dictionary = {}   # key -> ShaderMaterial
var _mesh_add: Dictionary = {}  # mode -> ShaderMaterial
var _mesh_mix: Dictionary = {}
var _distort: Dictionary = {}


func build() -> void:
	if built:
		return
	built = true
	noise = _noise_texture(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 7, 0.00225, 7, NOISE_SIZE)
	cells = _noise_texture(FastNoiseLite.TYPE_CELLULAR, 11, 0.00375, 1, NOISE_SIZE)
	quad = QuadMesh.new()
	quad.size = Vector2(1, 1)
	ground = PlaneMesh.new()
	ground.size = Vector2(1, 1)
	sphere = SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 2.0
	sphere.radial_segments = 48
	sphere.rings = 24
	cylinder = _cyl(1.0, 1.0, 40)
	cone = _cyl(0.0, 1.0, 40)
	beam = _cyl(1.0, 1.0, 16)
	arc = _arc_mesh(2.6, 0.5, 40)
	shard = _bipyramid(5, 0.22, 0.5, -0.5, 0.12)
	crystal = _crystal_mesh()
	chunk = _chunk_mesh()
	arrow = _arrow_mesh()
	arrow_material = StandardMaterial3D.new()
	arrow_material.vertex_color_use_as_albedo = true
	arrow_material.roughness = 0.55
	flask_material = StandardMaterial3D.new()
	flask_material.albedo_color = Color(1.0, 0.55, 0.2)
	flask_material.emission_enabled = true
	flask_material.emission = Color(1.0, 0.45, 0.1)
	flask_material.emission_energy_multiplier = 2.5
	flask_material.roughness = 0.1
	flask_material.metallic_specular = 0.9
	bomb_material = StandardMaterial3D.new()
	bomb_material.albedo_color = Color(0.12, 0.12, 0.13)
	bomb_material.metallic = 0.7
	bomb_material.roughness = 0.4
	dissolve = ShaderMaterial.new()
	dissolve.shader = SHADER_DISSOLVE
	dissolve.set_shader_parameter("noise_tex", noise)
	for m: int in [MODE_RING, MODE_SHELL, MODE_BEAM, MODE_ARC, MODE_SHAFT, MODE_FLASH, MODE_BOLT, MODE_TRAIL, MODE_ORB]:
		var mat := ShaderMaterial.new()
		mat.shader = SHADER_MESH_ADD
		mat.set_shader_parameter("mode", m)
		mat.set_shader_parameter("noise_tex", noise)
		_mesh_add[m] = mat
	for m: int in [MIX_DECAL, MIX_TENDRIL]:
		var mat := ShaderMaterial.new()
		mat.shader = SHADER_MESH_MIX
		mat.set_shader_parameter("mode", m)
		mat.set_shader_parameter("noise_tex", noise)
		mat.set_shader_parameter("cell_tex", cells)
		_mesh_mix[m] = mat
	for m: int in [0, 1, 2, 3, 4]:
		var mat := ShaderMaterial.new()
		mat.shader = SHADER_DISTORT
		mat.set_shader_parameter("mode", m)
		mat.set_shader_parameter("noise_tex", noise)
		_distort[m] = mat


## A fresh process material for one pooled emitter (its uniforms change per use).
func new_process_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SHADER_PROCESS
	return m


## The draw material for a particle key ("add.spark.vel"); mix materials also key on glow and softness.
func sprite_material(key: String, glow: float = 0.0, softness: float = 0.15) -> ShaderMaterial:
	var info := VfxLibrary.parse_mat(key)
	if info.is_empty():
		info = VfxLibrary.parse_mat("add.glow.cam")
	var blend := String(info["blend"])
	var g := snappedf(glow, 0.1) if blend == "mix" else 0.0
	var s := snappedf(softness, 0.05)
	var full := "%s|%.1f|%.2f" % [key, g, s]
	if _sprites.has(full):
		return _sprites[full]
	var m := ShaderMaterial.new()
	m.shader = SHADER_SPRITE_ADD if blend == "add" else SHADER_SPRITE_MIX
	m.set_shader_parameter("shape", int(info["shape"]))
	m.set_shader_parameter("billboard", int(info["billboard"]))
	m.set_shader_parameter("softness", s if int(info["billboard"]) != 3 else 0.0)
	m.set_shader_parameter("noise_tex", noise)
	if blend == "mix":
		m.set_shader_parameter("self_glow", g)
	_sprites[full] = m
	return m


## The mesh a particle key draws: quads for sprites, shards / ice crystals / rocks for mesh particles.
func draw_mesh(key: String) -> Mesh:
	var info := VfxLibrary.parse_mat(key)
	if info.is_empty() or int(info["billboard"]) != 3:
		return quad
	match String(info["shape_name"]):
		"crystal":
			return crystal
		"chunk":
			return chunk
	return shard


func mesh_add(mode: int) -> ShaderMaterial:
	return _mesh_add.get(mode, _mesh_add[MODE_FLASH])


func mesh_mix(mode: int) -> ShaderMaterial:
	return _mesh_mix.get(mode, _mesh_mix[MIX_DECAL])


func distort(mode: int) -> ShaderMaterial:
	return _distort.get(mode, _distort[0])


## Every material an effect can use, for the warm-up pass.
func all_materials() -> Array[Material]:
	var out: Array[Material] = []
	for m: Variant in _mesh_add.values():
		out.append(m as Material)
	for m: Variant in _mesh_mix.values():
		out.append(m as Material)
	for m: Variant in _distort.values():
		out.append(m as Material)
	out.append(dissolve)
	out.append(arrow_material)
	out.append(flask_material)
	out.append(bomb_material)
	return out


func sprite_materials() -> Dictionary:
	return _sprites


# ------------------------------------------------------------------------------------------------ textures

## A seamless 2K noise, single channel (L8: 4 MB, 5.6 MB with mips). Generated once per user and cached
## under user://vfx_cache/, so later launches only decode a PNG. Shaders read .r.
func _noise_texture(type: int, seed: int, freq: float, octaves: int, size: int) -> ImageTexture:
	var path := CACHE_DIR + "%s_%d_%d_v%d.png" % ["cells" if type == FastNoiseLite.TYPE_CELLULAR else "noise", seed, size, CACHE_VERSION]
	var img: Image = null
	if FileAccess.file_exists(path):
		img = Image.load_from_file(path)
	if img == null or img.get_width() != size or img.get_height() != size:
		var n := FastNoiseLite.new()
		n.noise_type = type as FastNoiseLite.NoiseType
		n.seed = seed
		n.frequency = freq
		n.fractal_octaves = octaves
		if type == FastNoiseLite.TYPE_CELLULAR:
			n.fractal_type = FastNoiseLite.FRACTAL_NONE
			n.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_SUB
			n.cellular_distance_function = FastNoiseLite.DISTANCE_EUCLIDEAN
		else:
			n.fractal_type = FastNoiseLite.FRACTAL_FBM
		img = n.get_seamless_image(size, size, false, false, 0.1, true)
		img.convert(Image.FORMAT_L8)
		DirAccess.make_dir_recursive_absolute(CACHE_DIR)
		img.save_png(path)
	if img.get_format() != Image.FORMAT_L8:
		img.convert(Image.FORMAT_L8)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


# ------------------------------------------------------------------------------------------------ meshes

func _cyl(top: float, bottom: float, segments: int) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = top
	c.bottom_radius = bottom
	c.height = 1.0
	c.radial_segments = segments
	c.rings = 6
	c.cap_top = false
	c.cap_bottom = false
	return c


## A crescent in the XZ plane, centred on the origin: UV.x runs along the sweep (0 = start), UV.y from the
## inner edge (0) to the outer edge (1).
func _arc_mesh(sweep: float, inner: float, segments: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in segments:
		var a0 := -sweep * 0.5 + sweep * float(i) / float(segments)
		var a1 := -sweep * 0.5 + sweep * float(i + 1) / float(segments)
		var u0 := float(i) / float(segments)
		var u1 := float(i + 1) / float(segments)
		var taper0 := sin(u0 * PI) * 0.35 + 0.65
		var taper1 := sin(u1 * PI) * 0.35 + 0.65
		var in0 := Vector3(cos(a0), 0, sin(a0)) * lerpf(1.0, inner, taper0)
		var in1 := Vector3(cos(a1), 0, sin(a1)) * lerpf(1.0, inner, taper1)
		var out0 := Vector3(cos(a0), 0, sin(a0))
		var out1 := Vector3(cos(a1), 0, sin(a1))
		_quad(st, in0, in1, out1, out0, Vector2(u0, 0), Vector2(u1, 0), Vector2(u1, 1), Vector2(u0, 1))
	st.generate_normals()
	return st.commit()


func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, ua: Vector2, ub: Vector2, uc: Vector2, ud: Vector2) -> void:
	st.set_uv(ua)
	st.add_vertex(a)
	st.set_uv(ub)
	st.add_vertex(b)
	st.set_uv(uc)
	st.add_vertex(c)
	st.set_uv(ua)
	st.add_vertex(a)
	st.set_uv(uc)
	st.add_vertex(c)
	st.set_uv(ud)
	st.add_vertex(d)


func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, col: Color = Color.WHITE) -> void:
	var n := (b - a).cross(c - a).normalized()
	st.set_normal(n)
	st.set_color(col)
	st.set_uv(Vector2(0, 0))
	st.add_vertex(a)
	st.set_normal(n)
	st.set_color(col)
	st.set_uv(Vector2(1, 0))
	st.add_vertex(b)
	st.set_normal(n)
	st.set_color(col)
	st.set_uv(Vector2(0.5, 1))
	st.add_vertex(c)


## A faceted crystal shard (two pyramids on an n-gon), flat-shaded so each facet catches light differently.
func _bipyramid(sides: int, radius: float, top: float, bottom: float, waist: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var t := Vector3(0, top, 0)
	var b := Vector3(0, bottom, 0)
	for i in sides:
		var a0 := TAU * float(i) / float(sides)
		var a1 := TAU * float(i + 1) / float(sides)
		var r0 := radius * (0.8 + 0.4 * fmod(float(i) * 0.618, 1.0))
		var r1 := radius * (0.8 + 0.4 * fmod(float((i + 1) % sides) * 0.618, 1.0))
		var p0 := Vector3(cos(a0) * r0, waist, sin(a0) * r0)
		var p1 := Vector3(cos(a1) * r1, waist, sin(a1) * r1)
		_tri(st, t, p1, p0)
		_tri(st, b, p0, p1)
	return st.commit()


## An ice crystal: a hexagonal prism with pointed ends.
func _crystal_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var r := 0.16
	var h := 0.32
	var tip := Vector3(0, 0.62, 0)
	var foot := Vector3(0, -0.5, 0)
	for i in 6:
		var a0 := TAU * float(i) / 6.0
		var a1 := TAU * float(i + 1) / 6.0
		var u0 := Vector3(cos(a0) * r, h, sin(a0) * r)
		var u1 := Vector3(cos(a1) * r, h, sin(a1) * r)
		var d0 := Vector3(cos(a0) * r, -h, sin(a0) * r)
		var d1 := Vector3(cos(a1) * r, -h, sin(a1) * r)
		_tri(st, u0, u1, d1)
		_tri(st, u0, d1, d0)
		_tri(st, tip, u1, u0)
		_tri(st, foot, d0, d1)
	return st.commit()


## A low-poly rock: a displaced icosahedron, flat-shaded.
func _chunk_mesh() -> ArrayMesh:
	var p := (1.0 + sqrt(5.0)) * 0.5
	var v: Array[Vector3] = [Vector3(-1, p, 0), Vector3(1, p, 0), Vector3(-1, -p, 0), Vector3(1, -p, 0),
		Vector3(0, -1, p), Vector3(0, 1, p), Vector3(0, -1, -p), Vector3(0, 1, -p),
		Vector3(p, 0, -1), Vector3(p, 0, 1), Vector3(-p, 0, -1), Vector3(-p, 0, 1)]
	var rng := RandomNumberGenerator.new()
	rng.seed = 41
	for i in v.size():
		v[i] = v[i].normalized() * 0.5 * rng.randf_range(0.7, 1.15) * Vector3(1.0, 0.75, 0.9)
	var faces: Array[Vector3i] = [Vector3i(0, 11, 5), Vector3i(0, 5, 1), Vector3i(0, 1, 7), Vector3i(0, 7, 10), Vector3i(0, 10, 11),
		Vector3i(1, 5, 9), Vector3i(5, 11, 4), Vector3i(11, 10, 2), Vector3i(10, 7, 6), Vector3i(7, 1, 8),
		Vector3i(3, 9, 4), Vector3i(3, 4, 2), Vector3i(3, 2, 6), Vector3i(3, 6, 8), Vector3i(3, 8, 9),
		Vector3i(4, 9, 5), Vector3i(2, 4, 11), Vector3i(6, 2, 10), Vector3i(8, 6, 7), Vector3i(9, 8, 1)]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for f: Vector3i in faces:
		_tri(st, v[f.x], v[f.z], v[f.y])
	return st.commit()


## A readable arrow pointing along -Z (so look_at aims it): wooden shaft, steel head, pale fletching.
func _arrow_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var wood := Color(0.55, 0.38, 0.22)
	var steel := Color(0.72, 0.74, 0.78)
	var feather := Color(0.92, 0.88, 0.8)
	var r := 0.012
	var z0 := 0.36
	var z1 := -0.3
	for i in 4:
		var a0 := TAU * float(i) / 4.0 + PI * 0.25
		var a1 := TAU * float(i + 1) / 4.0 + PI * 0.25
		var p0 := Vector3(cos(a0) * r, sin(a0) * r, 0)
		var p1 := Vector3(cos(a1) * r, sin(a1) * r, 0)
		_tri(st, p0 + Vector3(0, 0, z0), p1 + Vector3(0, 0, z0), p1 + Vector3(0, 0, z1), wood)
		_tri(st, p0 + Vector3(0, 0, z0), p1 + Vector3(0, 0, z1), p0 + Vector3(0, 0, z1), wood)
	var tip := Vector3(0, 0, -0.42)
	var hr := 0.035
	for i in 4:
		var a0 := TAU * float(i) / 4.0
		var a1 := TAU * float(i + 1) / 4.0
		var p0 := Vector3(cos(a0) * hr, sin(a0) * hr, z1)
		var p1 := Vector3(cos(a1) * hr, sin(a1) * hr, z1)
		_tri(st, tip, p1, p0, steel)
		_tri(st, Vector3(0, 0, z1), p0, p1, steel)
	for s: float in [1.0, -1.0]:
		_tri(st, Vector3(0, 0, z0 - 0.02), Vector3(0.05 * s, 0, z0 + 0.02), Vector3(0, 0, z0 - 0.14), feather)
		_tri(st, Vector3(0, 0, z0 - 0.02), Vector3(0, 0, z0 - 0.14), Vector3(0.05 * s, 0, z0 + 0.02), feather)
		_tri(st, Vector3(0, 0, z0 - 0.02), Vector3(0, 0.05 * s, z0 + 0.02), Vector3(0, 0, z0 - 0.14), feather)
		_tri(st, Vector3(0, 0, z0 - 0.02), Vector3(0, 0, z0 - 0.14), Vector3(0, 0.05 * s, z0 + 0.02), feather)
	return st.commit()
