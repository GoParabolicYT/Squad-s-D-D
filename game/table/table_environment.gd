class_name TableEnvironment
extends Node3D
## The HD diorama stack around the table (Phase 7.12-7.13): AgX tonemapping, SSAO, SSIL, glow, depth and
## volumetric fog, the navy/violet grade, a warm key and a cool rim, weather and ambient particles.
## Values start from docs/data/art_direction.json, then the map's preset (data/environment_presets.json),
## then the quality tier (TableQuality). Presentation only: nothing here changes the game.

const PRESETS := "res://game/table/data/environment_presets.json"
const ART := "res://game/table/data/art_direction.json"   # a copy of docs/data/ (docs/ isn't exported)

var env: Environment
var world_env: WorldEnvironment
var key: DirectionalLight3D
var rim: DirectionalLight3D
var particles: Array[GPUParticles3D] = []
var preset_id: String = ""
var preset: Dictionary = {}
var tier: Dictionary = {}
var area := Rect2(0, 0, 40, 26)  # world xz the weather and particles cover
var light_scale := 1.0           # from the map's ambient level: dark maps get less fill and key light

static var _presets: Dictionary = {}


static func presets() -> Dictionary:
	if _presets.is_empty():
		var r := JsonUtil.read_file(PRESETS)
		_presets = r.value if r.ok and r.value is Dictionary else {}
	return _presets


static func preset_ids() -> Array:
	return (presets().get("presets", {}) as Dictionary).keys()


func _ready() -> void:
	world_env = WorldEnvironment.new()
	add_child(world_env)
	key = DirectionalLight3D.new()
	key.name = "Key"
	add_child(key)
	rim = DirectionalLight3D.new()
	rim.name = "Rim"
	add_child(rim)


## Rebuilds everything for a preset id at a quality tier, covering `world_area` (metres, xz). `ambient` is
## the map's light level ("bright", "dim", "dark"), which scales the fill and key light (presets'
## "ambient_scale") so torches and braziers carry a dark map.
func apply(id: String, quality: Dictionary, world_area: Rect2, ambient: String = "") -> void:
	area = world_area
	var scales: Dictionary = presets().get("ambient_scale", {})
	light_scale = float(scales.get(ambient, 1.0))
	var all: Dictionary = presets().get("presets", {})
	preset_id = id if all.has(id) else String(presets().get("default", "dungeon_torchlight"))
	preset = all.get(preset_id, {})
	tier = quality
	env = _build_env()
	world_env.environment = env
	# the Graphics service scales post-processing to the player's settings; it records this new look
	var g := get_node_or_null("/root/Graphics")
	if g != null and g.has_method("apply_to_environment"):
		g.call("apply_to_environment", env, true)
	_light(key, preset.get("key", {}), true)
	_light(rim, preset.get("rim", {}), false)
	_build_particles()


static func _c(v: Variant, fallback: Color) -> Color:
	if v is Array and (v as Array).size() >= 3:
		var a: Array = v
		return Color(float(a[0]), float(a[1]), float(a[2]), float(a[3]) if a.size() > 3 else 1.0)
	return fallback


