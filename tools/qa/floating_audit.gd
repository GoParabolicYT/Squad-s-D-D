extends Node
## QA: the floating-object audit (docs/data/grounding_rules.json). Loads 3D scenes, then for every solid mesh
## casts rays down (from the object's top, so a foundation sunk into a slope still counts as supported), and
## sideways and up (so wall-mounted and hanging things count), against every OTHER mesh, and lists the objects
## with no support within the grounding tolerance. Characters are judged by their lowest toe bone.
##
##   Godot --path <copy> res://tools/qa/floating_audit.tscn -- --profile=test-qa
##   env AUDIT_TARGETS  comma list of: menu, showcase, or a res://...tscn path   (default "menu,showcase")
##   env AUDIT_OUT      folder for floating_<target>.txt (default: only prints)
##   env AUDIT_FRAMES   frames to let a scene settle before measuring (default 90)
##
## Prints "FLOATING <target> <what> gap=<m> ..." and "FEET ...", then "AUDIT <target>: n floating", and "EMPTY <target>"
## when a target built no meshes at all (nothing was checked, which must never read as clean).
## Each line names the mesh type, its size, where it is, its parent chain and the surface that is nearest below
## it, because code-built scenes have anonymous node names. A node (or any ancestor) with meta "floats" =
## "<reason>" is skipped: that is how the owner or the DM allows magic or flying things. Lights, particles,
## glows, fog, sky and water are not solid and are skipped. Anything wider than BIG_GROUND is treated as the
## ground itself: it supports others and is not audited.

const MAX_GAP := 0.02
const FEET_GAP := 0.08      # a bone is not the sole of the foot: allow for that before calling it floating
const RAY_DEPTH := 80.0     # how far below an object we look for what holds it (a bigger gap is still reported, with its size)
const BIG_GROUND := 18.0
const SKIP_WORDS: PackedStringArray = ["glow", "flame", "fire", "spark", "ember", "mist", "fog", "halo", "beam", "godray",
	"shadow", "decal", "marker", "sky", "star", "cloud", "water", "river", "label", "plate", "particle", "smoke", "vfx",
	"aura", "bokeh", "light", "circle", "rune", "beacon", "terrain", "grid"]
## Whole-name matches (a substring such as "air" would also hit "stair").
const NON_SOLID_NAMES: PackedStringArray = ["air", "haze", "dust", "motes", "fireflies", "wisp", "wisps"]

var _meshes: Array[MeshInstance3D] = []
var _boxes: Array[AABB] = []
var _tris: Dictionary = {}     # mesh instance id -> TriangleMesh (or null when the mesh has none)
var _total := 0
var _empty := 0
var _target := ""
var _lines: PackedStringArray = PackedStringArray()


