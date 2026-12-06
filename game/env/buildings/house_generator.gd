class_name HouseGenerator
extends RefCounted
## Builds houses, cottages, barns, halls, taverns and sheds from a small recipe (game/env/data/buildings.json
## "recipes"): footprint, floors, wall style, roof, doors, windows, chimney, porch and state. Origin is the
## middle of the footprint on the ground; x east, z south; the footprint is measured on the wall centre
## lines, so a building fits a table map's wall rectangle exactly (BuildingFit).
##
## Wall styles: timber_frame (lime plaster between exposed timbers), stone (rubble with dressed quoins and
## surrounds), plaster (lime-washed stone), log, planks (boards with corner posts and girts), hall (vertical
## boards between heavy posts), stone_timber (stone ground floor, jettied timber-frame floors above).
## Roofs: gable, hip, lean_to; materials thatch, thatch_old, shingle, slate, tile.
## States: intact, looted (forced doors, broken shutters, soot), burned (charred, roof down to rafters),
## repair (charred hall with new rafters and scaffolding).

const DEFAULTS := {
	"footprint_m": [9.0, 7.0], "floors": 1, "ground_h": 2.7, "upper_h": 2.5, "plinth_h": 0.4, "walls": "timber_frame",
	"roof": "gable", "roof_mat": "thatch", "pitch": 50.0, "overhang": 0.55, "ridge": "", "jetty": 0.0,
	"doors": [], "windows": "auto", "chimney": "gable", "porch": false, "state": "intact", "interior": "dark",
	"door_w": 1.1, "door_h": 2.15, "win_w": 0.85, "win_h": 1.05, "shutters": "maybe", "weather": -1.0,
}
const WALL_T := {"timber_frame": 0.34, "stone": 0.6, "plaster": 0.55, "log": 0.36, "planks": 0.26, "hall": 0.34, "stone_timber": 0.6}
const ROOF_TH := {"thatch": 0.42, "thatch_old": 0.42, "shingle": 0.12, "slate": 0.09, "tile": 0.12}


class H:
	var p: BuildingParts
	var r: Dictionary
	var W := 9.0
	var D := 7.0
	var floors := 1
	var fb: Array[float] = []
	var ft: Array[float] = []
	var ph := 0.4
	var E := 3.0
	var jetty := 0.0
	var style := "timber_frame"
	var state := "intact"
	var m: Dictionary = {}          # role -> material key
	var openings: Array[Dictionary] = []
	var chimney_side := ""
	var torn: Array[Dictionary] = []   # looted doors torn off their hinges: {sf, s, w, h, t}
	var ridge_x := true


static func build(recipe: Dictionary, seed_value: int) -> BuildingParts:
	var r := DEFAULTS.duplicate(true)
	r.merge(recipe, true)
	var h := H.new()
	h.p = BuildingParts.new(seed_value)
	h.r = r
	# Seeded choices: any of these given as a list picks one per seed (the pitch varies too, in _roof),
	# so a row of cottages from one recipe still differs house to house.
	for key: String in ["roof", "walls", "wall_mat", "timber_mat", "upper_mat", "porch", "shutters"]:
		if r.get(key) is Array and not (r[key] as Array).is_empty():
			r[key] = h.p.pick(r[key] as Array)
	var fp: Array = r["footprint_m"]
	h.W = float(fp[0])
	h.D = float(fp[1])
	h.floors = maxi(1, int(r["floors"]))
	h.style = String(r["walls"])
	h.state = String(r["state"])
	h.ph = float(r["plinth_h"])
	h.jetty = float(r["jetty"])
	var rg := String(r["ridge"])
	h.ridge_x = (h.W >= h.D) if rg.is_empty() else rg == "x"
	var y := 0.0
	for i in h.floors:
		h.fb.append(y)
		y += float(r["ground_h"]) + h.ph if i == 0 else float(r["upper_h"])
		h.ft.append(y)
	h.E = y
	h.p.footprint = Vector2(h.W, h.D)
	var wv := float(r["weather"])
	h.p.weather = wv if wv >= 0.0 else h.p.rng.randf_range(0.25, 0.85)
	_materials(h)
	_plan_openings(h)
	for i in h.floors:
		_floor(h, i)
	_roof(h)
	if String(r["chimney"]) != "none" and h.state != "burned":
		_chimney(h)
	if bool(r["porch"]) or (String(r.get("porch_side", "")) != ""):
		_porch(h)
	_doors_and_windows(h)
	if h.state == "looted":
		_loot_debris(h)
	if String(r["interior"]) == "dark":
		_interior(h)
	_far(h)
	if h.state == "repair":
		_scaffold(h)
	match h.state:
		"looted":
			h.p.char_amount = 0.14
			h.p.weather = minf(1.0, h.p.weather + 0.2)
		"burned":
			h.p.char_amount = 0.78
		"repair":
			h.p.char_amount = 0.32
	var t := WALL_T.get(h.style, 0.34) as float
	h.p.solid = AABB(Vector3(-h.W * 0.5 - t * 0.5, 0.0, -h.D * 0.5 - t * 0.5 - h.jetty), Vector3(h.W + t, h.E, h.D + t + h.jetty * 2.0))
	h.p.occluder = AABB(Vector3(-h.W * 0.5 + t * 0.5, h.ph, -h.D * 0.5 + t * 0.5), Vector3(maxf(0.1, h.W - t), maxf(0.1, h.E - h.ph - 0.2), maxf(0.1, h.D - t)))
	var big := maxf(h.W, h.D)
	h.p.detail_end = clampf(big * 5.0, 45.0, 120.0)
	h.p.far_begin = clampf(big * 12.0, 110.0, 320.0)
	h.p.meta = {"style": h.style, "roof": String(r["roof"]), "roof_mat": String(h.m["roof"]).split("#")[0], "floors": h.floors, "state": h.state, "eave_h": h.E}
	return h.p


# --- materials --------------------------------------------------------------------------------------------

static func _materials(h: H) -> void:
	var p := h.p
	var r := h.r
	var walls_by_style := {"timber_frame": "plaster", "stone": "stone", "plaster": "plaster_white", "log": "daub", "planks": "clapboard", "hall": "boards_log", "stone_timber": "stone"}
	h.m["wall"] = p.tinted(String(r.get("wall_mat", walls_by_style.get(h.style, "plaster"))))
	h.m["upper"] = p.tinted(String(r.get("upper_mat", "plaster"))) if h.style == "stone_timber" else h.m["wall"]
	h.m["timber"] = p.tinted(String(r.get("timber_mat", "timber")))
	h.m["plinth"] = p.tinted(String(r.get("plinth_mat", "stone_warm" if h.style == "hall" else "stone")))
	h.m["trim"] = p.tinted(String(r.get("trim_mat", "cut_stone")))
	var rm: Variant = r["roof_mat"]
	var roof_set := String(p.pick(rm as Array)) if rm is Array else String(rm)
	h.m["roof"] = p.tinted(roof_set)
	h.m["door"] = p.tinted(String(r.get("door_mat", p.pick(["planks", "boards_log", "planks_grey"]))))
	h.m["shutter"] = "planks_grey#%d" % p.rng.randi_range(0, 4)
	h.m["log"] = p.tinted("bark")
	h.m["chimney"] = p.tinted(String(r.get("chimney_mat", p.pick(["stone", "stone_warm", "stone_layer"]))))


# --- openings ---------------------------------------------------------------------------------------------

static func _side_len(h: H, side: String, floor_i: int) -> float:
	var j := h.jetty if floor_i > 0 else 0.0
	return h.W if side == "s" or side == "n" else h.D + j * 2.0


## Side frame: basis (along, up, outward), origin on the wall centre line at the side's middle, y = 0.
static func side_frame(h: H, side: String, floor_i: int = 0) -> Transform3D:
	var j := h.jetty if floor_i > 0 else 0.0
	match side:
		"s":
			return Transform3D(Basis(Vector3.RIGHT, Vector3.UP, Vector3.BACK), Vector3(0, 0, h.D * 0.5 + j))
		"n":
			return Transform3D(Basis(Vector3.LEFT, Vector3.UP, Vector3.FORWARD), Vector3(0, 0, -h.D * 0.5 - j))
		"e":
			return Transform3D(Basis(Vector3.FORWARD, Vector3.UP, Vector3.RIGHT), Vector3(h.W * 0.5, 0, 0))
		_:
			return Transform3D(Basis(Vector3.BACK, Vector3.UP, Vector3.LEFT), Vector3(-h.W * 0.5, 0, 0))


