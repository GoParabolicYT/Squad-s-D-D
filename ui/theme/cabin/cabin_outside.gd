class_name CabinOutside
extends RefCounted
## The night outside the cabin's window (ui/theme/cabin/cabin_scene.gd). The far view is the menu's own night scene
## (MenuScene3D: the arcane circle over the ridges, the castle shining on its hill) drawn in a SubViewport and shown
## as the cabin's sky (cabin_outside.gdshader), so it stays far away however the camera moves. Near the glass: a few
## dark firs down the slope, autumn leaves drifting past, the cold moonlight falling in through the panes (the
## frame's shadow on the floor), and the circle's warm light flickering in like a campfire's.

const SKY_SHADER := preload("res://ui/theme/cabin/shaders/cabin_outside.gdshader")
const LEAF_SHADER := preload("res://ui/theme/cabin/shaders/cabin_leaf.gdshader")
const GLINT_SHADER := preload("res://ui/theme/cabin/shaders/cabin_glint.gdshader")
## The night picture's point (fractions across and down) that sits in the window's middle, and how much the
## angles away from it are stretched to fit the picture into the frame.
const CENTER_UV := Vector2(0.6, 0.56)
const ZOOM := 1.75
const HOLD_SECONDS := 0.8

var scene: CabinScene
var kit: CabinKit
var root: Node3D
var view: SubViewport
var night: MenuScene3D
var sky_material: ShaderMaterial
var moon: SpotLight3D
var glow: SpotLight3D
var leaves: GPUParticles3D
var glints: Array[MeshInstance3D] = []
var _axis := Vector3.FORWARD
var _hold := HOLD_SECONDS
var _active := true
var _live := true   # the far picture is being redrawn (not hidden, not held)
var _frame := 0


func _init(owner_scene: CabinScene) -> void:
	scene = owner_scene
	kit = owner_scene.kit


func build() -> void:
	root = Node3D.new()
	root.name = "Outside"
	scene.room.add_child(root)
	_night_view()
	_sky()
	_lights()
	_glint()
	_firs()
	_leaves()
	_clear_air()


## Whether the window view is drawn at all (off while the cabin is hidden).
func set_active(value: bool) -> void:
	_active = value
	_hold = HOLD_SECONDS
	_update_mode()


## Called every frame by the scene (moving or still).
func step(delta: float) -> void:
	if night != null and not scene.still:
		night.set_pointer(scene.pointer() * 0.6)
	if _hold > 0.0:
		_hold -= delta
		if _hold <= 0.0:
			_update_mode()
	# The far picture moves slowly (drifting cloud, the circle's turn): below Ultra it is redrawn every
	# `redraw_every` frames, not every frame (a whole second 3D scene; through the glass nobody sees the step).
	if view != null and _live and redraw_every() > 1:
		_frame += 1
		if _frame % redraw_every() == 0:
			view.render_target_update_mode = SubViewport.UPDATE_ONCE   # draws one frame, then disables itself


## While the scene is still (Reduce motion) or the camera rests at the table, the picture is drawn for a moment
## and then held.
func _update_mode() -> void:
	if view == null:
		return
	var held := scene.still or (scene.at_table and not scene.gliding)
	_live = _active and not (held and _hold <= 0.0)
	if not _live:
		view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	elif redraw_every() > 1:
		view.render_target_update_mode = SubViewport.UPDATE_ONCE   # then every redraw_every() frames (step)
	else:
		view.render_target_update_mode = SubViewport.UPDATE_ALWAYS


## How often the far picture is redrawn, in frames: every frame on Ultra, every 2nd on High, every 3rd below.
func redraw_every() -> int:
	match scene.tier():
		"ultra":
			return 1
		"high":
			return 2
	return 3


## Something changed (stillness, the glide, the tier): draw again for a moment.
func refresh() -> void:
	_hold = HOLD_SECONDS
	_update_mode()


func view_size() -> Vector2i:
	match scene.tier():
		"low":
			return Vector2i(640, 360)
		"medium":
			return Vector2i(896, 504)
		"ultra":
			return Vector2i(1600, 900)
	return Vector2i(1152, 648)


func _night_view() -> void:
	view = SubViewport.new()
	view.name = "NightView"
	view.own_world_3d = true
	view.use_hdr_2d = true
	view.transparent_bg = false
	view.handle_input_locally = false
	view.gui_disable_input = true
	view.audio_listener_enable_3d = false
	view.size = view_size()
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	view.msaa_3d = Viewport.MSAA_DISABLED
	view.use_debanding = false
	view.set_meta(&"gfx_ignore", true)   # far away and small in the frame: no anti-aliasing needed
	scene.add_child(view)
	night = scene.take_night()
	# Its own 16:9 view, framed as the menu scene frames it: a CinematicView around the cabin leaves it be.
	if night.camera != null:
		night.camera.set_meta(CinematicView.ADOPTED_META, true)
	view.add_child(night)
	# The cabin's camera tones the picture once, with everything else: drawn linear here.
	night.environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	night.environment.tonemap_exposure = 1.0


