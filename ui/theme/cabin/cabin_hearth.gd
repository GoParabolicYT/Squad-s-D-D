class_name CabinHearth
extends RefCounted
## The stone fireplace in the cabin's back-right corner (ui/theme/cabin/cabin_scene.gd): a fieldstone chimney breast
## with a sooty firebox, a slate hearth, a hewn mantel with a clock and a candelabra, antlers above, and the fire
## itself: logs burning on iron fire dogs over a bed of embers, tongues of flame, rising sparks, and a light whose
## warmth and strength drift slowly like a real fire's. Firewood is stacked beside it with a hatchet.
## Local frame (metres): the corner at the origin, +z out into the room, +x to the viewer's right.

const FLAME_SHADER := preload("res://ui/theme/cabin/shaders/cabin_flame.gdshader")
const LOG_SHADER := preload("res://ui/theme/cabin/shaders/cabin_ember_log.gdshader")
const BOARD_FLAME := preload("res://game/dice/shaders/board_flame.gdshader")
const CORNER := Vector3(CabinRoom.W, 0.0, -CabinRoom.D)
const FRONT := 1.0        # the breast's face, out from the corner
const HALF := 0.85        # half its width
const OPEN_HALF := 0.48   # half the firebox opening
const HEARTH_TOP := 0.32     # a raised hearth: the fire burns above the table's height, in sight from the door
const OPEN_TOP := 1.1
const LINTEL_TOP := 1.32
const MANTEL := Vector2(1.32, 1.48)   # bottom and top of the mantel beam

var scene: CabinScene
var kit: CabinKit
var root: Node3D
var fire_light: OmniLight3D
var fill_light: OmniLight3D
var _stone: Material
var _soot: Material
var _iron: Material


func _init(owner_scene: CabinScene) -> void:
	scene = owner_scene
	kit = owner_scene.kit


## A point in the hearth's frame, in room metres.
func to_room(local: Vector3) -> Vector3:
	return root.transform * local


func build() -> void:
	root = Node3D.new()
	root.name = "Hearth"
	root.position = CORNER
	root.rotation.y = -PI * 0.25
	scene.room.add_child(root)
	_stone = kit.pbr("stacked_stone_wall", {"triplanar": true, "tile": 1.6, "tint": Color(0.88, 0.82, 0.78), "fallback": Color(0.3, 0.27, 0.25)})
	_soot = kit.pbr("stacked_stone_wall", {"triplanar": true, "tile": 1.6, "tint": Color(0.16, 0.13, 0.12), "fallback": Color(0.05, 0.045, 0.04)})
	_iron = kit.plain(Color(0.05, 0.045, 0.045), 0.55, 0.85, {"noise": 0.05, "noise_strength": 0.4, "noise_scale": 6.0})
	_masonry()
	_fire()
	_mantel()
	_firewood()


func _masonry() -> void:
	var back := -0.4
	var depth := FRONT - back
	var zc := (FRONT + back) * 0.5
	var pier_w := HALF - OPEN_HALF
	for sx: float in [-1.0, 1.0]:
		kit.box(root, Vector3(pier_w, LINTEL_TOP, depth), Vector3(sx * (OPEN_HALF + pier_w * 0.5), LINTEL_TOP * 0.5, zc), _stone, "Pier")
	# The lintel over the opening, and the firebox's back and roof (soot-black inside).
	kit.box(root, Vector3(OPEN_HALF * 2.0, LINTEL_TOP - OPEN_TOP, 0.55), Vector3(0, (OPEN_TOP + LINTEL_TOP) * 0.5, FRONT - 0.275), _stone, "Lintel")
	kit.box(root, Vector3(OPEN_HALF * 2.0, LINTEL_TOP, 0.85), Vector3(0, LINTEL_TOP * 0.5, back + 0.425), _soot, "FireBack")
	for sx: float in [-1.0, 1.0]:
		kit.box(root, Vector3(0.02, OPEN_TOP - HEARTH_TOP, 0.55), Vector3(sx * (OPEN_HALF - 0.01), (HEARTH_TOP + OPEN_TOP) * 0.5, FRONT - 0.275), _soot, "FireSide")
	kit.box(root, Vector3(OPEN_HALF * 2.0, 0.02, 0.55), Vector3(0, OPEN_TOP - 0.01, FRONT - 0.275), _soot, "FireRoof")
	# The breast above the mantel, stepping in as the chimney rises through the roof.
	kit.box(root, Vector3(HALF * 2.0, 0.6, depth - 0.06), Vector3(0, LINTEL_TOP + 0.3, zc - 0.03), _stone, "Breast")
	kit.box(root, Vector3(HALF * 1.6, 3.2, depth - 0.18), Vector3(0, LINTEL_TOP + 0.6 + 1.6, zc - 0.09), _stone, "Chimney")
	# The slate hearth, raised a hand's height, running under the fire too.
	var slate := kit.pbr("slate_floor", {"triplanar": true, "tile": 2.29, "tint": Color(0.75, 0.75, 0.78), "fallback": Color(0.12, 0.12, 0.13)})
	var hearth := kit.box(root, Vector3(2.0, HEARTH_TOP, 0.55 + FRONT - 0.45), Vector3(0, HEARTH_TOP * 0.5, (0.45 + FRONT + 0.55) * 0.5), slate, "HearthSlab")
	hearth.set_meta(&"support_surface", true)


