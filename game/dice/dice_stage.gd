class_name DiceStage
extends Node3D
## A lit dice tray, ready to look at, in the Lantern look (docs/ART_DIRECTION.md, docs/data/art_direction.json):
## a warm lantern key with soft shadows, a cool soft fill, a cool rim so dice edges glint, a lamp beam with a little
## haze, a dark room whose lamp-lit ceiling and far glows give brass, varnish and dice something to reflect, AgX
## tonemapping with blacks lifted to navy, controlled glow so the DM's fire numbers bloom, and a far depth of field
## that keeps the tray crisp while the candles behind it melt into bokeh.
##
## Every lighting value is data: game/dice/data/dice_board.json "lighting" (LOCKED to the owner's chosen reference
## shot; see the note there) and "tiers" (what each quality tier switches). Nothing here is tuned by hand.
##
## Quality follows the Graphics autoload (it also scales the environment and turns depth of field off where its
## settings say so). `forced_tier` pins a tier instead, for renders and tests. Used by the dice demo, the Dice
## Workshop preview (inside its own SubViewport) and the gallery renders.

const TIERS: Array[String] = ["low", "medium", "high", "ultra"]
const ROOM_SKY_SHADER := preload("res://game/dice/shaders/board_room_sky.gdshader")
const VIGNETTE_SHADER := preload("res://game/dice/shaders/board_vignette.gdshader")

var tray: DiceTray
var camera: Camera3D
var env: Environment
var world_env: WorldEnvironment
var key_light: DirectionalLight3D
var fill_light: DirectionalLight3D
var rim_light: DirectionalLight3D
var lamp: SpotLight3D
var probe: ReflectionProbe   # local reflections for brass, varnish and dice (Medium and up)
var attributes: CameraAttributesPractical
var vignette: ColorRect      # a soft darkening toward the corners, in display space (Field Manual O09)
var lighting: Dictionary = {}   # dice_board.json "lighting"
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
	if tray.board != null:
		lighting = tray.board.config.get("lighting", {})
	_build_environment()
	_build_lights()
	_build_probe()
	_build_vignette()
	var cam := _section("camera")
	camera = Camera3D.new()
	camera.name = "Camera"
	camera.fov = _f(cam, "fov", 36.0)
	camera.near = _f(cam, "near", 0.05)
	camera.far = _f(cam, "far", 80.0)
	attributes = CameraAttributesPractical.new()
	attributes.dof_blur_far_enabled = true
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
	key_light.shadow_blur = float(t.get("key_shadow_blur", 1.0))
	# Contact-hardening (PCSS) shadows: part of the reference look on High and Ultra, and its most costly part.
	key_light.light_angular_distance = float(t.get("key_angular", 0.0))
	var haze := bool(t.get("haze", false))
	lamp.light_volumetric_fog_energy = _f(_section("lamp"), "volumetric_fog_energy", 1.0) if haze else 0.0
	probe.visible = bool(t.get("reflection_probe", false))
	# What this scene asks for; Graphics then scales it for its settings.
	_apply_env_wishes()
	# Contact shadows under the dice (O18), warm bounce from the wood and the room (A016), the dice mirrored in
	# the varnished rim (O22; the probe, O21, covers what the screen can't see).
	env.ssao_enabled = bool(t.get("ssao", true))
	env.ssil_enabled = bool(t.get("ssil", false))
	env.ssr_enabled = bool(t.get("ssr", false))
	env.volumetric_fog_enabled = haze
	if vignette != null:
		vignette.visible = bool(t.get("vignette", true))
	var dof := bool(t.get("dof", true))
	var gfx := _graphics()
	if forced_tier.is_empty() and gfx != null:
		if gfx.has_method("apply_to_environment"):
			gfx.call("apply_to_environment", env, true)
		if gfx.has_method("feature"):
			dof = dof and bool(gfx.call("feature", "dof"))
	attributes.dof_blur_far_enabled = dof
	attributes.dof_blur_amount = float(t.get("dof_amount", 0.1))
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
	var cam := _section("camera")
	var far_edge := Vector3(0, 0, -2.6)
	if tray != null:
		far_edge = Vector3(0, 0.3, -tray.tray_size().y * 0.5 - 0.4)
	var focus := maxf(camera.global_position.distance_to(far_edge), _rig_distance)
	attributes.dof_blur_far_distance = focus + _f(cam, "focus_offset", 0.3)
	attributes.dof_blur_far_transition = _f(cam, "transition_base", 1.0) + _rig_distance * _f(cam, "transition_per_distance", 0.1)


