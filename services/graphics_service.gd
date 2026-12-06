class_name GraphicsService
extends Node
## Autoload `Graphics`: the single source of truth for how Lantern draws. It reads the Graphics settings
## (SettingsSchema, section "Graphics"), works out the numbers with GraphicsProfile, and applies them to
## the window, the main viewport, the renderer, and every 3D scene that appears.
##
## Scenes don't hard-code quality tiers. Build an Environment with the location's own look (its "identity"
## values) and Graphics scales it: post-processing High keeps everything the scene asked for, Low dials it
## back, Off removes it. Nodes are picked up automatically when they enter the tree:
##   WorldEnvironment (environment + camera attributes), Camera3D (attributes), DirectionalLight3D
##   (shadow distance), GPUParticles2D/3D (amount), SubViewport (AA, upscaling, LOD, textures), and lights:
##   every OmniLight3D reaching past HAZE_MIN_RANGE gets heat haze over it (ui/theme/fx/light_haze.gdshader).
##   On a light, meta "no_haze" = true opts out, "haze" = true opts in (spotlights, candles) and "haze_size"
##   sets the haze's size in metres.
## Distortion and god rays reach shaders as the global uniforms lantern_distortion and lantern_god_rays
## (project.godot [shader_globals]); distortion is 0 while Reduce motion is on.
## Set metadata "gfx_ignore" = true on a node to opt out. A scene that rebuilds its Environment in code
## after entering the tree calls `Graphics.apply_to_environment(env, true)` to record the new identity.
##
## It also owns the frame cap (display/max_fps: 60, 120, the monitor's rate, kept right when the window
## moves to another screen, or unlocked), and watches the live table: under 30 fps for 10 s in a row, it
## offers once per run to lower the graphics one tier (GraphicsTiers). It never lowers anything by itself;
## the owner's defaults (FSR 2.2 Quality, everything on High) stand until the player chooses.
##
## API for scenes:
##   changed                         signal, after any graphics setting changes and has been applied
##   profile() -> Dictionary         every current number (see GraphicsProfile.compute)
##   feature(name) -> Variant        one of them: "ssao", "volumetric_fog", "dof", "particles", "tier", ...
##   tier() -> String                "low" | "medium" | "high" | "ultra" (docs/ART_DIRECTION.md section 4)
##   apply_to_environment(env, rebase := false)
##   apply_to_camera_attributes(attributes, rebase := false)
##   apply_to_viewport(viewport)
##   apply_to_tree(root)             re-applies to everything under `root`

signal changed

const KEYS := ["display/window_mode", "display/resolution", "graphics/upscaler", "graphics/msaa", "graphics/post", "graphics/quality"]
const BASE_META := &"_lantern_gfx_base"
const IGNORE_META := &"gfx_ignore"
const TRACK_GROUP := &"lantern_gfx"
const HAZE_SHADER := preload("res://ui/theme/fx/light_haze.gdshader")
const HAZE_MIN_RANGE := 2.0  # metres: smaller lights (candles) stay still unless they ask for haze
const NO_HAZE_META := &"no_haze"
const HAZE_META := &"haze"
const HAZE_SIZE_META := &"haze_size"
const HAZED_META := &"_lantern_hazed"
const SUN_BASE_META := &"_lantern_gfx_sun"    # the sun's own [shadow mode, split 1, blend splits]
const LAMP_BASE_META := &"_lantern_gfx_lamp"  # a lamp's own [fade on, begin, shadow, length, omni shadow mode]
const SUN_NEAR_SPLIT := 0.3                   # two cascades: the near one covers 30 % of the reach (Godot: 10 %)
const LAMP_SHADOW_M := 70.0                   # High: lamp shadows fade from 70 m (the table sun's reach)
const LAMP_SHADOW_FADE_LENGTH := 10.0
const LAMP_NEVER_FADE_M := 1.0e6              # lamps that don't fade themselves keep their light at any distance
## On a SubViewport: render this much finer per axis, up to native (CinematicView gives a 2:1 band's saved
## pixels back this way: 16:9 with FSR Quality renders at 0.707 instead of 0.667).
const RENDER_GAIN_META := &"render_gain"

