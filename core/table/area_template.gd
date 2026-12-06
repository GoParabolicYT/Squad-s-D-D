class_name AreaTemplate
extends RefCounted
## Areas of effect (PHB p.204, Phase 7.9): sphere, cylinder, cone, cube and line, measured in feet.
##
## A template is a Dictionary: {"shape", "x", "y" (point of origin, cells), "dir" (degrees, 0 = +x, 90 = +y),
## "size" (radius for sphere/cylinder, length for cone/line, side for cube; feet), "width" (line, feet),
## "height" (cylinder, feet), "elevation" (feet)}. A creature is affected when the area covers the centre of
## any square it occupies (the DMG's grid rule); on gridless maps, any point of its base.
## Rules geometry is exact and independent of the visual effect (ART_DIRECTION section 9).

const SHAPES := ["sphere", "cylinder", "cone", "cube", "line"]
const CONE_HALF_ANGLE := 0.4636476090008061  # atan(0.5): a 5e cone is as wide as it is long


static func valid(tpl: Dictionary) -> Result:
	if not (String(tpl.get("shape", "")) in SHAPES):
		return Result.fail(&"bad_shape", "Pick a sphere, cylinder, cone, cube or line.")
	var size := float(tpl.get("size", 0))
	if not is_finite(size) or size <= 0.0 or size > 5280.0:
		return Result.fail(&"bad_size", "The area needs a size between 1 ft and 1 mile.")
	return Result.success()


## Is the point `p` (cells) at height `elevation_ft` inside the area?
static func contains(grid: Dictionary, tpl: Dictionary, p: Vector2, elevation_ft: float = 0.0) -> bool:
	var ft := TableGrid.feet_per_cell(grid)
	var o := Vector2(float(tpl.get("x", 0.0)), float(tpl.get("y", 0.0)))
	var size := float(tpl.get("size", 0)) / ft
	var elev := float(tpl.get("elevation", 0.0))
	var dir := Vector2.from_angle(deg_to_rad(float(tpl.get("dir", 0.0))))
	var rel := p - o
	var u := rel.dot(dir)
	var v := rel.dot(dir.orthogonal())
	var eps := 1e-6
	match String(tpl.get("shape", "")):
		"sphere":
			var dz := (elevation_ft - elev) / ft
			return rel.length_squared() + dz * dz <= size * size + eps
		"cylinder":
			var top := elev + float(tpl.get("height", tpl.get("size", 0)))
			return rel.length() <= size + eps and elevation_ft >= elev - eps and elevation_ft <= top + eps
		"cone":
			if u < -eps or u > size + eps:
				return false
			return absf(v) <= u * tan(CONE_HALF_ANGLE) + eps
		"cube":
			return u >= -eps and u <= size + eps and absf(v) <= size * 0.5 + eps
		"line":
			var w := float(tpl.get("width", 5.0)) / ft
			return u >= -eps and u <= size + eps and absf(v) <= w * 0.5 + eps
	return false


## The ids of tokens the area touches, sorted (the automatic target list).
static func affected(map: Dictionary, tpl: Dictionary) -> Array[String]:
	var grid: Dictionary = map.get("grid", {})
	var out: Array[String] = []
	var toks := TableData.items(map, "tokens")
	for id: String in toks:
		var t: Dictionary = toks[id]
		var elev := float(t.get("elevation", 0.0))
		for p in occupied_points(grid, t):
			if contains(grid, tpl, p, elev):
				out.append(id)
				break
	out.sort()
	return out


## The points that stand for a token's space: the centres of its squares (gridded) or its base (gridless).
static func occupied_points(grid: Dictionary, tok: Dictionary) -> Array[Vector2]:
	var c := TableData.token_pos(tok)
	var fp := TableData.footprint(String(tok.get("size", "medium")))
	if TableGrid.type_of(grid) == TableGrid.GRIDLESS:
		return VisionQuery.token_points(tok)
	var out: Array[Vector2] = []
	var start := c - Vector2(fp - 1, fp - 1) * 0.5
	for i in fp:
		for j in fp:
			out.append(start + Vector2(i, j))
	return out


## Grid cells whose centres are inside the area (for highlighting squares), within `bounds`.
static func cells(map: Dictionary, tpl: Dictionary) -> Array[Vector2i]:
	var grid: Dictionary = map.get("grid", {})
	var out: Array[Vector2i] = []
	var b := TableGrid.bounds(map)
	for y in range(floori(b.position.y), ceili(b.end.y)):
		for x in range(floori(b.position.x), ceili(b.end.x)):
			if contains(grid, tpl, Vector2(x + 0.5, y + 0.5), float(tpl.get("elevation", 0.0))):
				out.append(Vector2i(x, y))
	return out


## The area's outline on the ground (cells), for drawing.
static func outline(grid: Dictionary, tpl: Dictionary) -> PackedVector2Array:
	var ft := TableGrid.feet_per_cell(grid)
	var o := Vector2(float(tpl.get("x", 0.0)), float(tpl.get("y", 0.0)))
	var size := float(tpl.get("size", 0)) / ft
	var ang := deg_to_rad(float(tpl.get("dir", 0.0)))
	var dir := Vector2.from_angle(ang)
	var side := dir.orthogonal()
	var pts := PackedVector2Array()
	match String(tpl.get("shape", "")):
		"sphere", "cylinder":
			return VisibilityPolygon.circle(o, size, 64)
		"cone":
			return _cone_flat(o, dir, side, size)
		"cube":
			var h := size * 0.5
			pts.append_array([o + side * h, o + dir * size + side * h, o + dir * size - side * h, o - side * h])
		"line":
			var w := float(tpl.get("width", 5.0)) / ft * 0.5
			pts.append_array([o + side * w, o + dir * size + side * w, o + dir * size - side * w, o - side * w])
	return pts


## A 5e cone's outline: a triangle from the origin to a far edge as wide as the cone is long.
static func _cone_flat(o: Vector2, dir: Vector2, side: Vector2, size: float) -> PackedVector2Array:
	return PackedVector2Array([o, o + dir * size + side * size * 0.5, o + dir * size - side * size * 0.5])