static func _plan_openings(h: H) -> void:
	var r := h.r
	var p := h.p
	var dw := float(r["door_w"])
	var dh := float(r["door_h"])
	var doors: Array = r["doors"]
	if doors.is_empty():
		var side := "s" if h.ridge_x else "e"
		var off := 0.0 if h.W < 6.0 else p.rng.randf_range(-0.22, 0.22) * h.W
		doors = [{"side": side, "at": snappedf(off, 0.05)}]
	var i := 0
	for d: Variant in doors:
		var dd: Dictionary = d
		var w := float(dd.get("w", dw))
		var top := minf(float(dd.get("h", dh)) + h.ph * 0.4, h.ft[0] - 0.3)
		h.openings.append({"kind": "door", "side": String(dd.get("side", "s")), "s": float(dd.get("at", 0.0)), "w": w,
			"y0": 0.0, "y1": top, "floor": 0, "id": String(dd.get("id", "door%d" % i)), "open": float(dd.get("open", 0.0)),
			"double": bool(dd.get("double", w >= 1.9))})
		i += 1
	if h.r.has("loft_door"):
		var ld: Dictionary = h.r["loft_door"]
		h.openings.append({"kind": "loft", "side": String(ld.get("side", "e")), "s": float(ld.get("at", 0.0)), "w": float(ld.get("w", 1.4)),
			"y0": h.E + 0.3, "y1": h.E + 1.7, "floor": -1, "id": "loft"})
	# Chimney side: a gable end without a door, chosen by seed.
	if String(r["chimney"]) == "gable" and String(r["roof"]) == "gable":
		var ends: Array[String] = []
		ends.assign(["e", "w"] if h.ridge_x else ["n", "s"])
		if p.rng.randf() < 0.5:
			ends.reverse()
		# A map's fireplace wall ("chimney_side") wins; else keep the chimney off a gable with a door.
		var want := String(r.get("chimney_side", ""))
		if ends.has(want):
			ends.erase(want)
			ends.push_front(want)
		else:
			for o: Dictionary in h.openings:
				if o["kind"] == "door" and String(o["side"]) == ends[0]:
					ends.reverse()
					break
		h.chimney_side = ends[0]
	var wins: Variant = r["windows"]
	if wins is Array:
		for wv: Variant in wins:
			var wd: Dictionary = wv
			var fl := int(wd.get("floor", 0))
			var sill := h.fb[fl] + (h.ph if fl == 0 else 0.0) + float(wd.get("sill", 0.95))
			h.openings.append({"kind": String(wd.get("kind", "window")), "side": String(wd.get("side", "s")), "s": float(wd.get("at", 0.0)),
				"w": float(wd.get("w", r["win_w"])), "y0": sill, "y1": minf(sill + float(wd.get("h", r["win_h"])), h.ft[fl] - 0.25), "floor": fl, "id": "win"})
		return
	if String(wins) == "none":
		return
	var spacing := float(r.get("win_spacing", 2.9))
	for fl in h.floors:
		for side: String in ["s", "n", "e", "w"]:
			var L := _side_len(h, side, fl)
			var margin := 1.0
			var usable := L - margin * 2.0
			if usable < 0.6:
				continue
			var n := maxi(1, int(floor(usable / spacing)) + 1)
			if usable < spacing * 0.6:
				n = 1
			var gable_side := (h.ridge_x and (side == "e" or side == "w")) or (not h.ridge_x and (side == "n" or side == "s"))
			if gable_side and n > 2:
				n = 2
			var ww := float(r["win_w"]) * (0.85 if fl > 0 else 1.0)
			var wh := float(r["win_h"]) * (0.9 if fl > 0 else 1.0)
			if String(r.get("windows", "")) == "small":
				ww *= 0.7
				wh *= 0.75
			var sill := h.fb[fl] + (h.ph if fl == 0 else 0.0) + (0.95 if fl == 0 else 0.8)
			if String(r.get("windows", "")) == "high":
				sill = h.ft[fl] - 0.35 - wh * 0.75
				wh *= 0.75
			for k in n:
				var s := 0.0 if n == 1 else -usable * 0.5 + usable * float(k) / float(n - 1)
				if side == h.chimney_side and absf(s) < 1.1:
					continue
				var clash := false
				for o: Dictionary in h.openings:
					if String(o["side"]) == side and (o["kind"] == "door" or o["kind"] == "loft") and absf(float(o["s"]) - s) < (float(o["w"]) + ww) * 0.5 + 0.45:
						if fl == 0 or o["kind"] == "loft":
							clash = true
				if clash:
					continue
				if p.rng.randf() < float(r.get("win_skip", 0.12)) and n > 1:
					continue
				h.openings.append({"kind": "window", "side": side, "s": s, "w": ww, "y0": sill, "y1": minf(sill + wh, h.ft[fl] - 0.28), "floor": fl, "id": "win"})


# --- walls ------------------------------------------------------------------------------------------------

static func _floor(h: H, fl: int) -> void:
	var style := h.style
	if style == "stone_timber":
		style = "stone" if fl == 0 else "timber_frame"
	var t: float = WALL_T.get(style, 0.34)
	var y0 := h.fb[fl]
	var y1 := h.ft[fl]
	var wall_key := String(h.m["wall"]) if fl == 0 else String(h.m["upper"])
	for side: String in ["s", "n", "e", "w"]:
		var L := _side_len(h, side, fl)
		var full := side == "s" or side == "n"
		var a := -L * 0.5 - (t * 0.5 if full else -t * 0.5)
		var b := L * 0.5 + (t * 0.5 if full else -t * 0.5)
		var sf := side_frame(h, side, fl)
		var ops := _openings_on(h, side, fl)
		if fl == 0 and h.ph > 0.01:
			var plinth_t := t + 0.1
			_wall_run(h, h.p.body, String(h.m["plinth"]), sf, a - (0.05 if full else -0.05), b + (0.05 if full else -0.05), 0.0, h.ph, -plinth_t * 0.5, plinth_t * 0.5, ops)
			var core := 0.1 if style == "log" else t * 0.5
			_wall_run(h, h.p.body, wall_key, sf, a, b, h.ph, y1, -core, core, ops)
		else:
			_wall_run(h, h.p.body, wall_key, sf, a, b, y0, y1, -t * 0.5, t * 0.5, ops)
		match style:
			"timber_frame":
				_timber_frame(h, sf, L, y0 + (h.ph if fl == 0 else 0.0), y1, t, ops, fl)
			"stone", "plaster":
				_stone_trims(h, sf, ops, t, style)
			"planks":
				_plank_trims(h, sf, L, y0 + (h.ph if fl == 0 else 0.0), y1, t, ops)
			"hall":
				_hall_posts(h, sf, L, h.ph, y1, t, ops)
			"log":
				_logs(h, sf, side, L, h.ph, y1, t, ops)
	match style:
		"timber_frame", "planks", "hall":
			_corner_posts(h, fl, y0 + (h.ph if fl == 0 else 0.0), y1, t)
		"stone", "plaster":
			_quoins(h, fl, y0 + (h.ph if fl == 0 else 0.0), y1, t)
	if fl > 0 and h.jetty > 0.0:
		_jetty(h, fl, t)


static func _openings_on(h: H, side: String, fl: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for o: Dictionary in h.openings:
		if String(o["side"]) == side and (int(o["floor"]) == fl or (fl == 0 and o["kind"] == "door")):
			out.append(o)
	out.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return float(x["s"]) < float(y["s"]))
	return out


## A run of wall from s=a to s=b, y0..y1, depth d0..d1 (side space), with holes for the openings.
static func _wall_run(h: H, mesh: BuildingMesh, key: String, sf: Transform3D, a: float, b: float, y0: float, y1: float, d0: float, d1: float, ops: Array[Dictionary]) -> void:
	var x := a
	for o: Dictionary in ops:
		var s0 := float(o["s"]) - float(o["w"]) * 0.5
		var s1 := float(o["s"]) + float(o["w"]) * 0.5
		var oy0 := float(o["y0"])
		var oy1 := float(o["y1"])
		if oy1 <= y0 or oy0 >= y1 or s1 <= a or s0 >= b:
			continue
		if s0 > x:
			_sbox(mesh, key, sf, x, s0, y0, y1, d0, d1)
		if oy0 > y0:
			_sbox(mesh, key, sf, s0, s1, y0, oy0, d0, d1)
		if oy1 < y1:
			_sbox(mesh, key, sf, s0, s1, oy1, y1, d0, d1)
		x = s1
	if x < b:
		_sbox(mesh, key, sf, x, b, y0, y1, d0, d1)
	var _unused := h


## A box given in side space (s along, y up, d outward).
static func _sbox(mesh: BuildingMesh, key: String, sf: Transform3D, s0: float, s1: float, y0: float, y1: float, d0: float, d1: float) -> void:
	if s1 - s0 < 0.005 or y1 - y0 < 0.005 or d1 - d0 < 0.002:
		return
	var c := Vector3((s0 + s1) * 0.5, (y0 + y1) * 0.5, (d0 + d1) * 0.5)
	mesh.box(key, Transform3D(sf.basis, sf * c), Vector3(s1 - s0, y1 - y0, d1 - d0))