func _fire() -> void:
	var fire := Node3D.new()
	fire.name = "Fire"
	fire.position = Vector3(0, HEARTH_TOP, FRONT - 0.3)
	root.add_child(fire)
	# Fire dogs: two iron supports with a bar between, standing on the hearth.
	for sx: float in [-0.24, 0.24]:
		kit.box(fire, Vector3(0.035, 0.03, 0.32), Vector3(sx, 0.015, 0.0), _iron, "DogFoot")
		kit.box(fire, Vector3(0.03, 0.16, 0.03), Vector3(sx, 0.08, 0.13), _iron, "DogPost")
		kit.box(fire, Vector3(0.03, 0.03, 0.3), Vector3(sx, 0.145, -0.01), _iron, "DogBar")
	CabinKit.mark_prop(fire)
	# Embers glowing on the hearth under the logs.
	var bed_mat := _log_material(1.0, 3.0, 2.0)
	var bed := kit.place(fire, _ember_bed(), Vector3(0, 0.0, -0.02), bed_mat, "EmberBed")
	bed.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Three logs: two across the dogs, one leaning in on top.
	var logs := Node3D.new()
	logs.name = "Logs"
	fire.add_child(logs)
	var specs: Array[Array] = [[Vector3(0, 0.16 + 0.06, 0.06), 0.06, 0.62, 0.0, 0.0], [Vector3(0.02, 0.16 + 0.055, -0.1), 0.055, 0.58, 0.12, 0.0],
		[Vector3(-0.02, 0.16 + 0.06 + 0.1, -0.02), 0.05, 0.5, -0.35, 0.25]]
	var i := 0
	for s: Array in specs:
		var mesh := kit.log_mesh(float(s[2]), float(s[1]), 40 + i, 16, 4)
		var lg := kit.place(logs, mesh, s[0] as Vector3, _log_material(0.75 + i * 0.1, 1.2, float(i)), "Log")
		lg.rotation = Vector3(float(s[4]), float(s[3]), 0.0)
		i += 1
	CabinKit.mark_prop(logs)
	# The flames: crossed cards over the logs.
	for k in range(4):
		var m := ShaderMaterial.new()
		m.shader = FLAME_SHADER
		m.set_shader_parameter(&"seed", float(k) * 2.3)
		m.set_shader_parameter(&"intensity", 2.4 if k < 3 else 1.6)
		m.set_shader_parameter(&"speed", 0.9 + 0.12 * k)
		m.set_shader_parameter(&"soft", 0.05 * CabinScene.UNIT)
		scene.add_motion(m)
		var q := QuadMesh.new()
		q.size = Vector2(0.62, 0.58) if k < 3 else Vector2(0.38, 0.75)
		var card := kit.place(fire, q, Vector3(0, 0.16 + q.size.y * 0.5 - 0.02, -0.02), m, "Flame")
		card.rotation.y = PI / 3.0 * k
		card.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		CabinKit.not_solid(card)
	_sparks(to_room(Vector3(0, HEARTH_TOP + 0.25, FRONT - 0.32)))
	# The fire's light: low in the opening, warm, breathing slowly; and a soft bounce off the hearth.
	var at := to_room(Vector3(0, HEARTH_TOP + 0.38, FRONT - 0.12)) * CabinScene.UNIT
	fire_light = OmniLight3D.new()
	fire_light.name = "FireLight"
	fire_light.light_color = Color(1.0, 0.56, 0.24)
	fire_light.light_energy = 26.0
	fire_light.omni_range = 8.5 * CabinScene.UNIT
	fire_light.omni_attenuation = 0.95
	fire_light.shadow_enabled = scene.tier() != "low"
	fire_light.shadow_blur = 1.5
	fire_light.shadow_bias = 0.08
	fire_light.light_size = 0.12 * CabinScene.UNIT
	fire_light.light_volumetric_fog_energy = 0.6
	fire_light.set_meta(&"haze_size", 0.55 * CabinScene.UNIT)
	fire_light.position = at
	scene.fx.add_child(fire_light)
	scene.add_flicker(fire_light, 0.2, 0.55, true)
	fill_light = OmniLight3D.new()
	fill_light.name = "HearthGlow"
	fill_light.light_color = Color(1.0, 0.45, 0.18)
	fill_light.light_energy = 6.0
	fill_light.omni_range = 2.6 * CabinScene.UNIT
	fill_light.omni_attenuation = 1.2
	fill_light.shadow_enabled = false
	fill_light.set_meta(&"no_haze", true)
	fill_light.position = to_room(Vector3(0, HEARTH_TOP + 0.08, FRONT + 0.25)) * CabinScene.UNIT
	scene.fx.add_child(fill_light)
	scene.add_flicker(fill_light, 0.3, 0.8)


