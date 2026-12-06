extends Node
## Lantern party showcase: a photo-mode test scene that shows the party in the HD-diorama look.
##
## Run:   Godot --path <repo> res://showcase/party_showcase.tscn                 (look around: drag / wheel)
##        Godot --path <repo> res://showcase/party_showcase.tscn -- --render     (writes showcase/renders/*.png)
##        ... -- --posetest                                                       (pose candidates per character)
##        ... -- --render --4k                                                   (native 3840x2160 into renders/4k/)
## Add --tex4k to use the 4K-texture models even where an 8K copy (<model>_8k.glb, tools/upscale_textures.py) exists.
## The Mixamo clips are read from showcase/mixamo_local/ (not in git: Mixamo licence). See README.md.
##
## Embedded (the lobby's "Choose your hero", ui/widgets/hero_stage.gd): set `embedded = true` before adding
## it. It then ignores command-line flags, titles itself for the pick, and offers focus(), overview() and
## set_plate(). Without the Mixamo clips (an installed copy of Lantern), heroes stand in their rest pose.

const Retarget := preload("res://showcase/pose_retarget.gd")
const RuinsSet := preload("res://showcase/ruins_set.gd")
const CHARACTER_LAYER := 2  # characters and their rings sit on layer 2 so contact-shadow decals skip them
## All 2D layout (plates, labels, badge) is in 1080p units. --4k renders the 3D at twice the size and stretches
## the same 2D layout over it, with fonts rasterised at 2x, so both sizes frame and read the same.
const LAYOUT := Vector2i(1920, 1080)
const CLIP_DIR := "res://showcase/mixamo_local/"
const OUT_DIR := "res://showcase/renders/"
const ROSTER := "res://assets/characters/party_roster.json"

## Where each hero stands, how they face (degrees; 0 = towards the front camera), their pose and token colour.
## The five stand on an even arc about 2 m apart (x from -4 to 4.1) so no name plate or limb overlaps a neighbour;
## the lobby's overview camera backs off to fit however many there are (see _overview_dist).
## head_h is only a fallback: heights come from the roster's suggested_height_m (Brisky is a 3 ft gnome).
const PARTY := [
	{"id": "greythorn", "pos": Vector3(-4.0, 0, 0.0), "face": 16.0, "head_h": 1.85, "clip": "great_sword_pack_great_sword_power_up", "t": 2.0, "color": Color(1.0, 0.78, 0.32), "lift": 0.18},
	{"id": "avander", "pos": Vector3(0.0, 0, -0.9), "face": 0.0, "head_h": 1.8, "clip": "creature_pack_mutant_roaring", "t": 2.0, "color": Color(0.72, 0.42, 1.0), "lift": 0.3},
	{"id": "itachi", "pos": Vector3(2.1, 0, 0.2), "face": -12.0, "head_h": 1.8, "clip": "pro_magic_pack_standing_1h_magic_attack_01", "t": 0.9, "color": Color(0.3, 0.75, 1.0), "lift": 0.18},
	{"id": "brisky", "pos": Vector3(4.1, 0, 0.8), "face": -20.0, "head_h": 0.914, "clip": "action_adventure_pack_idle", "t": 1.0, "color": Color(0.45, 0.92, 0.42), "lift": 0.16},
	# Vax is the fifth hero. Keep him LAST: the faces sheet and the lobby portraits (tools/ui/crop_hero_portraits.py)
	# are cut from the first four, and his from the second sheet. Standing idle, not the mid-step adventure idle.
	{"id": "vax", "pos": Vector3(-2.0, 0, 0.65), "face": 10.0, "head_h": 1.8, "clip": "pro_melee_axe_pack_unarmed_idle_looking_ver_1", "t": 2.0, "color": Color(1.0, 0.56, 0.82), "lift": 0.18, "face_zoom": 0.7},
]

const POSE_CANDIDATES := {
	"greythorn": [["great_sword_pack_great_sword_power_up", 2.0], ["action_adventure_pack_idle", 1.0], ["pro_magic_pack_standing_idle", 1.0], ["pro_melee_axe_pack_unarmed_idle_looking_ver_1", 2.0]],
	"avander": [["pro_melee_axe_pack_standing_taunt_battlecry", 1.3], ["great_sword_pack_great_sword_power_up", 2.2], ["creature_pack_mutant_roaring", 2.0], ["pro_magic_pack_standing_2h_magic_area_attack_01", 1.6]],
	"itachi": [["pro_magic_pack_standing_2h_cast_spell_01", 1.0], ["pro_magic_pack_standing_idle", 0.5], ["pro_magic_pack_standing_1h_magic_attack_01", 0.9], ["pro_magic_pack_standing_2h_magic_area_attack_01", 1.4]],
	"brisky": [["gestures_pack_basic_being_cocky", 1.2], ["action_adventure_pack_crouched_sneaking_right", 0.5], ["pro_melee_axe_pack_crouch_idle", 0.5], ["action_adventure_pack_idle", 1.0]],
	"vax": [["action_adventure_pack_idle", 1.0], ["pro_melee_axe_pack_unarmed_idle_looking_ver_1", 2.0]],
}

