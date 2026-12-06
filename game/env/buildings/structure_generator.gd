class_name StructureGenerator
extends RefCounted
## Everything architectural that is not a house or a tower: palisades and their gates, the goblin
## stronghold gate, stone and timber bridges, docks, wells, fences, dry-stone walls, ruins (ruined walls,
## pillars, broken columns, arches), fountains, stairs and scaffolding. Recipe "type" picks the builder.
## Origin: middle of the footprint on the ground (y = 0); "length" runs along x unless a builder says.

const TRIM := "cut_stone"


static func build(r: Dictionary, seed_value: int) -> BuildingParts:
	var p := BuildingParts.new(seed_value)
	var w := r.get("weather", -1.0) as float
	p.weather = w if w >= 0.0 else p.rng.randf_range(0.35, 0.85)
	match String(r.get("type", "")):
		"palisade":
			var run := float(r.get("length", 3.05))
			var top := float(r.get("h_max", 3.1)) + 0.5
			_palisade(p, r, run, Transform3D.IDENTITY, bool(r.get("crude", false)))
			p.meta = {"far_mat": "bark"}
			_set_box(p, Vector3(-run * 0.5, 0, -0.3), Vector3(run * 0.5, top, 0.3), top)
		"gate":
			_gate(p, r)
		"stronghold_gate":
			_stronghold_gate(p, r)
		"bridge_stone":
			_bridge_stone(p, r)
		"bridge_timber":
			_bridge_timber(p, r)
		"dock":
			_dock(p, r)
		"well":
			_well(p, r)
		"fence":
			_fence(p, r)
		"wall_dry":
			_wall_dry(p, r)
		"ruin_wall":
			_ruin_wall(p, r)
		"pillar":
			_pillar(p, r, false)
		"broken_column":
			_pillar(p, r, true)
		"arch":
			_arch(p, r)
		"fountain":
			_fountain(p, r)
		"stairs_up":
			_stairs_up(p, r)
		"stairs_down":
			_stairs_down(p, r)
		"spiral_stairs":
			_spiral(p, r)
		"scaffolding":
			_scaffolding(p, r)
		_:
			push_warning("StructureGenerator: unknown type %s" % String(r.get("type", "")))
	if p.far.is_empty():
		_auto_far(p)
	return p


## A cheap far stand-in when a builder gave none: the solid box in the main material.
static func _auto_far(p: BuildingParts) -> void:
	if p.solid.size.length() < 0.01:
		return
	var key := String(p.meta.get("far_mat", "stone"))
	var lo := p.solid.position
	var hi := p.solid.end
	p.far.box_mm(key, lo, hi, PackedStringArray(["-y"]))


static func _set_box(p: BuildingParts, lo: Vector3, hi: Vector3, h: float) -> void:
	p.solid = AABB(lo, hi - lo)
	p.footprint = Vector2(hi.x - lo.x, hi.z - lo.z)
	p.height = h


# --- palisades and gates -------------------------------------------------------------------------------------

static func _palisade(p: BuildingParts, r: Dictionary, length: float, xf: Transform3D, crude: bool) -> void:
	var bark := p.tinted(String(r.get("log_mat", "bark")))
	var alt := p.tinted("bark_grey")
	var fresh := p.tinted("timber_new")
	var tim := p.tinted("timber")
	var patched := bool(r.get("patched", false))
	var hmin := float(r.get("h_min", 2.5))
	var hmax := float(r.get("h_max", 3.1))
	var x := -length * 0.5
	var count := 0
	while x < length * 0.5 - 0.05:
		var rad := p.rng.randf_range(0.13, 0.19)
		var cx := x + rad
		if cx > length * 0.5 - 0.06:
			break
		var hh := p.rng.randf_range(hmin, hmax)
		var lean := Vector3(p.rng.randf_range(-0.05, 0.05), 0, p.rng.randf_range(-0.04, 0.04))
		if crude:
			lean *= 3.0
			hh *= p.rng.randf_range(0.85, 1.15)
		var z := p.rng.randf_range(-0.03, 0.03)
		var key := bark
		if patched and p.rng.randf() < 0.22:
			key = fresh if p.rng.randf() < 0.5 else alt
		elif p.rng.randf() < 0.25:
			key = alt
		var a := xf * Vector3(cx, -0.02, z)
		var b := xf * (Vector3(cx, hh, z) + lean)
		p.body.cyl(key, a, b, rad, rad * 0.92, 8, false, false, 0.05)
		var tip := xf * (Vector3(cx, hh + p.rng.randf_range(0.3, 0.5), z) + lean * 1.15)
		p.body.cyl(fresh if key == fresh else tim, b, tip, rad * 0.92, 0.0, 8, false, false)
		x = cx + rad + p.rng.randf_range(0.0, 0.03 if not crude else 0.09)
		count += 1
	for ry: float in [0.75, 2.0]:
		p.body.box(tim, Transform3D(xf.basis, xf * Vector3(0, ry, 0.24)), Vector3(length, 0.14, 0.1))
	if patched:
		for i in p.rng.randi_range(1, 2):
			var px := p.rng.randf_range(-length * 0.3, length * 0.3)
			var py := p.rng.randf_range(0.6, 1.8)
			var rot := Basis(Vector3.BACK, p.rng.randf_range(-0.25, 0.25))
			p.body.box(p.tinted("planks"), Transform3D(xf.basis * rot, xf * Vector3(px, py, -0.22)), Vector3(p.rng.randf_range(0.9, 1.4), 0.22, 0.05))
	if crude:
		for i in 2:
			var px := p.rng.randf_range(-length * 0.4, length * 0.4)
			p.detail.cyl("cloth#0", xf * Vector3(px, 1.6, -0.2), xf * Vector3(px + 0.02, 0.9, -0.22), 0.02, 0.02, 4, false, false)
	var _unused := count


