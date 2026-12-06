class_name TrapsView
extends Node3D
## Traps on the board (TrapModule): for the DM every trap as a red outline with its name and DCs (grey once
## disarmed); for players only the ones they spotted or that went off. A sprung pit opens as a dark hole.
## Drawn under the fog (render priority 1), like the portal markers.

const BELOW_FOG := 1

var mpc := 1.524
var markers: Dictionary = {}   # trap id -> Node3D
var _sig := ""


func sync(map: Dictionary, actor: String, is_dm: bool, metres_per_cell: float) -> void:
	mpc = metres_per_cell
	var shown: Array = []
	var all := TrapModule.traps(map)
	var ids := all.keys()
	ids.sort()
	for id: Variant in ids:
		var t: Dictionary = all[id]
		if TrapModule.visible_to(t, actor, is_dm):
			shown.append(t)
	var sig := JsonUtil.stringify([shown, mpc, is_dm])
	if sig == _sig:
		return
	_sig = sig
	for c in get_children():
		c.queue_free()
	markers.clear()
	for t: Dictionary in shown:
		var n := _marker(t, is_dm)
		add_child(n)
		markers[String(t["id"])] = n


func _marker(t: Dictionary, is_dm: bool) -> Node3D:
	var root := Node3D.new()
	root.name = "Trap_" + String(t.get("id", "")).validate_node_name()
	root.position = Vector3(float(t.get("x", 0.0)) * mpc, 0.0, float(t.get("y", 0.0)) * mpc)
	var sprung := bool(t.get("sprung", false))
	var armed := bool(t.get("armed", true))
	var col := Color(1.0, 0.25, 0.2) if armed else Color(0.6, 0.6, 0.6)
	var h := mpc * 0.46
	if sprung and int(t.get("fall_ft", 0)) > 0:
		var hole := MeshInstance3D.new()
		var q := PlaneMesh.new()
		q.size = Vector2(h * 2.0, h * 2.0)
		hole.mesh = q
		var hm := StandardMaterial3D.new()
		hm.albedo_color = Color(0.02, 0.018, 0.015)
		hm.roughness = 1.0
		hole.material_override = hm
		hole.position.y = 0.004
		root.add_child(hole)
	var pts: Array[Vector3] = [Vector3(-h, 0, -h), Vector3(h, 0, -h), Vector3(h, 0, h), Vector3(-h, 0, h), Vector3(-h, 0, -h)]
	var m := OverlayView.mat(col, 1.4, 0.0, 0.55 if armed else 0.35)
	m.render_priority = BELOW_FOG
	root.add_child(OverlayView.strip(pts, 0.04, m, 0.03))
	var text := String(t.get("label", "Trap"))
	if is_dm:
		text += " · spot %d, disarm %d" % [int(t.get("dc_spot", 10)), int(t.get("dc_disarm", 10))]
		if not armed:
			text += " (disarmed)" if not sprung else " (sprung)"
		elif bool(t.get("secret", true)):
			text += " (hidden)"
	var l := OverlayView.label(text, col.lightened(0.3), 22)
	l.position = Vector3(0.0, 0.35, 0.0)
	l.render_priority = BELOW_FOG
	l.outline_render_priority = BELOW_FOG - 1
	l.no_depth_test = false
	root.add_child(l)
	return root