static func _timber_frame(h: H, sf: Transform3D, L: float, yb: float, yt: float, t: float, ops: Array[Dictionary], fl: int) -> void:
	var mesh := h.p.body
	var k := String(h.m["timber"])
	var fo := t * 0.5 + 0.04        # outer face of the timbers
	var fi := t * 0.5 - 0.08        # how deep they sit in the plaster
	var pw := 0.2
	var a := -L * 0.5 + 0.2
	var b := L * 0.5 - 0.2
	_sbox(mesh, k, sf, -L * 0.5, L * 0.5, yb, yb + 0.2, fi, fo)          # sole plate
	_sbox(mesh, k, sf, -L * 0.5, L * 0.5, yt - 0.2, yt, fi, fo)          # wall plate
	var posts: Array[float] = []
	for o: Dictionary in ops:
		posts.append(float(o["s"]) - float(o["w"]) * 0.5 - pw * 0.5)
		posts.append(float(o["s"]) + float(o["w"]) * 0.5 + pw * 0.5)
	posts.append(a)
	posts.append(b)
	posts.sort()
	var filled: Array[float] = []
	var close := bool(h.r.get("close_studding", false)) or (fl > 0 and h.p.rng.randf() < 0.35)
	var max_gap := 0.75 if close else 1.45
	for i in posts.size():
		filled.append(posts[i])
		if i + 1 < posts.size():
			var gap := posts[i + 1] - posts[i]
			if gap > max_gap and not _inside_opening(ops, (posts[i] + posts[i + 1]) * 0.5):
				var n := int(ceil(gap / max_gap)) - 1
				for j in n:
					filled.append(posts[i] + gap * float(j + 1) / float(n + 1))
	var mid_y := yb + 0.95
	for s: float in filled:
		if s < -L * 0.5 + 0.1 or s > L * 0.5 - 0.1:
			continue
		if _inside_opening(ops, s):
			continue
		mesh.ao = 0.9
		_sbox(mesh, k, sf, s - pw * 0.5, s + pw * 0.5, yb + 0.2, yt - 0.2, fi, fo - 0.005)
	mesh.ao = 1.0
	# Mid rails between posts, broken by openings; window heads and sills.
	for i in filled.size() - 1:
		var s0 := filled[i] + pw * 0.5
		var s1 := filled[i + 1] - pw * 0.5
		if s1 - s0 < 0.1 or _inside_opening(ops, (s0 + s1) * 0.5):
			continue
		if not close:
			_sbox(mesh, k, sf, s0, s1, mid_y - 0.08, mid_y + 0.08, fi, fo - 0.01)
	for o: Dictionary in ops:
		var s0 := float(o["s"]) - float(o["w"]) * 0.5
		var s1 := float(o["s"]) + float(o["w"]) * 0.5
		if float(o["y1"]) < yt - 0.25:
			_sbox(mesh, k, sf, s0, s1, float(o["y1"]), float(o["y1"]) + 0.16, fi, fo)
		if o["kind"] == "window":
			_sbox(mesh, k, sf, s0 - 0.06, s1 + 0.06, float(o["y0"]) - 0.14, float(o["y0"]), fi, fo + 0.03)
	# Braces in the end panels, sloping down toward the corners.
	if not close:
		for end: int in [0, 1]:
			var s_corner := a if end == 0 else b
			var s_next := filled[1] if end == 0 else filled[filled.size() - 2]
			if absf(s_next - s_corner) < 0.7 or _inside_opening(ops, (s_corner + s_next) * 0.5):
				continue
			var p0 := sf * Vector3(s_corner + (0.1 if end == 0 else -0.1), yb + 0.2, (fi + fo) * 0.5)
			var p1 := sf * Vector3(s_next - (0.1 if end == 0 else -0.1), yt - 0.2, (fi + fo) * 0.5)
			if h.p.rng.randf() < 0.5:
				p0 = sf * Vector3(s_corner + (0.1 if end == 0 else -0.1), yt - 0.2, (fi + fo) * 0.5)
				p1 = sf * Vector3(s_next - (0.1 if end == 0 else -0.1), yb + 0.2, (fi + fo) * 0.5)
			mesh.beam(k, p0, p1, 0.17, fo - fi - 0.02, sf.basis.z)


static func _inside_opening(ops: Array[Dictionary], s: float) -> bool:
	for o: Dictionary in ops:
		if absf(s - float(o["s"])) < float(o["w"]) * 0.5:
			return true
	return false


static func _corner_posts(h: H, fl: int, yb: float, yt: float, t: float) -> void:
	var j := h.jetty if fl > 0 else 0.0
	var sz := t + 0.1
	for cx: float in [-1.0, 1.0]:
		for cz: float in [-1.0, 1.0]:
			var c := Vector3(cx * h.W * 0.5, (yb + yt) * 0.5, cz * (h.D * 0.5 + j))
			h.p.body.box(String(h.m["timber"]), Transform3D(Basis.IDENTITY, c), Vector3(sz, yt - yb, sz))


static func _quoins(h: H, fl: int, yb: float, yt: float, t: float) -> void:
	var k := String(h.m["trim"])
	var course := 0.32
	var n := int(floor((yt - yb) / course))
	for cx: float in [-1.0, 1.0]:
		for cz: float in [-1.0, 1.0]:
			for i in n:
				var long_x := (i % 2 == 0) == (cx * cz > 0.0)
				var a := 0.68 if long_x else 0.42
				var b := 0.42 if long_x else 0.68
				var ox := cx * (h.W * 0.5 + t * 0.5 + 0.025 - a * 0.5)
				var oz := cz * (h.D * 0.5 + t * 0.5 + 0.025 - b * 0.5)
				var y := yb + course * (float(i) + 0.5)
				h.p.body.box(k, Transform3D(Basis.IDENTITY, Vector3(ox, y, oz)), Vector3(a, course - 0.012, b))
	var _unused := fl


static func _stone_trims(h: H, sf: Transform3D, ops: Array[Dictionary], t: float, style: String) -> void:
	var k := String(h.m["trim"]) if style == "stone" or h.p.rng.randf() < 0.5 else String(h.m["timber"])
	var fo := t * 0.5 + 0.03
	var fi := t * 0.5 - 0.1
	for o: Dictionary in ops:
		var s0 := float(o["s"]) - float(o["w"]) * 0.5
		var s1 := float(o["s"]) + float(o["w"]) * 0.5
		var y0 := float(o["y0"])
		var y1 := float(o["y1"])
		_sbox(h.p.body, k, sf, s0 - 0.22, s1 + 0.22, y1, y1 + 0.26, fi, fo)          # lintel
		_sbox(h.p.body, k, sf, s0 - 0.2, s0, y0, y1, fi, fo - 0.01)                   # jambs
		_sbox(h.p.body, k, sf, s1, s1 + 0.2, y0, y1, fi, fo - 0.01)
		if o["kind"] == "window":
			_sbox(h.p.body, k, sf, s0 - 0.12, s1 + 0.12, y0 - 0.12, y0, fi, fo + 0.05)  # sill with a drip edge


static func _plank_trims(h: H, sf: Transform3D, L: float, yb: float, yt: float, t: float, ops: Array[Dictionary]) -> void:
	var k := String(h.m["timber"])
	var fo := t * 0.5 + 0.035
	var fi := t * 0.5 - 0.02
	var girt_ys: Array[float] = [yb + 0.15, (yb + yt) * 0.5, yt - 0.12]
	for gy: float in girt_ys:
		var x := -L * 0.5
		for o: Dictionary in ops:
			var s0 := float(o["s"]) - float(o["w"]) * 0.5 - 0.1
			var s1 := float(o["s"]) + float(o["w"]) * 0.5 + 0.1
			if gy > float(o["y0"]) - 0.1 and gy < float(o["y1"]) + 0.1:
				_sbox(h.p.body, k, sf, x, s0, gy - 0.08, gy + 0.08, fi, fo)
				x = s1
		_sbox(h.p.body, k, sf, x, L * 0.5, gy - 0.08, gy + 0.08, fi, fo)
	for o: Dictionary in ops:
		var s0 := float(o["s"]) - float(o["w"]) * 0.5
		var s1 := float(o["s"]) + float(o["w"]) * 0.5
		_sbox(h.p.body, k, sf, s0 - 0.13, s0, float(o["y0"]), float(o["y1"]) + 0.13, fi, fo + 0.01)
		_sbox(h.p.body, k, sf, s1, s1 + 0.13, float(o["y0"]), float(o["y1"]) + 0.13, fi, fo + 0.01)
		_sbox(h.p.body, k, sf, s0 - 0.13, s1 + 0.13, float(o["y1"]), float(o["y1"]) + 0.13, fi, fo + 0.01)