static func _gate(p: BuildingParts, r: Dictionary) -> void:
	var G := float(r.get("opening", 6.1))
	var wing := float(r.get("wing", 0.0))
	var bark := p.tinted("bark")
	var tim := p.tinted("timber")
	var gh := float(r.get("gate_h", 3.3))
	var post_h := gh + 1.3
	for sx: float in [-1.0, 1.0]:
		var x := sx * (G * 0.5 + 0.3)
		p.body.cyl(bark, Vector3(x, -0.02, 0), Vector3(x, post_h, 0), 0.32, 0.3, 10, false, false, 0.04)
		p.body.cyl(tim, Vector3(x, post_h, 0), Vector3(x, post_h + 0.55, 0), 0.3, 0.0, 10, false, false)
		if wing > 0.1:
			_palisade(p, r, wing, Transform3D(Basis.IDENTITY, Vector3(sx * (G * 0.5 + 0.62 + wing * 0.5), 0, 0)), false)
	p.body.cyl(bark, Vector3(-G * 0.5 - 0.7, gh + 0.55, 0.0), Vector3(G * 0.5 + 0.7, gh + 0.55, 0.0), 0.24, 0.22, 9, true, true, 0.03)
	# A small shingled roof over the gateway.
	var roof := p.tinted(String(r.get("roof_mat", "shingle")))
	var ry := gh + 0.8
	var rx := G * 0.5 + 0.95
	var planes: Array[PackedVector3Array] = [
		PackedVector3Array([Vector3(-rx, ry, 1.0), Vector3(rx, ry, 1.0), Vector3(rx, ry + 0.75, 0), Vector3(-rx, ry + 0.75, 0)]),
		PackedVector3Array([Vector3(rx, ry, -1.0), Vector3(-rx, ry, -1.0), Vector3(-rx, ry + 0.75, 0), Vector3(rx, ry + 0.75, 0)]),
	]
	TowerGenerator._roof_planes(p, planes, roof, 0.1)
	for sx: float in [-1.0, 1.0]:
		p.body.poly(tim, PackedVector3Array([Vector3(sx * (rx - 0.15), ry, sx), Vector3(sx * (rx - 0.15), ry, -sx), Vector3(sx * (rx - 0.15), ry + 0.72, 0)]))
		p.body.beam(tim, Vector3(sx * (G * 0.5 + 0.3), gh + 0.7, 0), Vector3(sx * (G * 0.5 + 0.3), ry + 0.05, 0.0), 0.12, 0.12)
	# Two leaves of logs on Z braces, hinged at the posts.
	var lw := G * 0.5 - 0.06
	for li in 2:
		var leaf := BuildingMesh.new(p.rng.randi())
		var sx := 1.0 if li == 0 else -1.0
		var n := int(lw / 0.24)
		for i in n:
			var x := sx * (0.12 + float(i) * lw / float(n))
			var top := gh - 0.1 + p.rng.randf_range(-0.12, 0.08)
			leaf.cyl(bark, Vector3(x, 0.06, 0), Vector3(x, top, 0), 0.11, 0.1, 7, false, false)
			leaf.cyl(tim, Vector3(x, top, 0), Vector3(x, top + 0.25, 0), 0.1, 0.0, 7, false, false)
		for yy: float in [0.6, gh - 0.7]:
			leaf.box(tim, Transform3D(Basis.IDENTITY, Vector3(sx * lw * 0.5, yy, -0.16)), Vector3(lw, 0.18, 0.08))
		leaf.beam(tim, Vector3(sx * 0.2, 0.7, -0.16), Vector3(sx * (lw - 0.2), gh - 0.8, -0.16), 0.16, 0.08, Vector3.BACK)
		leaf.box("iron", Transform3D(Basis.IDENTITY, Vector3(sx * lw * 0.3, gh * 0.5, 0.13)), Vector3(lw * 0.5, 0.08, 0.03))
		var hinge_x := -G * 0.5 + 0.02 if li == 0 else G * 0.5 - 0.02
		p.doors.append({"mesh": leaf, "hinge": Transform3D(Basis.IDENTITY, Vector3(hinge_x, 0, 0)),
			"open": float(r.get("open", 0.0)), "swing": 95.0, "sign": 1.0 if li == 0 else -1.0, "id": "gate", "side": "s", "center": Vector3.ZERO, "width": G})
	p.anchors.append({"id": "gate", "side": "s", "at": Vector3(0, 0, 1.2), "width": G, "facing": Vector3.BACK})
	var half := G * 0.5 + 0.7 + wing
	_set_box(p, Vector3(-half, 0, -0.4), Vector3(half, post_h + 0.55, 0.4), post_h + 0.55)
	p.occluder = AABB()
	p.meta = {"far_mat": "bark"}


static func _stronghold_gate(p: BuildingParts, r: Dictionary) -> void:
	var G := float(r.get("opening", 3.05))
	var wing := float(r.get("wing", 3.5))
	var bark := p.tinted("bark_grey")
	var tim := p.tinted("timber")
	var hide := "cloth#0"
	for sx: float in [-1.0, 1.0]:
		var x := sx * (G * 0.5 + 0.28)
		p.body.cyl(bark, Vector3(x, -0.02, 0), Vector3(x + sx * 0.12, 4.6, 0.05), 0.28, 0.24, 9, false, false, 0.08)
		p.body.cyl(tim, Vector3(x + sx * 0.12, 4.6, 0.05), Vector3(x + sx * 0.14, 5.1, 0.06), 0.24, 0.0, 9, false, false)
		if wing > 0.1:
			_palisade(p, {"log_mat": "bark_grey", "h_min": 2.4, "h_max": 3.6}, wing, Transform3D(Basis.IDENTITY, Vector3(sx * (G * 0.5 + 0.55 + wing * 0.5), 0, 0)), true)
		# A skull on a spike either side of the gate.
		var top := Vector3(x + sx * 0.14, 5.1, 0.06)
		_skull(p, top + Vector3(0, 0.12, 0.0))
		# Stakes angled out in front of the wall.
		for i in 3:
			var sxp := sx * (G * 0.5 + 1.0 + float(i) * 1.05)
			p.body.cyl(tim, Vector3(sxp, 0.03, 0.5), Vector3(sxp + p.rng.randf_range(-0.1, 0.1), 1.25, 1.35), 0.08, 0.0, 6, false, false)
	# A rickety fighting platform over the gate, with a hide awning.
	var py := 3.4
	p.body.box_mm(p.tinted("deck"), Vector3(-G * 0.5 - 0.9, py, -1.2), Vector3(G * 0.5 + 0.9, py + 0.1, 0.25))
	for sx: float in [-1.0, 1.0]:
		for z: float in [-1.1]:
			p.body.cyl(tim, Vector3(sx * (G * 0.5 + 0.8), -0.02, z), Vector3(sx * (G * 0.5 + 0.8), py + 1.9, z), 0.09, 0.08, 6, false, true)
		p.body.beam(tim, Vector3(sx * (G * 0.5 + 0.8), 0.4, -1.1), Vector3(sx * (G * 0.5 + 0.1), py - 0.1, -1.1), 0.08, 0.08)
	p.body.box(tim, Transform3D(Basis(Vector3.BACK, 0.04), Vector3(0, py + 0.75, 0.2)), Vector3(G + 1.8, 0.1, 0.1))
	p.body.poly(hide, PackedVector3Array([Vector3(-G * 0.5 - 0.9, py + 1.95, -1.2), Vector3(G * 0.5 + 0.9, py + 1.95, -1.2), Vector3(G * 0.5 + 0.9, py + 1.65, 0.35), Vector3(-G * 0.5 - 0.9, py + 1.6, 0.35)]))
	p.body.poly(hide, PackedVector3Array([Vector3(-G * 0.5 - 0.9, py + 1.6, 0.35), Vector3(G * 0.5 + 0.9, py + 1.65, 0.35), Vector3(G * 0.5 + 0.9, py + 1.95, -1.2), Vector3(-G * 0.5 - 0.9, py + 1.95, -1.2)]))
	# Bones hung from the platform edge.
	for i in 5:
		var bx := -G * 0.5 + G * float(i) / 4.0
		var ln := p.rng.randf_range(0.5, 1.1)
		p.detail.cyl("cloth#0", Vector3(bx, py, 0.27), Vector3(bx, py - ln, 0.27), 0.01, 0.01, 3, false, false)
		p.detail.cyl("skull", Vector3(bx - 0.08, py - ln, 0.27), Vector3(bx + 0.08, py - ln - 0.05, 0.27), 0.025, 0.02, 5, true, true)
	_skull(p, Vector3(0, py + 0.95, 0.28))
	# Gate leaves: lashed crooked logs.
	var lw := G * 0.5 - 0.04
	for li in 2:
		var leaf := BuildingMesh.new(p.rng.randi())
		var sx := 1.0 if li == 0 else -1.0
		var n := int(lw / 0.22)
		for i in n:
			var x := sx * (0.11 + float(i) * lw / float(n))
			var top := 2.9 + p.rng.randf_range(-0.25, 0.2)
			leaf.cyl(bark, Vector3(x, 0.05, 0), Vector3(x + p.rng.randf_range(-0.05, 0.05), top, 0), 0.1, 0.09, 6, false, false, 0.08)
			leaf.cyl(tim, Vector3(x, top, 0), Vector3(x, top + 0.3, 0), 0.09, 0.0, 6, false, false)
		for yy: float in [0.5, 2.3]:
			leaf.beam(tim, Vector3(sx * 0.05, yy, -0.15), Vector3(sx * lw, yy + p.rng.randf_range(-0.12, 0.12), -0.15), 0.14, 0.08, Vector3.BACK)
		leaf.beam(tim, Vector3(sx * 0.15, 0.6, -0.15), Vector3(sx * (lw - 0.15), 2.2, -0.15), 0.12, 0.07, Vector3.BACK)
		p.doors.append({"mesh": leaf, "hinge": Transform3D(Basis.IDENTITY, Vector3(-G * 0.5 + 0.02 if li == 0 else G * 0.5 - 0.02, 0, 0)),
			"open": float(r.get("open", 0.0)), "swing": 100.0, "sign": 1.0 if li == 0 else -1.0, "id": "gate", "side": "s", "center": Vector3.ZERO, "width": G})
	p.anchors.append({"id": "gate", "side": "s", "at": Vector3(0, 0, 1.4), "width": G, "facing": Vector3.BACK})
	var half := G * 0.5 + 0.6 + wing
	_set_box(p, Vector3(-half, 0, -1.3), Vector3(half, 5.3, 1.4), 5.6)
	p.meta = {"far_mat": "bark_grey"}


