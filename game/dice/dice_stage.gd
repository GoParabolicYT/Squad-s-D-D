class_name DiceStage
extends Node3D
## A lit dice tray, ready to look at: the Lantern look (docs/ART_DIRECTION.md) with a warm lamp key light, a
## cool rim, soft shadows that go navy rather than black, AgX tonemapping and controlled glow so glowing numbers
## bloom. Used by the dice demo, the Dice Workshop preview and the gallery renders.

var tray: DiceTray
var camera: Camera3D
var env: Environment
var key_light: DirectionalLight3D
var lamp: SpotLight3D
var orbit_speed := 0.0      # radians per second (Workshop turntable)
var _orbit_angle := 0.0
var _view := "tray"
var _rig_target := Vector3.ZERO
var _rig_distance := 7.6
var _rig_pitch := deg_to_rad(48.0)


func _ready() -> void:
	tray = DiceTray.new()
	tray.name = "DiceTray"
	add_child(tray)
	var we := WorldEnvironment.new()
	env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("0c0a10")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.36, 0.4, 0.6)
	env.ambient_light_energy = 0.42
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_white = 7.0
	env.tonemap_exposure = 1.05
	env.glow_enabled = true
	env.glow_intensity = 0.7
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.1
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.set_glow_level(0, 0.0)
	env.set_glow_level(1, 1.0)
	env.set_glow_level(2, 1.0)
	env.set_glow_level(3, 0.6)
	env.set_glow_level(4, 0.3)
	env.ssao_enabled = true
	env.ssao_radius = 0.5
	env.ssao_intensity = 1.6
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.06
	env.adjustment_contrast = 1.04
	we.environment = env
	add_child(we)
	key_light = DirectionalLight3D.new()
	key_light.name = "KeyLight"
	key_light.light_color = Color(1.0, 0.83, 0.64)
	key_light.light_energy = 1.7
	key_light.shadow_enabled = true
	key_light.light_angular_distance = 2.5
	key_light.shadow_blur = 1.4
	key_light.directional_shadow_max_distance = 22.0
	key_light.shadow_opacity = 0.92
	key_light.rotation = Vector3(deg_to_rad(-58.0), deg_to_rad(-38.0), 0.0)
	add_child(key_light)
	var rim := DirectionalLight3D.new()
	rim.name = "RimLight"
	rim.light_color = Color(0.55, 0.66, 1.0)
	rim.light_energy = 0.55
	rim.shadow_enabled = false
	rim.rotation = Vector3(deg_to_rad(-22.0), deg_to_rad(160.0), 0.0)
	add_child(rim)
	lamp = SpotLight3D.new()
	lamp.name = "Lamp"
	lamp.light_color = Color(1.0, 0.78, 0.52)
	lamp.light_energy = 9.0
	lamp.spot_range = 14.0
	lamp.spot_angle = 34.0
	lamp.spot_angle_attenuation = 1.6
	lamp.shadow_enabled = false
	lamp.position = Vector3(-1.2, 7.5, 1.6)
	lamp.look_at_from_position(lamp.position, Vector3(0.2, 0, 0), Vector3.FORWARD)
	add_child(lamp)
	camera = Camera3D.new()
	camera.name = "Camera"
	camera.fov = 36.0
	var attrs := CameraAttributesPractical.new()
	attrs.dof_blur_far_enabled = true
	attrs.dof_blur_far_distance = 11.0
	attrs.dof_blur_far_transition = 6.0
	attrs.dof_blur_amount = 0.06
	camera.attributes = attrs
	add_child(camera)
	camera.current = true
	frame_tray()


func _process(delta: float) -> void:
	if orbit_speed != 0.0:
		_orbit_angle += orbit_speed * delta
		_place_camera()


## The whole tray from the front, a little above.
func frame_tray() -> void:
	_view = "tray"
	_rig_target = Vector3(0, 0, 0.25)
	_rig_distance = 8.2
	_rig_pitch = deg_to_rad(50.0)
	_place_camera()


## Close on the dice in the middle of the tray (displays and the gallery).
func frame_closeup(distance: float = 4.4, pitch_deg: float = 34.0) -> void:
	_view = "closeup"
	_rig_target = Vector3(0, 0.18, 0.1)
	_rig_distance = distance
	_rig_pitch = deg_to_rad(pitch_deg)
	_place_camera()


## Close on one point (a crit die, a single die in the Workshop).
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
	var attrs := camera.attributes as CameraAttributesPractical
	if attrs != null:
		attrs.dof_blur_far_distance = _rig_distance + 3.0
