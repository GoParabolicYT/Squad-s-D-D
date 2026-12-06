class_name TowerGenerator
extends RefCounted
## Watchtowers. "stone": a square stone tower of several floors on a stepped plinth, with string courses,
## dressed quoins, arrow slits, a door, a corbelled crenellated parapet and (optionally) a shingled watch
## roof on posts with a pennant. "timber": a log tower on four splayed legs with braces, a plank platform,
## a railing, a shingle roof and a ladder. Origin: middle of the footprint on the ground.

const DEFAULTS := {
	"style": "stone", "footprint_m": [7.6, 7.6], "floors": 3, "floor_h": 3.2, "wall_mat": "stone_slate",
	"trim_mat": "cut_stone", "roof_mat": "shingle", "top": "crenel_roof", "door": {"side": "s", "at": 0.0},
	"interior": "dark", "pennant": true,
}


static func build(recipe: Dictionary, seed_value: int) -> BuildingParts:
	var r := DEFAULTS.duplicate(true)
	r.merge(recipe, true)
	var p := BuildingParts.new(seed_value)
	var w := r.get("weather", -1.0) as float
	p.weather = w if w >= 0.0 else p.rng.randf_range(0.4, 0.85)
	if String(r["style"]) == "timber":
		_timber(p, r)
	else:
		_stone(p, r)
	p.detail_end = 90.0
	p.far_begin = 260.0
	return p


static func _frame(side: String, half: float) -> Transform3D:
	match side:
		"s":
			return Transform3D(Basis(Vector3.RIGHT, Vector3.UP, Vector3.BACK), Vector3(0, 0, half))
		"n":
			return Transform3D(Basis(Vector3.LEFT, Vector3.UP, Vector3.FORWARD), Vector3(0, 0, -half))
		"e":
			return Transform3D(Basis(Vector3.FORWARD, Vector3.UP, Vector3.RIGHT), Vector3(half, 0, 0))
		_:
			return Transform3D(Basis(Vector3.BACK, Vector3.UP, Vector3.LEFT), Vector3(-half, 0, 0))


static func sbox(mesh: BuildingMesh, key: String, sf: Transform3D, s0: float, s1: float, y0: float, y1: float, d0: float, d1: float) -> void:
	if s1 - s0 < 0.005 or y1 - y0 < 0.005 or d1 - d0 < 0.002:
		return
	var c := Vector3((s0 + s1) * 0.5, (y0 + y1) * 0.5, (d0 + d1) * 0.5)
	mesh.box(key, Transform3D(sf.basis, sf * c), Vector3(s1 - s0, y1 - y0, d1 - d0))


