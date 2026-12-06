class_name DiceStage
extends Node3D
## A lit dice tray, ready to look at, in the Lantern look (docs/ART_DIRECTION.md, docs/data/art_direction.json):
## a warm lantern key with soft shadows, a cool soft fill, a cool rim so dice edges glint, a lamp beam with a little
## haze, AgX tonemapping with blacks lifted to navy, controlled glow so the DM's fire numbers bloom, and a far
## depth of field that keeps the tray crisp while the candles behind it melt into bokeh.
##
## Quality follows the Graphics autoload (it also scales the environment and turns depth of field off where the
## tier says so). `forced_tier` pins a tier instead, for renders and tests. Used by the dice demo, the Dice Workshop
## preview (inside its own SubViewport) and the gallery renders.

const TIERS: Array[String] = ["low", "medium", "high", "ultra"]
const ROOM_SKY_SHADER := preload("res://game/dice/shaders/board_room_sky.gdshader")
const SSAO_INTENSITY := 2.2
const GLOW_INTENSITY := 0.75
const FOG_DENSITY := 0.012

var tray: DiceTray
var camera: Camera3D
var env: Environment
var world_env: WorldEnvironment
var key_light: DirectionalLight3D
var fill_light: DirectionalLight3D
var rim_light: DirectionalLight3D
var lamp: SpotLight3D
var attributes: CameraAttributesPractical
var probe: ReflectionProbe   # local reflections for brass, varnish and dice (Medium and up)
var orbit_speed := 0.0      # radians per second (Workshop turntable)
var forced_tier := ""       # set before adding to the tree, or call apply_quality() after
var quality := "high"
var _orbit_angle := 0.0
var _rig_target := Vector3.ZERO
var _rig_distance := 8.4
var _rig_pitch := deg_to_rad(46.0)


func _ready() -> void:
	tray = DiceTray.new()
	tray.name = "DiceTray"
	add_child(tray)
	_build_environment()
	_build_lights()
	_build_probe()
	camera = Camera3D.new()
	camera.name = "Camera"
	camera.fov = 36.0
	camera.near = 0.05
	camera.far = 80.0
	attributes = CameraAttributesPractical.new()
	attributes.dof_blur_far_enabled = true
	attributes.dof_blur_far_distance = 11.0
	attributes.dof_blur_far_transition = 4.5
	attributes.dof_blur_amount = 0.09
	attributes.dof_blur_near_enabled = false
	if not forced_tier.is_empty():
		attributes.set_meta(&"gfx_ignore", true)
	camera.attributes = attributes
	add_child(camera)
	camera.current = true
	var gfx := _graphics()
	if gfx != null and gfx.has_signal("changed"):
		gfx.connect("changed", apply_quality)
	apply_quality()
	frame_tray()


func _process(delta: float) -> void:
	if orbit_speed != 0.0:
		_orbit_angle += orbit_speed * delta
		_place_camera()


## The tier in use: `forced_tier`, else the Graphics autoload's, else high.
func current_tier() -> String:
	if TIERS.has(forced_tier):
		return forced_tier
	var gfx := _graphics()
	if gfx != null and gfx.has_method("tier"):
		return String(gfx.call("tier"))
	return "high"


## Applies the tier to the lights, the board, the environment's own extras and the depth of field.
## Graphics stays in charge: with a Graphics tier the scene's wishes are re-recorded and Graphics scales them (it
## can only switch things off); with `forced_tier` Graphics is told to leave this stage alone (gfx_ignore).
func apply_quality() -> void:
	quality = current_tier()
	var t: Dictionary = {}
	if tray != null and tray.board != null:
		tray.board.set_quality(quality)
		t = tray.board.tier_settings()
	key_light.shadow_blur = float(t.get("key_shadow_blur", 1.4))
	# Contact-hardening (PCSS) shadows cost about 7 ms at 1440p on a mid-range GPU, so only Ultra gets them.
	key_light.light_angular_distance = float(t.get("key_angular", 0.0))
	var haze := bool(t.get("haze", false))
	lamp.light_volumetric_fog_energy = 1.6 if haze else 0.0
	probe.visible = bool(t.get("reflection_probe", true))
	# What this scene asks for (the art-direction values); Graphics then scales them for its settings.
	env.ssao_enabled = bool(t.get("ssao", true))
	env.ssao_intensity = SSAO_INTENSITY
	env.volumetric_fog_enabled = haze
	env.volumetric_fog_density = FOG_DENSITY
	env.glow_enabled = true
	env.glow_intensity = GLOW_INTENSITY
	env.glow_bloom = 0.0
	env.adjustment_enabled = true
	var dof := bool(t.get("dof", true))
	var gfx := _graphics()
	if forced_tier.is_empty() and gfx != null:
		if gfx.has_method("apply_to_environment"):
			gfx.call("apply_to_environment", env, true)
		if gfx.has_method("feature"):
			dof = dof and bool(gfx.call("feature", "dof"))
	attributes.dof_blur_far_enabled = dof
	attributes.dof_blur_amount = float(t.get("dof_amount", 0.09))
	_place_camera()


