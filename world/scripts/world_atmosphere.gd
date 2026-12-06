class_name WorldAtmosphere
extends Node3D
## Daylight for the overland world: the showcase's stack (AgX, SSAO, SSIL, glow, volumetric fog, depth fog
## with aerial perspective, a grade that lifts shadows toward navy/violet) tuned for day. A warm sun with
## soft 4-split shadows, a cool sky ambient and a painted sky. Fog, shadow reach and camera clip planes
## follow the camera's altitude, so the overview reads like the painted map and ground level stays crisp.

var env: Environment
var sun: DirectionalLight3D
var world_env: WorldEnvironment
var tune: Dictionary = {}
var night := 0.0  ## 0 day .. 1 moonlit night (set_night)


func build(settings: Dictionary = {}) -> void:
	tune = settings
	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ShaderMaterial.new()
	sm.shader = load("res://world/shaders/sky.gdshader") as Shader
	sky.sky_material = sm
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.9
	env.ambient_light_sky_contribution = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.05
	env.tonemap_agx_white = 8.0
	env.tonemap_agx_contrast = 1.2
	env.ssao_enabled = true
	env.ssao_radius = 1.6
	env.ssao_intensity = 1.6
	env.ssao_power = 1.4
	env.ssao_detail = 0.6
	env.ssao_horizon = 0.06
	env.ssao_sharpness = 0.98
	env.ssao_light_affect = 0.05
	env.ssil_enabled = true
	env.ssil_radius = 6.0
	env.ssil_intensity = 0.8
	env.ssil_sharpness = 0.98
	env.glow_enabled = true
	env.glow_normalized = false
	env.glow_intensity = 0.6
	env.glow_strength = 1.0
	env.glow_bloom = 0.0
	env.glow_hdr_threshold = 1.1
	env.glow_hdr_scale = 1.0
	env.glow_hdr_luminance_cap = 6.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	var levels := [0.0, 0.5, 1.0, 0.9, 0.6, 0.25, 0.0]
	for i in levels.size():
		env.set_glow_level(i, float(levels[i]))
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.66, 0.75, 0.88)
	env.fog_light_energy = 1.0
	env.fog_sun_scatter = 0.25
	env.fog_density = 0.00003
	env.fog_sky_affect = 0.25
	env.fog_aerial_perspective = 0.55
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.0025
	env.volumetric_fog_albedo = Color(0.9, 0.92, 0.98)
	env.volumetric_fog_anisotropy = 0.55
	env.volumetric_fog_length = 220.0
	env.volumetric_fog_detail_spread = 2.0
	env.volumetric_fog_ambient_inject = 0.12
	env.volumetric_fog_sky_affect = 0.2
	env.volumetric_fog_temporal_reprojection_enabled = true
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.05
	env.adjustment_saturation = 1.08
	env.adjustment_color_correction = _grade()
	world_env = WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)
	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_color = Color(1.0, 0.9, 0.76)
	sun.light_energy = 1.35
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 600.0
	sun.directional_shadow_blend_splits = true
	sun.directional_shadow_split_1 = 0.06
	sun.directional_shadow_split_2 = 0.18
	sun.directional_shadow_split_3 = 0.45
	sun.shadow_bias = 0.06
	sun.shadow_normal_bias = 2.0
	sun.light_angular_distance = 0.6
	sun.light_volumetric_fog_energy = 1.2
	add_child(sun)
	sun.rotation_degrees = Vector3(-38.0, -32.0, 0.0)


## A per-channel curve: blacks lift toward navy/violet (ART_DIRECTION principle 9), highlights stay warm.
func _grade() -> GradientTexture1D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.2, 0.5, 1.0])
	g.colors = PackedColorArray([Color(0.035, 0.03, 0.075), Color(0.19, 0.185, 0.235), Color(0.5, 0.495, 0.5), Color(1.0, 0.985, 0.95)])
	var t := GradientTexture1D.new()
	t.gradient = g
	return t


## Day (0) to a moonlit night (1): the sun becomes a cool, dim moon, the sky darkens and shows stars, the
## fog turns blue-grey, and the campaign rivers (WorldMeshes "river") catch soft silver light.
func set_night(f: float) -> void:
	var n := clampf(f, 0.0, 1.0)
	if env == null or is_equal_approx(n, night):
		return
	night = n
	sun.light_color = Color(1.0, 0.9, 0.76).lerp(Color(0.62, 0.71, 0.95), n)
	sun.light_energy = lerpf(1.35, 0.45, n)
	env.ambient_light_energy = lerpf(0.9, 0.45, n)
	env.tonemap_exposure = lerpf(1.05, 1.3, n)
	env.fog_light_color = Color(0.66, 0.75, 0.88).lerp(Color(0.1, 0.13, 0.22), n)
	env.volumetric_fog_albedo = Color(0.9, 0.92, 0.98).lerp(Color(0.32, 0.38, 0.5), n)
	var sm := env.sky.sky_material as ShaderMaterial
	if sm:
		sm.set_shader_parameter("zenith", Color(0.24, 0.45, 0.78).lerp(Color(0.02, 0.035, 0.09), n))
		sm.set_shader_parameter("horizon", Color(0.72, 0.82, 0.92).lerp(Color(0.08, 0.11, 0.2), n))
		sm.set_shader_parameter("haze", Color(0.95, 0.88, 0.78).lerp(Color(0.3, 0.34, 0.45), n))
		sm.set_shader_parameter("ground_col", Color(0.32, 0.36, 0.42).lerp(Color(0.04, 0.05, 0.07), n))
		sm.set_shader_parameter("cloud_lit", Color(1.0, 0.97, 0.92).lerp(Color(0.35, 0.4, 0.52), n))
		sm.set_shader_parameter("cloud_shade", Color(0.62, 0.68, 0.82).lerp(Color(0.08, 0.1, 0.16), n))
		sm.set_shader_parameter("night", n)
	(WorldMeshes.material("river") as ShaderMaterial).set_shader_parameter("night", n)


## Follows the camera's height above the ground (metres): fog thins and the shadow reach grows with altitude.
## The graphics tier still rules: its shadow distance scales the reach, Medium and Low draw 2 shadow cascades
## instead of 4, and volumetric fog shows only where the tier allows it.
func follow_altitude(cam: Camera3D, altitude: float) -> void:
	var alt := maxf(altitude, 1.0)
	var reach := float(_feature("shadow_distance", 1.0))
	var fog_ok := bool(_feature("volumetric_fog", true))
	env.fog_density = clampf(0.03 / (alt + 900.0), 3.0e-8, 3.2e-5)
	env.fog_aerial_perspective = lerpf(0.55, 0.85, clampf(alt / 200000.0, 0.0, 1.0))
	env.volumetric_fog_enabled = fog_ok and alt < 600.0
	sun.directional_shadow_max_distance = clampf(600.0 + alt * 2.2, 600.0, 160000.0) * clampf(reach, 0.3, 1.0)
	var mode := DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if reach >= 0.99 else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	if sun.directional_shadow_mode != mode:
		sun.directional_shadow_mode = mode
	env.ssao_radius = clampf(1.6 + alt * 0.02, 1.6, 8.0)
	cam.near = clampf(alt * 0.004, 0.05, 400.0)
	cam.far = maxf(alt * 4.0 + 120000.0, 60000.0)


## A number or switch from the graphics tier (GraphicsService.feature), or `fallback` where there is none.
func _feature(name: String, fallback: Variant) -> Variant:
	var g := get_node_or_null("/root/Graphics")
	if g == null or not g.has_method("feature"):
		return fallback
	var v: Variant = g.call("feature", name)
	return fallback if v == null else v