func _sky() -> void:
	var eye := CabinScene.ROOM_EYE
	var centre := CabinRoom.window_centre()
	_axis = (centre - eye).normalized()
	var tan_y := tan(deg_to_rad(MenuScene3D.FOV) * 0.5)
	var aspect := float(view.size.x) / float(view.size.y)
	var tan_half := Vector2(tan_y * aspect, tan_y)
	var c_local := Vector3((CENTER_UV.x - 0.5) * 2.0 * tan_half.x, (0.5 - CENTER_UV.y) * 2.0 * tan_half.y, -1.0).normalized()
	var w := Basis.looking_at(_axis, Vector3.UP)
	var c := Basis.looking_at(c_local, Vector3.UP)
	var to_outside := c * w.transposed()
	sky_material = ShaderMaterial.new()
	sky_material.shader = SKY_SHADER
	sky_material.set_shader_parameter(&"outside", view.get_texture())
	sky_material.set_shader_parameter(&"to_outside", to_outside)
	sky_material.set_shader_parameter(&"axis", _axis)
	sky_material.set_shader_parameter(&"zoom", ZOOM)
	sky_material.set_shader_parameter(&"tan_half", tan_half)
	sky_material.set_shader_parameter(&"energy", 1.0)
	# The room as reflections see it: the hanging lantern overhead, the fire to the right, the window behind.
	var lamp_dir := (Vector3(0.55, 1.85, -0.2) - Vector3(CabinTable.CENTRE.x, CabinTable.TOP_Y, CabinTable.CENTRE.y)).normalized()
	sky_material.set_shader_parameter(&"lamp_dir", lamp_dir)
	sky_material.set_shader_parameter(&"hearth_dir", (scene.hearth.to_room(Vector3(0, 0.5, 0.6)) - Vector3(0.35, 0.9, -0.6)).normalized())
	sky_material.set_shader_parameter(&"window_dir", Vector3(0.1, 0.25, -1.0).normalized())
	var sky := Sky.new()
	sky.sky_material = sky_material
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	scene.environment.sky = sky


## A direction seen in the night picture (fractions across and down), as a direction in the cabin.
func picture_direction(uv: Vector2) -> Vector3:
	var tan_half: Vector2 = sky_material.get_shader_parameter(&"tan_half")
	var to_outside: Basis = sky_material.get_shader_parameter(&"to_outside")
	var q := Vector3((uv.x - 0.5) * 2.0 * tan_half.x, (0.5 - uv.y) * 2.0 * tan_half.y, -1.0).normalized()
	var dz := to_outside.inverse() * q
	var c := clampf(dz.dot(_axis), -1.0, 1.0)
	var perp := dz - _axis * c
	if perp.length() < 1e-5:
		return _axis
	var ang := acos(c) / ZOOM
	return (_axis * cos(ang) + perp.normalized() * sin(ang)).normalized()


func _lights() -> void:
	var centre := CabinRoom.window_centre()
	# Indoors only: the firs outside stay dark silhouettes against the night picture.
	var targets := CabinScene.ROOM_LAYER | CabinScene.TABLE_LAYER | 1
	# The moon: high and to the left outside, its light falling through the panes onto the floor and the table.
	moon = SpotLight3D.new()
	moon.name = "Moonlight"
	moon.light_color = Color(0.56, 0.66, 1.0)
	moon.light_energy = 6.0
	moon.light_indirect_energy = 0.6
	moon.light_volumetric_fog_energy = 0.45
	moon.light_specular = 0.4
	var from_m := Vector3(-4.5, 11.5, -19.0)   # far off: its light arrives in parallel shafts
	var aim_m := Vector3(0.7, 0.0, -0.5)
	moon.spot_range = from_m.distance_to(aim_m) * 1.25 * CabinScene.UNIT
	moon.spot_angle = 9.0
	moon.spot_angle_attenuation = 0.6
	moon.spot_attenuation = 0.4
	moon.shadow_enabled = true
	moon.shadow_bias = 0.04
	moon.shadow_normal_bias = 1.0
	moon.shadow_blur = 1.6
	moon.light_cull_mask = targets
	moon.set_meta(&"no_haze", true)
	scene.fx.add_child(moon)
	moon.look_at_from_position(from_m * CabinScene.UNIT, aim_m * CabinScene.UNIT, Vector3.UP)
	# The circle's glow: warm and restless, from wherever the circle hangs in the picture.
	var toward := picture_direction(Vector2(0.7, 0.58))
	glow = SpotLight3D.new()
	glow.name = "CircleGlow"
	glow.light_color = Color(1.0, 0.6, 0.3)
	glow.light_energy = 2.2
	glow.light_indirect_energy = 0.5
	glow.light_volumetric_fog_energy = 0.3
	var glow_from := centre + toward * 4.5
	var glow_aim := Vector3(CabinTable.CENTRE.x - 0.3, 0.3, CabinTable.CENTRE.y + 0.6)
	glow.spot_range = glow_from.distance_to(glow_aim) * 1.3 * CabinScene.UNIT
	glow.spot_angle = 24.0
	glow.spot_angle_attenuation = 0.8
	glow.shadow_enabled = scene.tier() == "high" or scene.tier() == "ultra"
	glow.shadow_blur = 2.0
	glow.light_cull_mask = targets
	glow.set_meta(&"no_haze", true)
	scene.fx.add_child(glow)
	glow.look_at_from_position(glow_from * CabinScene.UNIT, glow_aim * CabinScene.UNIT, Vector3.UP)
	scene.add_flicker(glow, 0.22, 0.35, true)


