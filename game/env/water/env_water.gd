class_name EnvWater
extends RefCounted
## One water look for the whole game: table rivers, ponds and pool props, and (through a ticket) the
## overland's rivers. Medium and up use game/env/water/water.gdshader (Gerstner waves on the shared wind,
## flow-carried normals, depth absorption, screen-space refraction, shore foam, low roughness for SSR); Low
## uses water_low.gdshader, which reads neither the screen nor the depth buffer (manual: a cheaper variant
## must really be cheaper). Caustics on the bed are drawn by the ground shader (EnvGround), by water depth.
## Field Manual: O31-O33, O35, A054-A057, performance section "water/translucent".

const SHADER_HQ := "res://game/env/water/water.gdshader"
const SHADER_LOW := "res://game/env/water/water_low.gdshader"
## Looks by place. Colours are sRGB; absorption is per metre (red goes first).
const PRESETS := {
	"river": {"shallow": Color(0.36, 0.5, 0.42), "deep": Color(0.04, 0.12, 0.13), "absorption": Vector3(0.6, 0.18, 0.14),
		"clarity": 1.0, "wave_height": 0.03, "wave_length": 2.6, "flow_speed": 0.9, "foam_width": 0.4, "foam_amount": 0.9},
	"pond": {"shallow": Color(0.33, 0.45, 0.33), "deep": Color(0.05, 0.11, 0.08), "absorption": Vector3(0.8, 0.3, 0.32),
		"clarity": 0.7, "wave_height": 0.015, "wave_length": 2.0, "flow_speed": 0.0, "foam_width": 0.18, "foam_amount": 0.55},
	"pool": {"shallow": Color(0.36, 0.48, 0.44), "deep": Color(0.04, 0.12, 0.12), "absorption": Vector3(0.7, 0.24, 0.2),
		"clarity": 0.9, "wave_height": 0.006, "wave_length": 1.2, "flow_speed": 0.0, "foam_width": 0.12, "foam_amount": 0.45,
		"fake_depth": true, "fake_max_depth": 0.9, "oval": true},
	"cave": {"shallow": Color(0.2, 0.36, 0.4), "deep": Color(0.01, 0.05, 0.08), "absorption": Vector3(0.5, 0.12, 0.08),
		"clarity": 1.4, "wave_height": 0.003, "wave_length": 1.0, "flow_speed": 0.0, "foam_width": 0.08, "foam_amount": 0.25,
		"fake_depth": true, "fake_max_depth": 1.4, "oval": true},
	"bog": {"shallow": Color(0.28, 0.3, 0.18), "deep": Color(0.05, 0.06, 0.03), "absorption": Vector3(1.6, 1.0, 1.2),
		"clarity": 0.35, "wave_height": 0.004, "wave_length": 1.5, "flow_speed": 0.0, "foam_width": 0.1, "foam_amount": 0.3},
}

static var tier := "high"
static var _normals: Array[Texture2D] = []
static var _foam: Texture2D
static var _shaders: Dictionary = {}


## A water material for a preset ("river", "pond", "pool", "cave", "bog"), on the shared wind
## (EnvLibrary.set_wind). params override preset keys, plus "flow": Vector2 (world xz direction) and
## "vertex_flow": bool (the mesh carries its current in vertex colours), "seed".
static func material(preset: String = "river", params: Dictionary = {}) -> ShaderMaterial:
	var p: Dictionary = (PRESETS.get(preset, PRESETS["river"]) as Dictionary).duplicate()
	p.merge(params, true)
	var m := ShaderMaterial.new()
	m.shader = _shader(SHADER_LOW if tier == "low" else SHADER_HQ)
	m.resource_name = "water_" + preset
	m.set_shader_parameter(&"shallow_color", p["shallow"])
	m.set_shader_parameter(&"deep_color", p["deep"])
	m.set_shader_parameter(&"absorption", p["absorption"])
	m.set_shader_parameter(&"clarity", float(p["clarity"]))
	m.set_shader_parameter(&"wave_height", float(p["wave_height"]))
	m.set_shader_parameter(&"wave_length", float(p["wave_length"]))
	m.set_shader_parameter(&"foam_width", float(p["foam_width"]))
	m.set_shader_parameter(&"foam_amount", float(p["foam_amount"]))
	m.set_shader_parameter(&"fake_depth", bool(p.get("fake_depth", false)))
	m.set_shader_parameter(&"fake_max_depth", float(p.get("fake_max_depth", 0.8)))
	m.set_shader_parameter(&"oval", bool(p.get("oval", false)))
	m.set_shader_parameter(&"seed", float(p.get("seed", 0.0)))
	var fl: Variant = p.get("flow", Vector2.ZERO)
	m.set_shader_parameter(&"flow", (fl as Vector2).normalized() if fl is Vector2 and (fl as Vector2).length() > 0.001 else Vector2.ZERO)
	m.set_shader_parameter(&"flow_speed", float(p.get("flow_speed", 0.0)))
	m.set_shader_parameter(&"use_vertex_flow", bool(p.get("vertex_flow", false)))
	var n := normal_maps()
	m.set_shader_parameter(&"normal_a", n[0])
	m.set_shader_parameter(&"normal_b", n[1])
	m.set_shader_parameter(&"foam_tex", foam_map())
	EnvLibrary.register_wind_material(m)
	return m