func _ready() -> void:
	var raw := OS.get_environment("AUDIT_TARGETS")
	var targets: PackedStringArray = (raw if raw != "" else "menu,showcase").split(",", false)
	var frames := int(OS.get_environment("AUDIT_FRAMES")) if OS.get_environment("AUDIT_FRAMES") != "" else 90
	for t: String in targets:
		await _run_target(t.strip_edges(), frames)
	print("AUDIT done: %d floating or unsupported object(s) in total, %d empty target(s)" % [_total, _empty])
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
	print("AUDIT %s: %d floating or unsupported object(s) among %d meshes" % [t, n, _meshes.size()])
	if _meshes.is_empty():
		# A scan of nothing is not a clean scan. The usual cause: the scene awaits a render (the table demo's
		# DungeonPainter never finishes under --headless), so run that target in a window instead.
		_empty += 1
		print("EMPTY %s: no 3D meshes were built, so nothing was checked (scenes that wait for a render need a window: run without --headless)" % t)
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
	if String(mi.name).to_lower() in NON_SOLID_NAMES:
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
		if sm.emission_enabled and sm.emission_energy_multiplier >= 2.0:
			return false  # a bright glow (a will-o'-wisp, the glass of a lamp, an ember disc) is light, not a solid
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
	var held: Dictionary = {}      # mesh index -> true: it sits on something, hangs, or is attached to a thing that does
	var pending: Dictionary = {}   # mesh index -> why it looks unsupported
	for i in _meshes.size():
		var mi := _meshes[i]
		var box := _boxes[i]
		if box.size.x > BIG_GROUND or box.size.z > BIG_GROUND:
			held[i] = true  # the ground itself
			continue
		if box.size.x < 0.04 or box.size.z < 0.04 or box.size.y < 0.02:
			continue
		if not _is_solid(mi):
			continue
		var bottom := box.position.y
		var top := box.end.y
		var best := INF           # smallest gap over the footprint samples; negative = the base is sunk into something
		var below: MeshInstance3D = null
		for p: Vector2 in _footprint(box):
			var hit := _down(Vector3(p.x, top, p.y), mi)
			if hit.is_empty():
				continue
			var gap := bottom - float(hit["y"])
			if gap < best:
				best = gap
				below = hit["mesh"] as MeshInstance3D
		if best <= MAX_GAP:
			held[i] = true  # on the ground, on another object, or sunk into it
			continue
		if _touches_side(mi, box) or _hangs_from_above(mi, box):
			held[i] = true  # held by a wall or post beside it, or hanging from something above it
			continue
		var what := "no surface under it and nothing beside or above it"
		if best != INF:
			what = "gap=%.3f m above %s" % [best, _describe(below)]
		pending[i] = what
	# Parts attached to something that is held are held too (a brace ring around a brazier's legs, a bracket on a
	# post): contact is judged by bounding boxes grown by MAX_GAP, so a part floating INSIDE another part's box
	# passes. Look at those from the side.
	var changed := true
	while changed and not pending.is_empty():
		changed = false
		for i: int in pending.keys():
			var grown := _boxes[i].grow(MAX_GAP)
			for j: int in held.keys():
				if grown.intersects(_boxes[j]):
					held[i] = true
					pending.erase(i)
					changed = true
					break
	var idx: Array = pending.keys()
	idx.sort()
	for i: int in idx:
		_report("FLOATING", _meshes[i], String(pending[i]))
	return idx.size()


func _footprint(box: AABB) -> Array[Vector2]:
	var c := Vector2(box.get_center().x, box.get_center().z)
	var h := Vector2(box.size.x, box.size.z) * 0.25
	return [c, c + Vector2(h.x, h.y), c + Vector2(-h.x, h.y), c + Vector2(h.x, -h.y), c + Vector2(-h.x, -h.y)]


## The highest surface of any other mesh under (x, z) at or below `start`: {"y": world y, "mesh": the mesh}, or {}.
func _down(start: Vector3, except: MeshInstance3D) -> Dictionary:
	var best := {}
	for j in _meshes.size():
		var m := _meshes[j]
		if m == except or _is_child_of(m, except) or _is_child_of(except, m):
			continue
		var b := _boxes[j]
		if start.x < b.position.x or start.x > b.end.x or start.z < b.position.z or start.z > b.end.z or b.position.y > start.y:
			continue
		var y := _hit_y(m, start, Vector3.DOWN)
		if is_nan(y) or y > start.y + 0.001 or start.y - y > RAY_DEPTH:
			continue
		if best.is_empty() or y > float(best["y"]):
			best = {"y": y, "mesh": m}
	return best


func _hit_y(m: MeshInstance3D, from: Vector3, dir: Vector3) -> float:
	var tm := _triangles(m)
	if tm == null:
		return NAN
	var inv := m.global_transform.affine_inverse()
	var r: Dictionary = tm.intersect_ray(inv * from, (inv.basis * dir).normalized())
	if r.is_empty():
		return NAN
	return (m.global_transform * (r["position"] as Vector3)).y


func _triangles(m: MeshInstance3D) -> TriangleMesh:
	var id := m.mesh.get_instance_id()
	if not _tris.has(id):
		_tris[id] = m.mesh.generate_triangle_mesh()
	return _tris[id] as TriangleMesh