static func _skull(p: BuildingParts, at: Vector3) -> void:
	p.detail.cyl("skull", at + Vector3(0, -0.05, 0), at + Vector3(0, 0.12, 0), 0.11, 0.08, 8, true, true)
	p.detail.box("skull", Transform3D(Basis.IDENTITY, at + Vector3(0, -0.09, 0.03)), Vector3(0.13, 0.06, 0.12))
	p.detail.box("dark", Transform3D(Basis.IDENTITY, at + Vector3(-0.04, 0.03, 0.1)), Vector3(0.05, 0.04, 0.02))
	p.detail.box("dark", Transform3D(Basis.IDENTITY, at + Vector3(0.04, 0.03, 0.1)), Vector3(0.05, 0.04, 0.02))


# --- bridges and docks -------------------------------------------------------------------------------------------

static func _bridge_stone(p: BuildingParts, r: Dictionary) -> void:
	var Wb := float(r.get("width", 6.1))
	var Lb := float(r.get("length", 10.7))
	var span := float(r.get("span", 7.6))
	var deck_y := float(r.get("deck_y", 0.03))
	var bed := float(r.get("bed_y", -1.7))
	var face := p.tinted(String(r.get("face_mat", "ashlar_moss")))
	var trim := p.tinted(TRIM)
	var flag := p.tinted(String(r.get("deck_mat", "cobble")))
	var a := span * 0.5
	var ys := bed + 0.25
	var yc := deck_y - 0.62
	var rise := yc - ys
	var R := (a * a + rise * rise) / (2.0 * rise)
	var cy := yc - R
	var ring := 0.5
	var half_ang := asin(clampf(a / R, -1.0, 1.0))
	var n := 15
	var hw := Wb * 0.5
	# Voussoirs, each a full-width block.
	for i in n:
		var t0 := -half_ang + 2.0 * half_ang * float(i) / float(n)
		var t1 := -half_ang + 2.0 * half_ang * float(i + 1) / float(n)
		var inner0 := Vector3(0, cy + R * cos(t0), R * sin(t0))
		var inner1 := Vector3(0, cy + R * cos(t1), R * sin(t1))
		var outer0 := Vector3(0, cy + (R + ring) * cos(t0), (R + ring) * sin(t0))
		var outer1 := Vector3(0, cy + (R + ring) * cos(t1), (R + ring) * sin(t1))
		var pts := PackedVector3Array([inner0 + Vector3(hw, 0, 0), inner1 + Vector3(hw, 0, 0), outer1 + Vector3(hw, 0, 0), outer0 + Vector3(hw, 0, 0)])
		# Counter-clockwise from +x: z decreasing to the right; check orientation and flip if needed.
		var nrm := (pts[1] - pts[0]).cross(pts[3] - pts[0])
		if nrm.x < 0.0:
			pts = PackedVector3Array([pts[1], pts[0], pts[3], pts[2]])
		p.body.slab(trim, pts, Wb)
	# Spandrels and abutments, both faces, in vertical strips from the extrados (or the bed) up to the deck.
	var strips := 24
	for sx: float in [-1.0, 1.0]:
		var x := sx * hw
		for j in strips:
			var z0 := -Lb * 0.5 + Lb * float(j) / float(strips)
			var z1 := -Lb * 0.5 + Lb * float(j + 1) / float(strips)
			var b0 := _extrados(z0, a, R, cy, ring, bed)
			var b1 := _extrados(z1, a, R, cy, ring, bed)
			var top := deck_y - 0.02
			if b0 >= top - 0.02 and b1 >= top - 0.02:
				continue
			if sx > 0.0:
				p.body.quad(face, Vector3(x, b1, z1), Vector3(x, b0, z0), Vector3(x, top, z0), Vector3(x, top, z1))
			else:
				p.body.quad(face, Vector3(x, b0, z0), Vector3(x, b1, z1), Vector3(x, top, z1), Vector3(x, top, z0))
	# Abutment wing faces at the bank ends (seen from the water).
	for sz: float in [-1.0, 1.0]:
		var z := sz * (a + 0.45)
		var lo := bed
		if sz > 0.0:
			p.body.quad(face, Vector3(hw, lo, z), Vector3(-hw, lo, z), Vector3(-hw, deck_y, z), Vector3(hw, deck_y, z))
		else:
			p.body.quad(face, Vector3(-hw, lo, z), Vector3(hw, lo, z), Vector3(hw, deck_y, z), Vector3(-hw, deck_y, z))
	# Deck, parapets with copings, end piers.
	p.body.box_mm(flag, Vector3(-hw + 0.02, deck_y - 0.25, -Lb * 0.5), Vector3(hw - 0.02, deck_y, Lb * 0.5), PackedStringArray(["-y"]))
	for sx: float in [-1.0, 1.0]:
		var x0 := sx * (hw - 0.2)
		p.body.box(face, Transform3D(Basis.IDENTITY, Vector3(x0, deck_y + 0.4, 0)), Vector3(0.4, 0.8, Lb - 0.9))
		p.body.box(trim, Transform3D(Basis.IDENTITY, Vector3(x0, deck_y + 0.86, 0)), Vector3(0.5, 0.12, Lb - 0.9))
		for sz: float in [-1.0, 1.0]:
			var z := sz * (Lb * 0.5 - 0.3)
			p.body.box(trim, Transform3D(Basis.IDENTITY, Vector3(x0, deck_y + 0.55, z)), Vector3(0.6, 1.1, 0.6))
			p.body.box(trim, Transform3D(Basis.IDENTITY, Vector3(x0, deck_y + 1.16, z)), Vector3(0.7, 0.12, 0.7))
	p.meta = {"far_mat": "ashlar_moss", "deck_y": deck_y, "walk_width": Wb - 0.8, "supported_by": "banks"}
	_set_box(p, Vector3(-hw, deck_y - 0.3, -Lb * 0.5), Vector3(hw, deck_y + 1.25, Lb * 0.5), deck_y + 1.25)
	p.far.box_mm("ashlar_moss", Vector3(-hw, deck_y - 0.4, -Lb * 0.5), Vector3(hw, deck_y + 0.9, Lb * 0.5), PackedStringArray(["-y"]))


