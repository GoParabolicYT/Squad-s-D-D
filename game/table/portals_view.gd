class_name PortalsView
extends Node3D
## The doors, stairs, ladders, trapdoors and cave mouths that lead to other places (InteriorModule portals)
## as markers on the board: a soft ring on the floor at the portal's end and a small sign saying where it
## goes (InteriorModule.portal_hint: "Enter The Great Hall", "Up the ladder to ..."). Locked ones are red;
## hidden ones (the DM only) are violet. They're drawn under the fog, so players only see the ones in places
## they've seen. Players see a sign while the pointer is on it or one of their heroes stands near it (its
## ring glows then); the DM sees every sign. Click one (select tool) for "Go through".

const RING_SEGMENTS := 40
const BELOW_FOG := 1   # render priority: the fog post (5) covers them where a player hasn't looked
const CLUTTER_M := 6.0 # signs closer than this stack one above another (a sign is about 6 m wide at the usual zoom)

var mpc := 1.524
var markers: Dictionary = {}   # portal id + side -> Node3D
var _sig := ""
var _t := 0.0
var _rings: Array[ShaderMaterial] = []
var hovered := ""                 # the portal id under the pointer ("" = none)
var _labels: Dictionary = {}      # portal id -> Label3D
var _ring_of: Dictionary = {}     # portal id -> ShaderMaterial
var near: Dictionary = {}         # portal ids one of the viewer's heroes stands near -> true
var _all_signs := false           # the DM's view: every sign shows


func sync(state: Dictionary, map_id: String, is_dm: bool, metres_per_cell: float) -> void:
	mpc = metres_per_cell
	var list: Array[Dictionary] = []
	for p in InteriorModule.portals_in(state, map_id, is_dm):
		if bool(p.get("one_way", false)) and String(p.get("side", "a")) == "b":
			continue  # a one-way link only has its way in (a two-way stair is two of them)
		list.append(p)
	var sig := JsonUtil.stringify([list, mpc, is_dm])
	if sig == _sig:
		return
	_sig = sig
	_all_signs = is_dm
	for c in get_children():
		c.queue_free()
	markers.clear()
	_rings.clear()
	_labels.clear()
	_ring_of.clear()
	for p in list:
		var n := _marker(state, p)
		add_child(n)
		markers["%s/%s" % [String(p.get("id", "")), String(p.get("side", ""))]] = n
	_declutter(list)


## Signs that stand close together would print over each other (two doors into one building, two stairs side by
## side): stack them, each one a step above the last (the DM sees them all at once).
func _declutter(list: Array[Dictionary]) -> void:
	var ids: Array[String] = []
	var pts: Array[Vector2] = []
	for p in list:
		var id := String(p.get("id", ""))
		if not _labels.has(id):
			continue
		var at := TableInteriors.end_at(p)
		ids.append(id)
		pts.append(Vector2(at.x * mpc, at.y * mpc))
	var tiers := LabelDeclutter.tiers(pts, CLUTTER_M)
	for k in ids.size():
		(_labels[ids[k]] as Label3D).offset = LabelDeclutter.offset_for(tiers[k])


func _marker(state: Dictionary, p: Dictionary) -> Node3D:
	var at := TableInteriors.end_at(p)
	var root := Node3D.new()
	root.name = "Portal_%s_%s" % [String(p.get("id", "")).validate_node_name(), String(p.get("side", ""))]
	root.position = Vector3(at.x * mpc, 0.0, at.y * mpc)
	var locked := bool(p.get("locked", false))
	var hidden := bool(p.get("hidden", false))
	var col := Color(1.0, 0.36, 0.3) if locked else (Color(0.7, 0.52, 1.0) if hidden else Color(0.5, 0.86, 1.0))
	var pts: Array[Vector3] = []
	var r := 0.36 * mpc
	for i in RING_SEGMENTS + 1:
		var a := TAU * float(i) / float(RING_SEGMENTS)
		pts.append(Vector3(cos(a) * r, 0.0, sin(a) * r))
	var m := OverlayView.mat(col, 1.8, 0.0, 0.4)
	m.render_priority = BELOW_FOG
	_rings.append(m)
	_ring_of[String(p.get("id", ""))] = m
	root.add_child(OverlayView.strip(pts, 0.05, m, 0.035))
	var text := InteriorModule.portal_hint(state, p)
	if hidden:
		text += " (hidden)"
	var l := OverlayView.label(text, col.lightened(0.35), 24)
	l.position = Vector3(0.0, 0.45, 0.0)
	l.render_priority = BELOW_FOG
	l.outline_render_priority = BELOW_FOG - 1
	l.no_depth_test = false
	l.modulate = Color(1, 1, 1, 0.85)
	root.add_child(l)
	_labels[String(p.get("id", ""))] = l
	_show_sign(String(p.get("id", "")))
	return root


## The portals one of the viewer's heroes is close to (TableView works them out each sync): their signs
## show and their rings glow.
func set_near(ids: Dictionary) -> void:
	if ids == near:
		return
	var was := near
	near = ids.duplicate()
	for id: Variant in was:
		_show_sign(String(id))
	for id: Variant in near:
		_show_sign(String(id))


## Whether a sign is up: the DM always; players while hovered or near.
func sign_shown(id: String) -> bool:
	return _all_signs or id == hovered or near.has(id)


func _show_sign(id: String) -> void:
	if not _labels.has(id):
		return
	var l: Label3D = _labels[id]
	if is_instance_valid(l):
		l.visible = sign_shown(id)


## Lights up the portal under the pointer: a brighter, quicker ring and a bigger sign saying where it
## leads ("" = none hovered).
func hover(id: String) -> void:
	if id == hovered:
		return
	if _labels.has(hovered):
		var old: Label3D = _labels[hovered]
		if is_instance_valid(old):
			old.font_size = 24
			old.modulate = Color(1, 1, 1, 0.85)
	var was := hovered
	hovered = id
	_show_sign(was)
	_show_sign(id)
	if _labels.has(id):
		var l: Label3D = _labels[id]
		if is_instance_valid(l):
			l.font_size = 34
			l.modulate = Color(1, 1, 1, 1)


func _process(delta: float) -> void:
	_t += delta
	var pulse := 1.5 + sin(_t * 2.2) * 0.4
	for m in _rings:
		m.set_shader_parameter("energy", pulse)
	for id: Variant in near:
		if _ring_of.has(id) and id != hovered:
			(_ring_of[id] as ShaderMaterial).set_shader_parameter("energy", 2.6 + sin(_t * 3.5) * 0.4)
	if _ring_of.has(hovered):
		(_ring_of[hovered] as ShaderMaterial).set_shader_parameter("energy", 3.2 + sin(_t * 6.0) * 0.6)
