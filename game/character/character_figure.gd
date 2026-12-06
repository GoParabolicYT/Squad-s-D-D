class_name CharacterFigure
extends Node3D
## A character's 3D figure (Phase 5.6), feet on y = 0, facing +Z, scaled to the character's height (Brisky,
## a 3 ft gnome: 0.914 m). The model comes from AppearanceCatalog (a party model, or the neutral figure built
## from primitives when there is no model or the assets aren't installed). The player's look is applied
## through shader parameters (figure_tint.gdshader): tint, tint strength, hue shift. Equipped weapons and
## shields are attached to the hand bones with BoneAttachment3D, except on models whose gear is part of the
## mesh (the roster's Tripo models: their weapons are fused into the body).
##
##   var fig := CharacterFigure.new()
##   fig.setup(record["meta"]["appearance"], record["sheet"]["inventory"])
##   add_child(fig)

const SHADER := preload("res://game/character/shaders/figure_tint.gdshader")
const _CHANNELS: Array[Vector4] = [Vector4(1, 0, 0, 0), Vector4(0, 1, 0, 0), Vector4(0, 0, 1, 0), Vector4(0, 0, 0, 1), Vector4(0.333, 0.333, 0.333, 0)]

var appearance: Dictionary = {}
var inventory: Array = []
var size_category := ""
var model_id := ""
var height_m := 0.0
## What ended up in the hands: [{"hand": "main"|"off", "item": id, "bone": name}].
var gear: Array[Dictionary] = []
var _model: Node3D
var _materials: Array[ShaderMaterial] = []


func setup(app: Dictionary, inv: Array = [], size_cat: String = "") -> void:
	appearance = app.duplicate(true)
	inventory = inv.duplicate(true)
	size_category = size_cat
	rebuild()


func _ready() -> void:
	if _model == null:
		rebuild()


## Rebuilds the figure from the current appearance and inventory.
func rebuild() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_materials.clear()
	gear.clear()
	var m := AppearanceCatalog.model(String(appearance.get("model", "neutral")))
	model_id = String(m["id"])
	_model = _load_model(m)
	_model.name = "Model"
	add_child(_model)
	height_m = AppearanceCatalog.height_for(appearance, m, size_category)
	_fit_height(_model, height_m)
	_apply_materials(_model)
	set_look(Color(String(appearance.get("tint", "#ffffff"))), float(appearance.get("tint_strength", 0.0)), float(appearance.get("hue_shift", 0.0)))
	if not bool(m.get("fused_gear", false)) or not AppearanceCatalog.has_file(m):
		_attach_gear()


## Changes the look without rebuilding (live preview in the builder).
func set_look(tint: Color, strength: float, hue: float) -> void:
	for sm: ShaderMaterial in _materials:
		sm.set_shader_parameter(&"tint", tint)
		sm.set_shader_parameter(&"tint_strength", clampf(strength, 0.0, 1.0))
		sm.set_shader_parameter(&"hue_shift", clampf(hue, -0.5, 0.5))


## The figure's bounds in its own space (after scaling).
func bounds() -> AABB:
	return _merged_aabb(self)


func is_neutral() -> bool:
	return _model != null and _model.has_meta(&"neutral")


# ------------------------------------------------------------------------------------------------ building

func _load_model(m: Dictionary) -> Node3D:
	if AppearanceCatalog.has_file(m):
		var ps := load(String(m["file"])) as PackedScene
		if ps != null:
			var inst := ps.instantiate() as Node3D
			if inst != null:
				return inst
	return _mannequin()


