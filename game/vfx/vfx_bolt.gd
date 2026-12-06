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


## Writes camera-facing strips for polylines into a mesh (an ArrayMesh in one call; an ImmediateMesh vertex by
## vertex): UV.x runs along each line (0 = first point), UV.y across it (0..1). Each line's "w" scales `width`
## (metres); `taper` narrows the far end. The normal of every vertex points at the camera.
static func ribbons(mesh: Mesh, lines: Array, cam: Vector3, width: float, taper: float = 0.0) -> void:
	var am := mesh as ArrayMesh
	var im := mesh as ImmediateMesh
	if am != null:
		am.clear_surfaces()
	elif im != null:
		im.clear_surfaces()
	else:
		return
	var segs := 0
	for l: Variant in lines:
		var c := ((l as Dictionary)["pts"] as PackedVector3Array).size()
		if c >= 2:
			segs += c - 1
	if segs == 0:
		return
	var verts := PackedVector3Array()
	verts.resize(segs * 6)
	var norms := PackedVector3Array()
	norms.resize(segs * 6)
	var uvs := PackedVector2Array()
	uvs.resize(segs * 6)
	var k := 0
	for l: Variant in lines:
		var ld: Dictionary = l
		var pts: PackedVector3Array = ld["pts"]
		var w := width * float(ld.get("w", 1.0))
		var n := pts.size()
		if n < 2:
			continue
		var prev_l := Vector3.ZERO
		var prev_r := Vector3.ZERO
		var inv := 1.0 / float(n - 1)
		for i in n:
			var p := pts[i]
			var d := (pts[mini(i + 1, n - 1)] - pts[maxi(i - 1, 0)]).normalized()
			var to_cam := (cam - p).normalized()
			var side := d.cross(to_cam)
			side = side.normalized() if side.length() > 0.0001 else Vector3.RIGHT
			var u := float(i) * inv
			var hw := w * 0.5 * (1.0 - taper * u)
			var pl := p - side * hw
			var pr := p + side * hw
			if i > 0:
				var u0 := float(i - 1) * inv
				verts[k] = prev_l
				uvs[k] = Vector2(u0, 0.0)
				verts[k + 1] = prev_r
				uvs[k + 1] = Vector2(u0, 1.0)
				verts[k + 2] = pr
				uvs[k + 2] = Vector2(u, 1.0)
				verts[k + 3] = prev_l
				uvs[k + 3] = Vector2(u0, 0.0)
				verts[k + 4] = pr
				uvs[k + 4] = Vector2(u, 1.0)
				verts[k + 5] = pl
				uvs[k + 5] = Vector2(u, 0.0)
				for j in 6:
					norms[k + j] = to_cam
				k += 6
			prev_l = pl
			prev_r = pr
	if am != null:
		var arr: Array = []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = verts
		arr[Mesh.ARRAY_NORMAL] = norms
		arr[Mesh.ARRAY_TEX_UV] = uvs
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		return
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in k:
		im.surface_set_normal(norms[j])
		im.surface_set_uv(uvs[j])
		im.surface_add_vertex(verts[j])
	im.surface_end()
