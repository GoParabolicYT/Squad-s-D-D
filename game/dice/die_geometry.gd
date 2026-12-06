class_name DieGeometry
extends RefCounted
## Procedural dice (Phase 6.3): d4, d6, d8, d10, d12, d20, the d100 tens die and a d3 (a d6 numbered 1-3 twice).
##
## Shapes are built in millimetres (real dice sizes), centred on the origin. Every shape has a face table in
## the same form as the model packs (DicePackLibrary): [{"dir": Vector3, "label": String, "value": int}], where
## `dir` points straight up when that result shows. That lets the tray treat procedural and model dice alike:
## the visual die is turned by a symmetry of the shape so the decided face ends up where the physics put the top
## face (DieGeometry.symmetry_to).
##
## Opposite faces add up the standard way: d6 7, d8 9, d12 13, d20 21, d10 printed 0-9 sum to 9 ("0" counts
## as 10), the tens die 00-90 sums to 90. The d4 is read at its top point.

const PHI := 1.618033988749895
## Circumradius in millimetres (a d20 about 22 mm across, a d6 with 16 mm edges).
const RADIUS_MM := {"d4": 12.5, "d6": 13.9, "d8": 10.8, "d10": 11.2, "d100": 11.2, "d12": 11.8, "d20": 11.6, "d3": 13.9}
## Glyph size as a share of each face's inscribed circle.
const GLYPH_SCALE := {"d4": 1.0, "d6": 1.85, "d8": 2.25, "d10": 1.75, "d100": 1.6, "d12": 1.95, "d20": 2.35, "d3": 1.85}
const KINDS: Array[String] = ["d4", "d6", "d8", "d10", "d100", "d12", "d20", "d3"]
## Godot treats clockwise triangles as front faces.
const FRONT_CLOCKWISE := true

static var _shapes: Dictionary = {}


## The kind used to show a die with `sides` sides, or "" if there's no physical die for it (d7, d5...).
static func kind_for_sides(sides: int) -> String:
	match sides:
		3:
			return "d3"
		4, 6, 8, 10, 12, 20, 100:
			return "d%d" % sides
	return ""


## The shape: {"kind", "radius", "verts": PackedVector3Array, "faces": Array[PackedInt32Array] (ordered
## counter-clockwise seen from outside), "normals": PackedVector3Array, "read": "face" | "vertex",
## "face_labels": PackedStringArray (per face; empty for the d4), "vertex_labels" (d4), "text_up":
## PackedVector3Array (per face), "up_table": Array[Dictionary]}.
static func shape(kind: String) -> Dictionary:
	if _shapes.has(kind):
		return _shapes[kind]
	var s := _build(kind)
	_shapes[kind] = s
	return s


