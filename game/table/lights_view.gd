class_name LightsView
extends Node3D
## The map's light sources as real Godot lights and little props: braziers, wall torches, glowing chests,
## each flickering like fire. Rendered light is for looks; who can see what is decided by VisionQuery.
## Magical darkness shows as a dark, slowly churning sphere.

var mpc := 1.524
var shadow_budget := 4
var flicker := 1.0
var _lights: Array[Dictionary] = []   # {"light": OmniLight3D, "base": float, "seed": float}
var _sig := ""
var _t := 0.0

const FLAME := preload("res://game/table/shaders/flame.gdshader")


func sync(map: Dictionary, quality: Dictionary, flicker_amount: float = 1.0) -> void:
	var sig := JsonUtil.stringify([TableData.items(map, "lights"), quality.get("light_shadows", 4)])
	if sig == _sig:
		return
	_sig = sig
	for c in get_children():
		c.queue_free()
	_lights.clear()
	mpc = TableGrid.meters_per_cell(map.get("grid", {}))
	shadow_budget = int(quality.get("light_shadows", 4))
	flicker = flicker_amount
	var lights := TableData.items(map, "lights")
	var ids := lights.keys()
	ids.sort()
	var shadows_used := 0
	for id: Variant in ids:
		var l: Dictionary = lights[id]
		if not bool(l.get("enabled", true)):
			continue
		var pos := Vector3(float(l.get("x", 0.0)) * mpc, 0.0, float(l.get("y", 0.0)) * mpc)
		if bool(l.get("darkness", false)):
			_darkness(pos, float(l.get("dim", 15)) * TableGrid.FEET_TO_M)
			continue
		var label := String(l.get("label", "")).to_lower()
		var color := Color.from_string(String(l.get("color", "ffb46b")), Color(1.0, 0.7, 0.42))
		var height := 1.0
		var root := Node3D.new()
		root.name = String(id)
		root.position = pos
		add_child(root)
		if label.contains("campfire") or label.contains("camp fire"):
			height = _campfire(root, color)
		elif label.contains("brazier"):
			height = _brazier(root, color)
		elif label.contains("standing torch"):
			height = _standing_torch(root, color)
		elif label.contains("torch"):
			height = _torch(root, color)
		elif label.contains("lantern"):
			height = _lantern(root, color)
		elif label.contains("candle"):
			height = _candle(root, color)
		elif label.contains("chest"):
			height = _chest(root, color)
		else:
			height = _flame(root, Vector3(0, 0.9, 0), color, 0.6)
		var omni := OmniLight3D.new()
		omni.light_color = color
		var dim_m := float(l.get("dim", 30)) * TableGrid.FEET_TO_M
		var bright_m := float(l.get("bright", 15)) * TableGrid.FEET_TO_M
		omni.omni_range = dim_m * 1.2
		omni.omni_attenuation = 0.9
		omni.light_energy = 1.2 + bright_m * 0.18
		omni.light_size = 0.15
		omni.light_volumetric_fog_energy = 1.2
		omni.position = Vector3(0, height + 0.25, 0)
		if shadows_used < shadow_budget:
			omni.shadow_enabled = true
			omni.shadow_blur = 1.5
			shadows_used += 1
		root.add_child(omni)
		var heat := VfxHeatShimmer.kind_for(label)
		if heat != &"":
			omni.add_child(VfxHeatShimmer.new(heat))
		_lights.append({"light": omni, "base": omni.light_energy, "seed": float(hash(String(id)) % 1000)})


## One shadow budget for every light on the board (QA PERF-010: the tavern had 12 shadowed omnis): the
## `budget` lights that matter most where the camera looks (bright and near `focus`) keep their shadows, the
## rest light without them. Hidden lights never cast. Returns how many cast shadows now.
static func cap_shadows(list: Array[Light3D], budget: int, focus: Vector3) -> int:
	var scored: Array = []
	for l in list:
		if not is_instance_valid(l):
			continue
		var score := -1.0
		if l.is_visible_in_tree() and l.light_energy > 0.0:
			var reach := (l as OmniLight3D).omni_range if l is OmniLight3D else ((l as SpotLight3D).spot_range if l is SpotLight3D else 10.0)
			score = l.light_energy * reach / (1.0 + l.global_position.distance_to(focus))
		scored.append([score, l])
	scored.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	var n := 0
	for i in scored.size():
		var l: Light3D = scored[i][1]
		var on := i < budget and float(scored[i][0]) >= 0.0
		if l.shadow_enabled != on:
			l.shadow_enabled = on
			if on:
				l.shadow_blur = 1.5
		if on:
			n += 1
	return n