static func _extrados(z: float, a: float, R: float, cy: float, ring: float, bed: float) -> float:
	var ro := R + ring
	if absf(z) >= a + 0.45:
		return bed
	if absf(z) >= ro:
		return bed
	var y := cy + sqrt(maxf(0.0, ro * ro - z * z))
	return maxf(bed, y)


static func _bridge_timber(p: BuildingParts, r: Dictionary) -> void:
	var Wb := float(r.get("width", 3.6))
	var Lb := float(r.get("length", 10.0))
	var deck_y := float(r.get("deck_y", 0.03))
	var bed := float(r.get("bed_y", -1.6))
	var posts := p.tinted("bark_grey")
	var tim := p.tinted("timber")
	var deck := p.tinted("deck")
	var hw := Wb * 0.5
	var bents := maxi(2, int(Lb / 3.0) + 1)
	for i in bents:
		var z := -Lb * 0.5 + 0.4 + (Lb - 0.8) * float(i) / float(bents - 1)
		for sx: float in [-1.0, 1.0]:
			p.body.cyl(posts, Vector3(sx * (hw - 0.15), bed, z), Vector3(sx * (hw - 0.15), deck_y + 1.0, z), 0.15, 0.14, 8, false, true, 0.03)
		p.body.box(tim, Transform3D(Basis.IDENTITY, Vector3(0, deck_y - 0.3, z)), Vector3(Wb + 0.2, 0.22, 0.24))
		if i < bents - 1:
			p.body.beam(tim, Vector3(-hw + 0.15, bed + 0.3, z), Vector3(hw - 0.15, deck_y - 0.45, z), 0.1, 0.1)
	for sx: float in [-0.6, 0.0, 0.6]:
		p.body.box(tim, Transform3D(Basis.IDENTITY, Vector3(sx * hw, deck_y - 0.12, 0)), Vector3(0.18, 0.2, Lb))
	p.body.box(deck, Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(0, deck_y - 0.03, 0)), Vector3(Lb, 0.06, Wb))
	for sx: float in [-1.0, 1.0]:
		p.body.box(tim, Transform3D(Basis.IDENTITY, Vector3(sx * (hw - 0.15), deck_y + 0.95, 0)), Vector3(0.12, 0.12, Lb))
	p.meta = {"far_mat": "deck", "deck_y": deck_y, "walk_width": Wb - 0.4, "supported_by": "banks"}
	_set_box(p, Vector3(-hw, deck_y - 0.3, -Lb * 0.5), Vector3(hw, deck_y + 1.05, Lb * 0.5), deck_y + 1.05)


static func _dock(p: BuildingParts, r: Dictionary) -> void:
	var Wd := float(r.get("width", 3.0))
	var Ld := float(r.get("length", 9.0))
	var deck_y := float(r.get("deck_y", 0.06))
	var bed := float(r.get("bed_y", -1.6))
	var posts := p.tinted("bark_grey")
	var tim := p.tinted("timber")
	var deck := p.tinted("deck")
	var hw := Wd * 0.5
	var n := maxi(2, int(Ld / 2.2) + 1)
	for i in n:
		var z := -Ld * 0.5 + 0.2 + (Ld - 0.4) * float(i) / float(n - 1)
		for sx: float in [-1.0, 1.0]:
			var top := deck_y + (0.55 if i == n - 1 or i == 0 else -0.05)
			p.body.cyl(posts, Vector3(sx * (hw - 0.12), bed, z), Vector3(sx * (hw - 0.12), top, z), 0.13, 0.12, 8, false, true, 0.04)
		p.body.box(tim, Transform3D(Basis.IDENTITY, Vector3(0, deck_y - 0.2, z)), Vector3(Wd, 0.16, 0.18))
	for sx: float in [-1.0, 1.0]:
		p.body.box(tim, Transform3D(Basis.IDENTITY, Vector3(sx * (hw - 0.3), deck_y - 0.09, 0)), Vector3(0.14, 0.14, Ld))
	# Planks across the walkway, each its own piece so they vary.
	var z := -Ld * 0.5
	while z < Ld * 0.5 - 0.05:
		var pw := p.rng.randf_range(0.22, 0.3)
		var z1 := minf(Ld * 0.5, z + pw)
		p.body.box(deck, Transform3D(Basis(Vector3.UP, PI * 0.5) * Basis(Vector3.RIGHT, p.rng.randf_range(-0.01, 0.01)), Vector3(p.rng.randf_range(-0.03, 0.03), deck_y - 0.025, (z + z1) * 0.5)), Vector3(z1 - z - 0.015, 0.05, Wd + p.rng.randf_range(-0.05, 0.1)))
		z = z1
	# A ladder down to the water at the far end.
	var lz := Ld * 0.5 + 0.05
	for sx: float in [-0.25, 0.25]:
		p.body.box(tim, Transform3D(Basis.IDENTITY, Vector3(sx, (deck_y + 0.6 + bed) * 0.5, lz)), Vector3(0.06, deck_y + 0.6 - bed, 0.06))
	var rungs := int((deck_y - bed) / 0.3)
	for i in rungs:
		p.detail.box(tim, Transform3D(Basis.IDENTITY, Vector3(0, bed + 0.2 + float(i) * 0.3, lz)), Vector3(0.5, 0.04, 0.05))
	p.meta = {"far_mat": "deck", "deck_y": deck_y, "supported_by": "posts in the river bed"}
	_set_box(p, Vector3(-hw, deck_y - 0.25, -Ld * 0.5), Vector3(hw, deck_y + 0.6, Ld * 0.5 + 0.1), deck_y + 0.6)