## The slow-table offer: under SLOW_FPS for SLOW_SECONDS in a row at the live table.
const SLOW_FPS := 30.0
const SLOW_SECONDS := 10
const TABLE_SCREENS: Array[StringName] = [&"table", &"tabletop", &"combat", &"overland"]

var apply_to_engine := true  # tests switch this off so they don't resize windows

var _profile: Dictionary = {}
var _headless := false
var _haze_material: ShaderMaterial
var _watch: Timer
var _screen := -1         # the screen the window was on at the last check (for the monitor-rate cap)
var _slow_seconds := 0
var _offered := false     # the slow-table offer comes once per run


func _ready() -> void:
	_headless = DisplayServer.get_name() == "headless"
	Settings.changed.connect(_on_setting_changed)
	get_tree().node_added.connect(_on_node_added)
	get_tree().root.size_changed.connect(_on_window_resized)
	_recompute()
	if apply_to_engine:
		_apply_window()
		_apply_global()
		apply_to_viewport(get_tree().root)
		_apply_fps()
		if not _headless:
			_watch = Timer.new()
			_watch.wait_time = 1.0
			_watch.timeout.connect(_on_watch)
			add_child(_watch)
			_watch.start()


# ------------------------------------------------------------------------------------------------ reading

func profile() -> Dictionary:
	return _profile


func feature(name: String) -> Variant:
	return _profile.get(name)


func tier() -> String:
	return String(_profile.get("tier", "ultra"))


## The monitor the window is on, in pixels.
func monitor_size() -> Vector2i:
	if _headless:
		return GraphicsProfile.RESOLUTIONS["1080p"]
	return DisplayServer.screen_get_size(DisplayServer.window_get_current_screen())


## What a choice would give, without applying it (the Settings screen previews with this).
func preview(overrides: Dictionary) -> Dictionary:
	return GraphicsProfile.compute(_values().merged(overrides, true), _expected_view(overrides), monitor_size())


# ------------------------------------------------------------------------------------------------ applying

## Scales an Environment to the current post-processing and base quality. The first time it sees an
## Environment it records the scene's own values as its identity; `rebase` records them again.
func apply_to_environment(env: Environment, rebase: bool = false) -> void:
	if env == null:
		return
	if rebase or not env.has_meta(BASE_META):
		env.set_meta(BASE_META, {
			"ssao_enabled": env.ssao_enabled, "ssao_intensity": env.ssao_intensity,
			"ssil_enabled": env.ssil_enabled, "sdfgi_enabled": env.sdfgi_enabled, "ssr_enabled": env.ssr_enabled,
			"glow_enabled": env.glow_enabled, "glow_intensity": env.glow_intensity, "glow_bloom": env.glow_bloom,
			"volumetric_fog_enabled": env.volumetric_fog_enabled, "volumetric_fog_density": env.volumetric_fog_density,
			"adjustment_enabled": env.adjustment_enabled,
		})
	var b: Dictionary = env.get_meta(BASE_META)
	var p := _profile
	env.ssao_enabled = bool(b["ssao_enabled"]) and bool(p["ssao"])
	env.ssao_intensity = float(b["ssao_intensity"]) * maxf(float(p["ssao_scale"]), 0.01)
	env.ssil_enabled = bool(b["ssil_enabled"]) and bool(p["ssil"])
	env.ssr_enabled = bool(b["ssr_enabled"]) and bool(p["ssr"])
	env.sdfgi_enabled = bool(b["sdfgi_enabled"]) and bool(p["sdfgi"]) and String(p["post"]) != "off"
	env.glow_enabled = bool(b["glow_enabled"]) and bool(p["glow"])
	env.glow_intensity = float(b["glow_intensity"]) * maxf(float(p["glow_scale"]), 0.01)
	env.glow_bloom = float(b["glow_bloom"]) * float(p["glow_scale"])
	env.volumetric_fog_enabled = bool(b["volumetric_fog_enabled"]) and bool(p["volumetric_fog"])
	env.volumetric_fog_density = float(b["volumetric_fog_density"]) * maxf(float(p["fog_scale"]), 0.01)
	env.adjustment_enabled = bool(b["adjustment_enabled"]) and bool(p["adjustments"])


