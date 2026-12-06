class_name OverlayView
extends Node3D
## Everything drawn on the board's surface: the move path preview with its distance, the ruler, area
## templates, pings, drawings, markers and sticky notes. Flat glowing strips just above the board, so they
## never z-fight with it and always read over the map art.

const OVERLAY := preload("res://game/table/shaders/overlay.gdshader")
const Y := 0.03

var mpc := 1.524
var _path_node: Node3D
var _ruler_node: Node3D
var _template_node: Node3D
var _items: Node3D
var _items_sig := ""
var _pings: Array[Dictionary] = []   # {"node": Node3D, "age": float}
var _seen_pings: Dictionary = {}
var _drawings: Array[Dictionary] = []  # {"node", "at_ms", "permanent"}
var fade_seconds := 12.0


func _ready() -> void:
	_items = Node3D.new()
	_items.name = "Items"
	add_child(_items)


static func mat(color: Color, energy: float = 1.4, dash: float = 0.0, soft: float = 0.0) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = OVERLAY
	m.set_shader_parameter("color", color)
	m.set_shader_parameter("energy", energy)
	m.set_shader_parameter("dash", dash)
	m.set_shader_parameter("edge_fade", soft)
	m.render_priority = 20
	return m


## A flat strip along world points (UV.x = metres along, UV.y = 0..1 across).
static func strip(points: Array[Vector3], width: float, material: Material, y: float = Y) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var along := 0.0
	for i in range(points.size() - 1):
		var a := Vector3(points[i].x, y, points[i].z)
		var b := Vector3(points[i + 1].x, y, points[i + 1].z)
		var d := b - a
		if d.length() < 1e-5:
			continue
		var side := Vector3(-d.z, 0, d.x).normalized() * width * 0.5
		var l := d.length()
		var v := [a - side, a + side, b + side, b - side]
		var uv := [Vector2(along, 0), Vector2(along, 1), Vector2(along + l, 1), Vector2(along + l, 0)]
		for k: int in [0, 1, 2, 0, 2, 3]:
			st.set_uv(uv[k])
			st.add_vertex(v[k])
		along += l
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## A filled flat polygon (world xz points).
static func fill(points: PackedVector2Array, material: Material, y: float = Y) -> MeshInstance3D:
	var idx := Geometry2D.triangulate_polygon(points)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in idx:
		st.set_uv(Vector2(0.5, 0.5))
		st.add_vertex(Vector3(points[i].x, y, points[i].y))
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit() if not idx.is_empty() else null
	mi.material_override = material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


static func label(text: String, color: Color, size: int = 30) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.fixed_size = true
	l.pixel_size = 0.00075
	l.font_size = size
	l.outline_size = 10
	l.outline_modulate = Color(0.03, 0.02, 0.05, 0.92)
	l.modulate = color
	l.no_depth_test = true
	l.render_priority = 12
	l.outline_render_priority = 11
	return l


func _cell_world(p: Vector2) -> Vector3:
	return Vector3(p.x * mpc, 0, p.y * mpc)


func _replace(old: Node3D, fresh: Node3D) -> Node3D:
	if old != null:
		old.queue_free()
	add_child(fresh)
	return fresh


# ------------------------------------------------------------------------------------------------ path, ruler