# --- village pieces -----------------------------------------------------------------------------------------------

static func _well(p: BuildingParts, r: Dictionary) -> void:
	var ro := float(r.get("radius", 0.78))
	var ri := ro - 0.24
	var h := 0.82
	var stone := p.tinted(String(r.get("stone_mat", "stone_layer")))
	var trim := p.tinted(TRIM)
	var tim := p.tinted("timber")
	var seg := 14
	for i in seg:
		var a0 := TAU * float(i) / float(seg)
		var a1 := TAU * float(i + 1) / float(seg)
		var am := (a0 + a1) * 0.5
		var mid := (ro + ri) * 0.5
		var ln := 2.0 * ro * sin(PI / float(seg)) + 0.02
		var xf := Transform3D(Basis(Vector3.UP, -am + PI * 0.5), Vector3(cos(am) * mid, h * 0.5, sin(am) * mid))
		p.body.box(stone, xf, Vector3(ln, h, ro - ri))
		var cxf := Transform3D(Basis(Vector3.UP, -am + PI * 0.5), Vector3(cos(am) * mid, h + 0.06, sin(am) * mid))
		p.body.box(trim, cxf, Vector3(ln + 0.02, 0.12, ro - ri + 0.08))
	p.body.cyl("glass", Vector3(0, 0.05, 0), Vector3(0, 0.06, 0), ri, ri, seg, false, true)
	p.body.cyl("dark", Vector3(0, 0.06, 0), Vector3(0, h, 0), ri - 0.005, ri - 0.005, seg, false, false)
	var looted := String(r.get("state", "intact")) == "looted"
	var post_h := 2.3
	for sx: float in [-1.0, 1.0]:
		p.body.box(tim, Transform3D(Basis.IDENTITY, Vector3(sx * (ro - 0.05), post_h * 0.5, 0)), Vector3(0.16, post_h, 0.16))
	p.body.cyl(tim, Vector3(-ro - 0.05, 1.62, 0), Vector3(ro + 0.05, 1.62, 0), 0.08, 0.08, 10, true, true)
	p.detail.box("iron", Transform3D(Basis.IDENTITY, Vector3(ro + 0.12, 1.62, 0)), Vector3(0.04, 0.04, 0.04))
	p.detail.box("iron", Transform3D(Basis.IDENTITY, Vector3(ro + 0.16, 1.5, 0)), Vector3(0.03, 0.26, 0.03))
	var rope_len := 0.35 if looted else 0.85
	p.detail.cyl("cloth#0", Vector3(0, 1.58, 0), Vector3(0, 1.58 - rope_len, 0), 0.012, 0.012, 4, false, false)
	if not looted:
		p.detail.cyl(p.tinted("planks"), Vector3(0, 1.58 - rope_len - 0.32, 0), Vector3(0, 1.58 - rope_len, 0), 0.15, 0.17, 10, true, false)
		p.detail.cyl("iron", Vector3(0, 1.58 - rope_len - 0.06, 0), Vector3(0, 1.58 - rope_len - 0.03, 0), 0.172, 0.172, 10, false, false)
	var roof := p.tinted(String(r.get("roof_mat", "shingle")))
	var ry := post_h - 0.1
	var e := ro + 0.35
	var planes: Array[PackedVector3Array] = [
		PackedVector3Array([Vector3(-e, ry, 0.85), Vector3(e, ry, 0.85), Vector3(e, ry + 0.7, 0), Vector3(-e, ry + 0.7, 0)]),
		PackedVector3Array([Vector3(e, ry, -0.85), Vector3(-e, ry, -0.85), Vector3(-e, ry + 0.7, 0), Vector3(e, ry + 0.7, 0)]),
	]
	TowerGenerator._roof_planes(p, planes, roof, 0.08)
	for sx: float in [-1.0, 1.0]:
		p.body.poly(tim, PackedVector3Array([Vector3(sx * (ro - 0.05), ry, sx * 0.75), Vector3(sx * (ro - 0.05), ry, -sx * 0.75), Vector3(sx * (ro - 0.05), ry + 0.62, 0)]))
	p.body.beam(roof, Vector3(-e, ry + 0.75, 0), Vector3(e, ry + 0.75, 0), 0.14, 0.14, Vector3(0, 1, 1).normalized())
	p.meta = {"far_mat": "stone_layer"}
	_set_box(p, Vector3(-ro, 0, -ro), Vector3(ro, h, ro), ry + 0.8)
	p.far.cyl(stone, Vector3(0, 0, 0), Vector3(0, h, 0), ro, ro, 8, false, true)