## Depth of field follows post-processing (it is a lens effect). Scenes own their focus and change it per
## shot, so Graphics never records a snapshot: when DOF isn't allowed it switches the blur off and keeps
## what the scene wanted, and puts that back when DOF is allowed again. A scene that sets DOF while it's
## off should check `Graphics.feature("dof")` first. Photo and cinematic cameras that must keep bokeh
## set "gfx_ignore" on their attributes. (`rebase` is accepted for symmetry and has nothing to do here.)
func apply_to_camera_attributes(attributes: CameraAttributes, _rebase: bool = false) -> void:
	var practical := attributes as CameraAttributesPractical
	if practical == null or practical.has_meta(IGNORE_META):
		return
	if bool(_profile["dof"]):
		if practical.has_meta(BASE_META):
			var wanted: Dictionary = practical.get_meta(BASE_META)
			practical.dof_blur_far_enabled = bool(wanted["far"])
			practical.dof_blur_near_enabled = bool(wanted["near"])
			practical.remove_meta(BASE_META)
		return
	if not practical.has_meta(BASE_META):
		practical.set_meta(BASE_META, {"far": practical.dof_blur_far_enabled, "near": practical.dof_blur_near_enabled})
	practical.dof_blur_far_enabled = false
	practical.dof_blur_near_enabled = false


## Anti-aliasing, upscaling, LOD and texture sharpness for a viewport.
func apply_to_viewport(vp: Viewport) -> void:
	if vp == null or vp.has_meta(IGNORE_META):
		return
	set_up_viewport(vp, _profile)


## Applies profile `p` (GraphicsProfile.compute) to a viewport. Every viewport gets the main window's 3D
## render scale, the chosen resolution and then the upscaler: the table, the menus' scene and the dice tray
## all draw their 3D in SubViewports, so a scale that only reached the window left Resolution doing nothing
## on screen (1080p on a 4K monitor still drew the table at 4K). A texture baker that must keep its own
## pixel size sets meta "gfx_ignore".
static func set_up_viewport(vp: Viewport, p: Dictionary) -> void:
	var scale := float(p["render_scale"])
	if scale < 1.0 and vp.has_meta(RENDER_GAIN_META):
		scale = minf(1.0, scale * float(vp.get_meta(RENDER_GAIN_META)))
	if bool(p["fsr"]):
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
		vp.use_taa = false  # FSR 2 is its own temporal anti-aliasing
		vp.msaa_3d = Viewport.MSAA_DISABLED
	else:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		vp.msaa_3d = Viewport.MSAA_8X if int(p["msaa"]) == 8 else Viewport.MSAA_4X
	vp.scaling_3d_scale = scale
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	vp.use_debanding = true
	vp.mesh_lod_threshold = float(p["lod_threshold"])
	vp.texture_mipmap_bias = float(p["mip_bias"])
	vp.anisotropic_filtering_level = int(p["anisotropy"]) as Viewport.AnisotropicFiltering
	vp.positional_shadow_atlas_size = int(p["positional_atlas"])


func apply_to_tree(root: Node) -> void:
	_visit(root)
	for child in root.get_children():
		apply_to_tree(child)


# ------------------------------------------------------------------------------------------------ internals

func _values() -> Dictionary:
	var v := {}
	for key: String in KEYS:
		v[key] = Settings.get_value(key)
	return v


func _recompute() -> void:
	_profile = GraphicsProfile.compute(_values(), _view_size(), monitor_size())


func _view_size() -> Vector2i:
	if _headless or not is_inside_tree():
		return monitor_size()
	return get_tree().root.size


## The 3D view size a choice will produce once the window has changed to it.
func _expected_view(overrides: Dictionary) -> Vector2i:
	var mode := String(overrides.get("display/window_mode", Settings.get_value("display/window_mode")))
	if mode != "windowed":
		return monitor_size()
	var res := String(overrides.get("display/resolution", Settings.get_value("display/resolution")))
	var want := GraphicsProfile.target_resolution(res, monitor_size())
	return Vector2i(mini(want.x, monitor_size().x), mini(want.y, monitor_size().y))


func _on_setting_changed(key: String, _value: Variant) -> void:
	if key == "access/reduce_motion" and apply_to_engine:
		_set_globals()
	if key == "display/max_fps" and apply_to_engine:
		_apply_fps()
	if not KEYS.has(key):
		return
	_recompute()
	if apply_to_engine:
		if key == "display/window_mode" or key == "display/resolution":
			_apply_window()
		_apply_global()
		apply_to_viewport(get_tree().root)
		for node in get_tree().get_nodes_in_group(TRACK_GROUP):
			_visit(node)
	changed.emit()