## The whole tray from the front, a little above, with the candles behind it in soft focus.
func frame_tray() -> void:
	_rig_target = Vector3(0, 0, 0.1)
	_rig_distance = 8.4
	_rig_pitch = deg_to_rad(46.0)
	_place_camera()


## A lower, wider view that shows more of the room behind the tray (gallery and hero shots).
func frame_wide() -> void:
	_rig_target = Vector3(0, 0.1, -0.6)
	_rig_distance = 10.2
	_rig_pitch = deg_to_rad(30.0)
	_place_camera()


## Close on the dice in the middle of the tray (displays and the gallery).
func frame_closeup(distance: float = 4.4, pitch_deg: float = 34.0) -> void:
	_rig_target = Vector3(0, 0.18, 0.1)
	_rig_distance = distance
	_rig_pitch = deg_to_rad(pitch_deg)
	_place_camera()


## Close on one point (a crit die, a single die in the Workshop, the felt and rim close-ups).
func frame_point(at: Vector3, distance: float = 2.4, pitch_deg: float = 38.0) -> void:
	_rig_target = at
	_rig_distance = distance
	_rig_pitch = deg_to_rad(pitch_deg)
	_place_camera()


func set_orbit(angle: float) -> void:
	_orbit_angle = angle
	_place_camera()


func _place_camera() -> void:
	if camera == null:
		return
	var offset := Vector3(sin(_orbit_angle) * cos(_rig_pitch), sin(_rig_pitch), cos(_orbit_angle) * cos(_rig_pitch)) * _rig_distance
	camera.look_at_from_position(_rig_target + offset, _rig_target, Vector3.UP)
	if attributes == null:
		return
	# Focus on the far side of the tray, so the whole tray stays sharp and the room behind it softens.
	var far_edge := Vector3(0, 0, -2.6)
	if tray != null:
		far_edge = Vector3(0, 0.3, -tray.tray_size().y * 0.5 - 0.4)
	var focus := maxf(camera.global_position.distance_to(far_edge), _rig_distance)
	attributes.dof_blur_far_distance = focus + 0.3
	attributes.dof_blur_far_transition = 0.8 + _rig_distance * 0.14


func _graphics() -> Node:
	return get_node_or_null("/root/Graphics")


func _build_environment() -> void:
	world_env = WorldEnvironment.new()
	world_env.name = "Environment"
	env = Environment.new()
	# The room: near-black navy walls with far glows (only ever seen out of focus), a lamp-lit ceiling for reflections.
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.32, 0.36, 0.56)
	env.ambient_light_energy = 0.38
	var sky := Sky.new()
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = ROOM_SKY_SHADER
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	env.sky = sky
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.1
	env.tonemap_white = 8.0
	if "tonemap_agx_contrast" in env:
		env.set("tonemap_agx_contrast", 1.3)
	env.glow_enabled = true
	env.glow_normalized = false
	env.glow_intensity = GLOW_INTENSITY
	env.glow_strength = 1.0
	env.glow_bloom = 0.0
	env.glow_hdr_threshold = 1.0
	env.glow_hdr_luminance_cap = 6.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.set_glow_level(0, 0.0)
	env.set_glow_level(1, 1.0)
	env.set_glow_level(2, 1.0)
	env.set_glow_level(3, 0.7)
	env.set_glow_level(4, 0.35)
	env.ssao_enabled = true
	env.ssao_radius = 0.6
	env.ssao_intensity = SSAO_INTENSITY
	env.ssao_power = 1.6
	env.ssao_detail = 0.7
	env.ssao_horizon = 0.06
	env.ssao_sharpness = 0.98
	env.ssao_light_affect = 0.1
	# Depth fog: the far end of the table fades into the dark room.
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color("100d16")
	env.fog_density = 0.018
	env.fog_aerial_perspective = 0.25
	env.fog_sky_affect = 0.0
	# A little haze in the lamp beam (Graphics keeps it for High and up).
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = FOG_DENSITY
	env.volumetric_fog_albedo = Color(0.8, 0.82, 0.95)
	env.volumetric_fog_anisotropy = 0.6
	env.volumetric_fog_length = 40.0
	env.volumetric_fog_ambient_inject = 0.02
	env.volumetric_fog_sky_affect = 0.0
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.06
	env.adjustment_saturation = 1.06
	env.adjustment_color_correction = _grade_lut()
	world_env.environment = env
	if not forced_tier.is_empty():
		world_env.set_meta(&"gfx_ignore", true)
	add_child(world_env)