static func _fence(p: BuildingParts, r: Dictionary) -> void:
	var L := float(r.get("length", 3.05))
	var style := String(r.get("style", "rail"))
	var tim := p.tinted("timber")
	var posts := maxi(2, int(L / 1.5) + 1)
	var hh := 1.05 if style != "wattle" else 1.0
	for i in posts:
		var x := -L * 0.5 + 0.06 + (L - 0.12) * float(i) / float(posts - 1)
		var lean := Vector3(p.rng.randf_range(-0.03, 0.03), 0, p.rng.randf_range(-0.03, 0.03))
		p.body.box(tim, Transform3D(Basis.IDENTITY, Vector3(x, hh * 0.5, 0) + lean * 0.5), Vector3(0.11, hh, 0.11))
		p.body.cyl(tim, Vector3(x, hh, 0) + lean, Vector3(x, hh + 0.08, 0) + lean, 0.06, 0.0, 4, false, false)
	match style:
		"wattle":
			var rows := 9
			for k in rows:
				var y := 0.12 + (hh - 0.2) * float(k) / float(rows - 1)
				var z := 0.03 if k % 2 == 0 else -0.03
				p.body.cyl(p.tinted("bark_grey"), Vector3(-L * 0.5 + 0.05, y, z), Vector3(L * 0.5 - 0.05, y + p.rng.randf_range(-0.02, 0.02), -z), 0.035, 0.03, 5, true, true)
		"picket":
			p.body.box(tim, Transform3D(Basis.IDENTITY, Vector3(0, 0.3, 0.07)), Vector3(L, 0.08, 0.04))
			p.body.box(tim, Transform3D(Basis.IDENTITY, Vector3(0, 0.75, 0.07)), Vector3(L, 0.08, 0.04))
			var x := -L * 0.5 + 0.08
			while x < L * 0.5 - 0.05:
				var top := 0.95 + p.rng.randf_range(-0.04, 0.04)
				p.body.box(p.tinted("planks_grey"), Transform3D(Basis.IDENTITY, Vector3(x, top * 0.5, 0.1)), Vector3(0.09, top, 0.025))
				x += 0.14
		_:
			for y: float in [0.45, 0.85]:
				var sag := p.rng.randf_range(-0.03, 0.0)
				p.body.beam(tim, Vector3(-L * 0.5, y, 0.07), Vector3(L * 0.5, y + sag, 0.07), 0.1, 0.05, Vector3.BACK)
	p.meta = {"far_mat": "timber"}
	_set_box(p, Vector3(-L * 0.5, 0, -0.1), Vector3(L * 0.5, hh, 0.1), hh + 0.08)


static func _wall_dry(p: BuildingParts, r: Dictionary) -> void:
	var L := float(r.get("length", 3.05))
	var hh := float(r.get("height", 1.0))
	var st := p.tinted(String(r.get("stone_mat", "stone_layer")))
	p.body.box(st, Transform3D(Basis.IDENTITY, Vector3(0, hh * 0.5, 0)), Vector3(L, hh, 0.62))
	var x := -L * 0.5
	while x < L * 0.5 - 0.05:
		var w := p.rng.randf_range(0.14, 0.24)
		var c := x + w * 0.5
		var tilt := Basis(Vector3.BACK, p.rng.randf_range(-0.2, 0.2))
		p.body.box(st, Transform3D(tilt, Vector3(c, hh + 0.13, p.rng.randf_range(-0.02, 0.02))), Vector3(w, 0.3, 0.5 + p.rng.randf_range(-0.05, 0.05)))
		x += w + 0.01
	p.meta = {"far_mat": "stone_layer"}
	_set_box(p, Vector3(-L * 0.5, 0, -0.31), Vector3(L * 0.5, hh + 0.27, 0.31), hh + 0.28)


# --- ruins and stone pieces ----------------------------------------------------------------------------------------

static func _ruin_wall(p: BuildingParts, r: Dictionary) -> void:
	var L := float(r.get("length", 3.0))
	var hmax := float(r.get("height", 2.6))
	var T := float(r.get("thickness", 0.6))
	var core := p.tinted(String(r.get("core_mat", "ashlar_moss")))
	var course := 0.3
	var rows := int(hmax / course)
	var phase := p.rng.randf() * TAU
	var peak := p.rng.randf_range(-0.3, 0.3) * L
	# Courses of dressed blocks, the top stepping down where the wall has fallen.
	for k in rows:
		var y := float(k) * course
		var x := -L * 0.5 - (0.0 if k % 2 == 0 else 0.25)
		while x < L * 0.5 - 0.02:
			var w := p.rng.randf_range(0.4, 0.85)
			var x0 := maxf(x, -L * 0.5)
			var x1 := minf(x + w, L * 0.5)
			var mid := (x0 + x1) * 0.5
			var limit := hmax * (1.0 - 0.75 * absf(mid - peak) / L) + sin(mid * 2.3 + phase) * 0.35
			if y + course <= limit:
				var inset := p.rng.randf_range(-0.02, 0.02)
				var xf := Transform3D(Basis(Vector3.UP, p.rng.randf_range(-0.015, 0.015)), Vector3(mid, y + course * 0.5, inset))
				p.body.box(p.tinted(TRIM), xf, Vector3(x1 - x0 - 0.012, course - 0.012, T + p.rng.randf_range(-0.04, 0.03)))
			x += w
	# Fallen blocks at the foot.
	for i in p.rng.randi_range(4, 7):
		var s := p.rng.randf_range(0.2, 0.45)
		var at := Vector3(p.rng.randf_range(-L * 0.5, L * 0.5), 0.0, p.rng.randf_range(0.5, 1.1) * (1.0 if p.rng.randf() < 0.6 else -1.0))
		var basis := Basis.from_euler(Vector3(p.rng.randf_range(-0.3, 0.3), p.rng.randf(), p.rng.randf_range(-0.3, 0.3)))
		var size := Vector3(s * 1.4, s * 0.8, s)
		# Settled into the ground by 3 cm at its lowest corner (grounding rule: never deeper than 5 cm).
		var low := 0.0
		for cx: float in [-0.5, 0.5]:
			for cy: float in [-0.5, 0.5]:
				for cz: float in [-0.5, 0.5]:
					low = minf(low, (basis * (size * Vector3(cx, cy, cz))).y)
		at.y = -low - 0.03
		p.body.box(p.tinted(TRIM), Transform3D(basis, at), size)
	var _u := core
	p.meta = {"far_mat": "cut_stone"}
	_set_box(p, Vector3(-L * 0.5, 0, -T * 0.5), Vector3(L * 0.5, hmax, T * 0.5), hmax)


