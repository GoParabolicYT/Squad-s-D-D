class_name WorldPrimitives
extends RefCounted
## Unit primitives for buildings and props (the prop kit). Each is about 1 m, with its base at y = 0 and
## centred in x/z, so an instance transform's scale is simply its size in metres.
##   box, cyl (10 sides), hex (6 sides), cone, spire (6-sided cone), pyr (square pyramid), prism (gable
##   roof: ridge along z), wedge (lean-to), sphere (centre at 0.5), dome (half sphere), plane (flat, y = 0),
##   tent, ring (torus in the XY plane, centre at 0.5), arch (semicircular band in XY, open below),
##   hull (a boat: bow toward -z), sail (a bellied sheet in XY), flagq (cloth, hanging from x = 0),
##   ribbon (a waterfall sheet, bottom at y = 0, top at y = 1, curving out toward -z), blade (thin box).

static func build(kind: String) -> Mesh:
	match kind:
		"box", "blade":
			var b := BoxMesh.new()
			return _shift(b, Vector3(0, 0.5, 0))
		"cyl":
			return _shift(_cyl(0.5, 0.5, 10), Vector3(0, 0.5, 0))
		"hex":
			return _shift(_cyl(0.5, 0.5, 6), Vector3(0, 0.5, 0))
		"cone":
			return _shift(_cyl(0.0, 0.5, 10), Vector3(0, 0.5, 0))
		"spire":
			return _shift(_cyl(0.0, 0.5, 6), Vector3(0, 0.5, 0))
		"tent":
			return _shift(_cyl(0.03, 0.5, 7), Vector3(0, 0.5, 0))
		"pyr":
			var p := _cyl(0.0, 0.7071, 4)
			return _shift(p, Vector3(0, 0.5, 0), Basis(Vector3.UP, PI * 0.25))
		"prism":
			var pr := PrismMesh.new()
			pr.size = Vector3(1, 1, 1)
			return _shift(pr, Vector3(0, 0.5, 0))
		"wedge":
			var w := PrismMesh.new()
			w.size = Vector3(1, 1, 1)
			w.left_to_right = 1.0
			return _shift(w, Vector3(0, 0.5, 0))
		"sphere":
			var s := SphereMesh.new()
			s.radius = 0.5
			s.height = 1.0
			s.radial_segments = 14
			s.rings = 7
			return _shift(s, Vector3(0, 0.5, 0))
		"dome":
			var d := SphereMesh.new()
			d.radius = 0.5
			d.height = 0.5
			d.is_hemisphere = true
			d.radial_segments = 14
			d.rings = 5
			return _shift(d, Vector3.ZERO)
		"plane":
			var pl := PlaneMesh.new()
			pl.size = Vector2(1, 1)
			return _shift(pl, Vector3.ZERO)
		"ring":
			var t := TorusMesh.new()
			t.inner_radius = 0.42
			t.outer_radius = 0.5
			t.rings = 40
			t.ring_segments = 8
			return _shift(t, Vector3(0, 0.5, 0), Basis(Vector3.RIGHT, PI * 0.5))
		"arch":
			return _arch()
		"hull":
			return _hull()
		"sail":
			return _sail()
		"flagq":
			var q := QuadMesh.new()
			q.size = Vector2(1, 1)
			q.center_offset = Vector3(0.5, 0, 0)
			q.subdivide_width = 6
			q.subdivide_depth = 2
			return q
		"ribbon":
			return _ribbon()
	return BoxMesh.new()


static func _cyl(top: float, bottom: float, segs: int) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = top
	c.bottom_radius = bottom
	c.height = 1.0
	c.radial_segments = segs
	c.rings = 1
	return c


static func _shift(m: PrimitiveMesh, offset: Vector3, basis: Basis = Basis()) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(m, 0, Transform3D(basis, offset))
	return st.commit()


