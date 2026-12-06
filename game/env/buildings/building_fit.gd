class_name BuildingFit
extends RefCounted
## Fits building exteriors to a table map's walls, so a cottage shell on a street map lines up with the
## interiors' wall rectangles, doors and windows exactly. Walls are the scene format's records
## ({a: [x, y], b: [x, y], kind: wall|door|window|secret|invisible, id, door: {open, locked}}) in cells, as an
## Array (scene JSON) or a Dictionary keyed by id (the live table map). One cell is `mpc` metres
## (TableGrid.meters_per_cell, 1.524 for 5-ft squares).
##
##   rects_from_walls(walls)              every closed axis-aligned wall rectangle (a building's outline)
##   params_for_rect(walls, rect, mpc)    EnvLibrary/BuildingNode params: footprint_m, doors, windows,
##                                        interior "none" (the table draws the inside)
##   params_for_prop(prop, map, mpc)      the same for a building prop placed on that rectangle
##   suggest_kind(rect, params)           a building kind for a rectangle when the map names none
##   params_for_entry(entry, mpc)         params from a buildings-list entry (footprint [x0, y0, x1, y1], doors
##                                        and windows by side and "along"), for maps that list their buildings
##   kind_for_entry(entry)                the building kind for such an entry
##   building_in(node)                    the BuildingNode inside what EnvLibrary.build returned
##   structure_pieces(structures, mpc)    bridges, docks, fence and wall lines of a map: pieces as above
##   palisade_pieces(palisade, mpc, ...)  palisade runs and gates from {lines, gates}: {kind, centre_cells,
##                                        rot_deg, params} each
## The building's local frame is the map's: x east (cells +x), z south (cells +y); place it at the
## rectangle's centre with rot 0.

const SOLID := ["wall", "door", "window", "secret"]


static func _list(walls: Variant) -> Array:
	if walls is Dictionary:
		return (walls as Dictionary).values()
	if walls is Array:
		return walls
	return []


static func _pt(v: Variant) -> Vector2:
	if v is Array and (v as Array).size() >= 2:
		return Vector2(float((v as Array)[0]), float((v as Array)[1]))
	if v is Vector2:
		return v
	return Vector2(INF, INF)


## Closed rectangles made of grid-aligned wall segments (smallest first at each corner).
static func rects_from_walls(walls: Variant) -> Array[Rect2i]:
	var hz: Dictionary = {}
	var vt: Dictionary = {}
	for w: Variant in _list(walls):
		if not (w is Dictionary):
			continue
		var d: Dictionary = w
		if not SOLID.has(String(d.get("kind", "wall"))):
			continue
		var a := _pt(d.get("a"))
		var b := _pt(d.get("b"))
		if not (_whole(a) and _whole(b)):
			continue
		if is_equal_approx(a.y, b.y):
			for x in range(int(minf(a.x, b.x)), int(maxf(a.x, b.x))):
				hz[Vector2i(x, int(a.y))] = true
		elif is_equal_approx(a.x, b.x):
			for y in range(int(minf(a.y, b.y)), int(maxf(a.y, b.y))):
				vt[Vector2i(int(a.x), y)] = true
	var out: Array[Rect2i] = []
	for k: Vector2i in hz:
		if not vt.has(k):
			continue
		var found := false
		var x1 := k.x + 1
		while hz.has(Vector2i(x1 - 1, k.y)) and not found:
			if vt.has(Vector2i(x1, k.y)):
				var y1 := k.y + 1
				while vt.has(Vector2i(k.x, y1 - 1)) and vt.has(Vector2i(x1, y1 - 1)):
					var closed := true
					for x in range(k.x, x1):
						if not hz.has(Vector2i(x, y1)):
							closed = false
							break
					if closed:
						if x1 - k.x >= 2 and y1 - k.y >= 2:
							out.append(Rect2i(k.x, k.y, x1 - k.x, y1 - k.y))
							found = true
						break
					y1 += 1
			x1 += 1
	out.sort_custom(func(p: Rect2i, q: Rect2i) -> bool: return p.position.y * 100000 + p.position.x < q.position.y * 100000 + q.position.x)
	return out


static func _whole(v: Vector2) -> bool:
	return is_finite(v.x) and is_finite(v.y) and is_equal_approx(v.x, roundf(v.x)) and is_equal_approx(v.y, roundf(v.y))


