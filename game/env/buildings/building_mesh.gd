class_name BuildingMesh
extends RefCounted
## Collects the geometry of one building (or one level of detail of it) into one surface per material,
## so a whole cottage draws in a handful of calls (Field Manual "shared materials, instance data").
## Pieces are boxes, planar polygons, cylinders and cones in metres. Every vertex carries what the shared
## surface shader needs: tiling UVs in metres (grain lined up with a piece's length), face-local metres
## in UV2 and the face size in CUSTOM0 for edge wear (A039), and COLOR = (ambient occlusion, piece random,
## sky exposure, edge-wear on/off).
##
## Winding: Godot treats clockwise triangles as front faces; quads are given counter-clockwise as seen
## from the front (bottom-left, bottom-right, top-right, top-left) and emitted clockwise.

var rng := RandomNumberGenerator.new()
## Values stamped on the vertices of the next pieces.
var ao := 1.0
var exposure := 1.0
var wear := 1.0
var _tools: Dictionary = {}   # material key -> SurfaceTool
var _tris: Dictionary = {}    # material key -> triangle count
var _piece := 0.5
var _uv_off := Vector2.ZERO


func _init(seed_value: int = 1) -> void:
	rng.seed = seed_value


func triangle_count() -> int:
	var n := 0
	for k: String in _tris:
		n += int(_tris[k])
	return n


func is_empty() -> bool:
	return _tools.is_empty()


## Starts a new piece: a fresh random tint jitter and texture offset, so neighbours never repeat.
func piece() -> void:
	_piece = rng.randf()
	_uv_off = Vector2(rng.randf_range(0.0, 7.0), rng.randf_range(0.0, 7.0))


## A box centred on xf.origin, rotated by xf.basis, sized in metres. skip: faces to leave out ("+y", "-y"...).
func box(key: String, xf: Transform3D, size: Vector3, skip: PackedStringArray = PackedStringArray()) -> void:
	piece()
	var h := size * 0.5
	var long_axis := _long_axis(xf.basis, size)
	var faces := {
		"+x": [Vector3(h.x, -h.y, h.z), Vector3(h.x, -h.y, -h.z), Vector3(h.x, h.y, -h.z), Vector3(h.x, h.y, h.z)],
		"-x": [Vector3(-h.x, -h.y, -h.z), Vector3(-h.x, -h.y, h.z), Vector3(-h.x, h.y, h.z), Vector3(-h.x, h.y, -h.z)],
		"+z": [Vector3(-h.x, -h.y, h.z), Vector3(h.x, -h.y, h.z), Vector3(h.x, h.y, h.z), Vector3(-h.x, h.y, h.z)],
		"-z": [Vector3(h.x, -h.y, -h.z), Vector3(-h.x, -h.y, -h.z), Vector3(-h.x, h.y, -h.z), Vector3(h.x, h.y, -h.z)],
		"+y": [Vector3(-h.x, h.y, h.z), Vector3(h.x, h.y, h.z), Vector3(h.x, h.y, -h.z), Vector3(-h.x, h.y, -h.z)],
		"-y": [Vector3(-h.x, -h.y, -h.z), Vector3(h.x, -h.y, -h.z), Vector3(h.x, -h.y, h.z), Vector3(-h.x, -h.y, h.z)],
	}
	for f: String in faces:
		if skip.has(f):
			continue
		var c: Array = faces[f]
		_quad_planar(key, xf * (c[0] as Vector3), xf * (c[1] as Vector3), xf * (c[2] as Vector3), xf * (c[3] as Vector3), long_axis)


## An axis-aligned box from its min corner to its max corner (local space of the building).
func box_mm(key: String, lo: Vector3, hi: Vector3, skip: PackedStringArray = PackedStringArray()) -> void:
	box(key, Transform3D(Basis.IDENTITY, (lo + hi) * 0.5), (hi - lo).abs(), skip)


## A beam from a to b with a square section (w across, d deep); `up` picks the section's orientation.
func beam(key: String, a: Vector3, b: Vector3, w: float, d: float, up: Vector3 = Vector3.UP) -> void:
	var axis := b - a
	var length := axis.length()
	if length < 0.001:
		return
	var y := axis / length
	var x := up.cross(y)
	if x.length() < 0.01:
		x = Vector3.RIGHT.cross(y)
	x = x.normalized()
	var z := x.cross(y).normalized()
	box(key, Transform3D(Basis(x, y, z), (a + b) * 0.5), Vector3(w, length, d))


## One planar quad (counter-clockwise from the front), with texture axes taken from the plane.
func quad(key: String, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, grain_axis: Vector3 = Vector3.ZERO) -> void:
	piece()
	_quad_planar(key, p0, p1, p2, p3, grain_axis)