var sv: SubViewport
var world: Node3D
var clip_holder: Node3D
var cam: Camera3D
var attrs: CameraAttributesPractical
var env: Environment
var ui: Control
var title_plate: PanelContainer
var title_sub: Label
var fx_badge: PanelContainer
var font_title: SystemFont
var font_body: SystemFont
var font_italic: SystemFont
var retarget := Retarget.new()
var stage: RuinsSet
var roster := {}
var actors: Array = []
var flickers: Array = []
var labels_on := true
var label_scale := 1.0
var rendering := false
var ui_scale := 1   # 2 with --4k
var out_dir := OUT_DIR
var use_8k_textures := true
var orbit := {"yaw": 0.0, "pitch": -0.12, "dist": 10.0, "target": Vector3(0, 1.0, -0.2)}
var _t := 0.0
## Set before _ready to show the party as the lobby's hero select instead of a photo-mode test scene.
var embedded := false
var _orbit_goal := {}


func _ready() -> void:
	roster = _load_roster()
	var args := OS.get_cmdline_user_args() if not embedded else PackedStringArray()
	if "--4k" in args:
		ui_scale = 2
		out_dir = OUT_DIR + "4k/"
	use_8k_textures = not ("--tex4k" in args)
	_build_viewport()
	_build_fonts()
	_build_environment()
	_build_lights()
	_build_set()
	_build_ui()
	if "--posetest" in args:
		rendering = true
		await _pose_test()
		get_tree().quit()
		return
	for p: Dictionary in PARTY:
		var spec := _spec(p)
		var info: Dictionary = roster.get(spec.id, {})
		actors.append(_spawn_actor(spec, spec.clip, spec.t, info.get("name", spec.id), _class_line(info)))
	_add_magic(actors[2])
	if embedded:
		orbit.target = _overview_target()
		orbit.dist = _overview_dist()
		(title_plate.get_child(0).get_child(0) as Label).text = "✦  CHOOSE YOUR HERO  ✦"
		title_sub.text = "Pick yours below. Drag to look around."
		fx_badge.visible = false
	if "--render" in args:
		rendering = true
		await _render_all()
		get_tree().quit()
	else:
		_set_shot(SHOTS[0])


# ------------------------------------------------------------------------------------------------ data

func _load_roster() -> Dictionary:
	var out := {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(ROSTER))
	if data is Dictionary:
		for c: Dictionary in (data as Dictionary).get("characters", []):
			if c.get("model_file"):
				out[c.id] = c
	return out


func _spec(p: Dictionary) -> Dictionary:
	var spec := p.duplicate()
	var info: Dictionary = roster.get(spec.id, {})
	spec.head_h = float(info.get("suggested_height_m", spec.head_h))
	return spec


func _class_line(info: Dictionary) -> String:
	var cls := String(info.get("class", "")).split(" (")[0].strip_edges()
	var anc := String(info.get("ancestry", "")).strip_edges()
	return (anc + " " + cls).strip_edges()


# -------------------------------------------------------------------------------------------- viewport

func _build_viewport() -> void:
	sv = SubViewport.new()
	sv.size = LAYOUT * ui_scale
	sv.size_2d_override = LAYOUT        # 2D (and Camera3D.unproject_position) works in layout units...
	sv.size_2d_override_stretch = true  # ...stretched over the full render
	sv.oversampling_override = float(ui_scale)  # so text is rasterised at the real pixel size, not upscaled
	sv.own_world_3d = true
	sv.msaa_3d = Viewport.MSAA_4X
	sv.use_debanding = true
	sv.positional_shadow_atlas_size = 4096 * ui_scale  # keep lamp and brazier shadows as crisp per pixel
	sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(sv)
	var view := TextureRect.new()
	view.texture = sv.get_texture()
	view.set_anchors_preset(Control.PRESET_FULL_RECT)
	view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	add_child(view)
	world = Node3D.new()
	world.name = "World"
	sv.add_child(world)
	clip_holder = Node3D.new()
	clip_holder.name = "Clips"
	clip_holder.position = Vector3(0, -50, 0)
	world.add_child(clip_holder)
	cam = Camera3D.new()
	world.add_child(cam)
	cam.current = true
	attrs = CameraAttributesPractical.new()
	attrs.auto_exposure_enabled = false
	cam.attributes = attrs
	RenderingServer.camera_attributes_set_dof_blur_bokeh_shape(RenderingServer.DOF_BOKEH_CIRCLE)
	RenderingServer.camera_attributes_set_dof_blur_quality(RenderingServer.DOF_BLUR_QUALITY_HIGH, true)


func _build_fonts() -> void:
	var names := PackedStringArray(["Book Antiqua", "Palatino Linotype", "Georgia", "Times New Roman"])
	var symbols := SystemFont.new()
	symbols.font_names = PackedStringArray(["Segoe UI Symbol", "Segoe UI Emoji"])
	font_title = SystemFont.new()
	font_title.font_names = names
	font_title.font_weight = 700
	font_title.fallbacks = [symbols]
	font_body = SystemFont.new()
	font_body.font_names = names
	font_body.fallbacks = [symbols]
	font_italic = SystemFont.new()
	font_italic.font_names = names
	font_italic.font_italic = true
	font_italic.fallbacks = [symbols]