func _log_material(char_amount: float, glow: float, seed_value: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = LOG_SHADER
	var albedo := kit.tex("bark_brown_02", "diff")
	var normal := kit.tex("bark_brown_02", "nor_gl")
	m.set_shader_parameter(&"has_bark", albedo != null)
	if albedo != null:
		m.set_shader_parameter(&"bark_albedo", albedo)
	if normal != null:
		m.set_shader_parameter(&"bark_normal", normal)
	m.set_shader_parameter(&"uv_scale", Vector2(0.4, 0.6))
	m.set_shader_parameter(&"char_amount", char_amount)
	m.set_shader_parameter(&"glow", glow)
	m.set_shader_parameter(&"seed", seed_value)
	scene.add_motion(m)
	return m


## A low mound of embers and ash (a flattened dome).
func _ember_bed() -> ArrayMesh:
	var profile := PackedVector2Array()
	for k in range(9):
		var a := PI * 0.5 * float(k) / 8.0
		profile.append(Vector2(cos(a) * 0.3, sin(a) * 0.035))
	profile.reverse()
	var flipped := PackedVector2Array()
	for p: Vector2 in profile:
		flipped.append(p)
	return kit.lathe(_upward(flipped), 28)


## Lathe profiles run bottom to top on the outside: from the rim up to the crown.
func _upward(points: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for k in range(points.size() - 1, -1, -1):
		out.append(points[k])
	return out


func _sparks(at_m: Vector3) -> void:
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1.0, 0.85, 0.5, 0.0))
	ramp.set_color(1, Color(1.0, 0.3, 0.08, 0.0))
	ramp.add_point(0.08, Color(1.0, 0.8, 0.45, 1.0))
	ramp.add_point(0.6, Color(1.0, 0.45, 0.15, 0.6))
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	m.emission_box_extents = Vector3(0.22, 0.04, 0.12) * CabinScene.UNIT
	m.direction = Vector3.UP
	m.spread = 18.0
	m.initial_velocity_min = 0.35 * CabinScene.UNIT
	m.initial_velocity_max = 0.9 * CabinScene.UNIT
	m.gravity = Vector3(0, 0.15, 0) * CabinScene.UNIT
	m.damping_min = 0.4 * CabinScene.UNIT
	m.damping_max = 0.8 * CabinScene.UNIT
	m.turbulence_enabled = true
	m.turbulence_noise_strength = 1.2
	m.turbulence_noise_scale = 1.5
	m.turbulence_influence_min = 0.05
	m.turbulence_influence_max = 0.15
	m.scale_min = 0.5
	m.scale_max = 1.2
	var tex := GradientTexture1D.new()
	tex.gradient = ramp
	m.color_ramp = tex
	var p := GPUParticles3D.new()
	p.name = "Sparks"
	p.amount = 48
	p.lifetime = 2.4
	p.preprocess = 2.4
	p.process_material = m
	p.position = at_m * CabinScene.UNIT
	p.visibility_aabb = AABB(Vector3(-1.0, -0.5, -1.0) * CabinScene.UNIT, Vector3(2.0, 3.5, 2.0) * CabinScene.UNIT)
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * 0.012 * CabinScene.UNIT
	quad.material = spark_material()
	p.draw_pass_1 = quad
	scene.fx.add_child(p)
	scene.add_particles(p)
	# Tongues of flame licking up from the embers, between the cards.
	var lick := m.duplicate() as ParticleProcessMaterial
	lick.emission_box_extents = Vector3(0.2, 0.02, 0.1) * CabinScene.UNIT
	lick.initial_velocity_min = 0.25 * CabinScene.UNIT
	lick.initial_velocity_max = 0.45 * CabinScene.UNIT
	lick.turbulence_influence_max = 0.06
	lick.scale_min = 0.7
	lick.scale_max = 1.3
	var curve := Curve.new()
	curve.add_point(Vector2(0, 0.5))
	curve.add_point(Vector2(0.3, 1.0))
	curve.add_point(Vector2(1, 0.0))
	var ct := CurveTexture.new()
	ct.curve = curve
	lick.scale_curve = ct
	var lramp := Gradient.new()
	lramp.set_color(0, Color(1.0, 0.7, 0.3, 0.0))
	lramp.set_color(1, Color(0.8, 0.2, 0.04, 0.0))
	lramp.add_point(0.15, Color(1.0, 0.62, 0.25, 0.55))
	var ltex := GradientTexture1D.new()
	ltex.gradient = lramp
	lick.color_ramp = ltex
	var licks := GPUParticles3D.new()
	licks.name = "Licks"
	licks.amount = 22
	licks.lifetime = 0.7
	licks.preprocess = 1.0
	licks.process_material = lick
	licks.position = (at_m - Vector3(0, 0.08, 0)) * CabinScene.UNIT
	licks.visibility_aabb = p.visibility_aabb
	licks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var lq := QuadMesh.new()
	lq.size = Vector2.ONE * 0.16 * CabinScene.UNIT
	lq.material = spark_material()
	licks.draw_pass_1 = lq
	scene.fx.add_child(licks)
	scene.add_particles(licks)