## Wall-mounted things: something solid within a couple of centimetres to the side, at mid height.
func _touches_side(mi: MeshInstance3D, box: AABB) -> bool:
	var mid := box.get_center()
	for d: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK]:
		var half := box.size.x * 0.5 if absf(d.x) > 0.5 else box.size.z * 0.5
		var reach := half + MAX_GAP
		for j in _meshes.size():
			var m := _meshes[j]
			if m == mi or _is_child_of(m, mi) or _is_child_of(mi, m):
				continue
			if not _boxes[j].grow(MAX_GAP * 2.0).has_point(mid + d * reach):
				continue
			var dist := _hit_dist(m, mid, d)
			if dist >= 0.0 and dist <= reach:
				return true
	return false


## Hanging things: a ceiling, beam or hook within a couple of centimetres above the top.
func _hangs_from_above(mi: MeshInstance3D, box: AABB) -> bool:
	for p: Vector2 in _footprint(box):
		var from := Vector3(p.x, box.end.y - 0.01, p.y)
		for j in _meshes.size():
			var m := _meshes[j]
			if m == mi or _is_child_of(m, mi) or _is_child_of(mi, m):
				continue
			var b := _boxes[j]
			if from.x < b.position.x or from.x > b.end.x or from.z < b.position.z or from.z > b.end.z or b.end.y < from.y:
				continue
			var dist := _hit_dist(m, from, Vector3.UP)
			if dist >= 0.0 and dist <= MAX_GAP + 0.01:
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
		var best := {}
		for j in _meshes.size():
			var m := _meshes[j]
			if sk.is_ancestor_of(m):
				continue
			var bx := _boxes[j]
			if at.x < bx.position.x or at.x > bx.end.x or at.z < bx.position.z or at.z > bx.end.z:
				continue
			var y := _hit_y(m, Vector3(at.x, low + 0.4, at.z), Vector3.DOWN)
			if not is_nan(y) and y <= low + 0.4 and (best.is_empty() or y > float(best["y"])):
				best = {"y": y, "mesh": m}
		var label := String(sk.get_parent().name) + "/" + String(sk.name)
		if best.is_empty():
			_lines.append("FEET %s %s: no surface under the lowest toe (y=%.2f)" % [_target, label, low])
			print(_lines[-1])
			found += 1
		else:
			var gap := low - float(best["y"])
			if gap > FEET_GAP:
				_lines.append("FEET %s %s: lowest toe %.3f m above %s (bone estimate, limit %.2f)" % [_target, label, gap, _describe(best["mesh"] as MeshInstance3D), FEET_GAP])
				print(_lines[-1])
				found += 1
	return found


# ------------------------------------------------------------------------------------------------ output

## Code-built scenes have anonymous node names (@Node3D@37), so say what the thing is: its mesh type, size,
## world position and the names of its parents.
func _describe(mi: MeshInstance3D) -> String:
	if mi == null:
		return "?"
	var box := mi.global_transform * mi.get_aabb()
	var chain := PackedStringArray()
	var p: Node = mi.get_parent()
	var depth := 0
	while p != null and depth < 3:
		var nm := String(p.name)
		if not nm.begins_with("@"):
			chain.append(nm)
		p = p.get_parent()
		depth += 1
	var own := "" if String(mi.name).begins_with("@") else String(mi.name)
	return "%s %s size=(%.2f,%.2f,%.2f) base=(%.2f,%.2f,%.2f) in [%s]" % [
		mi.mesh.get_class(), own, box.size.x, box.size.y, box.size.z,
		box.get_center().x, box.position.y, box.get_center().z, ", ".join(chain)]


func _report(kind: String, mi: MeshInstance3D, what: String) -> void:
	var line := "%s %s %s: %s" % [kind, _target, _describe(mi), what]
	_lines.append(line)
	print(line)