# ----------------------------------------------------------------------------------- environment/light

func _build_environment() -> void:
	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ShaderMaterial.new()
	sm.shader = load("res://showcase/shaders/night_sky.gdshader")
	sky.sky_material = sm
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	env.sky = sky
	# ambient: low and cool, from the navy sky, so shadows go violet/navy rather than black (principle 9)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.0
	env.ambient_light_sky_contribution = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	# one tonemapper for every preset; AgX keeps fire and magic highlights coloured (section 3)
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.1
	env.tonemap_agx_white = 8.0
	env.tonemap_agx_contrast = 1.3
	# reflections: SSR shows the fire in the puddles; the sky cube handles the rest
	env.ssr_enabled = true
	env.ssr_max_steps = 128
	env.ssr_fade_in = 0.1
	env.ssr_fade_out = 2.0
	env.ssr_depth_tolerance = 0.15
	# contact: SSAO at joint scale + SSIL bounce (section 3, AO and GI rows)
	env.ssao_enabled = true
	env.ssao_radius = 1.0
	env.ssao_intensity = 2.2
	env.ssao_power = 1.6
	env.ssao_detail = 0.7
	env.ssao_horizon = 0.06
	env.ssao_sharpness = 0.98
	env.ssao_light_affect = 0.1
	env.ssil_enabled = true
	env.ssil_radius = 4.0
	env.ssil_intensity = 1.0
	env.ssil_sharpness = 0.98
	# Ultra tier: SDFGI for the large-scale bounce (never together with VoxelGI)
	env.sdfgi_enabled = true
	env.sdfgi_use_occlusion = true
	env.sdfgi_read_sky_light = true
	env.sdfgi_cascades = 4
	env.sdfgi_min_cell_size = 0.12
	env.sdfgi_energy = 0.9
	env.sdfgi_bounce_feedback = 0.4
	# glow: small bright cores only; the luminance cap stops fire from smearing into blocks (principle 9)
	env.glow_enabled = true
	env.glow_normalized = false
	env.glow_intensity = 0.75
	env.glow_strength = 1.0
	env.glow_bloom = 0.0
	env.glow_hdr_threshold = 1.0
	env.glow_hdr_scale = 1.0
	env.glow_hdr_luminance_cap = 6.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	var levels := [0.0, 0.5, 1.0, 0.9, 0.6, 0.25, 0.0]
	for i in levels.size():
		env.set_glow_level(i, levels[i])
	# depth fog for aerial perspective on the treeline and mountains
	env.fog_enabled = true
	env.fog_light_color = Color(0.06, 0.065, 0.12)
	env.fog_density = 0.0035
	env.fog_sky_affect = 0.35
	env.fog_aerial_perspective = 0.3
	# volumetric fog: thin haze for the moon shafts; the mist pockets are FogVolumes in the set
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.012
	env.volumetric_fog_albedo = Color(0.8, 0.82, 0.95)
	env.volumetric_fog_anisotropy = 0.6
	env.volumetric_fog_length = 60.0
	env.volumetric_fog_detail_spread = 2.0
	env.volumetric_fog_ambient_inject = 0.02
	env.volumetric_fog_sky_affect = 0.05
	env.volumetric_fog_gi_inject = 0.25
	env.volumetric_fog_temporal_reprojection_enabled = true
	# grade: a per-channel LUT lifts the blacks toward navy/violet; then a touch of contrast and saturation
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.06
	env.adjustment_saturation = 1.06
	env.adjustment_color_correction = RuinsSet.grad([[0.0, Color(0.018, 0.012, 0.045)], [0.18, Color(0.16, 0.15, 0.2)], [0.5, Color(0.5, 0.49, 0.5)], [1.0, Color(1.0, 0.97, 0.92)]])
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)


func _build_lights() -> void:
	# cool moon from behind-left: the rim light, and the shafts through the arch and the trees
	var moon := DirectionalLight3D.new()
	moon.light_color = Color(0.58, 0.68, 1.0)
	moon.light_energy = 1.15
	moon.shadow_enabled = true
	moon.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	moon.directional_shadow_max_distance = 55.0
	moon.directional_shadow_blend_splits = true
	moon.light_angular_distance = 0.5
	moon.light_volumetric_fog_energy = 2.0
	world.add_child(moon)
	moon.rotation_degrees = Vector3(-38, -155, 0)
	# warm key: one big soft "table lamp" from the front-right (principle 2). No flat frontal fill.
	var key := SpotLight3D.new()
	key.light_color = Color(1.0, 0.8, 0.6)
	key.light_energy = 14.0
	key.spot_range = 26.0
	key.spot_angle = 32.0
	key.spot_angle_attenuation = 0.8
	key.shadow_enabled = true
	key.light_size = 0.35
	key.light_volumetric_fog_energy = 0.25
	world.add_child(key)
	key.global_position = Vector3(4.5, 7.5, 8.0)
	key.look_at(Vector3(0, 0.8, -0.2), Vector3.UP)


# ------------------------------------------------------------------------------------------- the set