static func _stone(p: BuildingParts, r: Dictionary) -> void:
	var fp: Array = r["footprint_m"]
	var S := float(fp[0])
	var T := float(r.get("wall_t", 0.8))
	var floors := int(r["floors"])
	var fh := float(r["floor_h"])
	var H := fh * float(floors) + 0.3
	var wall := p.tinted(String(r["wall_mat"]))
	var trim := p.tinted(String(r["trim_mat"]))
	var roof := p.tinted(String(r["roof_mat"]))
	var tim := p.tinted("timber")
	var half := S * 0.5
	var door: Dictionary = r["door"]
	var door_side := String(door.get("side", "s"))
	var door_at := float(door.get("at", 0.0))
	p.footprint = Vector2(S, S)
	# Openings per side: {s, w, y0, y1, kind}
	for side: String in ["s", "e", "n", "w"]:
		var sf := _frame(side, half)
		var full := side == "s" or side == "n"
		var a := -half - (T * 0.5 if full else -T * 0.5)
		var b := half + (T * 0.5 if full else -T * 0.5)
		var ops: Array[Dictionary] = []
		if side == door_side:
			ops.append({"s": door_at, "w": 1.25, "y0": 0.0, "y1": 2.35, "kind": "door"})
		for f in floors:
			var yb := fh * float(f) + 0.3
			var slit_s := (-S * 0.22 if f % 2 == 0 else S * 0.22) if side != door_side or f > 0 else (S * 0.28 if door_at <= 0.0 else -S * 0.28)
			if f == floors - 1 and (side == "s" or side == "e"):
				ops.append({"s": 0.0 if side != door_side else -door_at * 0.5, "w": 0.7, "y0": yb + 0.95, "y1": yb + 2.0, "kind": "window"})
			else:
				ops.append({"s": slit_s, "w": 0.16, "y0": yb + 0.8, "y1": yb + 2.0, "kind": "slit"})
		ops.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return float(x["s"]) < float(y["s"]))
		_wall_with_holes(p.body, wall, sf, a, b, 0.0, H, -T * 0.5, T * 0.5, ops)
		for o: Dictionary in ops:
			var s0 := float(o["s"]) - float(o["w"]) * 0.5
			var s1 := float(o["s"]) + float(o["w"]) * 0.5
			var y0 := float(o["y0"])
			var y1 := float(o["y1"])
			var fo := T * 0.5 + 0.03
			sbox(p.body, trim, sf, s0 - 0.2, s0, y0, y1, T * 0.5 - 0.1, fo)
			sbox(p.body, trim, sf, s1, s1 + 0.2, y0, y1, T * 0.5 - 0.1, fo)
			sbox(p.body, trim, sf, s0 - 0.25, s1 + 0.25, y1, y1 + 0.3, T * 0.5 - 0.1, fo)
			if o["kind"] == "door":
				sbox(p.body, trim, sf, s0, s1, 0.0, 0.06, -T * 0.5, T * 0.5)
				var leaf := BuildingMesh.new(p.rng.randi())
				var lw := s1 - s0 - 0.1
				leaf.box(p.tinted("boards_log"), Transform3D(Basis.IDENTITY, Vector3(lw * 0.5, 1.12, 0)), Vector3(lw, 2.2, 0.08))
				for yy: float in [0.4, 1.2, 1.95]:
					leaf.box("iron", Transform3D(Basis.IDENTITY, Vector3(lw * 0.45, yy, 0.045)), Vector3(lw * 0.85, 0.07, 0.012))
				p.doors.append({"mesh": leaf, "hinge": Transform3D(sf.basis, sf * Vector3(s0 + 0.05, 0.07, T * 0.5 - 0.2)), "open": 0.0,
					"swing": 80.0, "sign": 1.0, "id": "door0", "side": side, "center": sf * Vector3(float(o["s"]), 0, T * 0.5), "width": 1.25})
				p.anchors.append({"id": "door0", "side": side, "at": sf * Vector3(float(o["s"]), 0, T * 0.5 + 0.6), "width": 1.25, "facing": sf.basis.z})
			elif o["kind"] == "window":
				sbox(p.body, "glass", sf, s0, s1, y0, y1, T * 0.5 - 0.22, T * 0.5 - 0.19)
				sbox(p.detail, tim, sf, float(o["s"]) - 0.03, float(o["s"]) + 0.03, y0, y1, T * 0.5 - 0.19, T * 0.5 - 0.15)
				sbox(p.body, trim, sf, s0 - 0.1, s1 + 0.1, y0 - 0.12, y0, T * 0.5 - 0.1, fo + 0.05)
			else:
				sbox(p.body, "dark", sf, s0, s1, y0, y1, -T * 0.5 + 0.05, -T * 0.5 + 0.1)
		# Stepped plinth and string courses.
		sbox(p.body, trim, sf, a - (0.3 if full else -0.3), b + (0.3 if full else -0.3), 0.0, 0.55, -T * 0.5 - 0.3, T * 0.5 + 0.3)
		sbox(p.body, trim, sf, a - (0.15 if full else -0.15), b + (0.15 if full else -0.15), 0.55, 0.85, -T * 0.5 - 0.15, T * 0.5 + 0.15)
		for f in range(1, floors):
			var y := fh * float(f) + 0.3
			sbox(p.body, trim, sf, a - (0.08 if full else -0.08), b + (0.08 if full else -0.08), y - 0.1, y + 0.08, T * 0.5 - 0.05, T * 0.5 + 0.08)
		# Corbel table and parapet with merlons.
		var cy := H
		var n_corb := int(S / 0.7)
		for i in n_corb + 1:
			var s := -half - T * 0.5 + (S + T) * float(i) / float(n_corb)
			if not full and absf(s) > half - T * 0.5 - 0.1:
				continue
			sbox(p.body, trim, sf, s - 0.14, s + 0.14, cy - 0.45, cy, T * 0.5 - 0.05, T * 0.5 + 0.22)
		var pa := a - (0.22 if full else -0.22)
		var pb := b + (0.22 if full else -0.22)
		var pd0 := T * 0.5 - 0.25
		var pd1 := T * 0.5 + 0.22
		sbox(p.body, wall, sf, pa, pb, cy, cy + 0.65, pd0, pd1)
		var merl := 0.8
		var gap := 0.55
		var x := pa
		var k := 0
		while x < pb - 0.05:
			var x1 := minf(pb, x + merl)
			sbox(p.body, wall, sf, x, x1, cy + 0.65, cy + 1.35, pd0, pd1)
			sbox(p.body, trim, sf, x - 0.02, x1 + 0.02, cy + 1.35, cy + 1.45, pd0 - 0.03, pd1 + 0.03)
			x = x1 + gap
			k += 1
		sbox(p.body, trim, sf, pa, pb, cy + 0.6, cy + 0.68, pd0 - 0.03, pd1 + 0.03)
	_quoins(p, trim, half, T, 0.85, H)
	# Floor of the fighting top.
	p.body.box_mm(String(trim), Vector3(-half + T * 0.5 - 0.05, H - 0.05, -half + T * 0.5 - 0.05), Vector3(half - T * 0.5 + 0.05, H + 0.02, half - T * 0.5 + 0.05))
	var top := H + 1.45
	if String(r["top"]) == "crenel_roof":
		var post_h := H + 2.7
		var inset := half - T * 0.5 - 0.25
		for cx: float in [-1.0, 1.0]:
			for cz: float in [-1.0, 1.0]:
				p.body.box(tim, Transform3D(Basis.IDENTITY, Vector3(cx * inset, (H + post_h) * 0.5, cz * inset)), Vector3(0.22, post_h - H, 0.22))
		var e := half + T * 0.5 + 0.55
		var apex := post_h + e * 0.85
		var planes: Array[PackedVector3Array] = [
			PackedVector3Array([Vector3(-e, post_h, e), Vector3(e, post_h, e), Vector3(0, apex, 0)]),
			PackedVector3Array([Vector3(e, post_h, -e), Vector3(-e, post_h, -e), Vector3(0, apex, 0)]),
			PackedVector3Array([Vector3(e, post_h, e), Vector3(e, post_h, -e), Vector3(0, apex, 0)]),
			PackedVector3Array([Vector3(-e, post_h, -e), Vector3(-e, post_h, e), Vector3(0, apex, 0)]),
		]
		_roof_planes(p, planes, roof, 0.14)
		for c: Vector3 in [Vector3(e, post_h, e), Vector3(e, post_h, -e), Vector3(-e, post_h, e), Vector3(-e, post_h, -e)]:
			p.body.beam(roof, c + Vector3(0, 0.14, 0), Vector3(0, apex + 0.14, 0), 0.2, 0.2)
		p.body.box(tim, Transform3D(Basis.IDENTITY, Vector3(0, post_h - 0.1, 0)), Vector3(inset * 2.0 + 0.3, 0.2, 0.2))
		p.body.box(tim, Transform3D(Basis.IDENTITY, Vector3(0, post_h - 0.1, 0)), Vector3(0.2, 0.2, inset * 2.0 + 0.3))
		top = apex + 0.14
	if bool(r["pennant"]):
		var pole_top := top + 2.4
		p.detail.cyl(tim, Vector3(0, top - 0.3, 0), Vector3(0, pole_top, 0), 0.05, 0.035, 6)
		var cloth := "cloth#%d" % p.rng.randi_range(0, 3)
		p.detail.quad(cloth, Vector3(0.04, pole_top - 0.75, 0), Vector3(1.35, pole_top - 0.42, 0.05), Vector3(1.35, pole_top - 0.32, 0.05), Vector3(0.04, pole_top - 0.05, 0))
		p.detail.quad(cloth, Vector3(1.35, pole_top - 0.42, 0.05), Vector3(0.04, pole_top - 0.75, 0), Vector3(0.04, pole_top - 0.05, 0), Vector3(1.35, pole_top - 0.32, 0.05))
		p.extras.append({"kind": "flag", "at": Vector3(0, pole_top, 0)})
		top = pole_top
	if String(r["interior"]) == "dark":
		var ix := half - T * 0.5
		p.body.quad("deck#1", Vector3(-ix, 0.03, ix), Vector3(ix, 0.03, ix), Vector3(ix, 0.03, -ix), Vector3(-ix, 0.03, -ix))
		p.body.quad("dark", Vector3(-ix, fh, -ix), Vector3(ix, fh, -ix), Vector3(ix, fh, ix), Vector3(-ix, fh, ix))
	p.height = top
	var o := half + T * 0.5
	var f := p.far
	f.quad(wall, Vector3(-o, 0, o), Vector3(o, 0, o), Vector3(o, H + 1.4, o), Vector3(-o, H + 1.4, o))
	f.quad(wall, Vector3(o, 0, -o), Vector3(-o, 0, -o), Vector3(-o, H + 1.4, -o), Vector3(o, H + 1.4, -o))
	f.quad(wall, Vector3(o, 0, o), Vector3(o, 0, -o), Vector3(o, H + 1.4, -o), Vector3(o, H + 1.4, o))
	f.quad(wall, Vector3(-o, 0, -o), Vector3(-o, 0, o), Vector3(-o, H + 1.4, o), Vector3(-o, H + 1.4, -o))
	if String(r["top"]) == "crenel_roof":
		var e2 := o + 0.55
		var pb2 := H + 2.7
		var ap := pb2 + e2 * 0.85
		f.poly(roof, PackedVector3Array([Vector3(-e2, pb2, e2), Vector3(e2, pb2, e2), Vector3(0, ap, 0)]))
		f.poly(roof, PackedVector3Array([Vector3(e2, pb2, -e2), Vector3(-e2, pb2, -e2), Vector3(0, ap, 0)]))
		f.poly(roof, PackedVector3Array([Vector3(e2, pb2, e2), Vector3(e2, pb2, -e2), Vector3(0, ap, 0)]))
		f.poly(roof, PackedVector3Array([Vector3(-e2, pb2, -e2), Vector3(-e2, pb2, e2), Vector3(0, ap, 0)]))
	p.solid = AABB(Vector3(-o - 0.3, 0, -o - 0.3), Vector3(S + T + 0.6, H + 1.45, S + T + 0.6))
	p.occluder = AABB(Vector3(-half + T * 0.5, 0.3, -half + T * 0.5), Vector3(S - T, H - 0.6, S - T))
	p.meta = {"style": "stone_tower", "floors": floors, "top_y": H, "door_side": door_side}