func _graphics() -> Node:
	return get_node_or_null("/root/Graphics")


# ------------------------------------------------------------------------------------------------ data helpers

func _section(key: String) -> Dictionary:
	var d: Variant = lighting.get(key, {})
	if d is Dictionary:
		return d
	return {}


static func _f(d: Dictionary, key: String, fallback: float) -> float:
	return float(d.get(key, fallback))


## A colour from data: "#rrggbb" or [r, g, b(, a)].
static func _col(v: Variant, fallback: Color) -> Color:
	if v is String and Color.html_is_valid(String(v)):
		return Color.html(String(v))
	if v is Array and (v as Array).size() >= 3:
		var a: Array = v
		return Color(float(a[0]), float(a[1]), float(a[2]), float(a[3]) if a.size() > 3 else 1.0)
	return fallback


static func _vec3(v: Variant, fallback: Vector3) -> Vector3:
	if v is Array and (v as Array).size() >= 3:
		var a: Array = v
		return Vector3(float(a[0]), float(a[1]), float(a[2]))
	return fallback


static func _vec2(v: Variant, fallback: Vector2) -> Vector2:
	if v is Array and (v as Array).size() >= 2:
		var a: Array = v
		return Vector2(float(a[0]), float(a[1]))
	return fallback


# ------------------------------------------------------------------------------------------------ building

func _build_environment() -> void:
	var e := _section("environment")
	world_env = WorldEnvironment.new()
	world_env.name = "Environment"
	env = Environment.new()
	# The room: dark walls with far glows (only ever seen out of focus), a lamp-lit ceiling for reflections.
	env.background_mode = Environment.BG_SKY
	env.sky = _build_sky(int(e.get("sky_radiance_size", 128)))
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = _col(e.get("ambient_color"), Color(0.3, 0.3, 0.4))
	env.ambient_light_energy = _f(e, "ambient_energy", 0.4)
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = _f(e, "exposure", 1.0)
	env.tonemap_white = _f(e, "white", 8.0)
	if "tonemap_agx_contrast" in env:
		env.set("tonemap_agx_contrast", _f(e, "agx_contrast", 1.0))
	var glow: Dictionary = e.get("glow", {})
	env.glow_normalized = false
	env.glow_strength = _f(glow, "strength", 1.0)
	env.glow_hdr_threshold = _f(glow, "hdr_threshold", 1.0)
	env.glow_hdr_luminance_cap = _f(glow, "hdr_luminance_cap", 6.0)
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT if String(glow.get("blend", "softlight")) == "softlight" else Environment.GLOW_BLEND_MODE_ADDITIVE
	var levels: Array = glow.get("levels", [])
	for i in range(levels.size()):
		env.set_glow_level(i, float(levels[i]))
	var ssao: Dictionary = e.get("ssao", {})
	env.ssao_radius = _f(ssao, "radius", 1.0)
	env.ssao_power = _f(ssao, "power", 1.5)
	env.ssao_detail = _f(ssao, "detail", 0.5)
	env.ssao_horizon = _f(ssao, "horizon", 0.06)
	env.ssao_sharpness = _f(ssao, "sharpness", 0.98)
	env.ssao_light_affect = _f(ssao, "light_affect", 0.0)
	var ssil: Dictionary = e.get("ssil_settings", {})
	env.ssil_radius = _f(ssil, "radius", 5.0)
	env.ssil_intensity = _f(ssil, "intensity", 1.0)
	env.ssil_sharpness = _f(ssil, "sharpness", 0.98)
	env.ssil_normal_rejection = _f(ssil, "normal_rejection", 1.0)
	var ssr: Dictionary = e.get("ssr_settings", {})
	env.ssr_max_steps = int(ssr.get("max_steps", 64))
	env.ssr_fade_in = _f(ssr, "fade_in", 0.15)
	env.ssr_fade_out = _f(ssr, "fade_out", 2.0)
	env.ssr_depth_tolerance = _f(ssr, "depth_tolerance", 0.2)
	# Depth fog: the far end of the table fades into the dark room.
	var fog: Dictionary = e.get("fog", {})
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = _col(fog.get("color"), Color(0.06, 0.05, 0.09))
	env.fog_density = _f(fog, "density", 0.01)
	env.fog_aerial_perspective = _f(fog, "aerial_perspective", 0.0)
	env.fog_sky_affect = _f(fog, "sky_affect", 0.0)
	# A little haze in the lamp beam (tiers say where).
	var vol: Dictionary = e.get("volumetric_fog", {})
	env.volumetric_fog_albedo = _col(vol.get("albedo"), Color(0.8, 0.8, 0.9))
	env.volumetric_fog_anisotropy = _f(vol, "anisotropy", 0.5)
	env.volumetric_fog_length = _f(vol, "length", 40.0)
	env.volumetric_fog_ambient_inject = _f(vol, "ambient_inject", 0.0)
	env.volumetric_fog_sky_affect = _f(vol, "sky_affect", 0.0)
	var adj: Dictionary = e.get("adjustments", {})
	env.adjustment_contrast = _f(adj, "contrast", 1.0)
	env.adjustment_saturation = _f(adj, "saturation", 1.0)
	env.adjustment_color_correction = _grade_lut(adj.get("lut", []))
	_apply_env_wishes()
	env.ssao_enabled = true
	env.volumetric_fog_enabled = true
	world_env.environment = env
	if not forced_tier.is_empty():
		world_env.set_meta(&"gfx_ignore", true)
	add_child(world_env)