func _build_set() -> void:
	stage = RuinsSet.new()
	for s: Dictionary in SHOTS:
		stage.clearings.append([Vector2(s.pos.x, s.pos.z), 5.0])
	stage.build(world)
	flickers = stage.flickers


func _mesh(mesh: Mesh, mat: Material, pos: Vector3, rot_deg := Vector3.ZERO) -> MeshInstance3D:
	return stage.mesh(mesh, mat, pos, rot_deg)


func _emissive(c: Color, energy: float) -> StandardMaterial3D:
	return stage.emissive(c, energy)


func _particle_mat(energy: float) -> ShaderMaterial:
	return stage.particle_mat(energy)


func _grad(stops: Array) -> GradientTexture1D:
	return RuinsSet.grad(stops)


# ------------------------------------------------------------------------------------------- the party

## The roster's model, or its 8K-texture copy when tools/upscale_textures.py has made one (kept out of git).
func _model_path(info: Dictionary) -> String:
	var path := "res://" + String(info.get("model_file", ""))
	var hi := path.get_basename() + "_8k.glb"
	if use_8k_textures and ResourceLoader.exists(hi):
		print("[showcase] 8K textures: ", hi.get_file())
		return hi
	return path


func _spawn_actor(spec: Dictionary, clip: String, t: float, name_text: String, class_text: String) -> Dictionary:
	var info: Dictionary = roster.get(spec.id, {})
	var ps: PackedScene = load(_model_path(info))
	var inst: Node3D = ps.instantiate()
	var holder := Node3D.new()
	holder.name = String(spec.id)
	world.add_child(holder)
	holder.add_child(inst)
	var skel: Skeleton3D = Retarget.find_class(inst, "Skeleton3D")
	var mi: MeshInstance3D = Retarget.find_class(inst, "MeshInstance3D")
	_fix_materials(mi)
	mi.layers = 1 << (CHARACTER_LAYER - 1)
	# scale so the top of the head sits at head_h, feet on the board, facing the requested way
	var floor_y := INF
	for b in skel.get_bone_count():
		floor_y = minf(floor_y, (skel.global_transform * skel.get_bone_global_rest(b).origin).y)
	var top_y := Retarget.bone_world_rest(skel, "HeadTop_End").y
	var k: float = float(spec.head_h) / maxf(top_y - floor_y, 0.01)
	var toe := Retarget.bone_world_rest(skel, "LeftToeBase") + Retarget.bone_world_rest(skel, "RightToeBase")
	var heel := Retarget.bone_world_rest(skel, "LeftFoot") + Retarget.bone_world_rest(skel, "RightFoot")
	var fwd := toe - heel
	fwd.y = 0.0
	fwd = fwd.normalized()
	var face := deg_to_rad(float(spec.face))
	var want := Vector3(sin(face), 0, cos(face))
	# pose while facing +Z like the Mixamo clip, then turn to the requested facing
	var ang0 := atan2(fwd.cross(Vector3.BACK).y, fwd.dot(Vector3.BACK))
	holder.transform = Transform3D(Basis(Vector3.UP, ang0) * Basis.from_scale(Vector3.ONE * k), spec.pos)
	holder.position.y -= floor_y * k
	var feet_rest := _feet_y(skel)
	if ResourceLoader.exists(CLIP_DIR + String(clip) + ".fbx"):
		retarget.apply(skel, CLIP_DIR + String(clip) + ".fbx", float(t), clip_holder)  # else: rest pose
	holder.position.y -= _feet_y(skel) - feet_rest
	holder.basis = Basis(Vector3.UP, ang0 + face) * Basis.from_scale(Vector3.ONE * k)
	# token base ring in the player's colour
	var ring := TorusMesh.new()
	var rr := 0.62 if float(spec.head_h) > 1.3 else 0.45
	ring.inner_radius = rr
	ring.outer_radius = rr + 0.05
	ring.rings = 64
	var rm := _mesh(ring, _emissive(spec.color, 2.2), Vector3(spec.pos.x, 0.012, spec.pos.z))
	rm.scale = Vector3(1, 0.25, 1)
	rm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rm.layers = 1 << (CHARACTER_LAYER - 1)
	# contact shadow: a soft dark decal that grounds the miniature on the board (section 8)
	var dec := Decal.new()
	dec.size = Vector3(rr * 2.6, 0.9, rr * 2.6)
	var gt := GradientTexture2D.new()
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5)
	gt.fill_to = Vector2(1.0, 0.5)
	gt.width = 128
	gt.height = 128
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	g.colors = PackedColorArray([Color(0, 0, 0, 0.7), Color(0, 0, 0, 0.32), Color(0, 0, 0, 0)])
	gt.gradient = g
	dec.texture_albedo = gt
	dec.cull_mask = 1
	world.add_child(dec)
	dec.position = Vector3(spec.pos.x, 0.15, spec.pos.z)
	var label := _name_plate(name_text, class_text)
	ui.add_child(label)
	var line := Line2D.new()
	line.width = 2.0
	line.default_color = Color(0.85, 0.66, 0.3, 0.85)
	ui.add_child(line)
	ui.move_child(line, 1)
	return {"spec": spec, "holder": holder, "skel": skel, "mesh": mi, "label": label, "line": line, "rings": [rm, dec], "face_dir": want}