func _build_env() -> Environment:
	var art: Dictionary = {}
	var r := JsonUtil.read_file(ART)
	if r.ok and r.value is Dictionary:
		art = ((r.value as Dictionary).get("environment_defaults", {}) as Dictionary)
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = _c(preset.get("sky_top"), Color(0.03, 0.03, 0.07))
	sm.sky_horizon_color = _c(preset.get("sky_horizon"), Color(0.07, 0.06, 0.12))
	sm.ground_horizon_color = sm.sky_horizon_color.darkened(0.3)
	sm.ground_bottom_color = sm.sky_top_color.darkened(0.5)
	sm.sun_angle_max = 10.0
	sky.sky_material = sm
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = _c(preset.get("ambient_color"), Color(0.32, 0.34, 0.6))
	e.ambient_light_energy = float(preset.get("ambient_energy", 0.5)) * light_scale
	e.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	var tm: Dictionary = art.get("tonemap", {})
	e.tonemap_mode = Environment.TONE_MAPPER_AGX
	e.tonemap_exposure = float(preset.get("exposure", tm.get("exposure", 1.1)))
	e.tonemap_agx_white = float(tm.get("agx_white", 8.0))
	e.tonemap_agx_contrast = float(tm.get("agx_contrast", 1.3))
	var ao: Dictionary = art.get("ssao", {})
	e.ssao_enabled = bool(tier.get("ssao", true))
	e.ssao_radius = float(ao.get("radius", 1.0))
	e.ssao_intensity = float(ao.get("intensity", 2.2))
	e.ssao_power = float(ao.get("power", 1.6))
	e.ssao_detail = float(ao.get("detail", 0.7))
	e.ssao_horizon = float(ao.get("horizon", 0.06))
	e.ssao_sharpness = float(ao.get("sharpness", 0.98))
	e.ssao_light_affect = float(ao.get("light_affect", 0.1))
	var il: Dictionary = art.get("ssil", {})
	e.ssil_enabled = bool(tier.get("ssil", false))
	e.ssil_radius = float(il.get("radius", 4.0))
	e.ssil_intensity = float(il.get("intensity", 1.0))
	e.ssil_sharpness = float(il.get("sharpness", 0.98))
	e.ssr_enabled = bool(tier.get("ssr", false))
	var gl: Dictionary = art.get("glow", {})
	e.glow_enabled = bool(tier.get("glow", true))
	e.glow_normalized = false
	e.glow_intensity = float(gl.get("intensity", 0.75))
	e.glow_strength = float(gl.get("strength", 1.0))
	e.glow_bloom = float(gl.get("bloom", 0.0))
	e.glow_hdr_threshold = float(gl.get("hdr_threshold", 1.0))
	e.glow_hdr_scale = float(gl.get("hdr_scale", 1.0))
	e.glow_hdr_luminance_cap = float(gl.get("hdr_luminance_cap", 6.0))
	e.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	var levels := [0.0, 0.5, 1.0, 0.9, 0.6, 0.25, 0.0]
	for i in levels.size():
		e.set_glow_level(i, float(levels[i]))
	var fog: Dictionary = art.get("fog", {})
	e.fog_enabled = true
	e.fog_light_color = _c(preset.get("fog_color"), Color(0.05, 0.05, 0.1))
	e.fog_density = float(preset.get("fog_density", 0.004))
	e.fog_sky_affect = float(fog.get("sky_affect", 0.35))
	e.fog_aerial_perspective = float(fog.get("aerial_perspective", 0.3))
	var vf: Dictionary = art.get("volumetric_fog", {})
	e.volumetric_fog_enabled = bool(tier.get("volumetric_fog", false))
	e.volumetric_fog_density = float(preset.get("volumetric_density", vf.get("density", 0.012)))
	e.volumetric_fog_albedo = _c(vf.get("albedo"), Color(0.8, 0.82, 0.95))
	e.volumetric_fog_anisotropy = float(vf.get("anisotropy", 0.6))
	e.volumetric_fog_length = 48.0
	e.volumetric_fog_detail_spread = float(vf.get("detail_spread", 2.0))
	e.volumetric_fog_ambient_inject = float(vf.get("ambient_inject", 0.02))
	e.volumetric_fog_sky_affect = float(vf.get("sky_affect", 0.05))
	e.volumetric_fog_gi_inject = float(vf.get("gi_inject", 0.25))
	e.volumetric_fog_temporal_reprojection_enabled = true
	var adj: Dictionary = art.get("adjustments", {})
	e.adjustment_enabled = true
	e.adjustment_contrast = float(adj.get("contrast", 1.06))
	e.adjustment_saturation = float(adj.get("saturation", 1.06))
	e.adjustment_color_correction = _grade(adj.get("grade_lut", []))
	return e


## The per-channel LUT that lifts blacks toward navy/violet (ART_DIRECTION principle 9).
static func _grade(stops: Variant) -> GradientTexture1D:
	var g := Gradient.new()
	var offs := PackedFloat32Array()
	var cols := PackedColorArray()
	if stops is Array:
		for s: Variant in stops:
			if s is Array and (s as Array).size() == 2:
				offs.append(float((s as Array)[0]))
				cols.append(_c((s as Array)[1], Color.BLACK))
	if offs.is_empty():
		offs = PackedFloat32Array([0.0, 1.0])
		cols = PackedColorArray([Color(0.018, 0.012, 0.045), Color(1.0, 0.97, 0.92)])
	g.offsets = offs
	g.colors = cols
	var t := GradientTexture1D.new()
	t.gradient = g
	t.width = 256
	return t