## The die's face table (see the class doc).
static func up_table(kind: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Dictionary in shape(kind).get("up_table", []):
		out.append(e)
	return out


## The table entry that shows when `up` (a direction in die space) points up.
static func read_up(table: Array[Dictionary], up: Vector3) -> Dictionary:
	var best := {}
	var best_dot := -INF
	for e: Dictionary in table:
		var d := up.normalized().dot(e["dir"] as Vector3)
		if d > best_dot:
			best_dot = d
			best = e
	return best


## How well a die rests: the dot between world up and its nearest table direction (1 = perfectly flat).
static func rest_quality(table: Array[Dictionary], up: Vector3) -> float:
	var e := read_up(table, up)
	return up.normalized().dot(e.get("dir", Vector3.UP) as Vector3) if not e.is_empty() else 1.0


## A rotation of the die onto itself (a symmetry of its face table) that carries the entry showing `value`
## to where `landed_dir` is. The visual die is turned by it inside the physics body, so the body's landed top
## face shows `value`. Falls back to the shortest rotation when the table isn't symmetric enough.
static func symmetry_to(table: Array[Dictionary], value: int, landed_dir: Vector3) -> Basis:
	var dirs: Array[Vector3] = []
	var targets: Array[Vector3] = []
	for e: Dictionary in table:
		dirs.append(e["dir"])
		if int(e["value"]) == value:
			targets.append(e["dir"])
	if targets.is_empty():
		return Basis.IDENTITY
	var landed := landed_dir.normalized()
	var fallback := Basis.IDENTITY
	for t: Vector3 in targets:
		if t.dot(landed) > 0.9999:
			return Basis.IDENTITY
		var ref := _nearest_other(dirs, t)
		if ref == Vector3.ZERO:
			continue
		var angle := t.dot(ref)
		var from := _frame(t, ref)
		for c: Vector3 in dirs:
			if absf(c.dot(landed) - angle) > 0.02 or absf(c.dot(landed)) > 0.9999:
				continue
			var to := _frame(landed, c)
			var r := to * from.transposed()
			if _maps_onto(r, dirs):
				return r.orthonormalized()
		if fallback == Basis.IDENTITY:
			fallback = Basis(Quaternion(t, landed))
	return fallback


## The triangle mesh for a die: chamfered edges (rounding 0 = sharp, 1 = well rounded), numbers as glyph
## coordinates. UV is the position inside a number's glyph square (outside 0..1 = no number), UV2.x the glyph's
## atlas cell (DiceGlyphs) and UV2.y the face index. Vertices are in millimetres.
static func build_mesh(kind: String, rounding: float = 0.5) -> ArrayMesh:
	var s := shape(kind)
	var verts: PackedVector3Array = s["verts"]
	var faces: Array = s["faces"]
	var normals: PackedVector3Array = s["normals"]
	var radius: float = s["radius"]
	var inset := lerpf(0.12, 2.1, clampf(rounding, 0.0, 1.0)) * radius / 11.5
	var b := _MeshBuilder.new()
	var inset_points: Array = []  # per face: PackedVector3Array parallel to the face's vertex list
	for fi in range(faces.size()):
		var face: PackedInt32Array = faces[fi]
		var pts := PackedVector3Array()
		for k in range(face.size()):
			var v := verts[face[k]]
			var a := verts[face[(k - 1 + face.size()) % face.size()]]
			var c := verts[face[(k + 1) % face.size()]]
			var e1 := (a - v).normalized()
			var e2 := (c - v).normalized()
			var half := acos(clampf(e1.dot(e2), -1.0, 1.0)) * 0.5
			pts.append(v + (e1 + e2).normalized() * inset / maxf(sin(half), 0.05))
		inset_points.append(pts)
	# Faces and their numbers.
	for fi in range(faces.size()):
		var n := normals[fi]
		var pts: PackedVector3Array = inset_points[fi]
		if String(s["read"]) == "vertex":
			_d4_face(b, s, fi, pts, n)
		else:
			var label := String((s["face_labels"] as PackedStringArray)[fi])
			var center := _poly_center(pts)
			var up: Vector3 = (s["text_up"] as PackedVector3Array)[fi]
			var size := _inradius(pts, center) * float(GLYPH_SCALE[kind]) * (0.92 if label.length() > 1 else 1.0)
			b.polygon(pts, n, center, up, size, DiceGlyphs.cell_of(label), fi)
	# Bevels along the edges.
	var edge_faces := {}
	for fi in range(faces.size()):
		var face: PackedInt32Array = faces[fi]
		for k in range(face.size()):
			var i0 := face[k]
			var i1 := face[(k + 1) % face.size()]
			var key := "%d_%d" % [mini(i0, i1), maxi(i0, i1)]
			if not edge_faces.has(key):
				edge_faces[key] = []
			(edge_faces[key] as Array).append([fi, k, (k + 1) % face.size()])
	for key: String in edge_faces:
		var pair: Array = edge_faces[key]
		if pair.size() != 2:
			continue
		var fa: Array = pair[0]
		var fb: Array = pair[1]
		var pa: PackedVector3Array = inset_points[int(fa[0])]
		var pb: PackedVector3Array = inset_points[int(fb[0])]
		var na := normals[int(fa[0])]
		var nb := normals[int(fb[0])]
		var a0 := pa[int(fa[1])]
		var a1 := pa[int(fa[2])]
		var b0 := pb[int(fb[2])]  # same original vertex as a0
		var b1 := pb[int(fb[1])]  # same original vertex as a1
		b.tri(a0, a1, b1, na, na, nb)
		b.tri(a0, b1, b0, na, nb, nb)
	# Corners.
	for vi in range(verts.size()):
		var ring: Array[Vector3] = []
		var ring_n: Array[Vector3] = []
		for fi in range(faces.size()):
			var face: PackedInt32Array = faces[fi]
			var k := Array(face).find(vi)
			if k >= 0:
				ring.append((inset_points[fi] as PackedVector3Array)[k])
				ring_n.append(normals[fi])
		if ring.size() < 3:
			continue
		var axis := verts[vi].normalized()
		var center := Vector3.ZERO
		for p: Vector3 in ring:
			center += p
		center /= ring.size()
		var order: Array[int] = []
		for i in range(ring.size()):
			order.append(i)
		var ref := (ring[0] - center).normalized()
		order.sort_custom(func(x: int, y: int) -> bool:
			return _angle_around(ring[x] - center, ref, axis) < _angle_around(ring[y] - center, ref, axis))
		for i in range(order.size()):
			var p0 := ring[order[i]]
			var p1 := ring[order[(i + 1) % order.size()]]
			b.tri(center, p0, p1, axis, ring_n[order[i]], ring_n[order[(i + 1) % order.size()]])
	return b.commit()


## The die's convex hull points (millimetres), for its collision shape.
static func hull_points(kind: String) -> PackedVector3Array:
	return (shape(kind)["verts"] as PackedVector3Array).duplicate()


# ------------------------------------------------------------------------------------------------ building

static func _build(kind: String) -> Dictionary:
	var r: float = RADIUS_MM.get(kind, 11.5)
	var verts := PackedVector3Array()
	var faces: Array = []
	var read := "face"
	match kind:
		"d4":
			for v: Vector3 in [Vector3(1, 1, 1), Vector3(1, -1, -1), Vector3(-1, 1, -1), Vector3(-1, -1, 1)]:
				verts.append(v.normalized() * r)
			for i in range(4):
				var face := PackedInt32Array()
				for j in range(4):
					if j != i:
						face.append(j)
				faces.append(face)
			read = "vertex"
		"d6", "d3":
			for x: int in [-1, 1]:
				for y: int in [-1, 1]:
					for z: int in [-1, 1]:
						verts.append(Vector3(x, y, z).normalized() * r)
			faces = _faces_from_normals(verts, [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD])
		"d8":
			for v: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]:
				verts.append(v * r)
			var ns: Array[Vector3] = []
			for x: int in [-1, 1]:
				for y: int in [-1, 1]:
					for z: int in [-1, 1]:
						ns.append(Vector3(x, y, z).normalized())
			faces = _faces_from_normals(verts, ns)
		"d12":
			var raw: Array[Vector3] = []
			for x: int in [-1, 1]:
				for y: int in [-1, 1]:
					for z: int in [-1, 1]:
						raw.append(Vector3(x, y, z))
			for a: int in [-1, 1]:
				for b2: int in [-1, 1]:
					raw.append(Vector3(0, a / PHI, b2 * PHI))
					raw.append(Vector3(a / PHI, b2 * PHI, 0))
					raw.append(Vector3(a * PHI, 0, b2 / PHI))
			for v: Vector3 in raw:
				verts.append(v.normalized() * r)
			var dual: Array[Vector3] = []
			for a: int in [-1, 1]:
				for b2: int in [-1, 1]:
					dual.append(Vector3(0, a * PHI, b2).normalized())
					dual.append(Vector3(a * PHI, b2, 0).normalized())
					dual.append(Vector3(a, 0, b2 * PHI).normalized())
			faces = _faces_from_normals(verts, dual)
		"d20":
			for v: Vector3 in _ico_dirs():
				verts.append(v * r)
			var ns: Array[Vector3] = []
			for x: int in [-1, 1]:
				for y: int in [-1, 1]:
					for z: int in [-1, 1]:
						ns.append(Vector3(x, y, z).normalized())
			for a: int in [-1, 1]:
				for b2: int in [-1, 1]:
					ns.append(Vector3(a / PHI, 0, b2 * PHI).normalized())
					ns.append(Vector3(0, a * PHI, b2 / PHI).normalized())
					ns.append(Vector3(a * PHI, b2 / PHI, 0).normalized())
			faces = _faces_from_normals(verts, ns)
		"d10", "d100":
			# Pentagonal trapezohedron: two poles and a zig-zag ring; z0 keeps each kite flat.
			var h := 1.0
			var c36 := cos(deg_to_rad(36.0))
			var z0 := h * (1.0 - c36) / (1.0 + c36)
			var raw: Array[Vector3] = []
			for k in range(10):
				var ang := deg_to_rad(36.0 * k)
				raw.append(Vector3(cos(ang), z0 if k % 2 == 0 else -z0, sin(ang)))
			raw.append(Vector3(0, h, 0))   # 10: top pole
			raw.append(Vector3(0, -h, 0))  # 11: bottom pole
			var scale := 0.0
			for v: Vector3 in raw:
				scale = maxf(scale, v.length())
			for v: Vector3 in raw:
				verts.append(v / scale * r)
			for k in range(0, 10, 2):
				faces.append(PackedInt32Array([10, k, k + 1, (k + 2) % 10]))
			for k in range(1, 10, 2):
				faces.append(PackedInt32Array([11, k, (k + 1) % 10, (k + 2) % 10]))
			for i in range(faces.size()):
				faces[i] = _order_face(verts, faces[i])
	var normals := PackedVector3Array()
	for face: PackedInt32Array in faces:
		normals.append(_newell(verts, face))
	var s := {"kind": kind, "radius": r, "verts": verts, "faces": faces, "normals": normals, "read": read}
	_label(s)
	return s