func _feet_y(skel: Skeleton3D) -> float:
	var y := INF
	for n: String in ["LeftToeBase", "RightToeBase", "LeftFoot", "RightFoot"]:
		y = minf(y, Retarget.bone_world(skel, n).y)
	return y


func _fix_materials(mi: MeshInstance3D) -> void:
	for s in mi.mesh.get_surface_count():
		var m := mi.get_active_material(s)
		if m is BaseMaterial3D:
			var bm := m as BaseMaterial3D
			if bm.shading_mode != BaseMaterial3D.SHADING_MODE_UNSHADED:
				# rim term (section 8): a cool edge where the moon grazes the miniature
				bm.rim_enabled = true
				bm.rim = 0.35
				bm.rim_tint = 0.55
			if bm.resource_name.contains("back_patch") and not bm.vertex_color_use_as_albedo:
				bm = bm.duplicate()
				bm.vertex_color_use_as_albedo = true
				mi.set_surface_override_material(s, bm)
			print("[material] %s surface %d '%s' shading=%d metallic=%.2f vcol=%s" % [mi.name, s, bm.resource_name, bm.shading_mode, bm.metallic, bm.vertex_color_use_as_albedo])


func _add_magic(itachi: Dictionary) -> void:
	var pos: Vector3 = itachi.spec.pos
	var plane := PlaneMesh.new()
	plane.size = Vector2(2.8, 2.8)
	var rm := ShaderMaterial.new()
	rm.shader = load("res://showcase/shaders/rune_circle.gdshader")
	rm.set_shader_parameter("energy", 2.6)
	var circle := _mesh(plane, rm, Vector3(pos.x, 0.02, pos.z))
	circle.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var glow := OmniLight3D.new()
	glow.light_color = Color(0.35, 0.65, 1.0)
	glow.light_energy = 1.4
	glow.omni_range = 3.2
	glow.light_volumetric_fog_energy = 0.8
	world.add_child(glow)
	glow.position = Vector3(pos.x, 0.35, pos.z)
	var skel: Skeleton3D = itachi.skel
	# magic gathers in whichever hand is reaching out from the body
	var chest := Retarget.bone_world(skel, "Spine2")
	var hand := Retarget.bone_world(skel, "RightHand")
	var other := Retarget.bone_world(skel, "LeftHand")
	if Vector2(other.x - chest.x, other.z - chest.z).length() > Vector2(hand.x - chest.x, hand.z - chest.z).length():
		hand = other
	var sparks := GPUParticles3D.new()
	sparks.amount = 60
	sparks.lifetime = 1.4
	sparks.preprocess = 2.0
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.1
	pm.direction = Vector3.UP
	pm.spread = 180.0
	pm.initial_velocity_min = 0.03
	pm.initial_velocity_max = 0.18
	pm.gravity = Vector3(0, 0.25, 0)
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.8
	pm.color_ramp = _grad([[0.0, Color(0.7, 0.9, 1.0, 1.0)], [0.5, Color(0.35, 0.6, 1.0, 0.8)], [1.0, Color(0.3, 0.2, 1.0, 0.0)]])
	sparks.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.05, 0.05)
	sparks.draw_pass_1 = q
	sparks.material_override = _particle_mat(6.0)
	world.add_child(sparks)
	sparks.position = hand + Vector3(0, 0.06, 0)
	var staff_light := OmniLight3D.new()
	staff_light.light_color = Color(0.45, 0.75, 1.0)
	staff_light.light_energy = 1.6
	staff_light.omni_range = 2.6
	world.add_child(staff_light)
	staff_light.position = hand + Vector3(0, 0.1, 0)


# --------------------------------------------------------------------------------------------------- UI

func _style(bg: Color, border: Color, bw: int, radius: int, pad := Vector4(22, 8, 22, 10)) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_corner_radius_all(radius)
	sb.shadow_color = Color(0, 0, 0, 0.55)
	sb.shadow_size = 10
	sb.shadow_offset = Vector2(0, 4)
	sb.content_margin_left = pad.x
	sb.content_margin_top = pad.y
	sb.content_margin_right = pad.z
	sb.content_margin_bottom = pad.w
	return sb


func _label(text: String, font: Font, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _parchment(top: String, bottom: String, top_size: int, bottom_size: int) -> PanelContainer:
	var pc := PanelContainer.new()
	pc.add_theme_stylebox_override("panel", _style(Color(0.93, 0.86, 0.7, 0.95), Color(0.42, 0.27, 0.12), 3, 6))
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 3)
	vb.add_child(_label(top, font_title, top_size, Color(0.17, 0.09, 0.04)))
	var rule := ColorRect.new()
	rule.color = Color(0.62, 0.42, 0.14)
	rule.custom_minimum_size = Vector2(0, 2)
	vb.add_child(rule)
	vb.add_child(_label(bottom, font_italic, bottom_size, Color(0.45, 0.2, 0.08)))
	pc.add_child(vb)
	pc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return pc


func _name_plate(name_text: String, class_text: String) -> PanelContainer:
	return _parchment(name_text, class_text, 30, 21)