## A soft glowing dot, additive and facing the camera, tinted by each particle's colour.
static func spark_material() -> StandardMaterial3D:
	var g := Gradient.new()
	g.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.35), Color(1, 1, 1, 0)])
	g.offsets = PackedFloat32Array([0.0, 0.3, 1.0])
	var dot := GradientTexture2D.new()
	dot.gradient = g
	dot.fill = GradientTexture2D.FILL_RADIAL
	dot.fill_from = Vector2(0.5, 0.5)
	dot.fill_to = Vector2(1.0, 0.5)
	dot.width = 64
	dot.height = 64
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = dot
	m.albedo_color = Color(3.0, 2.0, 1.1)
	m.disable_fog = true
	return m


func _mantel() -> void:
	var wood := kit.pbr("rough_wood", {"triplanar": true, "tile": 0.5, "tint": Color(0.55, 0.4, 0.3), "fallback": Color(0.22, 0.15, 0.1)})
	var depth := 0.26
	var beam := kit.box(root, Vector3(2.0, MANTEL.y - MANTEL.x, depth), Vector3(0, (MANTEL.x + MANTEL.y) * 0.5, FRONT + 0.18 - depth * 0.5), wood, "Mantel")
	beam.set_meta(&"support_surface", true)
	var top := MANTEL.y
	var shelf := Node3D.new()
	shelf.name = "MantelThings"
	root.add_child(shelf)
	var z := FRONT + 0.05
	kit.prop(shelf, scene.room, "mantel_clock_01", Vector3(0.0, top, z), 0.0, top)
	# The candleholders: a single candle and the three-branched one, flames lit.
	var holders := kit.model("brass_candleholders")
	if holders != null:
		for c: Node in holders.get_children():
			var n3 := c as Node3D
			if n3 == null:
				continue
			var keep := String(n3.name)
			if keep.ends_with("01") or keep.ends_with("02"):
				var piece := n3
				holders.remove_child(piece)
				piece.owner = null
				piece.position = Vector3(-0.86 if keep.ends_with("01") else 0.62, top, z - 0.02)
				piece.rotation.y = 0.3 if keep.ends_with("01") else -0.2
				shelf.add_child(piece)
				CabinKit.rest_on(piece, scene.room, top)
				CabinKit.mark_prop(piece)
				_light_candles(piece)
		holders.free()
	# A mug of coffee keeping warm at the end of the mantel.
	var mug := CabinTable.make_mug(scene, kit, 1, 0.7)
	mug.position = Vector3(0.3, top, z + 0.02)
	mug.rotation.y = 1.1
	shelf.add_child(mug)
	CabinKit.rest_on(mug, scene.room, top)
	CabinKit.mark_prop(mug)
	# Antlers on a wooden plaque above.
	var antlers := CabinDecor.make_antlers(kit, wood)
	antlers.position = Vector3(0, 2.2, FRONT - 0.18)   # on the chimney's face
	root.add_child(antlers)
	CabinKit.mark_prop(antlers, "wall", root.transform.basis * Vector3(0, 0, 1))


