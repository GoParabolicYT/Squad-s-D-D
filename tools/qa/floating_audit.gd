extends Node
## QA: the floating-object audit (docs/data/grounding_rules.json). Loads 3D scenes, then for every solid mesh
## casts rays down (and sideways, for wall-mounted things) against every OTHER mesh and lists the ones with no
## support within the grounding tolerance. Characters are judged by their lowest toe bone.
##
##   Godot --path <copy> res://tools/qa/floating_audit.tscn -- --profile=test
##   env AUDIT_TARGETS  comma list of: menu, showcase, or a res://...tscn path   (default "menu,showcase")
##   env AUDIT_OUT      folder for floating_<target>.txt (default: only prints)
##   env AUDIT_FRAMES   frames to let a scene settle before measuring (default 90)
##
## Prints lines "FLOATING <target> <node path> gap=<m> ..." and "FEET ...", then "AUDIT <target>: n floating".
## A node (or any ancestor) with meta "floats" = "<reason>" is skipped: that is how the owner or the DM
## allows magic or flying things. Lights, particles, glows, fog, sky and water are not solid and are skipped.

const MAX_GAP := 0.02
const MAX_SINK := 0.15      # only reported when this deep, because bases and feet may sink a little
const FEET_GAP := 0.08      # a bone is not the sole of the foot: allow for that before calling it floating
const RAY_DEPTH := 4.0
const START_ABOVE := 0.06   # rays start a little above the object's lowest point, to catch slight sinking
const BIG_GROUND := 18.0    # a mesh wider than this is the ground itself: it supports others, it is not audited
const SKIP_WORDS: PackedStringArray = ["glow", "flame", "fire", "spark", "ember", "mist", "fog", "halo", "beam", "godray",
	"shadow", "decal", "marker", "sky", "star", "cloud", "water", "river", "label", "plate", "ring", "particle", "smoke", "vfx",
	"aura", "bokeh", "light", "circle", "rune", "window", "beacon", "ground", "terrain", "floor", "grid", "board", "ridge", "mountain"]

var _meshes: Array[MeshInstance3D] = []
var _boxes: Array[AABB] = []
var _tris: Dictionary = {}     # instance id -> TriangleMesh (or null when the mesh has none)
var _skip_under: Array[Node] = []
var _total := 0
var _target := ""
var _lines: PackedStringArray = PackedStringArray()


func _ready() -> void:
	var raw := OS.get_environment("AUDIT_TARGETS")
	var targets: PackedStringArray = (raw if raw != "" else "menu,showcase").split(",", false)
	var frames := int(OS.get_environment("AUDIT_FRAMES")) if OS.get_environment("AUDIT_FRAMES") != "" else 90
	for t: String in targets:
		await _run_target(t.strip_edges(), frames)
	print("AUDIT done: %d floating or unsupported object(s) in total" % _total)
	get_tree().quit(0)


func _run_target(t: String, frames: int) -> void:
	_target = t
	_lines = PackedStringArray()
	var holder := SubViewport.new()
	holder.size = Vector2i(640, 360)
	holder.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(holder)
	var root: Node = null
	match t:
		"menu":
			root = MenuScene3D.new()
			holder.add_child(root)
		"showcase":
			var packed := load("res://showcase/party_showcase.tscn") as PackedScene
			root = packed.instantiate()
			root.set("embedded", true)
			add_child(root)
		_:
			var other := load(t) as PackedScene
			if other == null:
				print("AUDIT %s: could not load" % t)
				holder.queue_free()
				return
			root = other.instantiate()
			add_child(root)
	for i in frames:
		await get_tree().process_frame
	_gather(root)
	var n := _audit_meshes()
	n += _audit_feet(root)
	_total += n
	print("AUDIT %s: %d floating or unsupported object(s) among %d solid meshes" % [t, n, _meshes.size()])
	var out := OS.get_environment("AUDIT_OUT")
	if out != "":
		DirAccess.make_dir_recursive_absolute(out)
		var f := FileAccess.open(out.path_join("floating_%s.txt" % t.get_file().get_basename()), FileAccess.WRITE)
		if f != null:
			f.store_string("\n".join(_lines) + "\n")
	root.queue_free()
	holder.queue_free()
	_meshes.clear()
	_boxes.clear()
	_tris.clear()
	await get_tree().process_frame