static func _hall_posts(h: H, sf: Transform3D, L: float, yb: float, yt: float, t: float, ops: Array[Dictionary]) -> void:
	var k := String(h.m["timber"])
	var n := maxi(2, int(round(L / 2.3)))
	var fo := t * 0.5 + 0.1
	var fi := t * 0.5 - 0.1
	for i in range(1, n):
		var s := -L * 0.5 + L * float(i) / float(n)
		if _inside_opening(ops, s) or _inside_opening(ops, s - 0.2) or _inside_opening(ops, s + 0.2):
			continue
		_sbox(h.p.body, k, sf, s - 0.17, s + 0.17, yb, yt, fi, fo)
	_sbox(h.p.body, k, sf, -L * 0.5, L * 0.5, yt - 0.28, yt, fi, fo + 0.02)
	for o: Dictionary in ops:
		var s0 := float(o["s"]) - float(o["w"]) * 0.5
		var s1 := float(o["s"]) + float(o["w"]) * 0.5
		_sbox(h.p.body, k, sf, s0 - 0.2, s0, 0.0, float(o["y1"]) + 0.25, fi, fo)
		_sbox(h.p.body, k, sf, s1, s1 + 0.2, 0.0, float(o["y1"]) + 0.25, fi, fo)
		_sbox(h.p.body, k, sf, s0 - 0.35, s1 + 0.35, float(o["y1"]), float(o["y1"]) + 0.28, fi, fo + 0.03)


static func _logs(h: H, sf: Transform3D, side: String, L: float, yb: float, yt: float, t: float, ops: Array[Dictionary]) -> void:
	var k := String(h.m["log"])
	var rad := 0.17
	var step := rad * 1.85
	var offset := 0.0 if (side == "s" or side == "n") else step * 0.5
	var y := yb + rad + offset
	var over := 0.32
	while y < yt - rad * 0.5:
		var a := -L * 0.5 - over
		var b := L * 0.5 + over
		var x := a
		for o: Dictionary in ops:
			if y + rad > float(o["y0"]) and y - rad < float(o["y1"]):
				var s0 := float(o["s"]) - float(o["w"]) * 0.5
				if s0 > x:
					h.p.body.cyl(k, sf * Vector3(x, y, 0.0), sf * Vector3(s0, y, 0.0), rad, rad * 0.97, 9, true, true, 0.04)
				x = float(o["s"]) + float(o["w"]) * 0.5
		if b > x:
			h.p.body.cyl(k, sf * Vector3(x, y, 0.0), sf * Vector3(b, y, 0.0), rad, rad * 0.97, 9, true, true, 0.04)
		y += step
	for o: Dictionary in ops:
		var s0 := float(o["s"]) - float(o["w"]) * 0.5
		var s1 := float(o["s"]) + float(o["w"]) * 0.5
		_sbox(h.p.body, String(h.m["timber"]), sf, s0 - 0.08, s0, float(o["y0"]), float(o["y1"]), -t * 0.5 - 0.06, t * 0.5 + 0.06)
		_sbox(h.p.body, String(h.m["timber"]), sf, s1, s1 + 0.08, float(o["y0"]), float(o["y1"]), -t * 0.5 - 0.06, t * 0.5 + 0.06)


static func _jetty(h: H, fl: int, t: float) -> void:
	var k := String(h.m["timber"])
	var y := h.fb[fl]
	for side: String in ["s", "n"]:
		var sf := side_frame(h, side, fl)
		_sbox(h.p.body, k, sf, -h.W * 0.5 - t * 0.5, h.W * 0.5 + t * 0.5, y - 0.26, y, -t * 0.5, t * 0.5 + 0.05)  # bressumer
		var n := int(h.W / 0.6)
		for i in n + 1:
			var s := -h.W * 0.5 + h.W * float(i) / float(n)
			_sbox(h.p.detail, k, sf, s - 0.07, s + 0.07, y - 0.4, y - 0.26, -h.jetty - t * 0.5, t * 0.5)
	# Floor between: the e/w walls of the jettied floor stand on the joists; close the soffit under them.
	for side: String in ["s", "n"]:
		var sgn := 1.0 if side == "s" else -1.0
		var z0 := sgn * (h.D * 0.5 + t * 0.5)
		var z1 := sgn * (h.D * 0.5 + h.jetty + t * 0.5)
		h.p.body.box_mm(String(h.m["timber"]), Vector3(-h.W * 0.5 - t * 0.5, y - 0.3, minf(z0, z1)), Vector3(h.W * 0.5 + t * 0.5, y - 0.26, maxf(z0, z1)))


# --- roof -------------------------------------------------------------------------------------------------

## Roof frame: ridge along local x. Returns {xf, len, span}.
static func _roof_frame(h: H) -> Dictionary:
	var top := h.floors - 1
	var j := h.jetty if top > 0 else 0.0
	if h.ridge_x:
		return {"xf": Transform3D.IDENTITY, "len": h.W, "span": h.D + j * 2.0}
	return {"xf": Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3.ZERO), "len": h.D + j * 2.0, "span": h.W}


static func _roof(h: H) -> void:
	var r := h.r
	var rf := _roof_frame(h)
	var xf: Transform3D = rf["xf"]
	var Lr := float(rf["len"])
	var Sp := float(rf["span"])
	var style := h.style if h.style != "stone_timber" else "timber_frame"
	var t: float = WALL_T.get(style, 0.34)
	var roof_set := String(h.m["roof"]).split("#")[0]
	var pitch := deg_to_rad(float(r["pitch"]) + h.p.rng.randf_range(-3.0, 3.0))
	if roof_set == "slate" or roof_set == "tile":
		pitch = minf(pitch, deg_to_rad(44.0))
	var tn := tan(pitch)
	var th := float(r.get("roof_th", ROOF_TH.get(roof_set, 0.12)))
	var th_v := th / cos(pitch)
	var o := float(r["overhang"]) + (0.15 if roof_set.begins_with("thatch") else 0.0)
	var hs := Sp * 0.5 + t * 0.5
	var E := h.E
	var yE := E - o * tn
	var yR := E + hs * tn
	var Ze := hs + o
	var kind := String(r["roof"])
	var X := Lr * 0.5 + t * 0.5 + (o if kind == "hip" else o * 0.75)
	var key := String(h.m["roof"])
	h.p.height = yR + th_v
	var planes: Array[PackedVector3Array] = []
	var ridge_a := Vector3(-X, yR, 0)
	var ridge_b := Vector3(X, yR, 0)
	if kind == "hip":
		var xr := maxf(0.0, X - Ze)
		ridge_a = Vector3(-xr, yR, 0)
		ridge_b = Vector3(xr, yR, 0)
		if xr > 0.01:
			planes.append(PackedVector3Array([Vector3(-X, yE, Ze), Vector3(X, yE, Ze), Vector3(xr, yR, 0), Vector3(-xr, yR, 0)]))
			planes.append(PackedVector3Array([Vector3(X, yE, -Ze), Vector3(-X, yE, -Ze), Vector3(-xr, yR, 0), Vector3(xr, yR, 0)]))
		else:
			planes.append(PackedVector3Array([Vector3(-X, yE, Ze), Vector3(X, yE, Ze), Vector3(0, yR, 0)]))
			planes.append(PackedVector3Array([Vector3(X, yE, -Ze), Vector3(-X, yE, -Ze), Vector3(0, yR, 0)]))
		planes.append(PackedVector3Array([Vector3(X, yE, Ze), Vector3(X, yE, -Ze), Vector3(xr, yR, 0)]))
		planes.append(PackedVector3Array([Vector3(-X, yE, -Ze), Vector3(-X, yE, Ze), Vector3(-xr, yR, 0)]))
	elif kind == "lean_to":
		var yh := E + Sp * tn
		yE = E - o * tn
		h.p.height = yh + th_v
		planes.append(PackedVector3Array([Vector3(-X, yE, Ze), Vector3(X, yE, Ze), Vector3(X, yh + (t * 0.5 + 0.1) * tn, -hs - 0.1), Vector3(-X, yh + (t * 0.5 + 0.1) * tn, -hs - 0.1)]))
		_gable_wall(h, xf, Lr, t, E, hs, yh, true)
	else:
		planes.append(PackedVector3Array([Vector3(-X, yE, Ze), Vector3(X, yE, Ze), Vector3(X, yR, 0), Vector3(-X, yR, 0)]))
		planes.append(PackedVector3Array([Vector3(X, yE, -Ze), Vector3(-X, yE, -Ze), Vector3(-X, yR, 0), Vector3(X, yR, 0)]))
		_gable_wall(h, xf, Lr, t, E, hs, yR, false)
	if h.state == "burned":
		_rafters(h, xf, X, Ze, yE, yR, tn, kind, "timber", 0.55, 1.0)
		# One corner of thatch or shingle survived.
		var part: Array[PackedVector3Array] = []
		if kind != "hip" and kind != "lean_to":
			part.append(PackedVector3Array([Vector3(X - 2.2, yE, Ze), Vector3(X, yE, Ze), Vector3(X, yE + (Ze - 1.6) * tn, 1.6), Vector3(X - 2.2, yE + (Ze - 1.6) * tn, 1.6)]))
		_roof_planes(h, part, key, xf, th_v)
		return
	if h.state == "repair":
		var cut := -X * 0.15
		var kept: Array[PackedVector3Array] = []
		for pl: PackedVector3Array in planes:
			kept.append(_clip_x(pl, cut, true))
		_roof_planes(h, kept, key, xf, th_v)
		_rafters(h, xf, X, Ze, yE, yR, tn, kind, "timber_new", 0.0, cut)
		return
	_roof_planes(h, planes, key, xf, th_v)
	# Ridge and hips.
	var cap_key := key
	var cap_w := 0.26
	if roof_set.begins_with("thatch"):
		cap_key = h.p.tinted("thatch_old") if roof_set == "thatch" else key
		cap_w = 0.55
	elif roof_set == "slate":
		cap_key = String(h.m["trim"])
	if kind != "lean_to":
		var ra := xf * (ridge_a + Vector3(-0.05 if kind != "hip" else 0.0, th_v, 0))
		var rb := xf * (ridge_b + Vector3(0.05 if kind != "hip" else 0.0, th_v, 0))
		if ra.distance_to(rb) > 0.05:
			h.p.body.beam(cap_key, ra, rb, cap_w, cap_w, (xf.basis * Vector3(0, 1, 1)).normalized())
		if kind == "hip":
			for c: Vector3 in [Vector3(X, yE, Ze), Vector3(X, yE, -Ze), Vector3(-X, yE, Ze), Vector3(-X, yE, -Ze)]:
				var end := ridge_b if c.x > 0.0 else ridge_a
				h.p.body.beam(cap_key, xf * (c + Vector3(0, th_v, 0)), xf * (end + Vector3(0, th_v, 0)), cap_w * 0.8, cap_w * 0.8)
	if bool(r.get("horns", false)) and kind == "gable":
		for sx: float in [-1.0, 1.0]:
			var x0 := sx * (X - 0.05)
			for sz: float in [-1.0, 1.0]:
				var a := xf * Vector3(x0, yR - 1.4 * tn + th_v, sz * 1.4)
				var b := xf * Vector3(x0, yR + th_v + 1.25, -sz * 1.15)
				h.p.body.beam(String(h.m["timber"]), a, b, 0.22, 0.08, xf.basis.x)
	if bool(r.get("louvre", false)) and kind == "gable":
		var lx := X * 0.3
		h.p.body.box_mm("dark", xf * Vector3(-lx, yR + th_v - 0.2, -0.55), xf * Vector3(lx, yR + th_v + 0.45, 0.55))
		var lplanes: Array[PackedVector3Array] = []
		var ly := yR + th_v + 0.45
		lplanes.append(PackedVector3Array([Vector3(-lx - 0.3, ly, 1.0), Vector3(lx + 0.3, ly, 1.0), Vector3(lx + 0.3, ly + 0.85 * tn * 0.6, 0), Vector3(-lx - 0.3, ly + 0.85 * tn * 0.6, 0)]))
		lplanes.append(PackedVector3Array([Vector3(lx + 0.3, ly, -1.0), Vector3(-lx - 0.3, ly, -1.0), Vector3(-lx - 0.3, ly + 0.85 * tn * 0.6, 0), Vector3(lx + 0.3, ly + 0.85 * tn * 0.6, 0)]))
		_roof_planes(h, lplanes, key, xf, 0.1)
		h.p.height = maxf(h.p.height, ly + 0.85 * tn * 0.6 + 0.1)
	if bool(r.get("bargeboards", roof_set != "thatch" and roof_set != "thatch_old")) and kind == "gable":
		for sx: float in [-1.0, 1.0]:
			for sz: float in [-1.0, 1.0]:
				var a := xf * Vector3(sx * (X - 0.03), yE - 0.05, sz * Ze)
				var b := xf * Vector3(sx * (X - 0.03), yR - 0.02, 0.0)
				h.p.body.beam(String(h.m["timber"]), a, b, 0.24, 0.06, xf.basis.x)