func _process(delta: float) -> void:
	_t += delta
	for d in _lights:
		var l: OmniLight3D = d["light"]
		var s := float(d["seed"])
		var n := sin(_t * 9.1 + s) * 0.5 + sin(_t * 23.7 + s * 1.7) * 0.3 + sin(_t * 3.3 + s * 0.3) * 0.2
		l.light_energy = float(d["base"]) * (1.0 + n * 0.09 * flicker)


static func _mat(c: Color, rough: float = 0.6, metal: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m


static func _emit(c: Color, energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = c * energy
	return m


func _mesh(parent: Node3D, mesh: Mesh, mat: Material, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi


func _brazier(root: Node3D, color: Color) -> float:
	var iron := _mat(Color(0.12, 0.11, 0.12), 0.5, 0.7)
	var bowl := CylinderMesh.new()
	bowl.top_radius = 0.42
	bowl.bottom_radius = 0.2
	bowl.height = 0.28
	_mesh(root, bowl, iron, Vector3(0, 0.78, 0))
	for k in 3:
		var leg := CylinderMesh.new()
		leg.top_radius = 0.03
		leg.bottom_radius = 0.04
		leg.height = 0.7
		var a := TAU * k / 3.0
		var m := _mesh(root, leg, iron, Vector3(cos(a) * 0.2, 0.35, sin(a) * 0.2))
		m.rotation = Vector3(sin(a) * 0.25, 0, -cos(a) * 0.25)
	var coals := CylinderMesh.new()
	coals.top_radius = 0.36
	coals.bottom_radius = 0.36
	coals.height = 0.04
	_mesh(root, coals, _emit(Color(1.0, 0.33, 0.09), 1.25), Vector3(0, 0.9, 0))
	return _flame(root, Vector3(0, 0.92, 0), color, 1.0)


## A campfire on the ground: a ring of stones round crossed logs, the flames low and wide.
func _campfire(root: Node3D, color: Color) -> float:
	var stone := _mat(Color(0.36, 0.34, 0.32), 0.95)
	for k in 9:
		var a := TAU * float(k) / 9.0
		var s := SphereMesh.new()
		s.radius = 0.11
		s.height = 0.16
		_mesh(root, s, stone, Vector3(cos(a) * 0.42, 0.07, sin(a) * 0.42))
	var wood := _mat(Color(0.22, 0.13, 0.07), 0.9)
	for k in 3:
		var lg := CylinderMesh.new()
		lg.top_radius = 0.06
		lg.bottom_radius = 0.07
		lg.height = 0.62
		var m := _mesh(root, lg, wood, Vector3(0, 0.08, 0))
		m.rotation = Vector3(PI * 0.5 - 0.18, TAU * float(k) / 3.0, 0)
	var embers := CylinderMesh.new()
	embers.top_radius = 0.22
	embers.bottom_radius = 0.26
	embers.height = 0.05
	_mesh(root, embers, _emit(Color(1.0, 0.32, 0.08), 1.4), Vector3(0, 0.025, 0))
	return _flame(root, Vector3(0, 0.05, 0), color, 1.15)


## A torch on a pole driven into the ground (a torch placed in the open, away from any wall).
func _standing_torch(root: Node3D, color: Color) -> float:
	var pole := CylinderMesh.new()
	pole.top_radius = 0.035
	pole.bottom_radius = 0.045
	pole.height = 1.45
	_mesh(root, pole, _mat(Color(0.25, 0.15, 0.08)), Vector3(0, 0.725, 0))
	var head := CylinderMesh.new()
	head.top_radius = 0.07
	head.bottom_radius = 0.045
	head.height = 0.16
	_mesh(root, head, _mat(Color(0.1, 0.08, 0.06)), Vector3(0, 1.5, 0))
	return _flame(root, Vector3(0, 1.52, 0), color, 0.6)


## A hooded lantern standing on the floor.
func _lantern(root: Node3D, color: Color) -> float:
	var iron := _mat(Color(0.14, 0.13, 0.12), 0.45, 0.75)
	var base := CylinderMesh.new()
	base.top_radius = 0.1
	base.bottom_radius = 0.11
	base.height = 0.04
	_mesh(root, base, iron, Vector3(0, 0.02, 0))
	var glass := CylinderMesh.new()
	glass.top_radius = 0.085
	glass.bottom_radius = 0.085
	glass.height = 0.2
	_mesh(root, glass, _emit(color.lightened(0.2), 1.1), Vector3(0, 0.14, 0))
	var hood := CylinderMesh.new()
	hood.top_radius = 0.03
	hood.bottom_radius = 0.11
	hood.height = 0.08
	_mesh(root, hood, iron, Vector3(0, 0.28, 0))
	var ring := TorusMesh.new()
	ring.inner_radius = 0.035
	ring.outer_radius = 0.05
	var r := _mesh(root, ring, iron, Vector3(0, 0.34, 0))
	r.rotation.x = PI * 0.5
	return 0.3


## A candle on the floor.
func _candle(root: Node3D, color: Color) -> float:
	var wax := CylinderMesh.new()
	wax.top_radius = 0.035
	wax.bottom_radius = 0.04
	wax.height = 0.18
	_mesh(root, wax, _mat(Color(0.93, 0.88, 0.76), 0.6), Vector3(0, 0.09, 0))
	return _flame(root, Vector3(0, 0.18, 0), color, 0.18)


func _torch(root: Node3D, color: Color) -> float:
	var stick := CylinderMesh.new()
	stick.top_radius = 0.045
	stick.bottom_radius = 0.03
	stick.height = 0.55
	var m := _mesh(root, stick, _mat(Color(0.25, 0.14, 0.07)), Vector3(0, 1.25, 0))
	m.rotation.z = 0.35
	var bracket := BoxMesh.new()
	bracket.size = Vector3(0.12, 0.08, 0.12)
	_mesh(root, bracket, _mat(Color(0.15, 0.14, 0.15), 0.4, 0.8), Vector3(0.05, 1.08, 0))
	return _flame(root, Vector3(-0.1, 1.55, 0), color, 0.55)


func _chest(root: Node3D, color: Color) -> float:
	var box := BoxMesh.new()
	box.size = Vector3(0.9, 0.5, 0.55)
	_mesh(root, box, _mat(Color(0.32, 0.18, 0.08)), Vector3(0, 0.25, 0))
	var lid := CylinderMesh.new()
	lid.top_radius = 0.275
	lid.bottom_radius = 0.275
	lid.height = 0.9
	var l := _mesh(root, lid, _mat(Color(0.3, 0.17, 0.08)), Vector3(0, 0.5, 0))
	l.rotation.z = PI * 0.5
	var band := BoxMesh.new()
	band.size = Vector3(0.06, 0.82, 0.58)
	_mesh(root, band, _mat(Color(0.8, 0.62, 0.3), 0.3, 0.9), Vector3(0, 0.38, 0))
	var glow := SphereMesh.new()
	glow.radius = 0.12
	glow.height = 0.24
	_mesh(root, glow, _emit(color, 1.6), Vector3(0, 0.82, 0))
	return 0.8


## A little stylised flame: a flickering flame card (shaders/flame.gdshader) and rising sparks. Returns its
## height.
func _flame(root: Node3D, at: Vector3, color: Color, size: float) -> float:
	var card := QuadMesh.new()
	card.size = Vector2(0.42, 0.78) * size
	var fm := ShaderMaterial.new()
	fm.shader = FLAME
	fm.set_shader_parameter("color", color.lerp(Color(1.0, 0.6, 0.25), 0.35))
	fm.set_shader_parameter("energy", 1.45)
	fm.set_shader_parameter("seed", float(hash(root.name) % 97))
	var fl := _mesh(root, card, fm, at + Vector3(0, 0.36 * size, 0))
	fl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var sparks := GPUParticles3D.new()
	sparks.amount = 14
	sparks.lifetime = 1.2
	sparks.preprocess = 1.0
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.1 * size
	pm.direction = Vector3.UP
	pm.spread = 25.0
	pm.initial_velocity_min = 0.3
	pm.initial_velocity_max = 0.8
	pm.gravity = Vector3(0, 0.4, 0)
	pm.scale_min = 0.5
	pm.scale_max = 1.0
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 1.0])
	g.colors = PackedColorArray([Color(1.0, 0.7, 0.3, 1.0), Color(1.0, 0.2, 0.05, 0.0)])
	var gt := GradientTexture1D.new()
	gt.gradient = g
	pm.color_ramp = gt
	sparks.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.03, 0.03)
	var qm := StandardMaterial3D.new()
	qm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	qm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	qm.vertex_color_use_as_albedo = true
	qm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	qm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	qm.albedo_color = Color(1.8, 1.8, 1.8)
	q.material = qm
	sparks.draw_pass_1 = q
	sparks.position = at + Vector3(0, 0.25 * size, 0)
	sparks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(sparks)
	return at.y + 0.3 * size


func _darkness(pos: Vector3, radius: float) -> void:
	var s := SphereMesh.new()
	s.radius = radius
	s.height = radius * 2.0
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(0.0, 0.0, 0.02, 0.88)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	var mi := MeshInstance3D.new()
	mi.mesh = s
	mi.material_override = m
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
