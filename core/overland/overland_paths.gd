class_name OverlandPaths
extends RefCounted
## Polylines on the overland map, in world metres (x east, z south): their length, the nearest point to a
## spot, the stretch of a road between two spots, and where a party stands after so many metres. Pure maths,
## shared by the host (travel along a path) and the screens (the ruler follows the roads).

const MAX_POINTS := 400        ## a travel path may have this many points
const MIN_STEP_M := 1.0        ## points closer than this are merged
const ROAD_REACH_M := 25000.0  ## a road is used when both ends are within this of it (about 15 miles)


static func length(pts: PackedVector2Array) -> float:
	var total := 0.0
	for i: int in range(1, pts.size()):
		total += pts[i - 1].distance_to(pts[i])
	return total


## The point of `pts` nearest `p`: {"seg": i (from pts[i] to pts[i + 1]), "at": Vector2, "dist": metres from
## p, "along": metres from pts[0]}. {} for fewer than two points.
static func nearest(pts: PackedVector2Array, p: Vector2) -> Dictionary:
	if pts.size() < 2:
		return {}
	var best := {}
	var run := 0.0
	for i: int in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var ab := b - a
		var len2 := ab.length_squared()
		var t := 0.0 if len2 < 0.000001 else clampf((p - a).dot(ab) / len2, 0.0, 1.0)
		var at := a + ab * t
		var d := at.distance_to(p)
		if best.is_empty() or d < float(best["dist"]):
			best = {"seg": i, "at": at, "dist": d, "along": run + sqrt(len2) * t}
		run += sqrt(len2)
	return best


## The road `route` walked from `from` to `to`: [from, where it joins the road, the road's bends between, where
## it leaves the road, to], either way along the road. Repeated points are merged.
static func along(route: PackedVector2Array, from: Vector2, to: Vector2) -> PackedVector2Array:
	var a := nearest(route, from)
	var b := nearest(route, to)
	if a.is_empty() or b.is_empty():
		return clean(PackedVector2Array([from, to]))
	var out := PackedVector2Array([from, a["at"]])
	var sa := int(a["seg"])
	var sb := int(b["seg"])
	if float(a["along"]) <= float(b["along"]):
		for i: int in range(sa + 1, sb + 1):
			out.append(route[i])
	else:
		for i: int in range(sa, sb, -1):
			out.append(route[i])
	out.append(b["at"])
	out.append(to)
	return clean(out)


## The road among `routes` ({id: PackedVector2Array}) worth taking from `from` to `to`: both ends within
## `reach` of it and the stretch along it longer than the walks to and from it. {"id", "path", "metres"}, or {}
## to go straight. Ties go to the shorter trip.
static func best_route(routes: Dictionary, from: Vector2, to: Vector2, reach: float = ROAD_REACH_M) -> Dictionary:
	var best := {}
	for id: Variant in routes:
		var pts: Variant = routes[id]
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 2:
			continue
		var route: PackedVector2Array = pts
		var a := nearest(route, from)
		var b := nearest(route, to)
		var off := float(a["dist"]) + float(b["dist"])
		var on_road := absf(float(a["along"]) - float(b["along"]))
		if float(a["dist"]) > reach or float(b["dist"]) > reach or on_road <= off:
			continue
		var path := along(route, from, to)
		var metres := length(path)
		if best.is_empty() or off < float(best["off"]) - 1.0 or (absf(off - float(best["off"])) <= 1.0 and metres < float(best["metres"])):
			best = {"id": String(id), "path": path, "metres": metres, "off": off}
	if not best.is_empty():
		best.erase("off")
	return best


## The first `metres` of a path (the whole path when it is shorter).
static func cut(pts: PackedVector2Array, metres: float) -> PackedVector2Array:
	if pts.is_empty():
		return pts
	var out := PackedVector2Array([pts[0]])
	var left := maxf(0.0, metres)
	for i: int in range(1, pts.size()):
		var step := pts[i - 1].distance_to(pts[i])
		if step >= left:
			if left > 0.0:
				out.append(pts[i - 1].lerp(pts[i], left / maxf(step, 0.000001)))
			return clean(out)
		out.append(pts[i])
		left -= step
	return out


## Where on a path one is after `metres`.
static func point_at(pts: PackedVector2Array, metres: float) -> Vector2:
	var part := cut(pts, metres)
	return part[part.size() - 1] if not part.is_empty() else Vector2.ZERO


## Merges points closer than MIN_STEP_M (keeping the ends).
static func clean(pts: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p: Vector2 in pts:
		if out.is_empty() or out[out.size() - 1].distance_to(p) >= MIN_STEP_M:
			out.append(p)
	if pts.size() >= 2 and out.size() >= 2 and out[out.size() - 1] != pts[pts.size() - 1]:
		out[out.size() - 1] = pts[pts.size() - 1]
	return out


## [[x, z], ...] (as commands and events carry it), rounded to 0.1 m.
static func to_array(pts: PackedVector2Array) -> Array:
	var out: Array = []
	for p: Vector2 in pts:
		out.append([snappedf(p.x, 0.1), snappedf(p.y, 0.1)])
	return out


## A path from [[x, z], ...]; an empty one when anything in it isn't a finite number pair.
static func from_array(v: Variant) -> PackedVector2Array:
	var out := PackedVector2Array()
	if not (v is Array):
		return out
	for item: Variant in (v as Array):
		if not (item is Array) or (item as Array).size() < 2:
			return PackedVector2Array()
		var a: Array = item
		if not ((a[0] is float or a[0] is int) and (a[1] is float or a[1] is int)):
			return PackedVector2Array()
		var p := Vector2(float(a[0]), float(a[1]))
		if not (is_finite(p.x) and is_finite(p.y)):
			return PackedVector2Array()
		out.append(p)
	return out