func _on_window_resized() -> void:
	_recompute()
	if apply_to_engine:
		apply_to_viewport(get_tree().root)


func _apply_window() -> void:
	if _headless:
		return
	var mode := String(_profile["window_mode"])
	var want: DisplayServer.WindowMode
	match mode:
		"exclusive":
			want = DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
		"borderless":
			want = DisplayServer.WINDOW_MODE_FULLSCREEN
		_:
			want = DisplayServer.WINDOW_MODE_MAXIMIZED if String(_profile["resolution"]) == "auto" else DisplayServer.WINDOW_MODE_WINDOWED
	if DisplayServer.window_get_mode() != want:
		DisplayServer.window_set_mode(want)
	if want == DisplayServer.WINDOW_MODE_WINDOWED:
		# The largest window of that size that fits, centred on the screen it's on.
		var screen := DisplayServer.window_get_current_screen()
		var usable := DisplayServer.screen_get_usable_rect(screen)
		var target: Vector2i = _profile["target"]
		var size := Vector2i(mini(target.x, usable.size.x), mini(target.y, usable.size.y))
		DisplayServer.window_set_size(size)
		DisplayServer.window_set_position(usable.position + (usable.size - size) / 2)


## The frame cap the setting asks for, in frames a second: 60, 120, the monitor's own refresh rate (60 if
## Windows won't say), or 0 for unlocked (V-Sync, while on, still holds it to the monitor's rate).
func fps_cap() -> int:
	var wanted := int(Settings.get_value("display/max_fps"))
	if wanted != SettingsSchema.FPS_MONITOR:
		return wanted
	var hz := DisplayServer.screen_get_refresh_rate(DisplayServer.window_get_current_screen()) if not _headless else -1.0
	return roundi(hz) if hz > 0.0 else 60


func _apply_fps() -> void:
	Engine.max_fps = fps_cap()


## Once a second: keep the monitor-rate cap right when the window moves to another screen, and watch for a
## table too slow to enjoy.
func _on_watch() -> void:
	var screen := DisplayServer.window_get_current_screen()
	if screen != _screen:
		_screen = screen
		if int(Settings.get_value("display/max_fps")) == SettingsSchema.FPS_MONITOR:
			_apply_fps()
	if _offered:
		return
	if DisplayServer.window_is_focused() and _at_table() and Engine.get_frames_per_second() < SLOW_FPS:
		_slow_seconds += 1
	else:
		_slow_seconds = 0
	if _slow_seconds >= SLOW_SECONDS:
		_offer_lower()


## Whether the app is showing a live table screen. Asks the app's router by name (no class checks in an
## autoload: ADR 0006).
func _at_table() -> bool:
	for child in get_tree().root.get_children():
		var router: Variant = child.get(&"router")
		if router is Object and (router as Object).has_method(&"current_id"):
			return TABLE_SCREENS.has(StringName(str((router as Object).call(&"current_id"))))
	return false


## The one-time offer: a toast with a button that steps the graphics down one tier (GraphicsTiers).
func _offer_lower() -> void:
	_offered = true
	var now := {}
	for key: String in GraphicsTiers.keys():
		now[key] = Settings.get_value(key)
	var lower := GraphicsTiers.next_down(now)
	if lower.is_empty():
		return  # already as low as it goes
	var tier := GraphicsTiers.label(GraphicsTiers.below(now))
	Log.info("The table ran under %d fps for %d s; offering graphics %s" % [int(SLOW_FPS), SLOW_SECONDS, tier])
	Bus.toast("The table is running under %d frames a second on this PC. Lower the graphics to %s to smooth it out?" % [int(SLOW_FPS), tier],
		Bus.WARNING, "Lower graphics", _lower_graphics.bind(lower, tier))


func _lower_graphics(values: Dictionary, tier: String) -> void:
	for key: String in values:
		Settings.set_value(key, values[key])
	Bus.toast("Graphics are on %s now. Settings ▸ Graphics has every choice." % tier, Bus.SUCCESS)