## The values Graphics scales: set again before each re-record, so its scaling never compounds.
func _apply_env_wishes() -> void:
	var e := _section("environment")
	var glow: Dictionary = e.get("glow", {})
	env.glow_enabled = true
	env.glow_intensity = _f(glow, "intensity", 0.75)
	env.glow_bloom = _f(glow, "bloom", 0.0)
	env.ssao_intensity = _f(e.get("ssao", {}), "intensity", 2.0)
	env.volumetric_fog_density = _f(e.get("volumetric_fog", {}), "density", 0.01)
	env.ssr_enabled = bool(e.get("ssr", false))
	env.ssil_enabled = bool(e.get("ssil", false))
	env.sdfgi_enabled = bool(e.get("sdfgi", false))
	env.adjustment_enabled = true


func _build_sky(radiance: int) -> Sky:
	var s := _section("sky")
	var mat := ShaderMaterial.new()
	mat.shader = ROOM_SKY_SHADER
	for key: String in ["walls", "ceiling", "lamp", "candle", "window"]:
		if s.has(key):
			mat.set_shader_parameter(key, _col(s[key], Color.BLACK))
	if s.has("floor"):
		mat.set_shader_parameter("floor_col", _col(s["floor"], Color.BLACK))
	for key: String in ["lamp_energy", "lamp_size", "candle_energy", "window_energy", "window_soft"]:
		if s.has(key):
			mat.set_shader_parameter(key, float(s[key]))
	for key: String in ["ceiling_band", "floor_band", "lamp_halo"]:
		if s.has(key):
			mat.set_shader_parameter(key, _vec2(s[key], Vector2.ZERO))
	if s.has("lamp_dir"):
		mat.set_shader_parameter("lamp_dir", _vec3(s["lamp_dir"], Vector3.UP))
	var wr: Array = s.get("window_rect", [])
	if wr.size() == 4:
		mat.set_shader_parameter("window_rect", Vector4(float(wr[0]), float(wr[1]), float(wr[2]), float(wr[3])))
	# Four far glows: [x, y, z, size, weight] each (plain uniforms: no array conversions).
	var glows: Array = s.get("glows", [])
	var weights := Vector4.ZERO
	for i in range(mini(glows.size(), 4)):
		var g: Array = glows[i]
		mat.set_shader_parameter("glow_%d" % i, Vector4(float(g[0]), float(g[1]), float(g[2]), float(g[3])))
		weights[i] = float(g[4])
	if not glows.is_empty():
		mat.set_shader_parameter("glow_weights", weights)
	var sky := Sky.new()
	sky.sky_material = mat
	if radiance >= 256:
		sky.radiance_size = Sky.RADIANCE_SIZE_256
	elif radiance <= 64:
		sky.radiance_size = Sky.RADIANCE_SIZE_64
	else:
		sky.radiance_size = Sky.RADIANCE_SIZE_128
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	return sky


