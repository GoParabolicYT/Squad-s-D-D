class_name LabelDeclutter
extends RefCounted
## Stacks billboard labels that would print on top of each other: the DM's door signs a square or two apart, and
## the names of hidden tokens standing close. Label3D.offset is in label pixels and these labels are fixed-size,
## so one stacking step is the same on screen at any zoom: the fix does not depend on where the camera is.

const LINE_PX := 36.0   # label pixels between two stacked labels (a 24 to 30 px font plus its outline)
const MAX_TIER := 3     # a crowd stacks four high at most; past that, labels share the top tier rather than tower


## For each point (world metres, x and z) its stack tier (0 = stays where it is), so that points closer than
## `near_m` to each other get different tiers. Deterministic: the same points always give the same tiers.
static func tiers(points: Array[Vector2], near_m: float) -> Array[int]:
	var out: Array[int] = []
	out.resize(points.size())
	var order: Array = range(points.size())
	order.sort_custom(_before.bind(points))
	var placed: Array[int] = []
	for i: int in order:
		var used := {}
		for j: int in placed:
			if points[i].distance_to(points[j]) < near_m:
				used[out[j]] = true
		var t := 0
		while used.has(t) and t < MAX_TIER:
			t += 1
		out[i] = t
		placed.append(i)
	return out


## The Label3D.offset for a tier (label pixels).
static func offset_for(tier: int) -> Vector2:
	return Vector2(0.0, float(tier) * LINE_PX)


static func _before(a: int, b: int, points: Array[Vector2]) -> bool:
	var pa := points[a]
	var pb := points[b]
	if not is_equal_approx(pa.y, pb.y):
		return pa.y < pb.y
	if not is_equal_approx(pa.x, pb.x):
		return pa.x < pb.x
	return a < b