## Numbers on faces (opposites add up) or on the d4's points, text orientation, and the face table.
static func _label(s: Dictionary) -> void:
	var kind: String = s["kind"]
	var verts: PackedVector3Array = s["verts"]
	var faces: Array = s["faces"]
	var normals: PackedVector3Array = s["normals"]
	var table: Array[Dictionary] = []
	var text_up := PackedVector3Array()
	if kind == "d4":
		var vl := PackedStringArray(["1", "2", "3", "4"])
		s["vertex_labels"] = vl
		s["face_labels"] = PackedStringArray()
		for i in range(4):
			table.append({"dir": verts[i].normalized(), "label": vl[i], "value": i + 1})
		s["text_up"] = text_up
		s["up_table"] = table
		return
	var count := faces.size()
	var labels := PackedStringArray()
	labels.resize(count)
	var values := PackedInt32Array()
	values.resize(count)
	var done := {}
	var pair := 0
	for i in range(count):
		if done.has(i):
			continue
		var j := _opposite(normals, i)
		done[i] = true
		done[j] = true
		var lo := pair
		var hi := 0
		match kind:
			"d10":
				labels[i] = str(pair)
				labels[j] = str(9 - pair)
				values[i] = pair if pair > 0 else 10
				values[j] = 9 - pair if 9 - pair > 0 else 10
			"d100":
				labels[i] = "%02d" % (pair * 10)
				labels[j] = "%02d" % (90 - pair * 10)
				values[i] = pair * 10
				values[j] = 90 - pair * 10
			"d3":
				var d3_pairs := [[1, 3], [2, 2], [3, 1]]
				lo = int(d3_pairs[pair][0])
				hi = int(d3_pairs[pair][1])
				labels[i] = str(lo)
				labels[j] = str(hi)
				values[i] = lo
				values[j] = hi
			_:
				lo = pair + 1
				hi = count + 1 - lo
				labels[i] = str(lo)
				labels[j] = str(hi)
				values[i] = lo
				values[j] = hi
		pair += 1
	for i in range(count):
		var face: PackedInt32Array = faces[i]
		var n := normals[i]
		var center := Vector3.ZERO
		for idx: int in face:
			center += verts[idx]
		center /= face.size()
		var up := Vector3.ZERO
		if kind == "d10" or kind == "d100":
			var pole := verts[face[0]]
			for idx: int in face:
				if absf(verts[idx].y) > absf(pole.y):
					pole = verts[idx]
			up = center - pole  # numbers stand with their feet toward the pole
		elif kind == "d6" or kind == "d3":
			up = Vector3.UP if absf(n.y) < 0.9 else Vector3.BACK
		else:
			var best := -INF
			var axis := Vector3.UP if absf(n.y) < 0.95 else Vector3.BACK
			for idx: int in face:
				var dv := (verts[idx] - center).normalized().dot(axis)
				if dv > best:
					best = dv
					up = verts[idx] - center
		up = (up - n * up.dot(n)).normalized()
		text_up.append(up)
		table.append({"dir": n, "label": labels[i], "value": values[i]})
	s["face_labels"] = labels
	s["text_up"] = text_up
	s["up_table"] = table