## Params for the building standing on `rect` (cells): its footprint and the doors and windows the
## walls have on its outline.
static func params_for_rect(walls: Variant, rect: Rect2i, mpc: float = 1.524) -> Dictionary:
	var c := Vector2(rect.position) + Vector2(rect.size) * 0.5
	var doors: Array = []
	var windows: Array = []
	for w: Variant in _list(walls):
		if not (w is Dictionary):
			continue
		var d: Dictionary = w
		var kind := String(d.get("kind", "wall"))
		if kind != "door" and kind != "window":
			continue
		var a := _pt(d.get("a"))
		var b := _pt(d.get("b"))
		var side := _side_of(rect, a, b)
		if side.is_empty():
			continue
		var length := a.distance_to(b) * mpc
		var at := _at(side, (a + b) * 0.5, c, mpc)
		if kind == "door":
			var dd: Dictionary = d.get("door", {}) if d.get("door") is Dictionary else {}
			doors.append({"side": side, "at": snappedf(at, 0.001), "w": minf(length, 3.2), "id": String(d.get("id", "door")),
				"open": 1.0 if bool(dd.get("open", false)) else 0.0, "double": length >= 2.2})
		else:
			windows.append({"side": side, "at": snappedf(at, 0.001), "w": minf(length * 0.72, 1.1), "h": 1.05, "floor": 0})
	var out := {"footprint_m": [snappedf(float(rect.size.x) * mpc, 0.001), snappedf(float(rect.size.y) * mpc, 0.001)],
		"doors": doors, "interior": "none"}
	if not windows.is_empty():
		out["windows"] = windows
	return out


## Metres from the middle of a side to a point on it, the way HouseGenerator measures a door's "at":
## +x along the south side, -x along the north, -z along the east, +z along the west.
static func _at(side: String, point: Vector2, c: Vector2, mpc: float) -> float:
	match side:
		"s":
			return (point.x - c.x) * mpc
		"n":
			return -(point.x - c.x) * mpc
		"e":
			return -(point.y - c.y) * mpc
		"w":
			return (point.y - c.y) * mpc
	return 0.0


static func _side_of(rect: Rect2i, a: Vector2, b: Vector2) -> String:
	var x0 := float(rect.position.x)
	var y0 := float(rect.position.y)
	var x1 := float(rect.end.x)
	var y1 := float(rect.end.y)
	var inside_x := minf(a.x, b.x) >= x0 - 0.01 and maxf(a.x, b.x) <= x1 + 0.01
	var inside_y := minf(a.y, b.y) >= y0 - 0.01 and maxf(a.y, b.y) <= y1 + 0.01
	if is_equal_approx(a.y, b.y) and inside_x:
		if is_equal_approx(a.y, y0):
			return "n"
		if is_equal_approx(a.y, y1):
			return "s"
	if is_equal_approx(a.x, b.x) and inside_y:
		if is_equal_approx(a.x, x0):
			return "w"
		if is_equal_approx(a.x, x1):
			return "e"
	return ""


## Params for a building prop ({x, y, size, rot} in cells) on a map: the wall rectangle under its centre
## when there is one, else just its own size. Merges the prop's own "params" if it carries any.
static func params_for_prop(prop: Dictionary, map: Dictionary, mpc: float = 1.524) -> Dictionary:
	var centre := Vector2(float(prop.get("x", 0.0)), float(prop.get("y", 0.0)))
	var walls: Variant = map.get("walls", [])
	var out: Dictionary = {}
	for r: Rect2i in rects_from_walls(walls):
		var rc := Vector2(r.position) + Vector2(r.size) * 0.5
		if rc.distance_to(centre) < 0.75:
			out = params_for_rect(walls, r, mpc)
			break
	if out.is_empty():
		var sz: Variant = prop.get("size", [1, 1])
		var s := _pt(sz)
		out = {"footprint_m": [s.x * mpc, s.y * mpc], "interior": "none"}
	var own: Variant = prop.get("params", null)
	if own is Dictionary:
		out.merge(own as Dictionary, true)
	return out


## A sensible kind for a wall rectangle when the map doesn't name one.
static func suggest_kind(rect: Rect2i, params: Dictionary) -> String:
	var area := rect.size.x * rect.size.y
	var wide_door := false
	for d: Variant in params.get("doors", []):
		if float((d as Dictionary).get("w", 0.0)) >= 2.5:
			wide_door = true
	if wide_door:
		return "barn"
	if area >= 140:
		return "great_hall"
	if area >= 80:
		return "tavern"
	if rect.size.x == rect.size.y and area <= 30 and (params.get("doors", []) as Array).is_empty():
		return "watchtower"
	return "cottage"


# --- buildings lists (a map's buildings with footprints, doors and windows) -----------------------------------