## Clips a roof plane polygon to x <= cut (keep_low) or x >= cut.
static func _clip_x(pl: PackedVector3Array, cut: float, keep_high: bool) -> PackedVector3Array:
	var out := PackedVector3Array()
	var n := pl.size()
	for i in n:
		var a := pl[i]
		var b := pl[(i + 1) % n]
		var ina := a.x >= cut if keep_high else a.x <= cut
		var inb := b.x >= cut if keep_high else b.x <= cut
		if ina:
			out.append(a)
		if ina != inb:
			var t := (cut - a.x) / (b.x - a.x)
			out.append(a.lerp(b, t))
	return out


static func _roof_planes(h: H, planes: Array[PackedVector3Array], key: String, xf: Transform3D, th_v: float) -> void:
	var up := Vector3(0, th_v, 0)
	# Edges shared by two planes (ridge, hips) get no side faces.
	var shared: Dictionary = {}
	for pl: PackedVector3Array in planes:
		for i in pl.size():
			var k := _edge_key(pl[i], pl[(i + 1) % pl.size()])
			shared[k] = int(shared.get(k, 0)) + 1
	for pl: PackedVector3Array in planes:
		if pl.size() < 3:
			continue
		var top := PackedVector3Array()
		var bottom := PackedVector3Array()
		for v: Vector3 in pl:
			top.append(xf * (v + up))
		for i in range(pl.size() - 1, -1, -1):
			bottom.append(xf * pl[i])
		h.p.body.exposure = 1.0
		h.p.body.poly(key, top)
		h.p.body.exposure = 0.0
		h.p.body.ao = 0.55
		h.p.body.poly(key, bottom, false)
		h.p.body.ao = 1.0
		for i in pl.size():
			var a := pl[i]
			var b := pl[(i + 1) % pl.size()]
			if int(shared.get(_edge_key(a, b), 0)) > 1:
				continue
			h.p.body.quad(key, xf * a, xf * b, xf * (b + up), xf * (a + up))
		h.p.body.exposure = 1.0


static func _edge_key(a: Vector3, b: Vector3) -> String:
	var s1 := "%.2f,%.2f,%.2f" % [a.x, a.y, a.z]
	var s2 := "%.2f,%.2f,%.2f" % [b.x, b.y, b.z]
	return s1 + "|" + s2 if s1 < s2 else s2 + "|" + s1


static func _gable_wall(h: H, xf: Transform3D, Lr: float, t: float, E: float, hs: float, y_top: float, lean: bool) -> void:
	var top := h.floors - 1
	var key := String(h.m["upper"]) if top > 0 or h.style != "stone_timber" else String(h.m["wall"])
	if h.style == "stone_timber":
		key = String(h.m["upper"])
	var tim := String(h.m["timber"])
	for sx: float in [-1.0, 1.0]:
		var x0 := sx * (Lr * 0.5 + t * 0.5)
		var pts := PackedVector3Array()
		if lean:
			if sx > 0.0:
				pts = PackedVector3Array([Vector3(x0, E, hs), Vector3(x0, E, -hs), Vector3(x0, y_top, -hs)])
			else:
				pts = PackedVector3Array([Vector3(x0, E, -hs), Vector3(x0, E, hs), Vector3(x0, y_top, -hs)])
		elif sx > 0.0:
			pts = PackedVector3Array([Vector3(x0, E, hs), Vector3(x0, E, -hs), Vector3(x0, y_top, 0)])
		else:
			pts = PackedVector3Array([Vector3(x0, E, -hs), Vector3(x0, E, hs), Vector3(x0, y_top, 0)])
		var w := PackedVector3Array()
		for v: Vector3 in pts:
			w.append(xf * v)
		h.p.body.slab(key, w, t)
		if lean and sx > 0.0:
			var c := Vector3(0.0, (E + y_top) * 0.5, -hs + t * 0.5)
			h.p.body.box(key, Transform3D(xf.basis, xf * c), Vector3(Lr + t, y_top - E, t))
		var gstyle := h.style if h.style != "stone_timber" else "timber_frame"
		if gstyle == "timber_frame" and not lean:
			var d := sx * 0.04
			h.p.body.beam(tim, xf * Vector3(x0 + d, E, 0), xf * Vector3(x0 + d, y_top - 0.15, 0), 0.2, 0.12, xf.basis.x)
			var cy := E + (y_top - E) * 0.42
			var cz := hs * (1.0 - 0.42)
			h.p.body.beam(tim, xf * Vector3(x0 + d, cy, -cz), xf * Vector3(x0 + d, cy, cz), 0.18, 0.12, xf.basis.x)
			h.p.body.beam(tim, xf * Vector3(x0 + d, E + 0.1, -hs + 0.25), xf * Vector3(x0 + d, cy, -cz * 0.35), 0.15, 0.1, xf.basis.x)
			h.p.body.beam(tim, xf * Vector3(x0 + d, E + 0.1, hs - 0.25), xf * Vector3(x0 + d, cy, cz * 0.35), 0.15, 0.1, xf.basis.x)
			h.p.body.box(tim, Transform3D(xf.basis, xf * Vector3(x0 + d, E + 0.1, 0)), Vector3(0.12, 0.2, hs * 2.0 + t))
		# Loft doors and gable vents (barns, halls).
		for o: Dictionary in h.openings:
			if o["kind"] != "loft":
				continue
			var side_x := ("e" if sx > 0.0 else "w") if h.ridge_x else ("s" if sx > 0.0 else "n")
			if String(o["side"]) != side_x:
				continue
			var sf := side_frame(h, side_x, 0)
			var s0 := float(o["s"]) - float(o["w"]) * 0.5
			var s1 := float(o["s"]) + float(o["w"]) * 0.5
			_sbox(h.p.body, "dark", sf, s0, s1, float(o["y0"]), float(o["y1"]), t * 0.5 - 0.02, t * 0.5 + 0.005)
			_sbox(h.p.body, tim, sf, s0 - 0.12, s0, float(o["y0"]) - 0.1, float(o["y1"]) + 0.12, t * 0.5 - 0.05, t * 0.5 + 0.06)
			_sbox(h.p.body, tim, sf, s1, s1 + 0.12, float(o["y0"]) - 0.1, float(o["y1"]) + 0.12, t * 0.5 - 0.05, t * 0.5 + 0.06)
			_sbox(h.p.body, tim, sf, s0 - 0.12, s1 + 0.12, float(o["y1"]), float(o["y1"]) + 0.12, t * 0.5 - 0.05, t * 0.5 + 0.06)
			_sbox(h.p.body, tim, sf, s0 - 0.12, s1 + 0.12, float(o["y0"]) - 0.12, float(o["y0"]), t * 0.5 - 0.05, t * 0.5 + 0.08)
			# The loft door stands open against the wall; a hoist beam sticks out above.
			_sbox(h.p.detail, String(h.m["door"]), sf, s1 + 0.12, s1 + 0.12 + float(o["w"]) * 0.5, float(o["y0"]), float(o["y1"]), t * 0.5 + 0.06, t * 0.5 + 0.11)
			_sbox(h.p.body, tim, sf, float(o["s"]) - 0.1, float(o["s"]) + 0.1, float(o["y1"]) + 0.35, float(o["y1"]) + 0.55, -0.2, t * 0.5 + 1.1)