# ------------------------------------------------------------------------------------------------ gathering

func _gather(root: Node) -> void:
	_meshes.clear()
	_boxes.clear()
	var all: Array[Node] = root.find_children("*", "MeshInstance3D", true, false)
	for n: Node in all:
		var mi := n as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree():
			continue
		_meshes.append(mi)
		_boxes.append(mi.global_transform * mi.get_aabb())


## False for things that are not solid objects or that are declared as allowed to float.
func _is_solid(mi: MeshInstance3D) -> bool:
	var n: Node = mi
	while n != null:
		if n.has_meta("floats"):
			return false
		n = n.get_parent()
	var path := String(mi.get_path()).to_lower()
	for w: String in SKIP_WORDS:
		if path.contains(w):
			return false
	if mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
		return false
	if _under_skeleton(mi):
		return false  # characters are judged by their feet
	var mat: Material = mi.material_override
	if mat == null and mi.mesh.get_surface_count() > 0:
		mat = mi.get_active_material(0)
	if mat is StandardMaterial3D:
		var sm := mat as StandardMaterial3D
		if sm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED and sm.albedo_color.a < 0.9:
			return false
		if sm.blend_mode != BaseMaterial3D.BLEND_MODE_MIX or sm.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
			return false
	elif mat is ShaderMaterial:
		var sh := (mat as ShaderMaterial).shader
		if sh != null:
			var sp := sh.resource_path.to_lower()
			for w: String in SKIP_WORDS:
				if sp.contains(w):
					return false
	return true


func _under_skeleton(n: Node) -> bool:
	var p: Node = n.get_parent()
	while p != null:
		if p is Skeleton3D:
			return true
		p = p.get_parent()
	return false


# ------------------------------------------------------------------------------------------------ props

func _audit_meshes() -> int:
	var found := 0
	for i in _meshes.size():
		var mi := _meshes[i]
		var box := _boxes[i]
		if box.size.x > BIG_GROUND or box.size.z > BIG_GROUND or box.size.x < 0.04 or box.size.z < 0.04 or box.size.y < 0.02:
			continue
		if not _is_solid(mi):
			continue
		var bottom := box.position.y
		var best := INF
		var support_found := false
		for p: Vector2 in _footprint(box):
			var hit_y := _down(Vector3(p.x, bottom + START_ABOVE, p.y), mi)
			if is_nan(hit_y):
				continue
			var gap := bottom - hit_y
			if gap < -START_ABOVE:
				continue  # a surface above the start point: not under us
			support_found = true
			if absf(gap) < absf(best):
				best = gap
		if support_found and best <= MAX_GAP and best >= -MAX_SINK:
			continue
		if support_found and best < -MAX_SINK:
			_report("SUNK", mi, "sink=%.2f m" % -best)
			found += 1
			continue
		if _touches_side(mi, box):
			continue  # held by a wall or a post beside it
		var what := "gap=%.3f m above the surface below" % best if support_found else "no surface under it within %.0f m and nothing beside it" % RAY_DEPTH
		_report("FLOATING", mi, what + ", lowest point y=%.2f" % bottom)
		found += 1
	return found


func _footprint(box: AABB) -> Array[Vector2]:
	var c := Vector2(box.get_center().x, box.get_center().z)
	var h := Vector2(box.size.x, box.size.z) * 0.25
	return [c, c + Vector2(h.x, h.y), c + Vector2(-h.x, h.y), c + Vector2(h.x, -h.y), c + Vector2(-h.x, -h.y)]


## World y of the highest surface of any other mesh under (x, z) below `start`, or NAN.
func _down(start: Vector3, except: MeshInstance3D) -> float:
	var best := NAN
	for j in _meshes.size():
		var m := _meshes[j]
		if m == except or _is_child_of(m, except) or _is_child_of(except, m):
			continue
		var b := _boxes[j]
		if start.x < b.position.x or start.x > b.end.x or start.z < b.position.z or start.z > b.end.z or b.position.y > start.y:
			continue
		var y := _hit_y(m, start, Vector3.DOWN)
		if is_nan(y):
			continue
		if start.y - y > RAY_DEPTH or y > start.y + 0.001:
			continue
		if is_nan(best) or y > best:
			best = y
	return best