## Renderer-wide settings that aren't per viewport.
func _apply_global() -> void:
	var p := _profile
	RenderingServer.directional_shadow_atlas_set_size(int(p["shadow_atlas"]), true)
	var filter := int(p["shadow_filter"]) as RenderingServer.ShadowQuality
	RenderingServer.directional_soft_shadow_filter_set_quality(filter)
	RenderingServer.positional_soft_shadow_filter_set_quality(filter)
	var ssao := int(p["ssao_quality"]) as RenderingServer.EnvironmentSSAOQuality
	RenderingServer.environment_set_ssao_quality(ssao, true, 0.5, 2, 50.0, 300.0)
	var ssil := int(p["ssil_quality"]) as RenderingServer.EnvironmentSSILQuality
	RenderingServer.environment_set_ssil_quality(ssil, true, 0.5, 4, 50.0, 300.0)
	var fog: Vector2i = p["fog_volume"]
	RenderingServer.environment_set_volumetric_fog_volume_size(fog.x, fog.y)
	_set_globals()


## The distortion and god-ray strengths every effect shader reads.
func _set_globals() -> void:
	var calm := bool(Settings.get_value("access/reduce_motion"))
	RenderingServer.global_shader_parameter_set(&"lantern_distortion", 0.0 if calm else float(_profile["distortion_scale"]))
	RenderingServer.global_shader_parameter_set(&"lantern_god_rays", float(_profile["god_rays_scale"]))


func _on_node_added(node: Node) -> void:
	if not apply_to_engine or node.has_meta(IGNORE_META):
		return
	if node is WorldEnvironment or node is Camera3D or node is Light3D or node is GPUParticles3D \
			or node is GPUParticles2D or node is SubViewport:
		node.add_to_group(TRACK_GROUP)
		_visit_later.call_deferred(node.get_instance_id())  # scenes often set their environment right after adding the node


## The deferred visit goes by instance id: a node freed in the meantime (a short VFX burst) is simply
## skipped, where a typed Node argument would fail before _visit could check it.
func _visit_later(id: int) -> void:
	var node := instance_from_id(id) as Node
	if node != null:
		_visit(node)


func _visit(node: Node) -> void:
	if not is_instance_valid(node) or node.has_meta(IGNORE_META):
		return
	var world := node as WorldEnvironment
	if world != null:
		apply_to_environment(world.environment)
		if world.camera_attributes != null:
			apply_to_camera_attributes(world.camera_attributes)
		return
	var camera := node as Camera3D
	if camera != null:
		if camera.attributes != null:
			apply_to_camera_attributes(camera.attributes)
		return
	var sun := node as DirectionalLight3D
	if sun != null:
		_tune_sun(sun)
		return
	var lamp := node as Light3D
	if lamp != null:
		_tune_lamp(lamp)
		_haze_for(lamp)
		return
	var p3 := node as GPUParticles3D
	if p3 != null:
		if not p3.has_meta(BASE_META):
			p3.set_meta(BASE_META, p3.amount_ratio)
		p3.amount_ratio = float(p3.get_meta(BASE_META)) * float(_profile["particles"])
		return
	var p2 := node as GPUParticles2D
	if p2 != null:
		if not p2.has_meta(BASE_META):
			p2.set_meta(BASE_META, p2.amount_ratio)
		p2.amount_ratio = float(p2.get_meta(BASE_META)) * float(_profile["particles"])
		return
	var sub := node as SubViewport
	if sub != null:
		apply_to_viewport(sub)