## Replaces a candleholder model's own flame meshes with living flames (and gives the group one light).
func _light_candles(piece: Node3D) -> void:
	var tips: Array[Vector3] = []
	_find_flames(piece, tips)
	for tip: Vector3 in tips:
		var fm := ShaderMaterial.new()
		fm.shader = BOARD_FLAME
		fm.set_shader_parameter(&"flicker_seed", tip.x * 7.0 + tip.z)
		fm.set_shader_parameter(&"energy", 5.0)
		scene.add_motion(fm)
		var q := QuadMesh.new()
		q.size = Vector2(0.016, 0.04) * CabinScene.UNIT
		var flame := MeshInstance3D.new()
		flame.mesh = q
		flame.material_override = fm
		flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		flame.position = (tip + Vector3(0, 0.012, 0)) * CabinScene.UNIT
		CabinKit.not_solid(flame)
		scene.fx.add_child(flame)
	if tips.is_empty():
		return
	var mid := Vector3.ZERO
	for t: Vector3 in tips:
		mid += t
	mid /= tips.size()
	var l := OmniLight3D.new()
	l.name = "MantelCandles"
	l.light_color = Color(1.0, 0.64, 0.32)
	l.light_energy = 2.2 * tips.size()
	l.omni_range = 1.6 * CabinScene.UNIT
	l.omni_attenuation = 1.3
	l.shadow_enabled = false
	l.set_meta(&"no_haze", true)
	l.position = (mid + Vector3(0, 0.04, 0)) * CabinScene.UNIT
	scene.fx.add_child(l)
	scene.add_flicker(l, 0.08, 1.0)


## The model's flame meshes (material "..._flame"): hidden, their tips (room metres) collected.
func _find_flames(node: Node, tips: Array[Vector3]) -> void:
	var mi := node as MeshInstance3D
	if mi != null and mi.mesh != null:
		for s in range(mi.mesh.get_surface_count()):
			var mat := mi.mesh.surface_get_material(s)
			if mat != null and String(mat.resource_name).ends_with("flame"):
				var box := CabinKit.relative_xform(mi, scene.room) * mi.get_aabb()
				tips.append(Vector3(box.get_center().x, box.position.y, box.get_center().z))
				mi.set_surface_override_material(s, _invisible())
	for c: Node in node.get_children():
		_find_flames(c, tips)


func _invisible() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(0, 0, 0, 0)
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return m


## Split logs stacked against the right wall, and the hatchet leaning on them.
func _firewood() -> void:
	var stack := Node3D.new()
	stack.name = "Firewood"
	stack.position = Vector3(CabinRoom.W - CabinRoom.wall_inset() - 0.24, 0.0, 0.4)
	scene.room.add_child(stack)
	var bark := kit.pbr("bark_brown_02", {"uv": Vector2(1.2, 0.5), "tint": Color(0.85, 0.75, 0.65), "fallback": Color(0.25, 0.17, 0.1)})
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var r := 0.065
	var rows := 4
	for row in range(rows):
		var count := 4 - row % 2
		for k in range(count):
			var rr := r * rng.randf_range(0.85, 1.1)
			var length := rng.randf_range(0.38, 0.46)
			var lg := kit.place(stack, kit.log_mesh(length, rr, 100 + row * 10 + k, 10, 2), Vector3.ZERO, bark, "Split")
			lg.rotation.y = PI * 0.5 + rng.randf_range(-0.06, 0.06)
			var y := r + row * r * 1.72
			lg.position = Vector3(rng.randf_range(-0.02, 0.02), y + (rr - r) * 0.0, (float(k) - (count - 1) * 0.5) * r * 2.0)
	CabinKit.rest_on(stack, scene.room, 0.0)
	CabinKit.mark_prop(stack)
	var hatchet := kit.model("hatchet")
	if hatchet != null:
		hatchet.position = Vector3(stack.position.x - 0.3, 0.0, stack.position.z + 0.42)
		hatchet.rotation = Vector3(0.0, -0.4, PI * 0.5)   # lying on its side
		scene.room.add_child(hatchet)
		CabinKit.rest_on(hatchet, scene.room, 0.0, true)
		CabinKit.mark_prop(hatchet)
