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
		if label.contains("brazier"):
			height = _brazier(root, color)
		elif label.contains("torch"):
			height = _torch(root, color)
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
		_lights.append({"light": omni, "base": omni.light_energy, "seed": float(hash(String(id)) % 1000)})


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