## The circle's glow caught softly in the window glass: an additive card on the room side of each pane
## (cabin_glint.gdshader) haloes the circle where it is seen through the glass, flickering with its light.
func _glint() -> void:
	var toward := picture_direction(Vector2(0.7, 0.58))
	if scene.room.is_inside_tree():
		toward = (scene.room.global_basis * toward).normalized()
	var mat := ShaderMaterial.new()
	mat.shader = GLINT_SHADER
	mat.set_shader_parameter(&"glint_dir", toward)
	mat.set_shader_parameter(&"glint_col", glow.light_color)
	var panes: Array[MeshInstance3D] = []
	_find_panes(scene.room, panes)
	for pane: MeshInstance3D in panes:
		var card := MeshInstance3D.new()
		card.name = "GlassGlint"
		card.mesh = pane.mesh
		card.material_override = mat
		card.position = Vector3(0.0, 0.0, 0.004)
		card.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		CabinKit.not_solid(card)
		pane.add_child(card)
		glints.append(card)
	var base := glow.light_energy
	scene.add_ticker(func(_delta: float) -> void: mat.set_shader_parameter(&"glint", glow.light_energy / base))


func _find_panes(node: Node, out: Array[MeshInstance3D]) -> void:
	var m := node as MeshInstance3D
	if m != null and m.name == &"Glass" and m.mesh is QuadMesh:
		out.append(m)
	for c: Node in node.get_children():
		_find_panes(c, out)


## Dark firs down the slope, framing the side panes: tiers of drooping boughs on a trunk.
func _firs() -> void:
	# Silhouettes: unlit, so neither the room's reflections nor its glow grey them against the night.
	var needles := StandardMaterial3D.new()
	needles.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	needles.albedo_color = Color(0.012, 0.016, 0.014)
	var bark := needles
	var rng := RandomNumberGenerator.new()
	rng.seed = 31
	# [x, z, base y, height] in metres: the ground falls away below the cabin.
	var firs: Array[Array] = [[-0.14, -7.5, -2.0, 7.0], [7.0, -6.4, -2.2, 7.5], [3.4, -19.0, -7.0, 10.0]]
	for f: Array in firs:
		var tree := Node3D.new()
		tree.name = "Fir"
		tree.position = Vector3(float(f[0]), float(f[2]), float(f[1]))
		tree.rotation.y = rng.randf() * TAU
		root.add_child(tree)
		var h := float(f[3])
		kit.cylinder(tree, h * 0.025, h * 0.4, Vector3(0, h * 0.2, 0), bark, 8)
		var tiers := 7
		for i in range(tiers):
			var k := float(i) / float(tiers - 1)
			var r := lerpf(h * 0.2, h * 0.035, k) * rng.randf_range(0.88, 1.08)
			var tier_h := h * lerpf(0.26, 0.15, k)
			var y := lerpf(h * 0.22, h * 0.86, k)
			var cone := kit.cylinder(tree, r, tier_h, Vector3(0, y + tier_h * 0.5, 0), needles, 10, 0.0)
			cone.rotation.y = rng.randf() * TAU
			cone.rotation.z = rng.randf_range(-0.05, 0.05)
	# (_autumn_trees() is off: in the 06:59 audit render the oaks hid the mountains and the castle below the circle.)
	_layers(root)


