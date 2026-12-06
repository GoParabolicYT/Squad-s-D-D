class_name WallsView
extends Node3D
## Walls and doors in 3D (the hybrid look: a painted floor with real stone walls), cut away at chest height
## so the camera always sees the miniatures. Doors swing open on their hinge; locked doors wear a brass
## lock; secret doors look like plain wall to players who haven't found them (WallModule.projected_for).
## The DM also sees hints for invisible walls, one-way walls and secret doors.

const STONE := preload("res://game/table/shaders/stone_wall.gdshader")
const WALL_H := 1.35
const THICK := 0.3
const DOOR_OPEN_DEG := 84.0

var mpc := 1.524
var _stone: ShaderMaterial
var _stone_pbr: BaseMaterial3D     # the interior's wall set, when it has one (set_surface)
var _surface_id := ""
var _hover_key := ""
var _hover_meshes: Array[MeshInstance3D] = []
var _hover_label: Label3D
var _glow: StandardMaterial3D
var _wood: StandardMaterial3D
var _brass: StandardMaterial3D
var _glass: StandardMaterial3D
var _hint: StandardMaterial3D
var _doors: Dictionary = {}   # wall id -> {"pivot": Node3D, "open": bool}
var _sig: Dictionary = {}     # wall id -> JSON of what was built, to rebuild only what changed


func _ready() -> void:
	_stone = ShaderMaterial.new()
	_stone.shader = STONE
	_wood = StandardMaterial3D.new()
	_wood.albedo_color = Color(0.34, 0.2, 0.1)
	_wood.roughness = 0.7
	_brass = StandardMaterial3D.new()
	_brass.albedo_color = Color(0.85, 0.65, 0.3)
	_brass.metallic = 0.9
	_brass.roughness = 0.3
	_glass = StandardMaterial3D.new()
	_glass.albedo_color = Color(0.6, 0.75, 0.9, 0.25)
	_glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_glass.roughness = 0.05
	_glass.metallic_specular = 0.9
	_hint = StandardMaterial3D.new()
	_hint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_hint.albedo_color = Color(0.7, 0.45, 1.0, 0.55)
	_hint.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA


## An interior's wall material (InteriorSurfaces.set_info): stone and plaster walls use its 4K PBR set
## instead of the procedural stone; {} or missing files put the procedural one back. Rebuilds the walls.
func set_surface(wall_set: Dictionary) -> void:
	var key := String(wall_set.get("id", ""))
	if key == _surface_id:
		return
	_surface_id = key
	_stone_pbr = TableSurfaces.material(wall_set)
	for c in get_children():
		c.queue_free()
	_sig.clear()
	_doors.clear()


## Lights up the door under the pointer and says what double-clicking does ("" = none hovered).
func hover_door(id: String, map: Dictionary = {}, is_dm: bool = false, hint: String = "") -> void:
	var w := TableData.item(map, "walls", id) if not id.is_empty() else {}
	var n: Node = null if w.is_empty() else get_node_or_null(NodePath(id))
	var key := "" if n == null else "%s|%d|%s|%s|%s" % [id, n.get_instance_id(), JsonUtil.stringify(w.get("door", {})), is_dm, hint]
	if key == _hover_key:
		return
	_hover_key = key
	if _hover_label != null and is_instance_valid(_hover_label):
		_hover_label.queue_free()
	_hover_label = null
	for m: MeshInstance3D in _hover_meshes:
		if is_instance_valid(m):
			m.material_overlay = null
	_hover_meshes.clear()
	if n == null:
		return
	if _glow == null:
		_glow = StandardMaterial3D.new()
		_glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_glow.albedo_color = Color(1.0, 0.85, 0.45, 0.22)
		_glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_glow.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	var hinge: Node = n.get_node_or_null(^"Hinge")
	if hinge == null:
		hinge = n
	for c: Node in hinge.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		mi.material_overlay = _glow
		_hover_meshes.append(mi)
	var d: Dictionary = w.get("door", {}) if w.get("door") is Dictionary else {}
	var text := "Secret door" if String(w.get("kind", "door")) == "secret" and is_dm else "Door"
	if not hint.is_empty():
		text = hint   # a door that leads somewhere else says where (InteriorModule.portal_hint)
	text += (" · locked" if bool(d.get("locked", false)) else "") + (" · double-click to close" if bool(d.get("open", false)) else " · double-click to open")
	_hover_label = OverlayView.label(text, Color(1.0, 0.92, 0.7), 26)
	var e := _ends(w)
	_hover_label.position = (e[0] + e[1]) * 0.5 + Vector3(0, WALL_H + 0.45, 0)
	add_child(_hover_label)


func _wall_mat() -> Material:
	if _stone_pbr != null:
		return _stone_pbr
	return _stone


## Shows the map's walls as `actor` knows them. Only walls whose data changed are rebuilt.
func sync(map: Dictionary, actor: String, is_dm: bool) -> void:
	mpc = TableGrid.meters_per_cell(map.get("grid", {}))
	var walls := TableData.items(map, "walls")
	var keep: Dictionary = {}
	for id: String in walls:
		var w: Dictionary = walls[id] if is_dm else WallModule.projected_for(walls[id], actor)
		keep[id] = true
		var sig := JsonUtil.stringify([w, is_dm])
		if String(_sig.get(id, "")) == sig:
			continue
		var door_only := _sig.has(id) and _doors.has(id) and _same_but_door(String(_sig[id]), w, is_dm)
		_sig[id] = sig
		if door_only:
			_swing(id, w)
			continue
		var old := get_node_or_null(NodePath(id))
		if old != null:
			old.name = id + "_old"
			old.queue_free()
		_doors.erase(id)
		add_child(_build(id, w, is_dm))
	for id: String in _sig.keys():
		if not keep.has(id):
			_sig.erase(id)
			_doors.erase(id)
			var n := get_node_or_null(NodePath(id))
			if n != null:
				n.queue_free()