## The sun's shadow per tier: its reach (base x "shadow_distance"), how many cascades ("sun_splits") and whether
## they blend ("sun_blend"). With two cascades left at Godot's default first split (10 % of the reach) the near
## cascade sits in front of the camera where the table never is, so at a 2K atlas it moves out to SUN_NEAR_SPLIT:
## the tokens' ground gets the sharp cascade. The scene's own values are kept in metas, so a higher tier restores them.
func _tune_sun(sun: DirectionalLight3D) -> void:
	if not sun.has_meta(BASE_META):
		sun.set_meta(BASE_META, sun.directional_shadow_max_distance)
	if not sun.has_meta(SUN_BASE_META):
		sun.set_meta(SUN_BASE_META, [int(sun.directional_shadow_mode), sun.directional_shadow_split_1, sun.directional_shadow_blend_splits])
	sun.directional_shadow_max_distance = float(sun.get_meta(BASE_META)) * float(_profile["shadow_distance"])
	var base: Array = sun.get_meta(SUN_BASE_META)
	var counts := {DirectionalLight3D.SHADOW_ORTHOGONAL: 1, DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS: 2, DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS: 4}
	var splits := mini(int(counts.get(int(base[0]), 4)), int(_profile.get("sun_splits", 4)))
	var split_1 := float(base[1])
	match splits:
		1:
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		2:
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
			if is_equal_approx(split_1, 0.1):
				split_1 = SUN_NEAR_SPLIT
		_:
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_split_1 = split_1
	sun.directional_shadow_blend_splits = bool(base[2]) and bool(_profile.get("sun_blend", true))


## Omni and spot lights: their shadows fade out with distance from the camera, LAMP_SHADOW_M x "shadow_distance"
## (70 / 49 / 34 m), so far lamps drop their shadows first. Their light itself never fades unless the lamp asked for
## that (building windows: GraphicsService then only shortens the shadow). On tiers with "omni_paraboloid" an omni
## renders its shadow as two paraboloids instead of a six-face cube: a third of the shadow passes per lamp.
func _tune_lamp(lamp: Light3D) -> void:
	var omni := lamp as OmniLight3D
	if not lamp.has_meta(LAMP_BASE_META):
		lamp.set_meta(LAMP_BASE_META, [lamp.distance_fade_enabled, lamp.distance_fade_begin, lamp.distance_fade_shadow,
			lamp.distance_fade_length, int(omni.omni_shadow_mode) if omni != null else 0])
	var base: Array = lamp.get_meta(LAMP_BASE_META)
	var reach := LAMP_SHADOW_M * float(_profile["shadow_distance"])
	lamp.distance_fade_enabled = true
	if bool(base[0]):
		lamp.distance_fade_begin = float(base[1])
		lamp.distance_fade_shadow = minf(float(base[2]), reach)
		lamp.distance_fade_length = float(base[3])
	else:
		lamp.distance_fade_begin = LAMP_NEVER_FADE_M
		lamp.distance_fade_shadow = reach
		lamp.distance_fade_length = LAMP_SHADOW_FADE_LENGTH
	if omni != null:
		var paraboloid := bool(_profile.get("omni_paraboloid", false))
		omni.omni_shadow_mode = OmniLight3D.SHADOW_DUAL_PARABOLOID if paraboloid else int(base[4]) as OmniLight3D.ShadowMode


## Heat haze over a light: a small card that bends what's behind it (ui/theme/fx/light_haze.gdshader). All
## the cards share one material; each light's warmth and seed are instance uniforms.
func _haze_for(lamp: Light3D) -> void:
	if lamp.has_meta(HAZED_META) or lamp.has_meta(NO_HAZE_META) or not lamp.is_inside_tree():
		return
	var omni := lamp as OmniLight3D
	if not lamp.has_meta(HAZE_META) and (omni == null or omni.omni_range <= HAZE_MIN_RANGE):
		return
	var reach := omni.omni_range if omni != null else 6.0
	var size := float(lamp.get_meta(HAZE_SIZE_META, clampf(reach * 0.09, 0.25, 2.0)))
	if _haze_material == null:
		_haze_material = ShaderMaterial.new()
		_haze_material.shader = HAZE_SHADER
		_haze_material.render_priority = -64  # before flames, sparks and glows, which stay crisp on top
	var card := MeshInstance3D.new()
	card.name = "HeatHaze"
	card.set_meta(IGNORE_META, true)
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size * 1.4)
	card.mesh = quad
	card.material_override = _haze_material
	card.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	card.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	var c := lamp.light_color
	card.set_instance_shader_parameter(&"warmth", clampf((c.r - c.b) * 1.6 + 0.15, 0.0, 1.0))
	card.set_instance_shader_parameter(&"seed", float(lamp.get_instance_id() % 997) * 0.37)
	card.position = lamp.global_basis.inverse() * Vector3(0.0, size * 0.45, 0.0)  # heat rises
	lamp.add_child(card)
	lamp.set_meta(HAZED_META, true)