## A planar convex polygon, counter-clockwise from the front.
func poly(key: String, pts: PackedVector3Array, new_piece: bool = true) -> void:
	if pts.size() < 3:
		return
	if new_piece:
		piece()
	var n := (pts[1] - pts[0]).cross(pts[pts.size() - 1] - pts[0]).normalized()
	if n.length() < 0.5:
		n = (pts[1] - pts[0]).cross(pts[2] - pts[0]).normalized()
	var ax := _axes(n, Vector3.ZERO, key)
	var o := pts[0]
	var ex := (pts[1] - pts[0]).normalized()
	var ey := n.cross(ex)
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p: Vector3 in pts:
		var l := Vector2((p - o).dot(ex), (p - o).dot(ey))
		lo = lo.min(l)
		hi = hi.max(l)
	var dims := hi - lo
	for i in range(1, pts.size() - 1):
		var a := pts[0]
		var b := pts[i + 1]
		var c := pts[i]
		var wa := Vector2((a - o).dot(ex), (a - o).dot(ey)) - lo
		var wb := Vector2((b - o).dot(ex), (b - o).dot(ey)) - lo
		var wc := Vector2((c - o).dot(ex), (c - o).dot(ey)) - lo
		_tri(key, a, b, c, n, n, n, _uvp(a, ax), _uvp(b, ax), _uvp(c, ax), wa, wb, wc, dims)


## A prism: a planar polygon (counter-clockwise seen from +normal) extruded by depth along -normal.
func slab(key: String, pts: PackedVector3Array, depth: float, sides: bool = true) -> void:
	if pts.size() < 3:
		return
	piece()
	var n := (pts[1] - pts[0]).cross(pts[pts.size() - 1] - pts[0]).normalized()
	var back := PackedVector3Array()
	for p: Vector3 in pts:
		back.append(p - n * depth)
	poly(key, pts, false)
	var rev := PackedVector3Array()
	for i in range(back.size() - 1, -1, -1):
		rev.append(back[i])
	poly(key, rev, false)
	if sides:
		for i in pts.size():
			var j := (i + 1) % pts.size()
			_quad_planar(key, back[i], back[j], pts[j], pts[i], Vector3.ZERO)


## A cylinder (or cone when rb is 0) from a to b. Sides around, UV u = arc metres, v = length metres.
func cyl(key: String, a: Vector3, b: Vector3, ra: float, rb: float, sides: int = 8, cap_a: bool = false, cap_b: bool = true, wobble: float = 0.0) -> void:
	piece()
	var axis := b - a
	var length := axis.length()
	if length < 0.001:
		return
	var y := axis / length
	var x := Vector3.UP.cross(y)
	if x.length() < 0.01:
		x = Vector3.RIGHT.cross(y)
	x = x.normalized()
	var z := x.cross(y).normalized()
	var ring_a: Array[Vector3] = []
	var ring_b: Array[Vector3] = []
	var norms: Array[Vector3] = []
	var slope := (ra - rb) / length
	var phase := rng.randf() * TAU
	for i in sides + 1:
		var t := TAU * float(i % sides) / float(sides) + phase
		var dir := x * cos(t) + z * sin(t)
		var wa := 1.0 + (rng.randf_range(-wobble, wobble) if i < sides else 0.0)
		ring_a.append(a + dir * ra * wa)
		ring_b.append(b + dir * rb * wa)
		norms.append((dir + y * slope).normalized())
	if wobble > 0.0:
		ring_a[sides] = ring_a[0]
		ring_b[sides] = ring_b[0]
	var circ := TAU * maxf(ra, rb)
	for i in sides:
		var u0 := circ * float(i) / float(sides) + _uv_off.x
		var u1 := circ * float(i + 1) / float(sides) + _uv_off.x
		var dims := Vector2(circ / float(sides), length)
		# Quad i seen from outside: ring_a[i] bottom-right, ring_a[i+1] bottom-left, ring_b[i+1] top-left,
		# ring_b[i] top-right (the ring runs clockwise seen from b). Front faces wind clockwise.
		var p0 := ring_a[i]
		var p1 := ring_a[i + 1]
		var p2 := ring_b[i + 1]
		var p3 := ring_b[i]
		var n0 := norms[i]
		var n1 := norms[i + 1]
		var v0 := -_uv_off.y
		var v1 := -length - _uv_off.y
		_tri(key, p0, p1, p2, n0, n1, n1, Vector2(u0, v0), Vector2(u1, v0), Vector2(u1, v1), Vector2(0, 0), Vector2(dims.x, 0), Vector2(dims.x, dims.y), dims)
		_tri(key, p0, p2, p3, n0, n1, n0, Vector2(u0, v0), Vector2(u1, v1), Vector2(u0, v1), Vector2(0, 0), Vector2(dims.x, dims.y), Vector2(0, dims.y), dims)
	if cap_b and rb > 0.001:
		var cap := PackedVector3Array()
		for i in range(sides - 1, -1, -1):
			cap.append(ring_b[i])
		_cap(key, cap, y)
	if cap_a and ra > 0.001:
		var cap2 := PackedVector3Array()
		for i in sides:
			cap2.append(ring_a[i])
		_cap(key, cap2, -y)