static func _rafters(h: H, xf: Transform3D, X: float, Ze: float, yE: float, yR: float, tn: float, kind: String, mat: String, missing: float, x_max: float) -> void:
	var key := h.p.tinted(mat)
	var x := -X + 0.3
	h.p.body.beam(key, xf * Vector3(-X + 0.1, yR - 0.1, 0), xf * Vector3(minf(X - 0.1, x_max), yR - 0.1, 0), 0.2, 0.24)
	while x < minf(X, x_max) - 0.2:
		for sz: float in [-1.0, 1.0]:
			if h.p.rng.randf() < missing:
				continue
			var a := Vector3(x, yE + 0.08, sz * (Ze - 0.1))
			var b := Vector3(x, yR - 0.05, 0.0)
			if missing > 0.0 and h.p.rng.randf() < 0.35:
				b = a.lerp(b, h.p.rng.randf_range(0.35, 0.75)) + Vector3(0, -0.25, 0)
			h.p.body.beam(key, xf * a, xf * b, 0.11, 0.17, xf.basis.x)
		x += 0.62
	for sz: float in [-1.0, 1.0]:
		for f: float in [0.33, 0.66]:
			if missing > 0.0 and h.p.rng.randf() < 0.4:
				continue
			var z := sz * Ze * (1.0 - f)
			var y := yE + (Ze - absf(z)) * tn + 0.12
			h.p.body.beam(key, xf * Vector3(-X + 0.1, y, z), xf * Vector3(minf(X - 0.1, x_max), y, z), 0.14, 0.16)
	var _unused := kind


# --- chimney, porch, doors, windows -------------------------------------------------------------------------

static func _chimney(h: H) -> void:
	var rf := _roof_frame(h)
	var xf: Transform3D = rf["xf"]
	var Lr := float(rf["len"])
	var t: float = WALL_T.get(h.style if h.style != "stone_timber" else "stone", 0.34)
	var k := String(h.m["chimney"])
	var top := h.p.height + h.p.rng.randf_range(0.45, 0.85)
	var cw := 1.25
	var cd := 0.8
	var base := Vector3.ZERO
	if String(h.r["chimney"]) == "gable" and String(h.r["roof"]) == "gable":
		var sx := 1.0 if (h.chimney_side == "e" or h.chimney_side == "s") else -1.0
		var x := sx * (Lr * 0.5 + t * 0.5 + cd * 0.5 - 0.02)
		var z := h.p.rng.randf_range(-0.6, 0.6)
		var shoulder := h.E * 0.75
		h.p.body.box(k, Transform3D(xf.basis, xf * Vector3(x, shoulder * 0.5, z)), Vector3(cd, shoulder, cw + 0.4))
		h.p.body.beam(k, xf * Vector3(x - sx * 0.1, shoulder - 0.01, z), xf * Vector3(x - sx * 0.1, top, z), cw * 0.62, cd * 0.85)
		base = xf * Vector3(x - sx * 0.1, top, z)
	else:
		var x := float(rf["len"]) * h.p.rng.randf_range(-0.25, 0.25)
		var z := h.p.rng.randf_range(-0.5, 0.5)
		h.p.body.box(k, Transform3D(xf.basis, xf * Vector3(x, (h.E - 0.3 + top) * 0.5, z)), Vector3(cw * 0.7, top - h.E + 0.3, cd))
		base = xf * Vector3(x, top, z)
	h.p.body.box(String(h.m["trim"]), Transform3D(xf.basis, base + Vector3(0, 0.06, 0)), Vector3(cd + 0.12, 0.12, cw * 0.62 + 0.12))
	var pots := h.p.rng.randi_range(1, 2)
	for i in pots:
		var off := xf.basis * Vector3(0, 0, (float(i) - float(pots - 1) * 0.5) * 0.32)
		h.p.detail.cyl("tile", base + off + Vector3(0, 0.1, 0), base + off + Vector3(0, 0.45, 0), 0.11, 0.09, 8, false, true)
	h.p.extras.append({"kind": "smoke", "at": base + Vector3(0, 0.5, 0)})
	h.p.height = maxf(h.p.height, top + 0.45)


static func _porch(h: H) -> void:
	var door: Dictionary = {}
	for o: Dictionary in h.openings:
		if o["kind"] == "door":
			door = o
			break
	if door.is_empty():
		return
	var side := String(door["side"])
	var sf := side_frame(h, side, 0)
	var t: float = WALL_T.get(h.style if h.style != "stone_timber" else "stone", 0.34)
	var depth := float(h.r.get("porch_depth", 1.7))
	var half := float(door["w"]) * 0.5 + float(h.r.get("porch_wide", 0.75))
	var s := float(door["s"])
	var post_h := float(door["y1"]) + 0.35
	var k := String(h.m["timber"])
	for sx: float in [-1.0, 1.0]:
		var base := sf * Vector3(s + sx * half, 0.0, t * 0.5 + depth)
		h.p.body.box(String(h.m["plinth"]), Transform3D(sf.basis, base + Vector3(0, 0.08, 0)), Vector3(0.42, 0.16, 0.42))
		h.p.body.box(k, Transform3D(sf.basis, base + Vector3(0, 0.16 + (post_h - 0.16) * 0.5, 0)), Vector3(0.2, post_h - 0.16, 0.2))
		h.p.body.beam(k, sf * Vector3(s + sx * half, post_h - 0.6, t * 0.5 + depth), sf * Vector3(s + sx * (half - 0.45), post_h - 0.05, t * 0.5 + depth), 0.12, 0.12, sf.basis.z)
	_sbox(h.p.body, k, sf, s - half - 0.2, s + half + 0.2, post_h - 0.02, post_h + 0.18, t * 0.5 + depth - 0.1, t * 0.5 + depth + 0.1)
	var tn := tan(deg_to_rad(24.0))
	var yl := post_h + 0.18
	var yh := yl + (depth + 0.3) * tn
	var key := String(h.m["roof"]) if not String(h.m["roof"]).begins_with("thatch") else h.p.tinted("shingle")
	var a := Vector3(s - half - 0.4, yl - 0.3 * tn, t * 0.5 + depth + 0.35)
	var pl := PackedVector3Array([sf * a, sf * Vector3(s + half + 0.4, a.y, a.z), sf * Vector3(s + half + 0.4, yh, t * 0.5), sf * Vector3(s - half - 0.4, yh, t * 0.5)])
	var planes: Array[PackedVector3Array] = [pl]
	_roof_planes(h, planes, key, Transform3D.IDENTITY, 0.1)
	if bool(h.r.get("bench", true)):
		_sbox(h.p.body, k, sf, s + float(door["w"]) * 0.5 + 0.25, s + half - 0.15, 0.42, 0.48, t * 0.5 + 0.1, t * 0.5 + 0.5)
		_sbox(h.p.body, k, sf, s + half - 0.3, s + half - 0.22, 0.0, 0.42, t * 0.5 + 0.15, t * 0.5 + 0.45)
		_sbox(h.p.body, k, sf, s + float(door["w"]) * 0.5 + 0.3, s + float(door["w"]) * 0.5 + 0.38, 0.0, 0.42, t * 0.5 + 0.15, t * 0.5 + 0.45)


