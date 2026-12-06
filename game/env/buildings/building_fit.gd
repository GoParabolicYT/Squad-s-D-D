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
		var mid := (a + b) * 0.5
		var length := a.distance_to(b) * mpc
		var at := 0.0
		match side:
			"s":
				at = (mid.x - c.x) * mpc
			"n":
				at = -(mid.x - c.x) * mpc
			"e":
				at = -(mid.y - c.y) * mpc
			"w":
				at = (mid.y - c.y) * mpc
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