## The drag preview: a dashed path through every square entered, dots on waypoints, a ring where the
## token will stand and "30 ft" (with what's left) at the end. Red when the move isn't allowed.
func show_path(cells: Array[Vector2], waypoints: Array[Vector2], text: String, ok: bool, footprint_m: float) -> void:
	var root := Node3D.new()
	var col := Color(1.0, 0.8, 0.42, 0.9) if ok else Color(1.0, 0.35, 0.3, 0.9)
	var pts: Array[Vector3] = []
	for c in cells:
		pts.append(_cell_world(c))
	if pts.size() >= 2:
		root.add_child(strip(pts, 0.11, mat(col, 1.6, 0.5)))
	for c in cells:
		var dot := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.09
		cm.bottom_radius = 0.09
		cm.height = 0.01
		dot.mesh = cm
		dot.material_override = mat(col, 1.4)
		dot.position = _cell_world(c) + Vector3(0, Y, 0)
		root.add_child(dot)
	for w in waypoints:
		var wp := MeshInstance3D.new()
		var tm := TorusMesh.new()
		tm.inner_radius = 0.16
		tm.outer_radius = 0.22
		wp.mesh = tm
		wp.material_override = mat(Color(0.75, 0.9, 1.0, 0.95), 1.8)
		wp.position = _cell_world(w) + Vector3(0, Y, 0)
		wp.scale.y = 0.2
		root.add_child(wp)
	if not pts.is_empty():
		var end := MeshInstance3D.new()
		var ring := TorusMesh.new()
		ring.inner_radius = footprint_m * 0.42
		ring.outer_radius = footprint_m * 0.48
		ring.rings = 48
		end.mesh = ring
		end.material_override = mat(col, 2.0)
		end.position = pts.back() + Vector3(0, Y, 0)
		end.scale.y = 0.15
		root.add_child(end)
		var l := label(text, col.lightened(0.3), 34)
		l.position = pts.back() + Vector3(0, 2.4, 0)
		root.add_child(l)
	_path_node = _replace(_path_node, root)


func clear_path() -> void:
	if _path_node != null:
		_path_node.queue_free()
		_path_node = null


func show_ruler(points: Array[Vector2], text: String) -> void:
	var root := Node3D.new()
	var pts: Array[Vector3] = []
	for p in points:
		pts.append(_cell_world(p))
	var col := Color(0.6, 0.85, 1.0, 0.95)
	if pts.size() >= 2:
		root.add_child(strip(pts, 0.07, mat(col, 1.8)))
	for p in pts:
		var dot := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 0.1
		sm.height = 0.2
		dot.mesh = sm
		dot.material_override = mat(col, 2.0)
		dot.position = p + Vector3(0, 0.06, 0)
		root.add_child(dot)
	if not pts.is_empty():
		var l := label(text, Color(0.8, 0.93, 1.0), 34)
		l.position = pts.back() + Vector3(0, 1.0, 0)
		root.add_child(l)
	_ruler_node = _replace(_ruler_node, root)


func clear_ruler() -> void:
	if _ruler_node != null:
		_ruler_node.queue_free()
		_ruler_node = null


# ------------------------------------------------------------------------------------------------ templates

func _template_mesh(grid: Dictionary, tpl: Dictionary, col: Color, text: String) -> Node3D:
	var root := Node3D.new()
	var outline := AreaTemplate.outline(grid, tpl)
	var world := PackedVector2Array()
	for p in outline:
		world.append(p * mpc)
	var shape := String(tpl.get("shape", ""))
	if shape == "sphere" or shape == "cylinder":
		# a translucent dome / column so the area reads in 3D
		var r := float(tpl.get("size", 5)) * TableGrid.FEET_TO_M
		var m := MeshInstance3D.new()
		if shape == "sphere":
			var sm := SphereMesh.new()
			sm.radius = r
			sm.height = r * 2.0
			sm.is_hemisphere = true
			m.mesh = sm
		else:
			var cm := CylinderMesh.new()
			cm.top_radius = r
			cm.bottom_radius = r
			cm.height = float(tpl.get("height", tpl.get("size", 5))) * TableGrid.FEET_TO_M
			m.mesh = cm
			m.position.y = cm.height * 0.5
		var c := TableData.vec([tpl.get("x"), tpl.get("y")]) * mpc
		m.position += Vector3(c.x, float(tpl.get("elevation", 0.0)) * TableGrid.FEET_TO_M, c.y)
		m.material_override = mat(Color(col.r, col.g, col.b, 0.12), 1.2)
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(m)
	root.add_child(fill(world, mat(Color(col.r, col.g, col.b, 0.22), 1.3), Y))
	var loop: Array[Vector3] = []
	for p in world:
		loop.append(Vector3(p.x, 0, p.y))
	if not loop.is_empty():
		loop.append(loop[0])
	root.add_child(strip(loop, 0.08, mat(Color(col.r, col.g, col.b, 0.95), 2.0), Y + 0.005))
	if not text.is_empty():
		var l := label(text, col.lightened(0.4), 30)
		var c2 := TableData.vec([tpl.get("x"), tpl.get("y")]) * mpc
		l.position = Vector3(c2.x, 1.2, c2.y)
		root.add_child(l)
	return root