static func _wall_with_holes(mesh: BuildingMesh, key: String, sf: Transform3D, a: float, b: float, y0: float, y1: float, d0: float, d1: float, ops: Array[Dictionary]) -> void:
	# Split the wall into vertical strips at opening edges; each strip skips the openings it crosses.
	var cuts: Array[float] = [a, b]
	for o: Dictionary in ops:
		cuts.append(float(o["s"]) - float(o["w"]) * 0.5)
		cuts.append(float(o["s"]) + float(o["w"]) * 0.5)
	cuts.sort()
	for i in cuts.size() - 1:
		var s0 := maxf(a, cuts[i])
		var s1 := minf(b, cuts[i + 1])
		if s1 - s0 < 0.005:
			continue
		var mid := (s0 + s1) * 0.5
		var holes: Array[Vector2] = []
		for o: Dictionary in ops:
			if absf(mid - float(o["s"])) < float(o["w"]) * 0.5:
				holes.append(Vector2(float(o["y0"]), float(o["y1"])))
		holes.sort_custom(func(x: Vector2, y: Vector2) -> bool: return x.x < y.x)
		var y := y0
		for hv: Vector2 in holes:
			if hv.x > y:
				sbox(mesh, key, sf, s0, s1, y, hv.x, d0, d1)
			y = maxf(y, hv.y)
		if y < y1:
			sbox(mesh, key, sf, s0, s1, y, y1, d0, d1)


