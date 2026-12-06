class_name PortalsView
extends Node3D
## The doors, stairs, ladders, trapdoors and cave mouths that lead to other places (InteriorModule portals)
## as markers on the board: a soft ring on the floor at the portal's end and a small sign saying where it
## goes. Locked ones are red; hidden ones (the DM only) are violet. They're drawn under the fog, so players
## only see the ones in places they've seen. Click one (select tool) for "Go through".

const RING_SEGMENTS := 40
const BELOW_FOG := 1   # render priority: the fog post (5) covers them where a player hasn't looked

var mpc := 1.524
var markers: Dictionary = {}   # portal id + side -> Node3D
var _sig := ""
var _t := 0.0
var _rings: Array[ShaderMaterial] = []


func sync(state: Dictionary, map_id: String, is_dm: bool, metres_per_cell: float) -> void:
	mpc = metres_per_cell
	var list := InteriorModule.portals_in(state, map_id, is_dm)
	var sig := JsonUtil.stringify([list, mpc, is_dm])
	if sig == _sig:
		return
	_sig = sig
	for c in get_children():
		c.queue_free()
	markers.clear()
	_rings.clear()
	for p in list:
		var n := _marker(state, p)
		add_child(n)
		markers["%s/%s" % [String(p.get("id", "")), String(p.get("side", ""))]] = n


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
	root.add_child(OverlayView.strip(pts, 0.05, m, 0.035))
	var text := "%s · to %s" % [TableInteriors.portal_label(p).capitalize(), TableInteriors.portal_destination(state, p)]
	if locked:
		text += " (locked)"
	if hidden:
		text += " (hidden)"
	var l := OverlayView.label(text, col.lightened(0.35), 24)
	l.position = Vector3(0.0, 0.45, 0.0)
	l.render_priority = BELOW_FOG
	l.outline_render_priority = BELOW_FOG - 1
	l.no_depth_test = false
	root.add_child(l)
	return root


func _process(delta: float) -> void:
	_t += delta
	var pulse := 1.5 + sin(_t * 2.2) * 0.4
	for m in _rings:
		m.set_shader_parameter("energy", pulse)