## Autumn trees down the slope among the firs (the shared library's oaks, turned red and orange), their leaves
## catching the circle's warm, flickering glow and swaying in the wind. A light of their own lights only them.
func _autumn_trees() -> void:
	if not EnvLibrary.has("tree_oak"):
		return
	var u := CabinScene.UNIT
	# [x, z, base y, seed] in metres, on the falling ground outside the window.
	var spots: Array[Array] = [[2.7, -6.3, -1.7, 3], [-2.8, -9.5, -2.8, 1], [5.6, -12.0, -3.8, 2]]
	var tints: Array[Color] = [Color(1.9, 0.7, 0.26), Color(1.75, 0.4, 0.18), Color(1.8, 1.0, 0.3)]
	var count := 1 if scene.tier() == "low" else spots.size()
	for i in range(count):
		var s: Array = spots[i]
		var t := EnvLibrary.build("tree_oak", {"tint": tints[i], "shadows": false, "collision": "none"}, int(s[3]))
		if t == null:
			continue
		t.name = "AutumnTree"
		t.position = Vector3(float(s[0]), float(s[2]), float(s[1]))
		root.add_child(t)
	var l := OmniLight3D.new()
	l.name = "GlowOnTrees"
	l.light_color = Color(1.0, 0.6, 0.28)
	l.light_energy = 2.6
	l.omni_range = 16.0 * u
	l.omni_attenuation = 1.2
	l.light_cull_mask = CabinScene.OUTSIDE_LAYER
	l.light_volumetric_fog_energy = 0.0
	l.shadow_enabled = false
	l.set_meta(&"no_haze", true)
	l.position = Vector3(0.6, 3.5, -15.0) * u
	scene.fx.add_child(l)
	scene.add_flicker(l, 0.16, 0.6)


func _layers(node: Node) -> void:
	var g := node as GeometryInstance3D
	if g != null:
		g.layers = CabinScene.OUTSIDE_LAYER
		g.set_meta(&"keep_layers", true)
		CabinKit.not_solid(g)
	for c: Node in node.get_children():
		_layers(c)


## No room haze outside the glass: a volume that takes the volumetric fog away beyond the back wall (else the
## moonlit haze would grey the firs and the view).
func _clear_air() -> void:
	var u := CabinScene.UNIT
	var clear := FogVolume.new()
	clear.name = "ClearAir"
	clear.shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
	clear.size = Vector3(60.0, 40.0, 40.0) * u
	clear.position = Vector3(0.0, 0.0, -CabinRoom.D - 0.3 - 20.0) * u
	var m := FogMaterial.new()
	m.density = -1.0
	clear.material = m
	scene.fx.add_child(clear)


## Autumn leaves blowing past the glass.
func _leaves() -> void:
	var u := CabinScene.UNIT
	leaves = GPUParticles3D.new()
	leaves.name = "Leaves"
	leaves.amount = 40
	leaves.lifetime = 9.0
	leaves.preprocess = 9.0
	leaves.fixed_fps = 30
	leaves.local_coords = false
	leaves.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	leaves.layers = CabinScene.OUTSIDE_LAYER
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(2.6, 0.4, 1.4) * u
	pm.direction = Vector3(1.0, -0.2, 0.25)
	pm.spread = 25.0
	pm.initial_velocity_min = 0.35 * u
	pm.initial_velocity_max = 0.9 * u
	pm.gravity = Vector3(0.12, -0.32, 0.0) * u
	pm.damping_min = 0.02 * u
	pm.damping_max = 0.06 * u
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 1.2
	pm.turbulence_noise_scale = 4.0 * u
	pm.turbulence_influence_min = 0.04
	pm.turbulence_influence_max = 0.12
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.3, 0.55, 0.8, 1.0])
	ramp.colors = PackedColorArray([Color(0.62, 0.2, 0.05), Color(0.8, 0.42, 0.08), Color(0.55, 0.32, 0.1), Color(0.7, 0.55, 0.15), Color(0.42, 0.16, 0.06)])
	var ramp_tex := GradientTexture1D.new()
	ramp_tex.gradient = ramp
	pm.color_initial_ramp = ramp_tex
	pm.scale_min = 0.7
	pm.scale_max = 1.3
	leaves.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(0.06, 0.08) * u
	var mat := ShaderMaterial.new()
	mat.shader = LEAF_SHADER
	scene.add_motion(mat)
	quad.material = mat
	leaves.draw_pass_1 = quad
	var start := Vector3(CabinRoom.WIN_X - 2.2, 3.0, -CabinRoom.D - 2.2) * u
	leaves.position = start
	leaves.visibility_aabb = AABB(Vector3(-4.0, -4.5, -3.0) * u, Vector3(10.0, 6.0, 6.0) * u)
	CabinKit.not_solid(leaves)
	scene.fx.add_child(leaves)
	scene.add_particles(leaves)