## The d4: each face carries the three point numbers, each near its point and standing toward it.
static func _d4_face(b: _MeshBuilder, s: Dictionary, fi: int, pts: PackedVector3Array, n: Vector3) -> void:
	var face: PackedInt32Array = (s["faces"] as Array)[fi]
	var labels: PackedStringArray = s["vertex_labels"]
	var c := _poly_center(pts)
	var r_in := _inradius(pts, c)
	for k in range(3):
		var p := pts[k]
		var m_next := (pts[k] + pts[(k + 1) % 3]) * 0.5
		var m_prev := (pts[k] + pts[(k + 2) % 3]) * 0.5
		var region := PackedVector3Array([p, m_next, c, m_prev])
		var gc := c.lerp(p, 0.5)
		var up := (p - c).normalized()
		b.polygon(region, n, gc, up, r_in * float(GLYPH_SCALE["d4"]) * 1.5, DiceGlyphs.cell_of(labels[face[k]]), fi)


static func _ico_dirs() -> Array[Vector3]:
	var out: Array[Vector3] = []
	for a: int in [-1, 1]:
		for b2: int in [-1, 1]:
			out.append(Vector3(0, a, b2 * PHI).normalized())
			out.append(Vector3(a, b2 * PHI, 0).normalized())
			out.append(Vector3(a * PHI, 0, b2).normalized())
	return out