static func _quoins(p: BuildingParts, trim: String, half: float, T: float, yb: float, yt: float) -> void:
	var course := 0.36
	var n := int(floor((yt - yb) / course))
	for cx: float in [-1.0, 1.0]:
		for cz: float in [-1.0, 1.0]:
			for i in n:
				var long_x := (i % 2 == 0) == (cx * cz > 0.0)
				var a := 0.8 if long_x else 0.5
				var b := 0.5 if long_x else 0.8
				var ox := cx * (half + T * 0.5 + 0.025 - a * 0.5)
				var oz := cz * (half + T * 0.5 + 0.025 - b * 0.5)
				p.body.box(trim, Transform3D(Basis.IDENTITY, Vector3(ox, yb + course * (float(i) + 0.5), oz)), Vector3(a, course - 0.014, b))


static func _roof_planes(p: BuildingParts, planes: Array[PackedVector3Array], key: String, th_v: float) -> void:
	var up := Vector3(0, th_v, 0)
	for pl: PackedVector3Array in planes:
		var top := PackedVector3Array()
		var bottom := PackedVector3Array()
		for v: Vector3 in pl:
			top.append(v + up)
		for i in range(pl.size() - 1, -1, -1):
			bottom.append(pl[i])
		p.body.poly(key, top)
		p.body.exposure = 0.0
		p.body.poly(key, bottom, false)
		p.body.exposure = 1.0
		p.body.quad(key, pl[0], pl[1], pl[1] + up, pl[0] + up)