## The art-direction grade: blacks lifted to navy/violet, warm highlights.
func _grade_lut() -> GradientTexture1D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.18, 0.5, 1.0])
	g.colors = PackedColorArray([Color(0.018, 0.012, 0.045), Color(0.16, 0.15, 0.2), Color(0.5, 0.49, 0.5), Color(1.0, 0.97, 0.92)])
	var tex := GradientTexture1D.new()
	tex.gradient = g
	tex.width = 256
	return tex


func _build_lights() -> void:
	key_light = DirectionalLight3D.new()
	key_light.name = "KeyLight"
	key_light.light_color = Color(1.0, 0.84, 0.66)
	key_light.light_energy = 1.45
	key_light.shadow_enabled = true
	key_light.light_angular_distance = 2.4
	key_light.shadow_blur = 1.4
	key_light.shadow_bias = 0.03
	key_light.shadow_normal_bias = 1.2
	key_light.directional_shadow_max_distance = 26.0
	key_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	key_light.shadow_opacity = 0.9
	key_light.rotation = Vector3(deg_to_rad(-54.0), deg_to_rad(-36.0), 0.0)
	add_child(key_light)
	fill_light = DirectionalLight3D.new()
	fill_light.name = "FillLight"
	fill_light.light_color = Color(0.58, 0.68, 1.0)
	fill_light.light_energy = 0.28
	fill_light.shadow_enabled = false
	fill_light.light_specular = 0.3
	fill_light.rotation = Vector3(deg_to_rad(-35.0), deg_to_rad(50.0), 0.0)
	add_child(fill_light)
	rim_light = DirectionalLight3D.new()
	rim_light.name = "RimLight"
	rim_light.light_color = Color(0.7, 0.78, 1.0)
	rim_light.light_energy = 0.75
	rim_light.light_specular = 1.4
	rim_light.shadow_enabled = false
	rim_light.light_cull_mask = 0xFFFFF & ~DiceBoard.SCENERY_LAYER   # dice and the tray, not the table (no glare)
	rim_light.rotation = Vector3(deg_to_rad(-18.0), deg_to_rad(172.0), 0.0)
	add_child(rim_light)
	lamp = SpotLight3D.new()
	lamp.name = "Lamp"
	lamp.light_color = Color(1.0, 0.76, 0.5)
	lamp.light_energy = 7.0
	lamp.spot_range = 15.0
	lamp.spot_angle = 36.0
	lamp.spot_angle_attenuation = 2.4
	lamp.shadow_enabled = false
	lamp.light_volumetric_fog_energy = 1.6
	lamp.position = Vector3(-1.6, 8.0, 0.8)
	add_child(lamp)
	lamp.look_at(Vector3(0.3, 0, 0.1), Vector3.FORWARD)


## Local reflections of the tray, the candles and the table, captured once.
func _build_probe() -> void:
	probe = ReflectionProbe.new()
	probe.name = "Reflections"
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	probe.box_projection = true
	probe.size = Vector3(18.0, 7.0, 16.0)
	probe.position = Vector3(0.0, 1.2, -1.0)
	probe.origin_offset = Vector3(0.0, 0.4, 1.0)
	probe.max_distance = 40.0
	probe.intensity = 1.0
	probe.ambient_mode = ReflectionProbe.AMBIENT_DISABLED
	probe.cull_mask = DiceBoard.SCENERY_LAYER   # the board and room, never the dice (they move)
	add_child(probe)