static func _faces_from_normals(verts: PackedVector3Array, dirs: Array) -> Array:
	var faces: Array = []
	for d: Vector3 in dirs:
		var n := d.normalized()
		var top := -INF
		for v: Vector3 in verts:
			top = maxf(top, v.dot(n))
		var face := PackedInt32Array()
		for i in range(verts.size()):
			if verts[i].dot(n) > top - 1e-3:
				face.append(i)
		faces.append(_order_face(verts, face))
	return faces


## Counter-clockwise around the outward normal.
static func _order_face(verts: PackedVector3Array, face: PackedInt32Array) -> PackedInt32Array:
	var c := Vector3.ZERO
	for i: int in face:
		c += verts[i]
	c /= face.size()
	var n := c.normalized()
	var ref := (verts[face[0]] - c).normalized()
	var idx: Array[int] = []
	for i: int in face:
		idx.append(i)
	idx.sort_custom(func(x: int, y: int) -> bool:
		return _angle_around(verts[x] - c, ref, n) < _angle_around(verts[y] - c, ref, n))
	return PackedInt32Array(idx)


static func _angle_around(v: Vector3, ref: Vector3, axis: Vector3) -> float:
	return atan2(ref.cross(v).dot(axis), ref.dot(v))


static func _newell(verts: PackedVector3Array, face: PackedInt32Array) -> Vector3:
	var n := Vector3.ZERO
	for k in range(face.size()):
		var a := verts[face[k]]
		var b2 := verts[face[(k + 1) % face.size()]]
		n += Vector3((a.y - b2.y) * (a.z + b2.z), (a.z - b2.z) * (a.x + b2.x), (a.x - b2.x) * (a.y + b2.y))
	n = n.normalized()
	var c := Vector3.ZERO
	for i: int in face:
		c += verts[i]
	return n if n.dot(c) >= 0.0 else -n


static func _opposite(normals: PackedVector3Array, i: int) -> int:
	var best := i
	var best_dot := INF
	for j in range(normals.size()):
		var d := normals[i].dot(normals[j])
		if d < best_dot:
			best_dot = d
			best = j
	return best