## A footprint [x0, y0, x1, y1] in cells as a Rect2i (empty when malformed).
static func rect_of(footprint: Variant) -> Rect2i:
	if footprint is Array and (footprint as Array).size() >= 4:
		var f: Array = footprint
		var x0 := int(f[0])
		var y0 := int(f[1])
		return Rect2i(x0, y0, int(f[2]) - x0, int(f[3]) - y0)
	return Rect2i()


## The middle of an entry's footprint in cells (x east, y south): where the building's origin goes, rot 0.
static func centre_cells(entry: Dictionary) -> Vector2:
	var r := rect_of(entry.get("footprint"))
	return Vector2(r.position) + Vector2(r.size) * 0.5


## Params for one building of a buildings list: {footprint: [x0, y0, x1, y1], doors and windows: [{side,
## along (cells from the side's west or north corner to the opening's middle), width_cells, id, open,
## locked}], interior: {kind, floors} or null, walk_in}. A walk-in shell (no interior map; the table draws the
## inside on the street map) keeps its doors open and has no inside of its own, and wants set_cutaway when
## someone is inside; every other shell is closed with a dark inside behind its doors, which swing open when
## the table opens them (a portal door is a real opening).
static func params_for_entry(entry: Dictionary, mpc: float = 1.524) -> Dictionary:
	var rect := rect_of(entry.get("footprint"))
	var c := Vector2(rect.position) + Vector2(rect.size) * 0.5
	var walk_in := bool(entry.get("walk_in", false))
	var doors: Array = []
	for v: Variant in entry.get("doors", []):
		if not (v is Dictionary):
			continue
		var d: Dictionary = v
		var side := String(d.get("side", "s"))
		var cells := maxf(1.0, float(d.get("width_cells", 1)))
		var open := 1.0 if walk_in or bool(d.get("open", false)) else 0.0
		var at := _at(side, _along_point(rect, side, float(d.get("along", 0.5))), c, mpc)
		doors.append({"side": side, "at": snappedf(at, 0.001), "w": minf(cells * mpc * 0.82, 3.2), "id": String(d.get("id", "door")),
			"open": open, "double": cells >= 2.0, "locked": bool(d.get("locked", false))})
	var windows: Array = []
	for v: Variant in entry.get("windows", []):
		if not (v is Dictionary):
			continue
		var w: Dictionary = v
		var side := String(w.get("side", "s"))
		var at := _at(side, _along_point(rect, side, float(w.get("along", 0.5))), c, mpc)
		windows.append({"side": side, "at": snappedf(at, 0.001), "w": minf(maxf(1.0, float(w.get("width_cells", 1))) * mpc * 0.62, 1.1),
			"h": 1.05, "floor": 0})
	var out := {"footprint_m": [snappedf(float(rect.size.x) * mpc, 0.001), snappedf(float(rect.size.y) * mpc, 0.001)],
		"doors": doors, "interior": "none" if walk_in else "dark", "walk_in": walk_in}
	if not windows.is_empty():
		out["windows"] = windows
	for key: String in ["chimney_side", "ground_h", "upper_h", "state", "roof", "roof_mat", "lived_in", "smoke"]:
		if entry.has(key):
			out[key] = entry[key]
	var interior: Variant = entry.get("interior")
	if interior is Dictionary and String((interior as Dictionary).get("kind", "")) != "tower":
		var levels := 0
		for f: Variant in (interior as Dictionary).get("floors", []):
			if String(f) != "cellar" and String(f) != "top":
				levels += 1
		if levels > 1:
			out["floors"] = mini(levels, 3)
	return out


static func _along_point(rect: Rect2i, side: String, along: float) -> Vector2:
	match side:
		"n":
			return Vector2(float(rect.position.x) + along, float(rect.position.y))
		"s":
			return Vector2(float(rect.position.x) + along, float(rect.end.y))
		"w":
			return Vector2(float(rect.position.x), float(rect.position.y) + along)
		"e":
			return Vector2(float(rect.end.x), float(rect.position.y) + along)
	return Vector2(rect.position)