## Puts every material's geometry into one ArrayMesh, one surface per material.
func commit() -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var keys: Array = _tools.keys()
	keys.sort()
	for k: String in keys:
		var st: SurfaceTool = _tools[k]
		st.generate_tangents()
		st.commit(mesh)
		mesh.surface_set_material(mesh.get_surface_count() - 1, BuildingMaterials.get_material(k))
	return mesh


func _cap(key: String, pts: PackedVector3Array, n: Vector3) -> void:
	var ax := _axes(n, Vector3.ZERO, key)
	var dims := Vector2(1, 1)
	var mid := Vector2(0.5, 0.5)
	for i in range(1, pts.size() - 1):
		var a := pts[0]
		var b := pts[i + 1]
		var c := pts[i]
		_tri(key, a, b, c, n, n, n, _uvp(a, ax), _uvp(b, ax), _uvp(c, ax), mid, mid, mid, dims)


func _uvp(p: Vector3, ax: Array[Vector3]) -> Vector2:
	return Vector2(p.dot(ax[0]), -p.dot(ax[1])) + _uv_off


func _quad_planar(key: String, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, long_axis: Vector3) -> void:
	var n := (p1 - p0).cross(p3 - p0)
	if n.length() < 1e-8:
		n = (p2 - p1).cross(p3 - p1)
		if n.length() < 1e-8:
			return
	n = n.normalized()
	var ax := _axes(n, long_axis, key)
	var ex := (p1 - p0)
	var w := ex.length()
	ex = ex / maxf(w, 1e-6)
	var ey := n.cross(ex)
	var hgt := maxf(absf((p3 - p0).dot(ey)), absf((p2 - p1).dot(ey)))
	var dims := Vector2(w, hgt)
	var t0 := _uvp(p0, ax)
	var t1 := _uvp(p1, ax)
	var t2 := _uvp(p2, ax)
	var t3 := _uvp(p3, ax)
	var w0 := Vector2.ZERO
	var w1 := Vector2((p1 - p0).dot(ex), (p1 - p0).dot(ey))
	var w2 := Vector2((p2 - p0).dot(ex), (p2 - p0).dot(ey))
	var w3 := Vector2((p3 - p0).dot(ex), (p3 - p0).dot(ey))
	_tri(key, p0, p2, p1, n, n, n, t0, t2, t1, w0, w2, w1, dims)
	_tri(key, p0, p3, p2, n, n, n, t0, t3, t2, w0, w3, w2, dims)


## Texture axes (u, v) for a face with normal n. Grain runs along the piece's long axis when the
## material has grain and that axis lies in the face; otherwise u is horizontal and v points up-face.
func _axes(n: Vector3, long_axis: Vector3, key: String) -> Array[Vector3]:
	var g := BuildingMaterials.grain(key)
	if not g.is_empty() and long_axis.length() > 0.5:
		var la := long_axis - n * long_axis.dot(n)
		if la.length() > 0.7:
			la = la.normalized()
			if la.dot(Vector3.UP) < -0.01 or (absf(la.y) < 0.01 and la.x + la.z < 0.0):
				la = -la
			var other := n.cross(la).normalized()
			if g == "v":
				return [other, la]
			return [la, other]
	if absf(n.y) > 0.95:
		return [Vector3.RIGHT, Vector3.FORWARD]
	var u := Vector3.UP.cross(n).normalized()
	var v := n.cross(u).normalized()
	return [u, v]


func _long_axis(b: Basis, size: Vector3) -> Vector3:
	if size.x >= size.y and size.x >= size.z:
		return b.x.normalized()
	if size.y >= size.z:
		return b.y.normalized()
	return b.z.normalized()


func _tool(key: String) -> SurfaceTool:
	if _tools.has(key):
		return _tools[key]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_custom_format(0, SurfaceTool.CUSTOM_RGBA_FLOAT)
	_tools[key] = st
	_tris[key] = 0
	return st


func _tri(key: String, a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3,
		ua: Vector2, ub: Vector2, uc: Vector2, wa: Vector2, wb: Vector2, wc: Vector2, dims: Vector2) -> void:
	var st := _tool(key)
	var col := Color(ao, _piece, exposure, wear)
	var cust := Color(dims.x, dims.y, 0.0, 0.0)
	_vert(st, a, na, ua, wa, col, cust)
	_vert(st, b, nb, ub, wb, col, cust)
	_vert(st, c, nc, uc, wc, col, cust)
	_tris[key] = int(_tris[key]) + 1


static func _vert(st: SurfaceTool, p: Vector3, n: Vector3, uv: Vector2, uv2: Vector2, col: Color, cust: Color) -> void:
	st.set_normal(n)
	st.set_uv(uv)
	st.set_uv2(uv2)
	st.set_color(col)
	st.set_custom(0, cust)
	st.add_vertex(p)