func _hit_y(m: MeshInstance3D, from: Vector3, dir: Vector3) -> float:
	var tm := _triangles(m)
	if tm == null:
		return NAN
	var inv := m.global_transform.affine_inverse()
	var lf := inv * from
	var ld := (inv.basis * dir).normalized()
	var r: Dictionary = tm.intersect_ray(lf, ld)
	if r.is_empty():
		return NAN
	return (m.global_transform * (r["position"] as Vector3)).y


func _triangles(m: MeshInstance3D) -> TriangleMesh:
	var id := m.mesh.get_instance_id()
	if not _tris.has(id):
		_tris[id] = m.mesh.generate_triangle_mesh()
	return _tris[id] as TriangleMesh


## Wall-mounted things: something solid within a few centimetres to the side at mid height.
func _touches_side(mi: MeshInstance3D, box: AABB) -> bool:
	var mid := box.get_center()
	var reach := Vector2(box.size.x, box.size.z) * 0.5 + Vector2(MAX_GAP * 1.5, MAX_GAP * 1.5)
	for d: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK]:
		var dist := reach.x if absf(d.x) > 0.5 else reach.y
		for j in _meshes.size():
			var m := _meshes[j]
			if m == mi or _is_child_of(m, mi) or _is_child_of(mi, m):
				continue
			if not _boxes[j].grow(MAX_GAP * 2.0).has_point(mid + d * dist):
				continue
			var y := _hit_dist(m, mid, d)
			if y >= 0.0 and y <= dist:
				return true
	return false


func _hit_dist(m: MeshInstance3D, from: Vector3, dir: Vector3) -> float:
	var tm := _triangles(m)
	if tm == null:
		return -1.0
	var inv := m.global_transform.affine_inverse()
	var r: Dictionary = tm.intersect_ray(inv * from, (inv.basis * dir).normalized())
	if r.is_empty():
		return -1.0
	return from.distance_to(m.global_transform * (r["position"] as Vector3))


func _is_child_of(n: Node, ancestor: Node) -> bool:
	return n != ancestor and ancestor.is_ancestor_of(n)


# ------------------------------------------------------------------------------------------------ characters

func _audit_feet(root: Node) -> int:
	var found := 0
	var skels: Array[Node] = root.find_children("*", "Skeleton3D", true, false)
	for n: Node in skels:
		var sk := n as Skeleton3D
		if not sk.is_visible_in_tree():
			continue
		var low := INF
		var at := Vector3.ZERO
		for b in sk.get_bone_count():
			var bn := sk.get_bone_name(b)
			if bn.ends_with("Toe_End") or bn.ends_with("ToeBase"):
				var w := sk.global_transform * sk.get_bone_global_pose(b).origin
				if w.y < low:
					low = w.y
					at = w
		if low == INF:
			continue
		var best := NAN
		for j in _meshes.size():
			var m := _meshes[j]
			if sk.is_ancestor_of(m):
				continue
			var bx := _boxes[j]
			if at.x < bx.position.x or at.x > bx.end.x or at.z < bx.position.z or at.z > bx.end.z:
				continue
			var y := _hit_y(m, Vector3(at.x, low + 0.4, at.z), Vector3.DOWN)
			if not is_nan(y) and y <= low + 0.4 and (is_nan(best) or y > best):
				best = y
		var label := String(sk.get_path())
		if is_nan(best):
			_lines.append("FEET %s %s no surface under the lowest toe (y=%.2f)" % [_target, label, low])
			print(_lines[-1])
			found += 1
		elif low - best > FEET_GAP:
			_lines.append("FEET %s %s lowest toe %.3f m above the surface (bone estimate, limit %.2f)" % [_target, label, low - best, FEET_GAP])
			print(_lines[-1])
			found += 1
	return found


func _report(kind: String, mi: MeshInstance3D, what: String) -> void:
	var line := "%s %s %s %s" % [kind, _target, String(mi.get_path()), what]
	_lines.append(line)
	print(line)