func show_template(grid: Dictionary, tpl: Dictionary, text: String) -> void:
	_template_node = _replace(_template_node, _template_mesh(grid, tpl, Color(1.0, 0.45, 0.3), text))


func clear_template() -> void:
	if _template_node != null:
		_template_node.queue_free()
		_template_node = null


# ------------------------------------------------------------------------------------------------ pings

## A ping: an expanding ring and a beam of light in the pinger's colour.
func ping(at_cells: Vector2, color: Color) -> void:
	var root := Node3D.new()
	root.position = _cell_world(at_cells)
	add_child(root)
	for k in 3:
		var ring := MeshInstance3D.new()
		var tm := TorusMesh.new()
		tm.inner_radius = 0.42
		tm.outer_radius = 0.5
		tm.rings = 48
		ring.mesh = tm
		ring.material_override = mat(Color(color.r, color.g, color.b, 0.9), 2.5)
		ring.scale = Vector3(1, 0.1, 1)
		ring.position.y = Y
		ring.set_meta("delay", k * 0.35)
		root.add_child(ring)
	var beam := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.02
	cyl.bottom_radius = 0.18
	cyl.height = 6.0
	beam.mesh = cyl
	beam.material_override = mat(Color(color.r, color.g, color.b, 0.35), 2.0)
	beam.position.y = 3.0
	root.add_child(beam)
	_pings.append({"node": root, "age": 0.0})


func _process(delta: float) -> void:
	for i in range(_pings.size() - 1, -1, -1):
		var d := _pings[i]
		d["age"] = float(d["age"]) + delta
		var age := float(d["age"])
		var root: Node3D = d["node"]
		if age > 2.6:
			root.queue_free()
			_pings.remove_at(i)
			continue
		for c in root.get_children():
			var mi := c as MeshInstance3D
			if mi.has_meta("delay"):
				var t := clampf((age - float(mi.get_meta("delay"))) / 1.4, 0.0, 1.0)
				var s := 0.2 + t * 2.8
				mi.scale = Vector3(s, 0.1, s)
				(mi.material_override as ShaderMaterial).set_shader_parameter("energy", 2.5 * (1.0 - t))
			else:
				(mi.material_override as ShaderMaterial).set_shader_parameter("energy", 2.0 * clampf(1.0 - age / 2.6, 0.0, 1.0))
	var now := Time.get_unix_time_from_system() * 1000.0
	for d in _drawings:
		if not bool(d["permanent"]):
			var left := 1.0 - (now - float(d["at_ms"])) / (fade_seconds * 1000.0)
			(d["node"] as Node3D).visible = left > 0.0


# ------------------------------------------------------------------------------------------------ stored items

