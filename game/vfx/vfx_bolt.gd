class_name VfxBolt
extends RefCounted
## Seeded procedural lightning and the camera-facing ribbons the VFX library draws its bolts, trails and
## tendrils with. Pure geometry: the same seed gives the same bolt.


## A jagged channel from a to b (midpoint displacement) plus forked branches. Returns an Array of
## {"pts": PackedVector3Array, "w": float (width scale)}.
static func channel(rng: RandomNumberGenerator, a: Vector3, b: Vector3, jag: float, branches: int, levels: int = 6) -> Array:
	var out: Array = []
	var main := _displace(rng, a, b, jag, levels)
	out.append({"pts": main, "w": 1.0})
	for i in branches:
		if main.size() < 4:
			break
		var at := rng.randi_range(1, main.size() - 3)
		var p0 := main[at]
		var rest := b.distance_to(p0)
		var dir := (main[at + 1] - p0).normalized()
		var side := _perp(rng, dir)
		var bdir := (dir + side * rng.randf_range(0.5, 1.1)).normalized()
		var blen := rest * rng.randf_range(0.25, 0.55)
		var end := p0 + bdir * blen
		out.append({"pts": _displace(rng, p0, end, jag * 1.1, maxi(levels - 2, 2)), "w": 0.5})
	return out


static func _displace(rng: RandomNumberGenerator, a: Vector3, b: Vector3, jag: float, levels: int) -> PackedVector3Array:
	var pts := PackedVector3Array([a, b])
	var amp := a.distance_to(b) * jag
	for l in levels:
		var next := PackedVector3Array()
		for i in pts.size() - 1:
			var p0 := pts[i]
			var p1 := pts[i + 1]
			next.append(p0)
			var mid := (p0 + p1) * 0.5
			var dir := (p1 - p0).normalized()
			next.append(mid + _perp(rng, dir) * rng.randf_range(-amp, amp))
		next.append(pts[pts.size() - 1])
		pts = next
		amp *= 0.55
	return pts


static func _perp(rng: RandomNumberGenerator, dir: Vector3) -> Vector3:
	var r := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1))
	var p := r - dir * r.dot(dir)
	return p.normalized() if p.length() > 0.0001 else Vector3.UP.cross(dir).normalized()


## Writes camera-facing strips for polylines into an ImmediateMesh: UV.x runs along each line (0 = first
## point), UV.y across it (0..1). `widths` gives a width per line (metres); `taper` narrows the far end.
static func ribbons(im: ImmediateMesh, lines: Array, cam: Vector3, width: float, taper: float = 0.0) -> void:
	im.clear_surfaces()
	var any := false
	for l: Variant in lines:
		if ((l as Dictionary)["pts"] as PackedVector3Array).size() >= 2:
			any = true
			break
	if not any:
		return
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for l: Variant in lines:
		var ld: Dictionary = l
		var pts: PackedVector3Array = ld["pts"]
		var w := width * float(ld.get("w", 1.0))
		var n := pts.size()
		if n < 2:
			continue
		var prev_l := Vector3.ZERO
		var prev_r := Vector3.ZERO
		for i in n:
			var p := pts[i]
			var d := (pts[mini(i + 1, n - 1)] - pts[maxi(i - 1, 0)]).normalized()
			var to_cam := (cam - p).normalized()
			var side := d.cross(to_cam)
			side = side.normalized() if side.length() > 0.0001 else Vector3.RIGHT
			var u := float(i) / float(n - 1)
			var hw := w * 0.5 * (1.0 - taper * u)
			var pl := p - side * hw
			var pr := p + side * hw
			if i > 0:
				im.surface_set_normal(to_cam)
				var u0 := float(i - 1) / float(n - 1)
				im.surface_set_uv(Vector2(u0, 0.0))
				im.surface_add_vertex(prev_l)
				im.surface_set_uv(Vector2(u0, 1.0))
				im.surface_add_vertex(prev_r)
				im.surface_set_uv(Vector2(u, 1.0))
				im.surface_add_vertex(pr)
				im.surface_set_uv(Vector2(u0, 0.0))
				im.surface_add_vertex(prev_l)
				im.surface_set_uv(Vector2(u, 1.0))
				im.surface_add_vertex(pr)
				im.surface_set_uv(Vector2(u, 0.0))
				im.surface_add_vertex(pl)
			prev_l = pl
			prev_r = pr
	im.surface_end()