## The art-direction grade: blacks lifted to navy/violet, warm highlights. `points`: [[offset, [r, g, b]], ...].
func _grade_lut(points: Array) -> GradientTexture1D:
	var g := Gradient.new()
	if points.size() >= 2:
		var offsets := PackedFloat32Array()
		var colors := PackedColorArray()
		for p: Array in points:
			offsets.append(float(p[0]))
			colors.append(_col(p[1], Color.WHITE))
		g.offsets = offsets
		g.colors = colors
	var tex := GradientTexture1D.new()
	tex.gradient = g
	tex.width = 256
	return tex


func _directional(node_name: String, d: Dictionary) -> DirectionalLight3D:
	var l := DirectionalLight3D.new()
	l.name = node_name
	l.light_color = _col(d.get("color"), Color.WHITE)
	l.light_energy = _f(d, "energy", 1.0)
	l.light_specular = _f(d, "specular", 0.5)
	l.rotation = Vector3(deg_to_rad(_f(d, "pitch", -45.0)), deg_to_rad(_f(d, "yaw", 0.0)), 0.0)
	l.shadow_enabled = false
	return l


func _build_lights() -> void:
	var k := _section("key")
	key_light = _directional("KeyLight", k)
	key_light.shadow_enabled = true
	key_light.shadow_bias = _f(k, "shadow_bias", 0.03)
	key_light.shadow_normal_bias = _f(k, "shadow_normal_bias", 1.0)
	key_light.directional_shadow_max_distance = _f(k, "shadow_max_distance", 26.0)
	key_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	key_light.shadow_opacity = _f(k, "shadow_opacity", 1.0)
	add_child(key_light)
	fill_light = _directional("FillLight", _section("fill"))
	add_child(fill_light)
	rim_light = _directional("RimLight", _section("rim"))
	rim_light.light_cull_mask = 0xFFFFF & ~DiceBoard.SCENERY_LAYER   # dice and the tray, not the table (no glare)
	add_child(rim_light)
	var s := _section("lamp")
	lamp = SpotLight3D.new()
	lamp.name = "Lamp"
	lamp.light_color = _col(s.get("color"), Color.WHITE)
	lamp.light_energy = _f(s, "energy", 5.0)
	lamp.spot_range = _f(s, "range", 15.0)
	lamp.spot_angle = _f(s, "angle", 35.0)
	lamp.spot_angle_attenuation = _f(s, "attenuation", 1.0)
	lamp.shadow_enabled = false
	lamp.light_volumetric_fog_energy = _f(s, "volumetric_fog_energy", 1.0)
	lamp.position = _vec3(s.get("position"), Vector3(0, 8, 0))
	add_child(lamp)
	lamp.look_at(_vec3(s.get("aim"), Vector3.ZERO), Vector3.FORWARD)


## A gentle vignette over this stage's view (its own CanvasLayer, so it frames whichever viewport the stage is in).
func _build_vignette() -> void:
	var v := _section("environment").get("vignette", {}) as Dictionary
	if v == null or float(v.get("strength", 0.0)) <= 0.0:
		return
	var layer := CanvasLayer.new()
	layer.name = "Vignette"
	layer.layer = -1   # under any UI the scene adds
	vignette = ColorRect.new()
	vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = VIGNETTE_SHADER
	mat.set_shader_parameter("strength", float(v.get("strength", 0.3)))
	mat.set_shader_parameter("inner", float(v.get("inner", 0.4)))
	mat.set_shader_parameter("outer", float(v.get("outer", 0.95)))
	mat.set_shader_parameter("tint", _col(v.get("tint"), Color(0.02, 0.012, 0.04)))
	vignette.material = mat
	layer.add_child(vignette)
	add_child(layer)


## Local reflections of the tray, the candles and the table, captured once.
func _build_probe() -> void:
	var p := _section("probe")
	probe = ReflectionProbe.new()
	probe.name = "Reflections"
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	probe.box_projection = true
	probe.size = _vec3(p.get("size"), Vector3(18, 7, 16))
	probe.position = _vec3(p.get("position"), Vector3.ZERO)
	probe.origin_offset = _vec3(p.get("origin_offset"), Vector3.ZERO)
	probe.max_distance = _f(p, "max_distance", 40.0)
	probe.intensity = _f(p, "intensity", 1.0)
	probe.ambient_mode = ReflectionProbe.AMBIENT_DISABLED
	probe.cull_mask = DiceBoard.SCENERY_LAYER   # the board and room, never the dice (they move)
	add_child(probe)