## The building kind for an entry of a buildings list: its "env_kind" when the catalogue has it, else its
## interior's kind (tower, hall, tavern), else what its name and size say.
static func kind_for_entry(entry: Dictionary) -> String:
	var named := String(entry.get("env_kind", ""))
	if not named.is_empty() and BuildingCatalog.has(named):
		return named
	var rect := rect_of(entry.get("footprint"))
	var area := rect.size.x * rect.size.y
	var name := String(entry.get("name", "")).to_lower()
	var interior: Variant = entry.get("interior")
	var ik := String((interior as Dictionary).get("kind", "")) if interior is Dictionary else ""
	if ik == "tower" or name.contains("tower"):
		return "watchtower"
	if ik == "hall" or name.contains("hall") or name.contains("lodge"):
		return "great_hall"
	if ik == "tavern" or name.contains("tavern") or name.contains(" inn"):
		return "tavern"
	if name.contains("barn"):
		return "barn"
	for word: String in ["shed", "tannery", "workshop", "smithy", "forge", "stable", "store"]:
		if name.contains(word) and area <= 48:
			return "shed"
	if area >= 70:
		return "house"
	return "cottage"


## The pieces of a map's palisade, {lines: [[[x, y], [x, y]], ...], gates: [{id, a, b, open, locked}]} in
## cells: each line becomes runs of at most `section_m` metres and each gate one `gate_kind`, as
## {kind, id, centre_cells, rot_deg, params}. Runs stop short of a gate's posts. Fences and low walls use the
## same lines with `run_kind` "fence" or "stone_wall_low" (and no gates). A gate's outside (its +z)
## faces away from `inside` (cells) when that is given, else to the right of its a -> b direction.
static func palisade_pieces(pal: Dictionary, mpc: float = 1.524, gate_kind: String = "palisade_gate",
		inside: Vector2 = Vector2(INF, INF), section_m: float = 12.0, run_kind: String = "palisade") -> Array:
	var out: Array = []
	var gate_ends: Array[Vector2] = []
	for v: Variant in pal.get("gates", []):
		if not (v is Dictionary):
			continue
		var g: Dictionary = v
		var a := _pt(g.get("a"))
		var b := _pt(g.get("b"))
		if not (is_finite(a.x) and is_finite(b.x)) or a.is_equal_approx(b):
			continue
		gate_ends.append(a)
		gate_ends.append(b)
		var span := a.distance_to(b) * mpc
		out.append({"kind": gate_kind, "id": String(g.get("id", "gate")), "centre_cells": (a + b) * 0.5, "rot_deg": _rot_for(a, b, inside),
			"params": {"opening": snappedf(span, 0.001), "wing": 0.0, "open": 1.0 if bool(g.get("open", false)) else 0.0,
				"footprint_m": [snappedf(span + 1.3, 0.001), 0.9]}})
	var li := 0
	for v: Variant in pal.get("lines", []):
		if not (v is Array) or (v as Array).size() < 2:
			continue
		var a := _pt((v as Array)[0])
		var b := _pt((v as Array)[1])
		if not (is_finite(a.x) and is_finite(b.x)) or a.is_equal_approx(b):
			continue
		var dir := (b - a).normalized()
		var trim := 0.62 / mpc
		for e: Vector2 in gate_ends:
			if e.is_equal_approx(a):
				a += dir * trim
			elif e.is_equal_approx(b):
				b -= dir * trim
		var length := a.distance_to(b) * mpc
		var n := maxi(1, ceili(length / section_m))
		var rot := _rot_for(a, b, inside)
		for i in n:
			var p0 := a.lerp(b, float(i) / n)
			var p1 := a.lerp(b, float(i + 1) / n)
			out.append({"kind": run_kind, "id": "%s_%d_%d" % [run_kind, li, i], "centre_cells": (p0 + p1) * 0.5, "rot_deg": rot,
				"params": {"length": snappedf(length / n, 0.001), "footprint_m": [snappedf(length / n, 0.001), 0.6]}})
		li += 1
	return out


## Yaw (degrees about +y) that lays local +x along a -> b on a map whose cell y is world +z, turned half
## round when that would put local +z (the outside) toward `inside`.
static func _rot_for(a: Vector2, b: Vector2, inside: Vector2) -> float:
	var d := b - a
	var yaw := atan2(-d.y, d.x)
	if is_finite(inside.x):
		var front := Vector2(sin(yaw), cos(yaw))
		if front.dot(inside - (a + b) * 0.5) > 0.0:
			yaw += PI
	return snappedf(wrapf(rad_to_deg(yaw), -180.0, 180.0), 0.01)


## The BuildingNode in what EnvLibrary.build or BuildingCatalog.build returned (EnvLibrary wraps it in a root
## and a "Model" node), for set_cutaway, set_lit and set_door_open; null when there is none.
static func building_in(n: Node) -> BuildingNode:
	if n == null:
		return null
	if n is BuildingNode:
		return n as BuildingNode
	for c: Node in n.find_children("*", "Node3D", true, false):
		if c is BuildingNode:
			return c as BuildingNode
	return null