## The neutral figure: a smooth wooden-artist's-mannequin shape, 1.75 units tall before scaling.
func _mannequin() -> Node3D:
	var root := Node3D.new()
	root.set_meta(&"neutral", true)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.78, 0.7, 0.58)
	mat.roughness = 0.75
	var parts: Array[Array] = [
		[_capsule(0.17, 0.95), Vector3(0, 1.08, 0), Vector3.ZERO],   # torso
		[_sphere(0.14), Vector3(0, 1.62, 0), Vector3.ZERO],          # head
		[_capsule(0.075, 0.82), Vector3(-0.09, 0.41, 0), Vector3.ZERO],  # legs
		[_capsule(0.075, 0.82), Vector3(0.09, 0.41, 0), Vector3.ZERO],
		[_capsule(0.055, 0.7), Vector3(-0.25, 1.12, 0), Vector3(0, 0, -8)],  # arms
		[_capsule(0.055, 0.7), Vector3(0.25, 1.12, 0), Vector3(0, 0, 8)],
	]
	for p: Array in parts:
		var mi := MeshInstance3D.new()
		mi.mesh = p[0]
		(mi.mesh as PrimitiveMesh).material = mat
		mi.position = p[1]
		mi.rotation_degrees = p[2]
		root.add_child(mi)
	for hand: Array in [["RightHand", Vector3(-0.3, 0.8, 0.02)], ["LeftHand", Vector3(0.3, 0.8, 0.02)]]:
		var mk := Marker3D.new()
		mk.name = String(hand[0])
		mk.position = hand[1]
		root.add_child(mk)
	return root


func _capsule(r: float, h: float) -> CapsuleMesh:
	var c := CapsuleMesh.new()
	c.radius = r
	c.height = h
	c.radial_segments = 24
	c.rings = 6
	return c


func _sphere(r: float) -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = r
	s.height = r * 2.0
	s.radial_segments = 24
	s.rings = 12
	return s


func _fit_height(node: Node3D, h: float) -> void:
	var box := _merged_aabb(node)
	if box.size.y <= 0.0001:
		return
	var k := h / box.size.y
	node.scale = Vector3.ONE * k
	var c := box.get_center()
	node.position = Vector3(-c.x * k, -box.position.y * k, -c.z * k)


## Every mesh's bounds in `node`'s own space (the node's own transform not included).
func _merged_aabb(node: Node3D) -> AABB:
	var out := AABB()
	var first := true
	for mi: MeshInstance3D in _meshes(node):
		if mi.mesh == null:
			continue
		var box := _relative(mi, node) * mi.mesh.get_aabb()
		if first:
			out = box
			first = false
		else:
			out = out.merge(box)
	return out


func _relative(n: Node, top: Node) -> Transform3D:
	var t := Transform3D()
	var cur: Node = n
	while cur != null and cur != top:
		if cur is Node3D:
			t = (cur as Node3D).transform * t
		cur = cur.get_parent()
	return t