static func _doors_and_windows(h: H) -> void:
	var looted := h.state == "looted"
	var burned := h.state == "burned"
	for o: Dictionary in h.openings:
		var fl := int(o["floor"])
		var style := h.style
		if style == "stone_timber":
			style = "stone" if fl <= 0 else "timber_frame"
		var t: float = WALL_T.get(style, 0.34)
		var side := String(o["side"])
		var sf := side_frame(h, side, maxi(fl, 0))
		var s0 := float(o["s"]) - float(o["w"]) * 0.5
		var s1 := float(o["s"]) + float(o["w"]) * 0.5
		var y0 := float(o["y0"])
		var y1 := float(o["y1"])
		if o["kind"] == "door":
			_sbox(h.p.body, String(h.m["trim"]), sf, s0, s1, 0.0, 0.05, -t * 0.5, t * 0.5)   # threshold
			var frame := String(h.m["timber"])
			_sbox(h.p.body, frame, sf, s0, s0 + 0.1, 0.05, y1, t * 0.5 - 0.2, t * 0.5 - 0.06)
			_sbox(h.p.body, frame, sf, s1 - 0.1, s1, 0.05, y1, t * 0.5 - 0.2, t * 0.5 - 0.06)
			_sbox(h.p.body, frame, sf, s0, s1, y1 - 0.1, y1, t * 0.5 - 0.2, t * 0.5 - 0.06)
			if burned:
				continue
			var open := float(o.get("open", 0.0))
			var broken := looted and h.p.rng.randf() < 0.6
			if looted:
				open = maxf(open, h.p.rng.randf_range(0.55, 1.0))
			var leaves := 2 if bool(o.get("double", false)) else 1
			var lw := (s1 - s0 - 0.2) / float(leaves)
			if broken and leaves == 1 and fl <= 0 and h.p.rng.randf() < 0.55:
				# Forced off its hinges: the door lies in the yard (it no longer swings).
				h.torn.append({"sf": sf, "s": float(o["s"]), "w": lw, "h": y1 - 0.16, "t": t})
				h.p.anchors.append({"id": String(o["id"]), "side": side, "at": sf * Vector3(float(o["s"]), 0.0, t * 0.5 + 0.6), "width": float(o["w"]),
					"facing": sf.basis.z})
				continue
			for li in leaves:
				var left := li == 0
				var hinge_s := s0 + 0.1 if left else s1 - 0.1
				var hinge := Transform3D(sf.basis, sf * Vector3(hinge_s, 0.06, t * 0.5 - 0.14))
				var leaf := _door_leaf(h, lw, y1 - 0.16, broken and li == 0, not left)
				h.p.doors.append({"mesh": leaf, "hinge": hinge, "open": open, "swing": 82.0 if not broken else 104.0, "sign": (1.0 if left else -1.0) * (-1.0 if bool(h.r.get("doors_out", false)) else 1.0),
					"id": String(o["id"]), "side": side, "center": sf * Vector3(float(o["s"]), 0.0, t * 0.5), "width": float(o["w"])})
			h.p.anchors.append({"id": String(o["id"]), "side": side, "at": sf * Vector3(float(o["s"]), 0.0, t * 0.5 + 0.6), "width": float(o["w"]),
				"facing": sf.basis.z})
			if bool(h.r.get("door_lantern", false)) and fl <= 0 and not looted:
				var ls := s1 + 0.32
				if ls > _side_len(h, side, 0) * 0.5 - 0.3:
					ls = s0 - 0.32
				_door_lantern(h, sf, ls, minf(y1 + 0.15, h.ft[0] - 0.25), t)
				h.r["door_lantern"] = false   # one lantern, by the first door
			continue
		if o["kind"] == "loft":
			continue
		# Windows: glass set back in the reveal, muntins, frame, shutters.
		h.p.body.ao = 0.8
		_sbox(h.p.body, "dark" if burned else "glass", sf, s0, s1, y0, y1, t * 0.5 - 0.16, t * 0.5 - 0.13)
		h.p.body.ao = 1.0
		var tim := String(h.m["timber"])
		if not burned:
			_sbox(h.p.detail, tim, sf, float(o["s"]) - 0.025, float(o["s"]) + 0.025, y0, y1, t * 0.5 - 0.13, t * 0.5 - 0.09)
			_sbox(h.p.detail, tim, sf, s0, s1, (y0 + y1) * 0.5 - 0.025, (y0 + y1) * 0.5 + 0.025, t * 0.5 - 0.13, t * 0.5 - 0.09)
		if style == "planks" or style == "log" or style == "hall":
			_sbox(h.p.body, tim, sf, s0 - 0.06, s1 + 0.06, y0 - 0.08, y0, t * 0.5 - 0.15, t * 0.5 + 0.07)
		var mode := String(h.r["shutters"])
		if mode == "maybe":
			mode = "open" if h.p.rng.randf() < 0.65 else "none"
		if looted and h.p.rng.randf() < 0.7:
			mode = "broken"
		if burned or mode == "none" or o["kind"] == "slit":
			continue
		var sk := String(h.m["shutter"])
		var hw := (s1 - s0) * 0.5
		var sd0 := t * 0.5 + 0.035
		var sd1 := t * 0.5 + 0.075
		if mode == "closed":
			_sbox(h.p.detail, sk, sf, s0, float(o["s"]) - 0.005, y0, y1, sd0, sd1)
			_sbox(h.p.detail, sk, sf, float(o["s"]) + 0.005, s1, y0, y1, sd0, sd1)
		elif mode == "broken":
			_sbox(h.p.detail, sk, sf, s0 - hw - 0.04, s0 - 0.04, y0, y1, sd0, sd1)
			var c := sf * Vector3(s1 + hw * 0.6, y0 + (y1 - y0) * 0.38, t * 0.5 + 0.08)
			var tilt := Basis(sf.basis.z, deg_to_rad(h.p.rng.randf_range(-28.0, -14.0)))
			h.p.detail.box(sk, Transform3D(tilt * sf.basis, c), Vector3(hw, y1 - y0, 0.04))
		else:
			_sbox(h.p.detail, sk, sf, s0 - hw - 0.04, s0 - 0.04, y0, y1, sd0, sd1)
			_sbox(h.p.detail, sk, sf, s1 + 0.04, s1 + hw + 0.04, y0, y1, sd0, sd1)
			for sy: float in [y0 + 0.15, y1 - 0.15]:
				_sbox(h.p.detail, "iron", sf, s0 - hw * 0.8, s0 - 0.02, sy - 0.02, sy + 0.02, sd1, sd1 + 0.01)
				_sbox(h.p.detail, "iron", sf, s1 + 0.02, s1 + hw * 0.8, sy - 0.02, sy + 0.02, sd1, sd1 + 0.01)


## A wall lantern on an iron bracket beside a door (taverns, halls): its glass glows with set_lit, and the
## "lamp" extra is where BuildingNode puts the warm light that comes on with it.
static func _door_lantern(h: H, sf: Transform3D, s: float, y: float, t: float) -> void:
	var out := t * 0.5
	var d := h.p.detail
	d.box("iron", Transform3D(sf.basis, sf * Vector3(s, y + 0.1, out + 0.02)), Vector3(0.1, 0.22, 0.04))
	d.box("iron", Transform3D(sf.basis, sf * Vector3(s, y + 0.18, out + 0.2)), Vector3(0.03, 0.03, 0.36))
	var c := sf * Vector3(s, y - 0.06, out + 0.36)
	h.p.body.box("glass", Transform3D(sf.basis, c), Vector3(0.15, 0.22, 0.15))
	d.box("iron", Transform3D(sf.basis, c + Vector3(0, 0.14, 0)), Vector3(0.2, 0.05, 0.2))
	d.box("iron", Transform3D(sf.basis, c - Vector3(0, 0.13, 0)), Vector3(0.18, 0.04, 0.18))
	for cx: float in [-0.075, 0.075]:
		for cz: float in [-0.075, 0.075]:
			d.box("iron", Transform3D(sf.basis, c + sf.basis * Vector3(cx, 0, cz)), Vector3(0.02, 0.24, 0.02))
	h.p.extras.append({"kind": "lamp", "at": c})