func _build_ui() -> void:
	var canvas := CanvasLayer.new()
	sv.add_child(canvas)
	ui = Control.new()
	ui.size = LAYOUT
	ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(ui)
	var vig := ColorRect.new()
	vig.size = LAYOUT
	var vm := ShaderMaterial.new()
	vm.shader = load("res://showcase/shaders/vignette.gdshader")
	vig.material = vm
	vig.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(vig)
	title_plate = _parchment("✦  THE PARTY  ✦", "Lantern test scene", 46, 22)
	title_sub = title_plate.get_child(0).get_child(2)
	ui.add_child(title_plate)
	var lines := "Rendered live in Godot 4.7 · Forward+\nAgX + grade LUT · SSAO · SSIL · SDFGI · SSR puddles\nvolumetric fog + mist volumes · moon shafts · glow\nbokeh depth of field · soft PCSS shadows · GPU particles"
	fx_badge = PanelContainer.new()
	fx_badge.add_theme_stylebox_override("panel", _style(Color(0.08, 0.06, 0.05, 0.78), Color(0.62, 0.45, 0.2), 2, 5, Vector4(16, 10, 16, 12)))
	var fl := _label(lines, font_body, 17, Color(0.93, 0.85, 0.68))
	fl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	fx_badge.add_child(fl)
	ui.add_child(fx_badge)


func _process(delta: float) -> void:
	_t += delta
	if not rendering:
		for f: Array in flickers:
			var l: OmniLight3D = f[0]
			l.light_energy = f[1] * (0.86 + 0.1 * sin(_t * 11.0 + f[2]) + 0.06 * sin(_t * 23.7 + f[2] * 2.0))
		_update_orbit(delta)
	title_plate.reset_size()
	title_plate.position = Vector2((LAYOUT.x - title_plate.size.x) * 0.5, 26)
	fx_badge.reset_size()
	fx_badge.position = Vector2(28, LAYOUT.y - fx_badge.size.y - 26)
	for a: Dictionary in actors:
		_place_label(a)


func _place_label(a: Dictionary) -> void:
	var label: PanelContainer = a.label
	var line: Line2D = a.line
	var head := Retarget.bone_world(a.skel, "HeadTop_End") + Vector3(0, float(a.spec.get("lift", 0.2)), 0)
	var show: bool = labels_on and not cam.is_position_behind(head)
	label.visible = show
	line.visible = show
	if not show:
		return
	label.reset_size()
	label.scale = Vector2.ONE * label_scale
	var p := cam.unproject_position(head)
	var gap := 34.0 * label_scale
	var sz := label.size * label_scale
	label.position = p - Vector2(sz.x * 0.5, sz.y + gap)
	line.points = PackedVector2Array([p - Vector2(0, gap), p])


# ------------------------------------------------------------------------------------------------ shots

const SHOTS := [
	{"name": "01_cinematic", "caption": "Cinematic · bokeh depth of field", "pos": Vector3(-5.4, 0.95, 5.7), "target": Vector3(0.5, 1.15, -0.4), "fov": 40.0, "far": 9.6, "far_t": 5.0, "blur": 0.11},
	{"name": "02_front", "caption": "Front", "pos": Vector3(0.0, 1.6, 10.2), "target": Vector3(0.0, 1.45, -0.3), "fov": 32.0, "far": 13.5, "far_t": 10.0, "blur": 0.045},
	{"name": "03_behind", "caption": "From behind", "pos": Vector3(1.0, 2.1, -5.6), "target": Vector3(0.0, 1.1, 0.6), "fov": 50.0, "far": 7.0, "far_t": 6.0, "blur": 0.08},
	{"name": "06_world", "caption": "The ruined temple in the woods", "pos": Vector3(10.5, 4.6, 13.0), "target": Vector3(-0.5, 2.0, -4.5), "fov": 46.0, "far": 24.0, "far_t": 20.0, "blur": 0.03, "label_scale": 0.7},
	{"name": "04_tabletop", "caption": "Tabletop view · the 5-ft grid", "pos": Vector3(0.0, 10.5, 9.2), "target": Vector3(0.0, 0.0, 0.2), "fov": 34.0, "near": 9.5, "near_t": 3.5, "far": 15.5, "far_t": 5.0, "blur": 0.07, "label_scale": 0.72},
]


func _set_shot(s: Dictionary) -> void:
	cam.global_position = s.pos
	cam.look_at(s.target, Vector3.UP)
	cam.fov = s.fov
	attrs.dof_blur_far_enabled = s.has("far")
	attrs.dof_blur_far_distance = s.get("far", 10.0)
	attrs.dof_blur_far_transition = s.get("far_t", 5.0)
	attrs.dof_blur_near_enabled = s.has("near")
	attrs.dof_blur_near_distance = s.get("near", 1.0)
	attrs.dof_blur_near_transition = s.get("near_t", 1.0)
	attrs.dof_blur_amount = s.get("blur", 0.1)
	labels_on = s.get("labels", true)
	label_scale = s.get("label_scale", 1.0)
	title_plate.visible = s.get("title", true)
	fx_badge.visible = s.get("badge", true) and not embedded
	title_sub.text = "Pick yours below. Drag to look around." if embedded else "Lantern test scene · " + String(s.get("caption", ""))