func _light(l: DirectionalLight3D, d: Dictionary, shadows: bool) -> void:
	l.light_color = _c(d.get("color"), Color.WHITE)
	l.light_energy = float(d.get("energy", 1.0)) * light_scale
	l.rotation_degrees = Vector3(float(d.get("pitch", -50.0)), float(d.get("yaw", -30.0)), 0.0)
	l.shadow_enabled = shadows
	l.light_angular_distance = 0.5
	l.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	l.directional_shadow_max_distance = 70.0
	l.directional_shadow_blend_splits = true
	l.shadow_blur = 1.2
	l.light_volumetric_fog_energy = 0.6 if shadows else 0.2


func _build_particles() -> void:
	for p in particles:
		p.queue_free()
	particles.clear()
	var scale_amt := float(tier.get("particles", 0.75))
	var defs: Dictionary = presets().get("particles", {})
	for pid: Variant in preset.get("particles", []):
		var d: Dictionary = defs.get(String(pid), {})
		if not d.is_empty():
			particles.append(_motes(d, scale_amt))
	var weather := String(preset.get("weather", "none"))
	var wdef: Dictionary = (presets().get("weather", {}) as Dictionary).get(weather, {})
	if int(wdef.get("amount", 0)) > 0:
		particles.append(_precip(wdef, scale_amt, _c(preset.get("wind"), Color(0, 0, 0))))


func _motes(d: Dictionary, k: float) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = maxi(int(float(d.get("amount", 100)) * k), 8)
	p.lifetime = float(d.get("lifetime", 6.0))
	p.preprocess = p.lifetime
	p.visibility_aabb = AABB(Vector3(-area.size.x, -2, -area.size.y), Vector3(area.size.x * 2, 10, area.size.y * 2))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(area.size.x * 0.5, float(d.get("height", 3.0)) * 0.5, area.size.y * 0.5)
	pm.direction = Vector3.UP
	pm.spread = 180.0
	pm.initial_velocity_min = 0.0
	pm.initial_velocity_max = 0.08
	pm.gravity = Vector3(0, float(d.get("rise", 0.03)), 0)
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.6
	pm.turbulence_noise_scale = 4.0
	var c := _c(d.get("color"), Color.WHITE)
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.2, 0.8, 1.0])
	g.colors = PackedColorArray([Color(c, 0.0), c, c, Color(c, 0.0)])
	var gt := GradientTexture1D.new()
	gt.gradient = g
	pm.color_ramp = gt
	p.process_material = pm
	var quad := QuadMesh.new()
	var sz := float(d.get("size", 0.04))
	quad.size = Vector2(sz, sz)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color(1, 1, 1) * float(d.get("emissive", 1.0))
	mat.albedo_texture = _dot_texture()
	quad.material = mat
	p.draw_pass_1 = quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(p)
	p.position = Vector3(area.get_center().x, float(d.get("height", 3.0)) * 0.5 + 0.2, area.get_center().y)
	return p


func _precip(d: Dictionary, k: float, wind: Color) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = maxi(int(float(d.get("amount", 1000)) * k), 32)
	p.lifetime = float(d.get("lifetime", 1.0))
	p.preprocess = p.lifetime
	p.visibility_aabb = AABB(Vector3(-area.size.x, -12, -area.size.y), Vector3(area.size.x * 2, 24, area.size.y * 2))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(area.size.x * 0.6, 0.5, area.size.y * 0.6)
	pm.direction = Vector3(wind.r, -1.0, wind.b).normalized()
	pm.spread = 4.0
	var speed := float(d.get("speed", 10.0))
	pm.initial_velocity_min = speed * 0.85
	pm.initial_velocity_max = speed * 1.1
	pm.gravity = Vector3(wind.r, -2.0, wind.b)
	if speed < 3.0:
		pm.turbulence_enabled = true
		pm.turbulence_noise_strength = 0.8
	p.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(float(d.get("width", 0.02)), float(d.get("streak", 0.3)))
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y if speed > 3.0 else BaseMaterial3D.BILLBOARD_PARTICLES
	mat.albedo_color = _c(d.get("color"), Color(1, 1, 1, 0.5))
	mat.albedo_texture = _dot_texture()
	quad.material = mat
	p.draw_pass_1 = quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(p)
	p.position = Vector3(area.get_center().x, 12.0, area.get_center().y)
	return p


static func _dot_texture() -> GradientTexture2D:
	var gt := GradientTexture2D.new()
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5)
	gt.fill_to = Vector2(1.0, 0.5)
	gt.width = 32
	gt.height = 32
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.4, 1.0])
	g.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.5), Color(1, 1, 1, 0)])
	gt.gradient = g
	return gt