func _meshes(n: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if n is MeshInstance3D:
		out.append(n as MeshInstance3D)
	for c in n.get_children():
		out.append_array(_meshes(c))
	return out


func _apply_materials(node: Node3D) -> void:
	for mi: MeshInstance3D in _meshes(node):
		if mi.mesh == null:
			continue
		for s in range(mi.mesh.get_surface_count()):
			var src := mi.get_active_material(s)
			var sm := ShaderMaterial.new()
			sm.shader = SHADER
			if src is BaseMaterial3D:
				var b := src as BaseMaterial3D
				sm.set_shader_parameter(&"albedo_color", b.albedo_color)
				if b.albedo_texture != null:
					sm.set_shader_parameter(&"albedo_tex", b.albedo_texture)
				if b.normal_enabled and b.normal_texture != null:
					sm.set_shader_parameter(&"normal_tex", b.normal_texture)
				sm.set_shader_parameter(&"roughness", b.roughness)
				if b.roughness_texture != null:
					sm.set_shader_parameter(&"rough_tex", b.roughness_texture)
					sm.set_shader_parameter(&"rough_channel", _CHANNELS[clampi(int(b.roughness_texture_channel), 0, 4)])
				sm.set_shader_parameter(&"metallic", b.metallic)
				if b.metallic_texture != null:
					sm.set_shader_parameter(&"metal_tex", b.metallic_texture)
					sm.set_shader_parameter(&"metal_channel", _CHANNELS[clampi(int(b.metallic_texture_channel), 0, 4)])
			mi.set_surface_override_material(s, sm)
			_materials.append(sm)


# ------------------------------------------------------------------------------------------------ gear

func _attach_gear() -> void:
	var main := ""
	var off := ""
	for v: Variant in inventory:
		var it: Dictionary = v
		if not bool(it.get("equipped", false)):
			continue
		var def := RulesAdapter.entry("item", String(it.get("item", "")))
		if String(def.get("armor_category", "")) == "shield":
			off = String(it["item"])
		elif String(def.get("kind", "")) == "weapon":
			if main.is_empty():
				main = String(it["item"])
			elif off.is_empty():
				off = String(it["item"])
	var bones: Dictionary = AppearanceCatalog.data().get("hand_bones", {"main": "RightHand", "off": "LeftHand"})
	if not main.is_empty():
		_hold(main, "main", String(bones.get("main", "RightHand")))
	if not off.is_empty():
		_hold(off, "off", String(bones.get("off", "LeftHand")))


func _hold(item_id: String, hand: String, bone: String) -> void:
	var holder: Node3D = null
	var skel := _skeleton(_model)
	var bone_name := ""
	if skel != null:
		for i in range(skel.get_bone_count()):
			if skel.get_bone_name(i).ends_with(bone):
				bone_name = skel.get_bone_name(i)
				break
		if not bone_name.is_empty():
			var ba := BoneAttachment3D.new()
			ba.bone_name = bone_name
			skel.add_child(ba)
			holder = ba
	if holder == null:
		holder = _model.find_child(bone, true, false) as Node3D
		bone_name = bone
	if holder == null:
		return
	var prop := _prop(item_id)
	holder.add_child(prop)
	# props are made in metres: undo whatever scale sits between the hand and the figure
	var s := _relative(holder, self).basis.get_scale().x
	if s > 0.0001:
		prop.scale = Vector3.ONE / s
	gear.append({"hand": hand, "item": item_id, "bone": bone_name})


func _prop(item_id: String) -> Node3D:
	var def := RulesAdapter.entry("item", item_id)
	var spec: Dictionary = AppearanceCatalog.data().get("gear", {})
	var root := Node3D.new()
	root.name = "Gear_" + item_id
	var metal := StandardMaterial3D.new()
	metal.albedo_color = Color(0.72, 0.74, 0.78)
	metal.metallic = 0.8
	metal.roughness = 0.35
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.42, 0.28, 0.16)
	wood.roughness = 0.8
	if String(def.get("armor_category", "")) == "shield":
		var disc := CylinderMesh.new()
		var r := float((spec.get("shield", {}) as Dictionary).get("radius", 0.3))
		disc.top_radius = r
		disc.bottom_radius = r
		disc.height = 0.04
		disc.material = wood
		var mi := MeshInstance3D.new()
		mi.mesh = disc
		mi.rotation_degrees = Vector3(90, 0, 0)
		mi.position = Vector3(0, 0, 0.06)
		root.add_child(mi)
		return root
	var props: Array = def.get("properties", [])
	var key := "default"
	if String(def.get("range_type", "")) == "ranged":
		key = "ranged"
	elif props.has("heavy") or props.has("two_handed"):
		key = "heavy"
	elif props.has("light"):
		key = "light"
	elif props.has("versatile"):
		key = "versatile"
	var length := float((spec.get(key, {}) as Dictionary).get("length", 0.85))
	var grip := MeshInstance3D.new()
	var gm := CylinderMesh.new()
	gm.top_radius = 0.018
	gm.bottom_radius = 0.018
	gm.height = 0.14
	gm.material = wood
	grip.mesh = gm
	root.add_child(grip)
	var blade := MeshInstance3D.new()
	if key == "ranged":
		var bow := CylinderMesh.new()
		bow.top_radius = 0.012
		bow.bottom_radius = 0.012
		bow.height = length
		bow.material = wood
		blade.mesh = bow
		blade.position = Vector3(0, 0, 0)
	else:
		var bm := BoxMesh.new()
		bm.size = Vector3(0.045, length, 0.01)
		bm.material = metal
		blade.mesh = bm
		blade.position = Vector3(0, 0.07 + length * 0.5, 0)
	root.add_child(blade)
	return root


func _skeleton(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n as Skeleton3D
	for c in n.get_children():
		var s := _skeleton(c)
		if s != null:
			return s
	return null