## A semicircular band: outer radius 0.5, inner 0.36, 1 m deep (z -0.5..0.5), feet at y = 0.
static func _arch() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segs := 12
	var ro := 0.5
	var ri := 0.36
	for i in segs:
		var a0 := PI * i / segs
		var a1 := PI * (i + 1) / segs
		var o0 := Vector3(cos(a0) * ro, sin(a0) * ro, 0)
		var o1 := Vector3(cos(a1) * ro, sin(a1) * ro, 0)
		var i0 := Vector3(cos(a0) * ri, sin(a0) * ri, 0)
		var i1 := Vector3(cos(a1) * ri, sin(a1) * ri, 0)
		var f := Vector3(0, 0, 0.5)
		var b := Vector3(0, 0, -0.5)
		_quad(st, o0 + f, o1 + f, i1 + f, i0 + f)
		_quad(st, o1 + b, o0 + b, i0 + b, i1 + b)
		_quad(st, o0 + b, o1 + b, o1 + f, o0 + f)
		_quad(st, i1 + b, i0 + b, i0 + f, i1 + f)
	st.generate_normals()
	return st.commit()


static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	for v: Vector3 in [a, b, c, a, c, d]:
		st.set_uv(Vector2(v.x + v.z, v.y))
		st.add_vertex(v)


## A boat hull: 1 m long (bow at z = -0.5), 0.32 wide, keel at y = 0, deck at y = 0.28.
static func _hull() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rows := 9
	var prof: Array[PackedVector3Array] = []
	for i in rows:
		var t := float(i) / (rows - 1)
		var z := -0.5 + t
		var w := 0.16 * sin(PI * clampf(t * 0.92 + 0.08, 0.0, 1.0)) ** 0.7
		if t > 0.85:
			w *= 0.85
		var keel := 0.0 + 0.06 * pow(absf(t - 0.5) * 2.0, 3.0)
		var deck := 0.28 + 0.06 * pow(absf(t - 0.45) * 2.0, 2.0)
		prof.append(PackedVector3Array([Vector3(-w, deck, z), Vector3(-w * 0.8, deck * 0.45, z), Vector3(0, keel, z), Vector3(w * 0.8, deck * 0.45, z), Vector3(w, deck, z)]))
	for i in rows - 1:
		var a := prof[i]
		var b := prof[i + 1]
		for k in 4:
			_quad(st, a[k], a[k + 1], b[k + 1], b[k])
		# deck
		_quad(st, a[4], a[0], b[0], b[4])
	st.generate_normals()
	return st.commit()


## A sail: 1 x 1 m, hanging from y = 1 to y = 0, bellied toward -z.
static func _sail() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 6
	for j in n:
		for i in n:
			var p: Array[Vector3] = []
			for c: Vector2i in [Vector2i(i, j), Vector2i(i + 1, j), Vector2i(i + 1, j + 1), Vector2i(i, j + 1)]:
				var u := float(c.x) / n
				var v := float(c.y) / n
				var belly := sin(u * PI) * sin(v * PI * 0.9 + 0.1) * 0.18
				p.append(Vector3(u - 0.5, 1.0 - v, -belly))
			_quad(st, p[0], p[1], p[2], p[3])
	st.generate_normals()
	return st.commit()


## A waterfall sheet: 1 m wide, from y = 0 to y = 1, the top lip leaning out toward -z. UV.y = 0 at the top.
static func _ribbon() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rows := 10
	for j in rows:
		var v0 := float(j) / rows
		var v1 := float(j + 1) / rows
		var y0 := 1.0 - v0
		var y1 := 1.0 - v1
		var z0 := -0.12 * pow(1.0 - v0, 3.0)
		var z1 := -0.12 * pow(1.0 - v1, 3.0)
		for q: Array in [[Vector3(-0.5, y0, z0), Vector2(0, v0)], [Vector3(0.5, y0, z0), Vector2(1, v0)], [Vector3(0.5, y1, z1), Vector2(1, v1)],
				[Vector3(-0.5, y0, z0), Vector2(0, v0)], [Vector3(0.5, y1, z1), Vector2(1, v1)], [Vector3(-0.5, y1, z1), Vector2(0, v1)]]:
			st.set_uv(q[1] as Vector2)
			st.set_normal(Vector3(0, 0.2, -1).normalized())
			st.add_vertex(q[0] as Vector3)
	return st.commit()