func _capture(s: Dictionary) -> Image:
	_set_shot(s)
	for i in int(s.get("settle", 90)):
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	return sv.get_texture().get_image()


func _portrait_shot(a: Dictionary) -> Dictionary:
	var head := Retarget.bone_world(a.skel, "Head")
	var top := Retarget.bone_world(a.skel, "HeadTop_End")
	var size := float(a.spec.head_h)
	var aim := head.lerp(top, 0.2) - Vector3(0, 0.12 * size, 0)
	var dir: Vector3 = a.face_dir
	dir = (dir + Vector3(0.25, 0, 0)).normalized()
	# "face_zoom" < 1 moves the camera in for heroes whose head is small against their body (Vax).
	var dist := (1.25 * size + 0.4) * float(a.spec.get("face_zoom", 1.0))
	return {"name": "portrait_" + String(a.spec.id), "pos": aim + dir * dist + Vector3(0, 0.06, 0), "target": aim, "fov": 26.0,
		"far": dist + 0.7, "far_t": 2.5, "blur": 0.16, "labels": false, "title": false, "badge": false, "settle": 70}


func _render_all() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
	await _settle_world()
	for s: Dictionary in SHOTS:
		var img: Image = await _capture(s)
		img.save_png(ProjectSettings.globalize_path(out_dir + String(s.name) + ".png"))
		print("[render] ", s.name, " ", img.get_size())
	var faces := []
	# The faces sheet has four tiles (the lobby portraits are cut from it), so only the first four heroes go on it.
	for a: Dictionary in actors.slice(0, 4):
		faces.append(await _capture(_portrait_shot(a)))
	var sheet: Image = await _compose_portraits(faces)
	sheet.save_png(ProjectSettings.globalize_path(out_dir + "05_faces.png"))
	print("[render] 05_faces ", sheet.get_size())
	# Heroes beyond the first four get a second sheet in the same layout (tile 1 = the fifth hero, and so on):
	# tools/ui/crop_hero_portraits.py cuts their lobby portraits from it.
	if actors.size() > 4:
		var more := []
		for a: Dictionary in actors.slice(4, 8):
			more.append(await _capture(_portrait_shot(a)))
		var sheet2: Image = await _compose_portraits(more, 4)
		sheet2.save_png(ProjectSettings.globalize_path(out_dir + "05b_faces_more.png"))
		print("[render] 05b_faces_more ", sheet2.get_size())


func _settle_world() -> void:
	# let SDFGI, volumetric fog and the noise textures finish before the first capture
	for i in 150:
		await get_tree().process_frame


func _compose_portraits(faces: Array, first: int = 0) -> Image:
	var board := Control.new()
	board.size = LAYOUT
	ui.add_child(board)
	var bg := ColorRect.new()
	bg.size = LAYOUT
	bg.color = Color(0.06, 0.045, 0.06)
	board.add_child(bg)
	var vig := ColorRect.new()
	vig.size = LAYOUT
	var vm := ShaderMaterial.new()
	vm.shader = load("res://showcase/shaders/vignette.gdshader")
	vm.set_shader_parameter("strength", 0.8)
	vig.material = vm
	board.add_child(vig)
	var tile := Vector2(420, 600)
	var gap := 40.0
	var x0 := (LAYOUT.x - (tile.x * 4 + gap * 3)) * 0.5
	for i in faces.size():
		var img: Image = faces[i]
		var isz := img.get_size()  # real pixels (2x the layout with --4k)
		var cw := int(isz.y * tile.x / tile.y)
		var crop := img.get_region(Rect2i((isz.x - cw) / 2, 0, cw, isz.y))
		crop.generate_mipmaps()  # the crop is drawn ~1.8x smaller: mipmaps keep it clean instead of shimmery
		var frame := PanelContainer.new()
		frame.add_theme_stylebox_override("panel", _style(Color(0.1, 0.07, 0.05), Color(0.72, 0.52, 0.22), 4, 4, Vector4(4, 4, 4, 4)))
		var tr := TextureRect.new()
		tr.texture = ImageTexture.create_from_image(crop)
		tr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_SCALE
		tr.custom_minimum_size = tile
		frame.add_child(tr)
		board.add_child(frame)
		frame.position = Vector2(x0 + i * (tile.x + gap), 190)
		var info: Dictionary = roster.get(actors[first + i].spec.id, {})
		var plate := _name_plate(info.get("name", ""), _class_line(info))
		board.add_child(plate)
		plate.reset_size()
		plate.position = Vector2(frame.position.x + (tile.x + 8 - plate.size.x) * 0.5, 190 + tile.y + 8 - 40)
	labels_on = false
	title_plate.visible = true
	fx_badge.visible = false
	title_sub.text = "Lantern test scene · Faces of the party"
	ui.move_child(title_plate, ui.get_child_count() - 1)
	for i in 6:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var out := sv.get_texture().get_image()
	board.queue_free()
	return out


# -------------------------------------------------------------------------------------------- pose test