static func _pillar(p: BuildingParts, r: Dictionary, broken: bool) -> void:
	var st := p.tinted(TRIM)
	var rad := float(r.get("radius", 0.32))
	var hh := float(r.get("height", 2.6))
	p.body.box(st, Transform3D(Basis.IDENTITY, Vector3(0, 0.15, 0)), Vector3(rad * 3.0, 0.3, rad * 3.0))
	p.body.cyl(st, Vector3(0, 0.3, 0), Vector3(0, 0.42, 0), rad * 1.3, rad * 1.18, 20, false, true)
	if not broken:
		p.body.cyl(st, Vector3(0, 0.42, 0), Vector3(0, 0.42 + hh, 0), rad, rad * 0.9, 20, false, false)
		p.body.cyl(st, Vector3(0, 0.42 + hh, 0), Vector3(0, 0.6 + hh, 0), rad * 0.9, rad * 1.3, 20, false, true)
		p.body.box(st, Transform3D(Basis.IDENTITY, Vector3(0, 0.7 + hh, 0)), Vector3(rad * 3.0, 0.2, rad * 3.0))
		_set_box(p, Vector3(-rad * 1.5, 0, -rad * 1.5), Vector3(rad * 1.5, 0.8 + hh, rad * 1.5), 0.8 + hh)
		p.meta = {"far_mat": "cut_stone"}
		return
	# Broken: a stump with a jagged top, and drums fallen beside it.
	var stump := hh * p.rng.randf_range(0.38, 0.55)
	p.body.cyl(st, Vector3(0, 0.42, 0), Vector3(0, 0.42 + stump, 0), rad, rad * 0.95, 20, false, false)
	var ring := PackedVector3Array()
	var seg := 10
	var top_c := Vector3(0, 0.42 + stump + 0.05, 0)
	for i in seg:
		var a := TAU * float(i) / float(seg)
		ring.append(Vector3(cos(a) * rad * 0.95, 0.42 + stump + p.rng.randf_range(-0.12, 0.08), sin(a) * rad * 0.95))
	for i in seg:
		var j := (i + 1) % seg
		p.body.poly(st, PackedVector3Array([ring[j], ring[i], top_c]))
	var dir := Vector3.RIGHT.rotated(Vector3.UP, p.rng.randf() * TAU)
	var d0 := dir * (rad * 2.6)
	p.body.cyl(st, d0 + Vector3(0, rad * 0.95, 0), d0 + dir * 0.8 + Vector3(0, rad * 0.95, 0), rad * 0.95, rad * 0.95, 18, true, true)
	var d1 := dir.rotated(Vector3.UP, 0.6) * (rad * 4.6)
	p.body.cyl(st, d1 + Vector3(0, rad * 0.95, 0), d1 + dir.rotated(Vector3.UP, 1.1) * 0.6 + Vector3(0, rad * 0.95, 0), rad * 0.95, rad * 0.95, 18, true, true)
	_set_box(p, Vector3(-rad * 1.5, 0, -rad * 1.5), Vector3(rad * 1.5, 0.5 + stump, rad * 1.5), 0.5 + stump)
	p.meta = {"far_mat": "cut_stone"}


static func _arch(p: BuildingParts, r: Dictionary) -> void:
	var span := float(r.get("span", 2.0))
	var pier_h := float(r.get("pier_h", 2.3))
	var depth := float(r.get("depth", 0.6))
	var pw := 0.6
	var st := TRIM
	var course := 0.34
	for sx: float in [-1.0, 1.0]:
		var x := sx * (span * 0.5 + pw * 0.5)
		var k := 0
		var y := 0.0
		while y < pier_h - 0.01:
			var hh := minf(course, pier_h - y)
			var wide := pw + (0.08 if k % 2 == 0 else 0.0)
			p.body.box(p.tinted(st), Transform3D(Basis.IDENTITY, Vector3(x, y + hh * 0.5, 0)), Vector3(wide, hh - 0.01, depth + (0.04 if k % 2 == 0 else 0.0)))
			y += hh
			k += 1
		p.body.box(p.tinted(st), Transform3D(Basis.IDENTITY, Vector3(x, pier_h + 0.08, 0)), Vector3(pw + 0.16, 0.16, depth + 0.12))
	var R := span * 0.5
	var ring := 0.5
	var n := 11
	var cy := pier_h + 0.16
	for i in n:
		var t0 := PI * float(i) / float(n)
		var t1 := PI * float(i + 1) / float(n)
		var inner0 := Vector3(R * cos(t0), cy + R * sin(t0), 0)
		var inner1 := Vector3(R * cos(t1), cy + R * sin(t1), 0)
		var grow := 0.12 if i == (n >> 1) else 0.0
		var outer0 := Vector3((R + ring + grow) * cos(t0), cy + (R + ring + grow) * sin(t0), 0)
		var outer1 := Vector3((R + ring + grow) * cos(t1), cy + (R + ring + grow) * sin(t1), 0)
		var hd := depth * 0.5 + (0.04 if i == (n >> 1) else 0.0)
		# Counter-clockwise from +z: inner1 is left of inner0 when seen from the front.
		var pts := PackedVector3Array([inner1 + Vector3(0, 0, hd), inner0 + Vector3(0, 0, hd), outer0 + Vector3(0, 0, hd), outer1 + Vector3(0, 0, hd)])
		var nrm := (pts[1] - pts[0]).cross(pts[3] - pts[0])
		if nrm.z < 0.0:
			pts = PackedVector3Array([pts[1], pts[0], pts[3], pts[2]])
		p.body.slab(p.tinted(st), pts, hd * 2.0)
	var top := cy + R + ring + 0.12
	p.meta = {"far_mat": "cut_stone"}
	_set_box(p, Vector3(-span * 0.5 - pw, 0, -depth * 0.5), Vector3(span * 0.5 + pw, top, depth * 0.5), top)


static func _fountain(p: BuildingParts, r: Dictionary) -> void:
	var ro := float(r.get("radius", 1.45))
	var st := p.tinted(TRIM)
	var seg := 18
	for i in seg:
		var a0 := TAU * float(i) / float(seg)
		var a1 := TAU * float(i + 1) / float(seg)
		var am := (a0 + a1) * 0.5
		var ln := 2.0 * ro * sin(PI / float(seg)) + 0.02
		p.body.box(st, Transform3D(Basis(Vector3.UP, -am + PI * 0.5), Vector3(cos(am) * (ro - 0.15), 0.28, sin(am) * (ro - 0.15))), Vector3(ln, 0.56, 0.3))
		p.body.box(p.tinted(TRIM), Transform3D(Basis(Vector3.UP, -am + PI * 0.5), Vector3(cos(am) * (ro - 0.15), 0.6, sin(am) * (ro - 0.15))), Vector3(ln + 0.02, 0.08, 0.38))
	p.body.cyl("glass", Vector3(0, 0.44, 0), Vector3(0, 0.45, 0), ro - 0.28, ro - 0.28, seg, false, true)
	p.body.cyl(st, Vector3(0, 0.0, 0), Vector3(0, 1.25, 0), 0.24, 0.2, 12, false, false)
	p.body.cyl(st, Vector3(0, 1.25, 0), Vector3(0, 1.45, 0), 0.25, 0.6, 16, true, false)
	p.body.cyl("glass", Vector3(0, 1.42, 0), Vector3(0, 1.43, 0), 0.52, 0.52, 16, false, true)
	p.body.cyl(st, Vector3(0, 1.43, 0), Vector3(0, 1.75, 0), 0.08, 0.05, 8, false, true)
	p.meta = {"far_mat": "cut_stone"}
	_set_box(p, Vector3(-ro, 0, -ro), Vector3(ro, 0.64, ro), 1.75)