static func _timber(p: BuildingParts, r: Dictionary) -> void:
	var fp: Array = r["footprint_m"]
	var S := float(fp[0])
	var plat := float(r.get("platform_h", 6.0))
	var legs := p.tinted("bark_grey")
	var tim := p.tinted("timber")
	var deck := p.tinted("deck")
	var roof := p.tinted(String(r["roof_mat"]))
	var half := S * 0.5
	var foot := half + 0.6
	p.footprint = Vector2(S + 1.2, S + 1.2)
	for cx: float in [-1.0, 1.0]:
		for cz: float in [-1.0, 1.0]:
			p.body.box(p.tinted("stone"), Transform3D(Basis.IDENTITY, Vector3(cx * foot, 0.12, cz * foot)), Vector3(0.6, 0.24, 0.6))
			p.body.cyl(legs, Vector3(cx * foot, 0.2, cz * foot), Vector3(cx * (half - 0.1), plat + 2.6, cz * (half - 0.1)), 0.18, 0.15, 9, false, true, 0.03)
	for lvl: float in [1.6, 3.9]:
		var f := lerpf(foot, half - 0.1, lvl / (plat + 2.4))
		for side in 4:
			var a := Vector3(-f, lvl, f).rotated(Vector3.UP, PI * 0.5 * float(side))
			var b := Vector3(f, lvl, f).rotated(Vector3.UP, PI * 0.5 * float(side))
			p.body.beam(tim, a, b, 0.14, 0.14)
			var c := Vector3(f, lvl + 2.2, f).rotated(Vector3.UP, PI * 0.5 * float(side))
			p.body.beam(tim, a, c * Vector3(1, 1, 1), 0.1, 0.1)
	var ph := half + 0.35
	p.body.box_mm(deck, Vector3(-ph, plat, -ph), Vector3(ph, plat + 0.12, ph))
	for side in 4:
		var rot := Basis(Vector3.UP, PI * 0.5 * float(side))
		p.body.box(tim, Transform3D(rot, rot * Vector3(0, plat + 1.0, ph - 0.04)), Vector3(ph * 2.0, 0.1, 0.08))
		p.body.box(tim, Transform3D(rot, rot * Vector3(0, plat + 0.55, ph - 0.04)), Vector3(ph * 2.0, 0.06, 0.06))
		for i in 5:
			var x := -ph + 0.1 + (ph * 2.0 - 0.2) * float(i) / 4.0
			p.body.box(tim, Transform3D(rot, rot * Vector3(x, plat + 0.56, ph - 0.04)), Vector3(0.08, 0.9, 0.08))
	var rb := plat + 2.6
	var e := ph + 0.5
	var apex := rb + e * 0.9
	var planes: Array[PackedVector3Array] = [
		PackedVector3Array([Vector3(-e, rb, e), Vector3(e, rb, e), Vector3(0, apex, 0)]),
		PackedVector3Array([Vector3(e, rb, -e), Vector3(-e, rb, -e), Vector3(0, apex, 0)]),
		PackedVector3Array([Vector3(e, rb, e), Vector3(e, rb, -e), Vector3(0, apex, 0)]),
		PackedVector3Array([Vector3(-e, rb, -e), Vector3(-e, rb, e), Vector3(0, apex, 0)]),
	]
	_roof_planes(p, planes, roof, 0.12)
	# Ladder up the south side to a hatch.
	var lz := ph + 0.45
	for sx: float in [-0.28, 0.28]:
		p.body.cyl(tim, Vector3(sx, 0.0, lz + 1.2), Vector3(sx, plat + 1.0, ph - 0.05), 0.04, 0.04, 6, false, true)
	var rungs := int(plat / 0.32)
	for i in range(1, rungs):
		var t := float(i) / float(rungs)
		var z := lerpf(lz + 1.2, ph - 0.05, t * (plat / (plat + 1.0)))
		p.detail.cyl(tim, Vector3(-0.28, t * plat, z), Vector3(0.28, t * plat, z), 0.025, 0.025, 5, false, false)
	p.anchors.append({"id": "ladder", "side": "s", "at": Vector3(0, 0, lz + 1.7), "width": 0.6, "facing": Vector3.BACK})
	p.height = apex + 0.12
	var f2 := p.far
	f2.box(legs, Transform3D(Basis.IDENTITY, Vector3(0, plat * 0.5, 0)), Vector3(S * 0.7, plat, S * 0.7))
	f2.poly(roof, PackedVector3Array([Vector3(-e, rb, e), Vector3(e, rb, e), Vector3(0, apex, 0)]))
	f2.poly(roof, PackedVector3Array([Vector3(e, rb, -e), Vector3(-e, rb, -e), Vector3(0, apex, 0)]))
	f2.poly(roof, PackedVector3Array([Vector3(e, rb, e), Vector3(e, rb, -e), Vector3(0, apex, 0)]))
	f2.poly(roof, PackedVector3Array([Vector3(-e, rb, -e), Vector3(-e, rb, e), Vector3(0, apex, 0)]))
	p.solid = AABB(Vector3(-foot - 0.3, 0, -foot - 0.3), Vector3(foot * 2.0 + 0.6, plat + 0.2, foot * 2.0 + 0.6))
	p.meta = {"style": "timber_tower", "platform_h": plat}