func _pose_test() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
	await _settle_world()
	for id: String in POSE_CANDIDATES:
		var spec: Dictionary = {}
		for p: Dictionary in PARTY:
			if p.id == id:
				spec = _spec(p)
		var made := []
		var cands: Array = POSE_CANDIDATES[id]
		for k in cands.size():
			var s := spec.duplicate()
			s.pos = Vector3((k - 1.5) * 2.5, 0, 0)
			s.face = 0.0
			var a := _spawn_actor(s, cands[k][0], cands[k][1], "%d" % (k + 1), String(cands[k][0]).replace("_pack_", ": ").replace("_", " "))
			actors.append(a)
			made.append(a)
		var img: Image = await _capture({"name": "pose", "caption": "pose test · " + id, "pos": Vector3(0, 1.3 if spec.head_h > 1.3 else 0.8, 11.0), "target": Vector3(0, 0.9 if spec.head_h > 1.3 else 0.5, 0), "fov": 34.0 if spec.head_h > 1.3 else 24.0, "label_scale": 0.6, "settle": 30})
		img.save_png(ProjectSettings.globalize_path(out_dir + "posetest_" + id + ".png"))
		print("[posetest] ", id)
		for a: Dictionary in made:
			actors.erase(a)
			(a.holder as Node).queue_free()
			(a.label as Node).queue_free()
			(a.line as Node).queue_free()
			for r: Node in a.rings:
				(r as Node).queue_free()


# ----------------------------------------------------------------------------------------------- orbit

func _update_orbit(delta: float = 1.0 / 60.0) -> void:
	if rendering:
		return
	if not _orbit_goal.is_empty():
		var k := clampf(delta * 3.0, 0.0, 1.0)
		orbit.target = (orbit.target as Vector3).lerp(_orbit_goal["target"], k)
		orbit.dist = lerpf(float(orbit.dist), float(_orbit_goal["dist"]), k)
		orbit.pitch = lerpf(float(orbit.pitch), float(_orbit_goal["pitch"]), k)
		orbit.yaw = lerp_angle(float(orbit.yaw), float(_orbit_goal["yaw"]), k)
	var o := orbit
	var dir := Vector3(sin(o.yaw) * cos(o.pitch), -sin(o.pitch), cos(o.yaw) * cos(o.pitch))
	cam.global_position = o.target + dir * float(o.dist)
	cam.look_at(o.target, Vector3.UP)
	attrs.dof_blur_far_enabled = true
	attrs.dof_blur_far_distance = float(o.dist) + 1.5
	attrs.dof_blur_far_transition = 6.0


## Glides the camera to one hero (by roster id), or back to the whole party with overview().
func focus(id: String) -> void:
	for a: Dictionary in actors:
		if String((a["spec"] as Dictionary)["id"]) == id:
			var pos: Vector3 = (a["holder"] as Node3D).global_position
			var h := float((a["spec"] as Dictionary)["head_h"])
			_orbit_goal = {"target": pos + Vector3(0, h * 0.62, 0), "dist": 2.2 + h * 1.4, "yaw": orbit.yaw, "pitch": -0.1}
			return


func overview() -> void:
	_orbit_goal = {"target": _overview_target(), "dist": _overview_dist(), "yaw": 0.0, "pitch": -0.12}


## The middle of the party, so the camera looks at everyone.
func _overview_target() -> Vector3:
	var lo := INF
	var hi := -INF
	for a: Dictionary in actors:
		var x := (a["holder"] as Node3D).global_position.x
		lo = minf(lo, x)
		hi = maxf(hi, x)
	return Vector3(0.0 if actors.is_empty() else (lo + hi) * 0.5, 1.0, -0.2)


## How far back the camera must be for the whole party (plus room for name plates and wings) to fit across the
## stage, whatever its shape. Never closer than the classic 10 m.
func _overview_dist() -> float:
	var half := 0.0
	var mid := _overview_target().x
	for a: Dictionary in actors:
		half = maxf(half, absf((a["holder"] as Node3D).global_position.x - mid))
	half += 1.7
	var aspect := float(sv.size.x) / maxf(1.0, float(sv.size.y))
	var tan_half_width := tan(deg_to_rad(cam.fov) * 0.5) * aspect
	return maxf(10.0, half / maxf(tan_half_width, 0.1))


## The second line of a hero's name plate ("Played by Sam", "Free").
func set_plate(id: String, text: String) -> void:
	for a: Dictionary in actors:
		if String((a["spec"] as Dictionary)["id"]) == id:
			var plate := a["label"] as PanelContainer
			(plate.get_child(0).get_child(2) as Label).text = text


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventMouseMotion and (e.button_mask & MOUSE_BUTTON_MASK_LEFT):
		_orbit_goal = {}  # the player takes the camera
		orbit.yaw -= e.relative.x * 0.005
		orbit.pitch = clampf(orbit.pitch + e.relative.y * 0.004, -1.2, 0.3)
	elif e is InputEventMouseButton and e.pressed:
		if e.button_index == MOUSE_BUTTON_WHEEL_UP:
			orbit.dist = maxf(2.0, orbit.dist * 0.9)
		elif e.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			orbit.dist = minf(30.0, orbit.dist * 1.1)
