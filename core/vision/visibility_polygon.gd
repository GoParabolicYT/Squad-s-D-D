class_name VisibilityPolygon
extends RefCounted
## Exact 2D line-of-sight (Phase 7.5): the region visible from a point, given wall segments.
##
## Walls are a flat PackedVector2Array of segment pairs [a0, b0, a1, b1, ...] in table cells. The polygon
## is built by an angular sweep: a ray just either side of every wall endpoint (plus evenly spaced rays
## when the sight range is limited, so the edge of the range is round), each stopped by the nearest wall.
## Pure and deterministic: the same walls and viewpoint always give the same polygon, on every PC.
##
## For a single "can A see B?" question use `blocked()`, which is exact and much cheaper.

const ANGLE_EPS := 0.00002
const CIRCLE_RAYS := 72
const HIT_EPS := 1e-7


## The visible polygon from `origin`, out to `radius` cells (INF = unlimited), inside `bounds`.
static func compute(origin: Vector2, segs: PackedVector2Array, radius: float = INF, bounds: Rect2 = Rect2()) -> PackedVector2Array:
	var walls := PackedVector2Array()
	var limited := is_finite(radius) and radius > 0.0
	var i := 0
	while i + 1 < segs.size():
		var a := segs[i]
		var b := segs[i + 1]
		i += 2
		if limited and Geometry2D.get_closest_point_to_segment(origin, a, b).distance_to(origin) > radius:
			continue
		walls.append(a)
		walls.append(b)
	if bounds.has_area():
		var r := bounds.grow(0.001)
		var c := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
		for k in 4:
			walls.append(c[k])
			walls.append(c[(k + 1) % 4])
	var angles := PackedFloat64Array()
	var j := 0
	while j < walls.size():
		var p := walls[j]
		j += 1
		if limited and p.distance_to(origin) > radius * 1.5 + 1.0:
			continue
		var ang := (p - origin).angle()
		angles.append(ang - ANGLE_EPS)
		angles.append(ang + ANGLE_EPS)
	if limited or not bounds.has_area():
		for k in CIRCLE_RAYS:
			angles.append(-PI + TAU * float(k) / float(CIRCLE_RAYS))
	angles.sort()
	var far := radius if limited else 1.0e5
	var poly := PackedVector2Array()
	var last := Vector2(INF, INF)
	for ang in angles:
		var dir := Vector2(cos(ang), sin(ang))
		var t := cast(origin, dir, walls, far)
		var pt := origin + dir * t
		if pt.distance_squared_to(last) > 1e-10:
			poly.append(pt)
			last = pt
	return poly


## Distance along `dir` (unit) from `origin` to the nearest wall, at most `max_t`.
static func cast(origin: Vector2, dir: Vector2, walls: PackedVector2Array, max_t: float) -> float:
	var best := max_t
	var i := 0
	while i + 1 < walls.size():
		var a := walls[i]
		var s := walls[i + 1] - a
		i += 2
		var denom := dir.cross(s)
		if absf(denom) < 1e-12:
			continue
		var ao := a - origin
		var t := ao.cross(s) / denom
		if t < 0.0 or t >= best:
			continue
		var u := ao.cross(dir) / denom
		if u >= -HIT_EPS and u <= 1.0 + HIT_EPS:
			best = t
	return best


## True when the straight line from a to b crosses any wall (touching a wall's end counts as crossing).
static func blocked(a: Vector2, b: Vector2, segs: PackedVector2Array) -> bool:
	var r := b - a
	if r.length_squared() < 1e-12:
		return false
	var i := 0
	while i + 1 < segs.size():
		var p := segs[i]
		var s := segs[i + 1] - p
		i += 2
		var denom := r.cross(s)
		if absf(denom) < 1e-12:
			continue
		var ap := p - a
		var t := ap.cross(s) / denom
		var u := ap.cross(r) / denom
		if t > 1e-6 and t < 1.0 - 1e-6 and u >= -1e-9 and u <= 1.0 + 1e-9:
			return true
	return false


## A circle as a polygon (for darkvision and light ranges in the fog mask).
static func circle(center: Vector2, radius: float, steps: int = 48) -> PackedVector2Array:
	var out := PackedVector2Array()
	for k in steps:
		var ang := TAU * float(k) / float(steps)
		out.append(center + Vector2(cos(ang), sin(ang)) * radius)
	return out