## Looting (day-one villages): doors torn off and dropped in the yard, boards and shutters scattered under
## the openings. Everything lies on the ground (lowest corner 1-3 cm into it) and stays inside the yard in
## front of its wall.
static func _loot_debris(h: H) -> void:
	var rng := h.p.rng
	var dk := String(h.m["door"])
	var sk := String(h.m["shutter"])
	for d: Dictionary in h.torn:
		var sf: Transform3D = d["sf"]
		var w := float(d["w"])
		var hh := float(d["h"])
		var out := float(d["t"]) * 0.5 + 0.35 + hh * 0.5 + rng.randf_range(0.0, 0.5)
		var yaw := Basis(Vector3.UP, rng.randf_range(-0.5, 0.5))
		var flat := Basis(Vector3.RIGHT, -PI * 0.5)
		var b := sf.basis * yaw * flat
		var c := sf * Vector3(float(d["s"]) + rng.randf_range(-0.4, 0.4), 0.0, out)
		h.p.body.box(dk, Transform3D(b, c + Vector3(0, 0.028, 0)), Vector3(w, hh, 0.06))
		for y: float in [0.3, hh * 0.5, hh - 0.32]:
			h.p.body.box(dk, Transform3D(b, c + b * Vector3(w * 0.0, y - hh * 0.5, 0.05) + Vector3(0, 0.028, 0)), Vector3(w - 0.08, 0.14, 0.04))
	for o: Dictionary in h.openings:
		if int(o["floor"]) > 0 or o["kind"] == "loft":
			continue
		var sf := side_frame(h, String(o["side"]), 0)
		var t: float = WALL_T.get(h.style if h.style != "stone_timber" else "stone", 0.34)
		var count := rng.randi_range(2, 4) if o["kind"] == "door" else rng.randi_range(0, 2)
		for i in count:
			var ln := rng.randf_range(0.5, 1.3)
			var size := Vector3(ln, 0.03, rng.randf_range(0.1, 0.16))
			var tilt := rng.randf_range(-0.07, 0.07)
			var b := sf.basis * Basis(Vector3.UP, rng.randf_range(-1.2, 1.2)) * Basis(Vector3.BACK, tilt)
			var along := float(o["s"]) + rng.randf_range(-1.0, 1.0) * maxf(0.6, float(o["w"]))
			var lift := absf(sin(tilt)) * ln * 0.5 + absf(cos(tilt)) * size.y * 0.5 - 0.015
			var c := sf * Vector3(along, 0.0, t * 0.5 + rng.randf_range(0.3, 1.6))
			h.p.detail.box(sk if i % 2 == 0 else dk, Transform3D(b, c + Vector3(0, lift, 0)), size)


## A plank door leaf hinged at x = 0, running along +x (or -x when mirrored), outside face toward +z.
static func _door_leaf(h: H, w: float, hh: float, broken: bool, mirror: bool = false) -> BuildingMesh:
	var m := BuildingMesh.new(h.p.rng.randi())
	var k := String(h.m["door"])
	var sx := -1.0 if mirror else 1.0
	m.box(k, Transform3D(Basis.IDENTITY, Vector3(sx * w * 0.5, hh * 0.5, 0.0)), Vector3(w, hh, 0.06))
	for y: float in [0.3, hh * 0.5, hh - 0.32]:
		m.box(k, Transform3D(Basis.IDENTITY, Vector3(sx * w * 0.5, y, -0.05)), Vector3(w - 0.08, 0.14, 0.04))
	if not broken:
		for y: float in [0.35, hh - 0.38]:
			m.box("iron", Transform3D(Basis.IDENTITY, Vector3(sx * w * 0.42, y, 0.036)), Vector3(w * 0.8, 0.055, 0.012))
		m.box("iron", Transform3D(Basis.IDENTITY, Vector3(sx * w * 0.86, hh * 0.47, 0.05)), Vector3(0.05, 0.12, 0.04))
	else:
		m.box("iron", Transform3D(Basis.IDENTITY, Vector3(sx * w * 0.42, hh - 0.38, 0.036)), Vector3(w * 0.8, 0.055, 0.012))
		m.box("dark", Transform3D(Basis(Vector3.BACK, 0.4), Vector3(sx * w * 0.7, hh * 0.45, 0.034)), Vector3(0.05, 0.6, 0.004))
	return m


static func _interior(h: H) -> void:
	var t: float = WALL_T.get(h.style if h.style != "stone_timber" else "stone", 0.34)
	var x := h.W * 0.5 - t * 0.5
	var z := h.D * 0.5 - t * 0.5
	h.p.body.ao = 0.5
	h.p.body.quad("deck#1", Vector3(-x, 0.03, z), Vector3(x, 0.03, z), Vector3(x, 0.03, -z), Vector3(-x, 0.03, -z))
	if h.state != "burned":
		h.p.body.quad("dark", Vector3(-x, h.ft[0] - 0.02, -z), Vector3(x, h.ft[0] - 0.02, -z), Vector3(x, h.ft[0] - 0.02, z), Vector3(-x, h.ft[0] - 0.02, z))
	h.p.body.ao = 1.0


static func _far(h: H) -> void:
	var t: float = WALL_T.get(h.style if h.style != "stone_timber" else "stone", 0.34)
	var x := h.W * 0.5 + t * 0.5
	var z := h.D * 0.5 + t * 0.5 + h.jetty
	var E := h.E
	var wk := String(h.m["wall"])
	var f := h.p.far
	f.quad(wk, Vector3(-x, 0, z), Vector3(x, 0, z), Vector3(x, E, z), Vector3(-x, E, z))
	f.quad(wk, Vector3(x, 0, -z), Vector3(-x, 0, -z), Vector3(-x, E, -z), Vector3(x, E, -z))
	f.quad(wk, Vector3(x, 0, z), Vector3(x, 0, -z), Vector3(x, E, -z), Vector3(x, E, z))
	f.quad(wk, Vector3(-x, 0, -z), Vector3(-x, 0, z), Vector3(-x, E, z), Vector3(-x, E, -z))
	if h.state == "burned":
		return
	var rf := _roof_frame(h)
	var xf: Transform3D = rf["xf"]
	var Lr := float(rf["len"]) * 0.5 + t * 0.5 + 0.4
	var hs := float(rf["span"]) * 0.5 + t * 0.5 + 0.5
	var top := h.p.height
	var rk := String(h.m["roof"])
	if String(h.r["roof"]) == "hip":
		var xr := maxf(0.0, Lr - hs)
		f.poly(rk, PackedVector3Array([xf * Vector3(-Lr, E - 0.3, hs), xf * Vector3(Lr, E - 0.3, hs), xf * Vector3(xr, top, 0), xf * Vector3(-xr, top, 0)]))
		f.poly(rk, PackedVector3Array([xf * Vector3(Lr, E - 0.3, -hs), xf * Vector3(-Lr, E - 0.3, -hs), xf * Vector3(-xr, top, 0), xf * Vector3(xr, top, 0)]))
		f.poly(rk, PackedVector3Array([xf * Vector3(Lr, E - 0.3, hs), xf * Vector3(Lr, E - 0.3, -hs), xf * Vector3(xr, top, 0)]))
		f.poly(rk, PackedVector3Array([xf * Vector3(-Lr, E - 0.3, -hs), xf * Vector3(-Lr, E - 0.3, hs), xf * Vector3(-xr, top, 0)]))
	else:
		f.poly(rk, PackedVector3Array([xf * Vector3(-Lr, E - 0.3, hs), xf * Vector3(Lr, E - 0.3, hs), xf * Vector3(Lr, top, 0), xf * Vector3(-Lr, top, 0)]))
		f.poly(rk, PackedVector3Array([xf * Vector3(Lr, E - 0.3, -hs), xf * Vector3(-Lr, E - 0.3, -hs), xf * Vector3(-Lr, top, 0), xf * Vector3(Lr, top, 0)]))
		var gx := float(rf["len"]) * 0.5 + t * 0.5
		f.poly(wk, PackedVector3Array([xf * Vector3(gx, E, hs - 0.5), xf * Vector3(gx, E, -hs + 0.5), xf * Vector3(gx, top - 0.3, 0)]))
		f.poly(wk, PackedVector3Array([xf * Vector3(-gx, E, -hs + 0.5), xf * Vector3(-gx, E, hs - 0.5), xf * Vector3(-gx, top - 0.3, 0)]))


static func _scaffold(h: H) -> void:
	var side := "s" if h.ridge_x else "e"
	var sf := side_frame(h, side, 0)
	var L := _side_len(h, side, 0)
	var t: float = WALL_T.get(h.style, 0.34)
	var k := h.p.tinted("timber_new")
	var deck := "deck#1"
	var top := h.E + 0.4
	var x := -L * 0.5 + 0.3
	var span := minf(L * 0.45, 7.5)
	var n := int(span / 1.9) + 1
	for i in n:
		var s := x + 1.9 * float(i)
		for d: float in [t * 0.5 + 0.25, t * 0.5 + 1.35]:
			h.p.body.cyl(k, sf * Vector3(s, 0.0, d), sf * Vector3(s, top, d), 0.06, 0.055, 6, false, true)
	for ly: float in [1.6, h.E - 0.6]:
		_sbox(h.p.body, deck, sf, x - 0.2, x + 1.9 * float(n - 1) + 0.2, ly, ly + 0.06, t * 0.5 + 0.2, t * 0.5 + 1.4)
		_sbox(h.p.body, k, sf, x - 0.2, x + 1.9 * float(n - 1) + 0.2, ly + 0.95, ly + 1.02, t * 0.5 + 1.31, t * 0.5 + 1.38)
	for i in n - 1:
		var s := x + 1.9 * float(i)
		h.p.body.beam(k, sf * Vector3(s, 0.2, t * 0.5 + 1.38), sf * Vector3(s + 1.9, 1.55, t * 0.5 + 1.38), 0.06, 0.06, sf.basis.z)
	# A stack of new boards leaning on the scaffold foot.
	_sbox(h.p.body, k, sf, x + 0.4, x + 3.2, 0.0, 0.3, t * 0.5 + 1.6, t * 0.5 + 2.1)