## Two seamless noise normal maps at different scales (generated once, on a thread, by the engine).
static func normal_maps() -> Array[Texture2D]:
	if _normals.is_empty():
		for i in 2:
			var fn := FastNoiseLite.new()
			fn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
			fn.frequency = 0.012 if i == 0 else 0.03
			fn.fractal_octaves = 4 if i == 0 else 3
			fn.seed = 11 + i * 7
			var t := NoiseTexture2D.new()
			t.width = 512
			t.height = 512
			t.seamless = true
			t.as_normal_map = true
			t.bump_strength = 6.0 if i == 0 else 3.5
			t.generate_mipmaps = true
			t.noise = fn
			_normals.append(t)
	return _normals


static func foam_map() -> Texture2D:
	if _foam == null:
		var fn := FastNoiseLite.new()
		fn.noise_type = FastNoiseLite.TYPE_CELLULAR
		fn.frequency = 0.05
		fn.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_SUB
		fn.fractal_type = FastNoiseLite.FRACTAL_FBM
		fn.fractal_octaves = 3
		var t := NoiseTexture2D.new()
		t.width = 256
		t.height = 256
		t.seamless = true
		t.generate_mipmaps = true
		t.noise = fn
		_foam = t
	return _foam


static func _shader(path: String) -> Shader:
	if not _shaders.has(path):
		_shaders[path] = load(path) as Shader
	return _shaders[path]


## Gives a built pool prop (game/env/water/pool.tscn) its water: an irregular oval with fake depth, since a
## prop can't dig into the board. The water is not solid (the grounding audit skips it).
static func dress_pool(root: Node3D, seed: int, preset: String = "pool") -> void:
	for mi: MeshInstance3D in EnvLibrary._meshes(root):
		mi.material_override = material(preset, {"seed": float(seed % 1000) * 0.37})
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.set_meta(&"not_solid", true)


## A water surface over a polygon (world xz metres) at height y, as a grid mesh with `spacing` metres between
## vertices (waves need vertices). Rivers get their current along the polygon's long axis (or params "flow").
## The ground under it should be lower (EnvGround carves water areas), so depth, foam and refraction read true.
static func surface(poly: PackedVector2Array, y: float, preset: String = "river", params: Dictionary = {}) -> MeshInstance3D:
	if poly.size() < 3:
		return null
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in poly:
		lo = lo.min(p)
		hi = hi.max(p)
	var spacing := float(params.get("spacing", 0.5 if tier != "low" else 1.0))
	var pad := 0.4  # reach a little past the polygon so the bank hides the edge
	lo -= Vector2(pad, pad)
	hi += Vector2(pad, pad)
	var nx := clampi(ceili((hi.x - lo.x) / spacing), 1, 600)
	var nz := clampi(ceili((hi.y - lo.y) / spacing), 1, 600)
	var flow: Vector2 = params.get("flow", principal_axis(poly)) if preset == "river" else Vector2.ZERO
	var speed := float(params.get("flow_speed", (PRESETS.get(preset, PRESETS["river"]) as Dictionary).get("flow_speed", 0.0)))
	var fcol := Color(flow.x * 0.5 + 0.5, flow.y * 0.5 + 0.5, clampf(speed / 2.0, 0.0, 1.0), 1.0)
	var grown := Geometry2D.offset_polygon(poly, pad)
	var shape: PackedVector2Array = grown[0] if not grown.is_empty() else poly
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for iz in nz:
		for ix in nx:
			var a := lo + Vector2(ix * (hi.x - lo.x) / nx, iz * (hi.y - lo.y) / nz)
			var b := lo + Vector2((ix + 1) * (hi.x - lo.x) / nx, (iz + 1) * (hi.y - lo.y) / nz)
			var c := (a + b) * 0.5
			if not Geometry2D.is_point_in_polygon(c, shape):
				continue
			var quad := [Vector3(a.x, y, a.y), Vector3(b.x, y, a.y), Vector3(b.x, y, b.y), Vector3(a.x, y, b.y)]
			for idx: int in [0, 1, 2, 0, 2, 3]:
				var v: Vector3 = quad[idx]
				st.set_color(fcol)
				st.set_normal(Vector3.UP)
				st.set_uv(Vector2((v.x - lo.x) / maxf(hi.x - lo.x, 0.01), (v.z - lo.y) / maxf(hi.y - lo.y, 0.01)))
				st.add_vertex(v)
	st.index()
	st.generate_tangents()
	var mesh := st.commit()
	if mesh.get_surface_count() == 0:
		return null
	var mi := MeshInstance3D.new()
	mi.name = "Water"
	mi.mesh = mesh
	var mp := params.duplicate()
	mp["flow"] = flow
	mp["vertex_flow"] = preset == "river"
	mi.material_override = material(preset, mp)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.set_meta(&"not_solid", true)
	return mi


## The long axis of a polygon (a river's direction of flow), unit length.
static func principal_axis(poly: PackedVector2Array) -> Vector2:
	var c := Vector2.ZERO
	for p in poly:
		c += p
	c /= maxf(poly.size(), 1)
	var xx := 0.0
	var xy := 0.0
	var yy := 0.0
	for p in poly:
		var d := p - c
		xx += d.x * d.x
		xy += d.x * d.y
		yy += d.y * d.y
	var ang := 0.5 * atan2(2.0 * xy, xx - yy)
	return Vector2(cos(ang), sin(ang))


## Sets the tier new water materials use ("low" picks the cheap shader).
static func set_tier(name: String) -> void:
	tier = name
