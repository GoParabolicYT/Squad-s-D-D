class_name TokenVariant
extends RefCounted
## A token's "variant": one shared base model (a commoner, a guard, a hunter) made into many townsfolk by an
## outfit tint, a hair tint and something in the right hand (game/table/data/token_variants.json). Anything
## unknown is skipped, so a missing or broken variant shows the plain model.

const DATA := "res://game/table/data/token_variants.json"

static var _data: Dictionary = {}


static func data() -> Dictionary:
	if _data.is_empty():
		var r := JsonUtil.read_file(DATA)
		_data = r.value if r.ok and r.value is Dictionary else {"variants": {}, "colours": {}, "hand": {}}
	return _data


## A variant (a name, "red+lantern", or {tint, hair, hand}) as {"tint": Color, "hair": Color, "hand": id};
## only the parts that resolve are there ({} = the plain model).
static func spec(v: Variant) -> Dictionary:
	var raw: Dictionary = {}
	if v is Dictionary:
		raw = v
	elif v is String and not String(v).is_empty():
		var named: Variant = (data().get("variants", {}) as Dictionary).get(String(v))
		if named is Dictionary:
			raw = named
		else:
			for w: String in String(v).to_lower().replace(",", "+").split("+", false):
				var word := w.strip_edges()
				if word.begins_with("hair:"):
					raw["hair"] = word.trim_prefix("hair:")
				elif (data().get("hand", {}) as Dictionary).has(word):
					raw["hand"] = word
				else:
					raw["tint"] = word
	var out: Dictionary = {}
	for k: String in ["tint", "hair"]:
		var c := colour(String(raw.get(k, "")))
		if c.a > 0.0:
			out[k] = c
	var hand := String(raw.get("hand", ""))
	if (data().get("hand", {}) as Dictionary).has(hand):
		out["hand"] = hand
	return out


## A colour name from the data, or a hex code; transparent when it's neither.
static func colour(name: String) -> Color:
	if name.is_empty():
		return Color(0, 0, 0, 0)
	var named := String((data().get("colours", {}) as Dictionary).get(name.to_lower(), ""))
	if not named.is_empty():
		return Color.from_string(named, Color(0, 0, 0, 0))
	if Color.html_is_valid(name):
		return Color.html(name)
	return Color(0, 0, 0, 0)


## Puts the look on a built token model: tints and the hand prop. `meshes` are the model's meshes, `skel`
## its skeleton (no hand prop without one), `scale_m` how many metres one model unit is at the hand.
## Returns the nodes and materials to take off again with clear().
static func apply(sp: Dictionary, meshes: Array[GeometryInstance3D], skel: Skeleton3D, scale_m: float) -> Dictionary:
	var undo := {"surfaces": [], "nodes": []}
	if sp.has("tint"):
		_tint(meshes, sp["tint"], data().get("tint_materials", []), float(data().get("whole_model_strength", 0.35)), undo)
	if sp.has("hair"):
		_tint(meshes, sp["hair"], data().get("hair_materials", []), 0.0, undo)
	if sp.has("hand") and skel != null:
		var hand := TokenRig.find_bone(skel, "RightHand")
		if hand >= 0:
			var att := BoneAttachment3D.new()
			att.name = "HandProp"
			att.bone_name = skel.get_bone_name(hand)
			skel.add_child(att)
			var prop := hand_prop(String(sp["hand"]))
			prop.scale = Vector3.ONE / maxf(scale_m, 1e-4)
			att.add_child(prop)
			(undo["nodes"] as Array).append(att)
	return undo


static func clear(undo: Dictionary) -> void:
	for s: Variant in undo.get("surfaces", []):
		var a: Array = s
		var mi := a[0] as MeshInstance3D
		if is_instance_valid(mi):
			mi.set_surface_override_material(int(a[1]), a[2] as Material)
	for n: Variant in undo.get("nodes", []):
		if is_instance_valid(n):
			(n as Node).queue_free()


static func _tint(meshes: Array[GeometryInstance3D], c: Color, words: Variant, whole: float, undo: Dictionary) -> void:
	var hits: Array = []
	var all: Array = []
	var wl: Array = words if words is Array else []
	for gi in meshes:
		var mi := gi as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var m := mi.get_active_material(i)
			if not (m is BaseMaterial3D):
				continue
			all.append([mi, i, m])
			var surf_name := (mi.mesh as ArrayMesh).surface_get_name(i) if mi.mesh is ArrayMesh else ""
			var nm := (String(m.resource_name) + " " + surf_name + " " + String(mi.name)).to_lower()
			for w: Variant in wl:
				if nm.contains(String(w)):
					hits.append([mi, i, m])
					break
	var targets := hits
	var strength := 0.85
	if hits.is_empty():
		if whole <= 0.0:
			return
		targets = all
		strength = whole
	for t: Variant in targets:
		var a: Array = t
		var mi := a[0] as MeshInstance3D
		var i := int(a[1])
		var d := (a[2] as BaseMaterial3D).duplicate() as BaseMaterial3D
		d.albedo_color = d.albedo_color.lerp(d.albedo_color * c * 2.2, strength)
		(undo["surfaces"] as Array).append([mi, i, mi.get_surface_override_material(i)])
		mi.set_surface_override_material(i, d)


## A hand prop from its recipe: simple shapes in metres, its length along +Y, turned by "rot".
static func hand_prop(id: String) -> Node3D:
	var rec: Dictionary = (data().get("hand", {}) as Dictionary).get(id, {})
	var root := Node3D.new()
	root.name = "Hand_" + id
	var inner := Node3D.new()
	var rot3: Array = rec.get("rot", [0, 0, 0]) if rec.get("rot") is Array else [0, 0, 0]
	if rot3.size() >= 3:
		inner.rotation_degrees = Vector3(float(rot3[0]), float(rot3[1]), float(rot3[2]))
	root.add_child(inner)
	for p: Variant in rec.get("parts", []):
		if not (p is Array) or (p as Array).size() < 4:
			continue
		var part: Array = p
		var shape := String(part[0])
		var dims: Array = part[1]
		var col := Color.from_string(String(part[2]), Color.GRAY)
		var at: Array = part[3]
		var mesh: Mesh = null
		match shape:
			"box", "glow":
				var b := BoxMesh.new()
				b.size = Vector3(float(dims[0]), float(dims[1]), float(dims[2]))
				mesh = b
			"cyl":
				var cy := CylinderMesh.new()
				cy.top_radius = float(dims[0])
				cy.bottom_radius = float(dims[0])
				cy.height = float(dims[1])
				cy.radial_segments = 12
				mesh = cy
			"cone":
				var co := CylinderMesh.new()
				co.top_radius = 0.0
				co.bottom_radius = float(dims[0])
				co.height = float(dims[1])
				co.radial_segments = 12
				mesh = co
			"torus":
				var to := TorusMesh.new()
				to.inner_radius = maxf(float(dims[0]) - float(dims[1]), 0.001)
				to.outer_radius = float(dims[0]) + float(dims[1])
				mesh = to
		if mesh == null:
			continue
		var mat := StandardMaterial3D.new()
		mat.albedo_color = col
		mat.roughness = 0.7
		if shape == "glow":
			mat.emission_enabled = true
			mat.emission = col
			mat.emission_energy_multiplier = 2.0
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = mat
		mi.position = Vector3(float(at[0]), float(at[1]), float(at[2]))
		if shape == "torus":
			mi.rotation.x = PI * 0.5
		inner.add_child(mi)
	return root