func _same_but_door(old_sig: String, w: Dictionary, is_dm: bool) -> bool:
	var parsed := JsonUtil.parse(old_sig)
	if not parsed.ok or not (parsed.value is Array):
		return false
	var old: Dictionary = (parsed.value as Array)[0]
	var a := old.duplicate(true)
	var b := w.duplicate(true)
	a.erase("door")
	b.erase("door")
	var da: Dictionary = old.get("door", {})
	var db: Dictionary = w.get("door", {})
	return JsonUtil.stringify(a) == JsonUtil.stringify(b) and bool(da.get("locked", false)) == bool(db.get("locked", false)) and is_dm == is_dm


func _ends(w: Dictionary) -> Array[Vector3]:
	var a := TableData.vec(w.get("a")) * mpc
	var b := TableData.vec(w.get("b")) * mpc
	return [Vector3(a.x, 0, a.y), Vector3(b.x, 0, b.y)]


func _build(id: String, w: Dictionary, is_dm: bool) -> Node3D:
	var root := Node3D.new()
	root.name = id
	var e := _ends(w)
	var a: Vector3 = e[0]
	var b: Vector3 = e[1]
	var along := b - a
	var length := along.length()
	var yaw := atan2(-along.z, along.x)
	root.position = a
	root.rotation.y = yaw
	var h := WALL_H + (float(hash(id) % 7) - 3.0) * 0.012
	var kind := String(w.get("kind", "wall"))
	match kind:
		"door", "secret":
			var posts := 0.12
			_block(root, Vector3(posts, h + 0.08, THICK + 0.04), Vector3(posts * 0.5, (h + 0.08) * 0.5, 0), _wall_mat())
			_block(root, Vector3(posts, h + 0.08, THICK + 0.04), Vector3(length - posts * 0.5, (h + 0.08) * 0.5, 0), _wall_mat())
			var pivot := Node3D.new()
			pivot.name = "Hinge"
			pivot.position = Vector3(posts, 0, 0)
			root.add_child(pivot)
			var leaf := length - posts * 2.0
			var mat: Material = _wall_mat() if kind == "secret" else _wood
			_block(pivot, Vector3(leaf, h - 0.06, 0.11), Vector3(leaf * 0.5, (h - 0.06) * 0.5 + 0.02, 0), mat)
			if kind != "secret":
				for k in 3:  # iron bands
					_block(pivot, Vector3(leaf * 0.96, 0.05, 0.13), Vector3(leaf * 0.5, 0.25 + k * (h - 0.4) * 0.5, 0), _brass)
			var door: Dictionary = w.get("door", {})
			if bool(door.get("locked", false)):
				_block(pivot, Vector3(0.14, 0.18, 0.18), Vector3(leaf - 0.16, h * 0.5, 0), _brass)
			if kind == "secret" and is_dm:
				_block(root, Vector3(length, 0.03, 0.05), Vector3(length * 0.5, h + 0.12, 0), _hint)
			var open := bool(door.get("open", false))
			pivot.rotation.y = deg_to_rad(DOOR_OPEN_DEG) if open else 0.0
			_doors[id] = {"pivot": pivot, "open": open}
		"window":
			_block(root, Vector3(length + THICK, 0.55, THICK), Vector3(length * 0.5, 0.275, 0), _wall_mat())
			_block(root, Vector3(length, h - 0.55, 0.04), Vector3(length * 0.5, 0.55 + (h - 0.55) * 0.5, 0), _glass)
			_block(root, Vector3(length + THICK, 0.1, THICK), Vector3(length * 0.5, h, 0), _wall_mat())
		"invisible":
			if is_dm:
				_block(root, Vector3(length, 0.04, 0.04), Vector3(length * 0.5, 0.3, 0), _hint)
		"curtain":
			var cloth := StandardMaterial3D.new()
			cloth.albedo_color = Color(0.45, 0.08, 0.1)
			cloth.roughness = 0.9
			_block(root, Vector3(length, h + 0.2, 0.05), Vector3(length * 0.5, (h + 0.2) * 0.5, 0), cloth)
		_:
			_block(root, Vector3(length + THICK, h, THICK), Vector3(length * 0.5, h * 0.5, 0), _wall_mat())
			if kind == "one_way" and is_dm:
				_block(root, Vector3(length, 0.03, 0.05), Vector3(length * 0.5, h + 0.08, 0), _hint)
	return root


func _block(parent: Node3D, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi


func _swing(id: String, w: Dictionary) -> void:
	var d: Dictionary = _doors[id]
	var pivot: Node3D = d["pivot"]
	var open := bool((w.get("door", {}) as Dictionary).get("open", false))
	d["open"] = open
	var tw := pivot.create_tween()
	tw.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(pivot, "rotation:y", deg_to_rad(DOOR_OPEN_DEG) if open else 0.0, 0.55)


## The door nearest a point on the board (cells), within `reach` cells, or "".
static func door_near(map: Dictionary, p: Vector2, actor: String, is_dm: bool, reach: float = 0.45) -> String:
	var best := ""
	var best_d := reach
	var walls := TableData.items(map, "walls")
	for id: String in walls:
		var w: Dictionary = walls[id]
		if not WallModule.known_door(w, actor, is_dm):
			continue
		var d := Geometry2D.get_closest_point_to_segment(p, TableData.vec(w.get("a")), TableData.vec(w.get("b"))).distance_to(p)
		if d < best_d:
			best_d = d
			best = id
	return best