## The pieces of a map's other structures, {bridges: [{a, b, width_cells}] (a -> b from bank to bank),
## docks: [{footprint: [x0, y0, x1, y1], water_side}], fences: {lines}, walls: {lines}} with lines
## [{a, b, kind, label}] in cells, as {kind, id, seed, centre_cells, rot_deg, params} like palisade_pieces.
## Fence lines inside a bridge's footprint are dropped (the bridge has its own parapets); lines labelled as
## dry-stone walls use stone_wall_low; every piece of one label shares a seed, so a garden fence is one style.
static func structure_pieces(structs: Dictionary, mpc: float = 1.524) -> Array:
	var out: Array = []
	var decks: Array[Rect2] = []
	var bi := 0
	for v: Variant in structs.get("bridges", []):
		if not (v is Dictionary):
			continue
		var d: Dictionary = v
		var a := _pt(d.get("a"))
		var b := _pt(d.get("b"))
		if not (is_finite(a.x) and is_finite(b.x)) or a.is_equal_approx(b):
			continue
		var cells := maxf(1.0, float(d.get("width_cells", 3)))
		var span := a.distance_to(b) * mpc
		var width := cells * mpc
		var dir := (b - a).normalized()
		var side := Vector2(-dir.y, dir.x) * cells * 0.5
		var box := Rect2(a, Vector2.ZERO).expand(b).expand(a + side).expand(a - side).expand(b + side).expand(b - side)
		decks.append(box.grow(0.4))
		var length := span + 1.6
		out.append({"kind": "bridge_stone" if cells >= 3.0 else "bridge_timber", "id": "bridge_%d" % bi, "seed": bi,
			"centre_cells": (a + b) * 0.5, "rot_deg": snappedf(rad_to_deg(atan2(dir.x, dir.y)), 0.01),
			"params": {"length": snappedf(length, 0.001), "span": snappedf(span * 0.82, 0.001), "width": snappedf(width, 0.001),
				"footprint_m": [snappedf(width, 0.001), snappedf(length, 0.001)]}})
		bi += 1
	var di := 0
	for v: Variant in structs.get("docks", []):
		if not (v is Dictionary):
			continue
		var r := rect_of((v as Dictionary).get("footprint"))
		if r.size.x <= 0 or r.size.y <= 0:
			continue
		var along_x := r.size.x >= r.size.y
		var length := float(maxi(r.size.x, r.size.y)) * mpc
		var width := float(mini(r.size.x, r.size.y)) * mpc
		out.append({"kind": "dock", "id": "dock_%d" % di, "seed": di, "centre_cells": Vector2(r.position) + Vector2(r.size) * 0.5,
			"rot_deg": 90.0 if along_x else 0.0, "params": {"length": snappedf(length, 0.001), "width": snappedf(width, 0.001),
				"footprint_m": [snappedf(width, 0.001), snappedf(length, 0.001)], "water_side": String((v as Dictionary).get("water_side", ""))}})
		di += 1
	var li := 0
	for group: String in ["fences", "walls"]:
		var g: Variant = structs.get(group, {})
		var lines: Array = (g as Dictionary).get("lines", []) if g is Dictionary else (g as Array) if g is Array else []
		for v: Variant in lines:
			if not (v is Dictionary):
				continue
			var d: Dictionary = v
			var a := _pt(d.get("a"))
			var b := _pt(d.get("b"))
			if not (is_finite(a.x) and is_finite(b.x)) or a.is_equal_approx(b):
				continue
			var mid := (a + b) * 0.5
			var on_deck := false
			for deck: Rect2 in decks:
				if deck.has_point(mid):
					on_deck = true
			if on_deck:
				continue
			var label := String(d.get("label", ""))
			var kind := String(d.get("kind", "fence" if group == "fences" else "stone_wall_low"))
			if label.to_lower().contains("dry-stone") or label.to_lower().contains("dry stone"):
				kind = "stone_wall_low"
			if not BuildingCatalog.has(kind):
				kind = "fence" if group == "fences" else "stone_wall_low"
			var length := a.distance_to(b) * mpc
			out.append({"kind": kind, "id": "%s_%d" % [kind, li], "seed": ("%s|%s" % [kind, label]).hash(), "centre_cells": mid,
				"rot_deg": _rot_for(a, b, Vector2(INF, INF)),
				"params": {"length": snappedf(length, 0.001), "footprint_m": [snappedf(length, 0.001), 0.5]}})
			li += 1
	return out