static func _poly_center(pts: PackedVector3Array) -> Vector3:
	var c := Vector3.ZERO
	for p: Vector3 in pts:
		c += p
	return c / pts.size()


static func _inradius(pts: PackedVector3Array, center: Vector3) -> float:
	var best := INF
	for k in range(pts.size()):
		var a := pts[k]
		var b2 := pts[(k + 1) % pts.size()]
		var ab := (b2 - a).normalized()
		var ap := center - a
		best = minf(best, (ap - ab * ap.dot(ab)).length())
	return best


static func _nearest_other(dirs: Array[Vector3], t: Vector3) -> Vector3:
	var best := Vector3.ZERO
	var best_dot := -INF
	for d: Vector3 in dirs:
		var dot := d.dot(t)
		if dot < 0.999 and dot > -0.999 and dot > best_dot:
			best_dot = dot
			best = d
	return best


## An orthonormal frame whose first axis is `a`, with `b` in the plane of the first two.
static func _frame(a: Vector3, b2: Vector3) -> Basis:
	var x := a.normalized()
	var y := (b2 - x * b2.dot(x)).normalized()
	return Basis(x, y, x.cross(y))


static func _maps_onto(r: Basis, dirs: Array[Vector3]) -> bool:
	for d: Vector3 in dirs:
		var m := r * d
		var hit := false
		for e: Vector3 in dirs:
			if m.dot(e) > 0.995:
				hit = true
				break
		if not hit:
			return false
	return true


## Collects triangles with the glyph and tangent data the dice shader needs.
class _MeshBuilder:
	extends RefCounted
	var pos := PackedVector3Array()
	var nrm := PackedVector3Array()
	var tan := PackedFloat32Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()

	## A flat convex polygon, with a glyph square centred at `center` (side `size`, standing toward `up`).
	func polygon(pts: PackedVector3Array, n: Vector3, center: Vector3, up: Vector3, size: float, cell: int, face: int) -> void:
		var right := up.cross(n).normalized()
		var c := DieGeometry._poly_center(pts)
		for k in range(pts.size()):
			var a := pts[k]
			var b2 := pts[(k + 1) % pts.size()]
			for p: Vector3 in _wound(c, a, b2):
				pos.append(p)
				nrm.append(n)
				tan.append_array([right.x, right.y, right.z, 1.0])
				var local := p - center
				uv.append(Vector2(local.dot(right) / size + 0.5, 0.5 - local.dot(up) / size))
				uv2.append(Vector2(cell, face))

	## A triangle without a number (bevels and corners), smooth normals per corner.
	func tri(a: Vector3, b2: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3) -> void:
		var flip := _needs_flip(a, b2, c)
		var points: Array[Vector3] = [a, b2, c]
		var norms: Array[Vector3] = [na, nb, nc]
		if flip:
			points = [a, c, b2]
			norms = [na, nc, nb]
		for i in range(3):
			pos.append(points[i])
			nrm.append(norms[i])
			var t := norms[i].cross(Vector3.UP if absf(norms[i].y) < 0.9 else Vector3.RIGHT).normalized()
			tan.append_array([t.x, t.y, t.z, 1.0])
			uv.append(Vector2(-1, -1))
			uv2.append(Vector2(-1, -1))

	func _wound(a: Vector3, b2: Vector3, c: Vector3) -> Array[Vector3]:
		var out: Array[Vector3] = [a, b2, c]
		if _needs_flip(a, b2, c):
			out = [a, c, b2]
		return out

	## True when a, b, c don't already have the engine's front-face winding seen from outside.
	func _needs_flip(a: Vector3, b2: Vector3, c: Vector3) -> bool:
		var outward := (a + b2 + c).normalized()
		var facing := (b2 - a).cross(c - a).dot(outward)
		return facing > 0.0 if DieGeometry.FRONT_CLOCKWISE else facing < 0.0

	func commit() -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = pos
		arrays[Mesh.ARRAY_NORMAL] = nrm
		arrays[Mesh.ARRAY_TANGENT] = tan
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_TEX_UV2] = uv2
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		return mesh