## Shows the map's drawings, markers, notes, templates and new pings as `actor` may see them.
func sync_items(map: Dictionary, actor: String, is_dm: bool, colors: Dictionary) -> void:
	mpc = TableGrid.meters_per_cell(map.get("grid", {}))
	for id: String in TableData.items(map, "pings"):
		if not _seen_pings.has(id):
			_seen_pings[id] = true
			var p: Dictionary = TableData.item(map, "pings", id)
			var now := Time.get_unix_time_from_system() * 1000.0
			if now - float(p.get("at_ms", 0)) < 8000.0:
				ping(TableData.token_pos(p), Color.from_string(String(colors.get(String(p.get("by", "")), "ffd27a")), Color(1, 0.82, 0.48)))
	var sig := JsonUtil.stringify([TableData.items(map, "drawings"), TableData.items(map, "markers"), TableData.items(map, "notes"), TableData.items(map, "templates"), actor, is_dm])
	if sig == _items_sig:
		return
	_items_sig = sig
	for c in _items.get_children():
		c.queue_free()
	_drawings.clear()
	var grid: Dictionary = map.get("grid", {})
	for id: String in TableData.items(map, "drawings"):
		var d: Dictionary = TableData.item(map, "drawings", id)
		var pts: Array[Vector3] = []
		for v: Variant in d.get("points", []):
			pts.append(_cell_world(TableData.vec(v)))
		var col := Color.from_string(String(d.get("color", "e3ac5c")), Color(0.9, 0.7, 0.4))
		var line := strip(pts, float(d.get("width", 0.08)) * mpc, mat(Color(col.r, col.g, col.b, 0.95), 1.6), Y + 0.004)
		_items.add_child(line)
		_drawings.append({"node": line, "at_ms": float(d.get("at_ms", 0)), "permanent": bool(d.get("permanent", false))})
	for id: String in TableData.items(map, "markers"):
		var m: Dictionary = TableData.item(map, "markers", id)
		if bool(m.get("dm_only", false)) and not is_dm:
			continue
		var col := Color.from_string(String(m.get("color", "e3ac5c")), Color(0.9, 0.7, 0.4))
		var pin := Node3D.new()
		pin.position = _cell_world(TableData.token_pos(m))
		var cone := CylinderMesh.new()
		cone.top_radius = 0.16
		cone.bottom_radius = 0.0
		cone.height = 0.7
		var cm := MeshInstance3D.new()
		cm.mesh = cone
		var pm := StandardMaterial3D.new()
		pm.albedo_color = col
		pm.emission_enabled = true
		pm.emission = col * 0.6
		cm.material_override = pm
		cm.position.y = 0.35
		pin.add_child(cm)
		var head := MeshInstance3D.new()
		var hs := SphereMesh.new()
		hs.radius = 0.2
		hs.height = 0.4
		head.mesh = hs
		head.material_override = pm
		head.position.y = 0.8
		pin.add_child(head)
		if not String(m.get("label", "")).is_empty():
			var l := label(String(m["label"]), col.lightened(0.4), 24)
			l.position.y = 1.4
			pin.add_child(l)
		_items.add_child(pin)
	for id: String in TableData.items(map, "notes"):
		var n: Dictionary = TableData.item(map, "notes", id)
		if bool(n.get("dm_only", false)) and not is_dm:
			continue
		var paper := Node3D.new()
		paper.position = _cell_world(TableData.token_pos(n))
		var sheet := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.9, 0.01, 0.9)
		sheet.mesh = bm
		var nm := StandardMaterial3D.new()
		nm.albedo_color = Color.from_string(String(n.get("color", "f2d98a")), Color(0.95, 0.85, 0.55))
		nm.roughness = 0.9
		sheet.material_override = nm
		sheet.position.y = 0.01
		sheet.rotation.y = 0.12
		paper.add_child(sheet)
		var l := label(String(n.get("text", "")), Color(1.0, 0.93, 0.7), 22)
		l.position.y = 0.9
		l.width = 420.0
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		paper.add_child(l)
		_items.add_child(paper)
	for id: String in TableData.items(map, "templates"):
		var t: Dictionary = TableData.item(map, "templates", id)
		var col := Color.from_string(String(t.get("color", "e2735f")), Color(0.9, 0.45, 0.37))
		var targets: Array = t.get("targets", [])
		_items.add_child(_template_mesh(grid, t, col, "%d ft %s · %d target%s" % [roundi(float(t.get("size", 0))), String(t.get("shape", "")), targets.size(), "" if targets.size() == 1 else "s"]))