static func _stairs_up(p: BuildingParts, r: Dictionary) -> void:
	var W := float(r.get("width", 1.4))
	var D := float(r.get("depth", 2.8))
	var rise := float(r.get("rise", 1.4))
	var n := int(r.get("steps", 7))
	var st := TRIM
	var tread := D / float(n)
	for i in n:
		var hh := rise * float(i + 1) / float(n)
		var z0 := D * 0.5 - tread * float(i + 1)
		p.body.box(p.tinted(st), Transform3D(Basis.IDENTITY, Vector3(0, hh * 0.5, z0 + tread * 0.5)), Vector3(W, hh, tread - 0.01))
	p.body.box(p.tinted("ashlar"), Transform3D(Basis.IDENTITY, Vector3(-W * 0.5 - 0.15, rise * 0.55, 0)), Vector3(0.3, rise * 1.1, D))
	p.meta = {"far_mat": "cut_stone"}
	_set_box(p, Vector3(-W * 0.5 - 0.3, 0, -D * 0.5), Vector3(W * 0.5, rise * 1.1, D * 0.5), rise * 1.1)


static func _stairs_down(p: BuildingParts, r: Dictionary) -> void:
	var W := float(r.get("width", 1.4))
	var D := float(r.get("depth", 2.0))
	var n := int(r.get("steps", 6))
	var drop := float(r.get("drop", 1.2))
	var tread := D / float(n)
	var st := TRIM
	# A kerb round the opening, steps going down into a dark well.
	for sx: float in [-1.0, 1.0]:
		p.body.box(p.tinted(st), Transform3D(Basis.IDENTITY, Vector3(sx * (W * 0.5 + 0.12), 0.06, 0)), Vector3(0.24, 0.12, D + 0.48))
	for sz: float in [-1.0]:
		p.body.box(p.tinted(st), Transform3D(Basis.IDENTITY, Vector3(0, 0.06, sz * (D * 0.5 + 0.12))), Vector3(W, 0.12, 0.24))
	for i in n:
		var y := -drop * float(i + 1) / float(n)
		var z := D * 0.5 - tread * (float(i) + 0.5)
		p.body.box(p.tinted(st), Transform3D(Basis.IDENTITY, Vector3(0, y + 0.05, z)), Vector3(W, 0.1, tread))
	p.body.box_mm("dark", Vector3(-W * 0.5, -drop - 0.4, -D * 0.5), Vector3(-W * 0.5 + 0.02, 0.0, D * 0.5))
	p.body.box_mm("dark", Vector3(W * 0.5 - 0.02, -drop - 0.4, -D * 0.5), Vector3(W * 0.5, 0.0, D * 0.5))
	p.body.box_mm("dark", Vector3(-W * 0.5, -drop - 0.4, -D * 0.5), Vector3(W * 0.5, 0.0, -D * 0.5 + 0.02))
	# Where the ground has no hole cut for it, a dark cover over the opening reads as the way down.
	if bool(r.get("cover_hole", true)):
		p.body.quad("dark", Vector3(-W * 0.5, 0.012, D * 0.5), Vector3(W * 0.5, 0.012, D * 0.5), Vector3(W * 0.5, 0.012, -D * 0.5), Vector3(-W * 0.5, 0.012, -D * 0.5))
	p.meta = {"far_mat": "cut_stone", "below_ground": "stairwell"}
	_set_box(p, Vector3(-W * 0.5 - 0.24, 0, -D * 0.5 - 0.24), Vector3(W * 0.5 + 0.24, 0.12, D * 0.5), 0.12)


static func _spiral(p: BuildingParts, r: Dictionary) -> void:
	var hh := float(r.get("height", 2.7))
	var rad := float(r.get("radius", 1.05))
	var st := TRIM
	p.body.cyl(p.tinted(st), Vector3(0, 0, 0), Vector3(0, hh, 0), 0.13, 0.13, 12, false, true)
	var n := int(r.get("steps", 12))
	for i in n:
		var a := -TAU * 0.92 * float(i) / float(n)
		var y := hh * float(i + 1) / float(n + 1)
		var basis := Basis(Vector3.UP, a)
		p.body.box(p.tinted(st), Transform3D(basis, basis * Vector3(rad * 0.5 + 0.06, y - 0.05, 0)), Vector3(rad - 0.05, 0.1, 0.42))
		var post := basis * Vector3(rad, y, 0)
		p.detail.cyl("iron", post, post + Vector3(0, 0.9, 0), 0.015, 0.015, 5, false, false)
	for i in n - 1:
		var a0 := -TAU * 0.92 * float(i) / float(n)
		var a1 := -TAU * 0.92 * float(i + 1) / float(n)
		var p0 := Basis(Vector3.UP, a0) * Vector3(rad, hh * float(i + 1) / float(n + 1) + 0.9, 0)
		var p1 := Basis(Vector3.UP, a1) * Vector3(rad, hh * float(i + 2) / float(n + 1) + 0.9, 0)
		p.detail.cyl("iron", p0, p1, 0.02, 0.02, 5, false, false)
	p.meta = {"far_mat": "cut_stone"}
	_set_box(p, Vector3(-rad, 0, -rad), Vector3(rad, hh, rad), hh + 0.9)


static func _scaffolding(p: BuildingParts, r: Dictionary) -> void:
	var L := float(r.get("length", 3.0))
	var D := float(r.get("depth", 1.4))
	var hh := float(r.get("height", 3.0))
	var pole := p.tinted("timber_new")
	var deck := p.tinted("deck")
	var n := maxi(2, int(L / 1.5) + 1)
	for i in n:
		var x := -L * 0.5 + L * float(i) / float(n - 1)
		for z: float in [-D * 0.5, D * 0.5]:
			p.body.cyl(pole, Vector3(x, -0.01, z), Vector3(x, hh, z), 0.055, 0.05, 6, false, true)
	for y: float in [hh * 0.42, hh - 0.25]:
		p.body.box(deck, Transform3D(Basis.IDENTITY, Vector3(0, y, 0)), Vector3(L + 0.2, 0.06, D))
		p.body.box(pole, Transform3D(Basis.IDENTITY, Vector3(0, y + 0.9, D * 0.5)), Vector3(L, 0.06, 0.06))
		for i in n:
			var x := -L * 0.5 + L * float(i) / float(n - 1)
			p.detail.cyl("cloth#0", Vector3(x, y + 0.02, D * 0.5 + 0.06), Vector3(x, y - 0.12, D * 0.5 + 0.06), 0.065, 0.065, 6, false, false)
	for i in n - 1:
		var x := -L * 0.5 + L * float(i) / float(n - 1)
		p.body.beam(pole, Vector3(x, 0.15, -D * 0.5), Vector3(x + L / float(n - 1), hh * 0.42 - 0.05, -D * 0.5), 0.05, 0.05)
	p.meta = {"far_mat": "timber_new"}
	_set_box(p, Vector3(-L * 0.5, 0, -D * 0.5), Vector3(L * 0.5, hh, D * 0.5), hh)
