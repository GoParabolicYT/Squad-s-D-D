class_name PropsView
extends Node3D
## The map's scenery (the "props" collection) as 3D props, rebuilt only where something changed, plus the
## scene builder's helpers: a see-through ghost of the prop about to be placed and a gilt footprint around
## the selected one. Props with a light get a real light (shadows within the quality tier's budget).

const SHADOW_BUDGET_KEY := "light_shadows"

var mpc := 1.524
var nodes: Dictionary = {}     # prop id -> Node3D
var _sigs: Dictionary = {}     # prop id -> record signature
var _lights: Array[Dictionary] = []
var _ghost: Node3D
var _ghost_def := ""
var _mark: MeshInstance3D
var _t := 0.0


func sync(map: Dictionary, quality: Dictionary) -> void:
	mpc = TableGrid.meters_per_cell(map.get("grid", {}))
	var props := TableData.items(map, PropModule.COLL)
	for id: String in nodes.keys():
		if not props.has(id):
			(nodes[id] as Node3D).queue_free()
			nodes.erase(id)
			_sigs.erase(id)
	var shadows_left := maxi(int(quality.get(SHADOW_BUDGET_KEY, 4)) - 2, 0)
	var ids := props.keys()
	ids.sort()
	for idv: Variant in ids:
		var id := String(idv)
		var rec: Dictionary = props[id]
		var sig := JsonUtil.stringify(rec)
		if _sigs.get(id, "") == sig:
			continue
		if nodes.has(id):
			(nodes[id] as Node3D).queue_free()
		var n := _make(rec, shadows_left > 0)
		if n.has_meta(&"shadowed"):
			shadows_left -= 1
		add_child(n)
		nodes[id] = n
		_sigs[id] = sig
	_collect_lights()


func _make(rec: Dictionary, may_shadow: bool) -> Node3D:
	var built := PropBuilder.build(String(rec.get("def", "")), rec)
	var root := Node3D.new()
	root.name = String(rec.get("id", "prop"))
	var model: Node3D = built["node"]
	root.add_child(model)
	place(root, rec)
	var l: Variant = rec.get("light", {})
	if l is Dictionary and float((l as Dictionary).get("dim", 0)) > 0.0:
		var d: Dictionary = l
		var flames: Array[Vector3] = built["flames"]
		var omni := OmniLight3D.new()
		omni.light_color = Color.from_string(String(d.get("color", "ffb46b")), Color(1.0, 0.7, 0.42))
		omni.omni_range = float(d.get("dim", 30)) * TableGrid.FEET_TO_M * 1.15
		omni.omni_attenuation = 0.9
		omni.light_energy = 0.8 + float(d.get("bright", 10)) * TableGrid.FEET_TO_M * 0.15
		omni.light_volumetric_fog_energy = 1.0
		var top := flames[0] if not flames.is_empty() else Vector3(0, 1.0, 0)
		omni.position = top + Vector3(0, 0.35, 0)
		if may_shadow and not flames.is_empty():
			omni.shadow_enabled = true
			omni.shadow_blur = 1.5
			root.set_meta(&"shadowed", true)
		model.add_child(omni)
		root.set_meta(&"light", omni)
	return root


## Puts a prop node where its record says (cells → metres), turned and scaled.
func place(n: Node3D, rec: Dictionary) -> void:
	n.position = Vector3(float(rec.get("x", 0.0)) * mpc, 0.0, float(rec.get("y", 0.0)) * mpc)
	n.rotation = Vector3(0, -deg_to_rad(float(rec.get("rot", 0.0))), 0)
	n.scale = Vector3.ONE * float(rec.get("scale", 1.0)) * (mpc / 1.524)


func _collect_lights() -> void:
	_lights.clear()
	for id: String in nodes:
		var n: Node3D = nodes[id]
		if n.has_meta(&"light"):
			var omni: OmniLight3D = n.get_meta(&"light")
			_lights.append({"light": omni, "base": omni.light_energy, "seed": float(hash(id) % 1000)})


func _process(delta: float) -> void:
	_t += delta
	for d: Dictionary in _lights:
		var l: OmniLight3D = d["light"]
		if not is_instance_valid(l):
			continue
		var s := float(d["seed"])
		var n := sin(_t * 9.1 + s) * 0.5 + sin(_t * 23.7 + s * 1.7) * 0.3 + sin(_t * 3.3 + s * 0.3) * 0.2
		l.light_energy = float(d["base"]) * (1.0 + n * 0.08)


## The prop under a board point (cells), topmost first; "" when none.
static func prop_at(map: Dictionary, p: Vector2) -> String:
	var props := TableData.items(map, PropModule.COLL)
	var ids := props.keys()
	ids.sort()
	ids.reverse()
	for id: Variant in ids:
		if Geometry2D.is_point_in_polygon(p, PropModule.corners(props[id])):
			return String(id)
	return ""


# ------------------------------------------------------------------------------------------------ builder helpers

## A see-through preview of `def_id` at a record's place ("" hides it).
func show_ghost(def_id: String, rec: Dictionary) -> void:
	if def_id.is_empty():
		if _ghost != null:
			_ghost.visible = false
		return
	if def_id != _ghost_def or _ghost == null:
		if _ghost != null:
			_ghost.queue_free()
		_ghost = (PropBuilder.build(def_id, rec)["node"] as Node3D)
		_ghost_def = def_id
		var ghost_mat := StandardMaterial3D.new()
		ghost_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		ghost_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		ghost_mat.albedo_color = Color(1.0, 0.86, 0.55, 0.38)
		ghost_mat.no_depth_test = true
		_ghostify(_ghost, ghost_mat)
		var wrap := Node3D.new()
		wrap.name = "Ghost"
		wrap.add_child(_ghost)
		add_child(wrap)
		_ghost = wrap
	_ghost.visible = true
	place(_ghost, rec)


static func _ghostify(n: Node, mat: Material) -> void:
	var gi := n as GeometryInstance3D
	if gi != null:
		gi.material_override = mat
		gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for c in n.get_children():
		_ghostify(c, mat)


## A glowing outline round the selected prop's footprint ({} hides it).
func mark(rec: Dictionary) -> void:
	if _mark == null:
		_mark = MeshInstance3D.new()
		_mark.name = "Selection"
		_mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_mark)
	if rec.is_empty():
		_mark.visible = false
		return
	var c := PropModule.corners(rec)
	var pts: Array[Vector3] = []
	for i in 5:
		var p := c[i % 4]
		pts.append(Vector3(p.x * mpc, 0.0, p.y * mpc))
	var strip := OverlayView.strip(pts, 0.06, OverlayView.mat(Color(1.0, 0.84, 0.45), 2.2), 0.04)
	_mark.mesh = strip.mesh
	_mark.material_override = strip.material_override
	strip.free()
	_mark.visible = true
