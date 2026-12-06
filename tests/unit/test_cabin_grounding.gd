extends TestCase
## Nothing in the menu cabin floats (docs/data/grounding_rules.json): every prop that rests on something (meta
## support "down") has a surface under its lowest point no more than 2 cm below it and no more than 5 cm into it,
## found by rays cast down from its base (every point within a centimetre of its lowest); everything hung on a wall (support "wall") is within 2 cm of
## the wall behind it. The cabin's solid meshes get temporary trimesh colliders for the rays (on their own physics
## layer), each prop's own (and what rests on it) left out of its own check.

const MAX_GAP := 0.02
const MAX_SINK := 0.05
const RAY_LAYER := 1 << 19
const GRID := 9
const BASE_RAYS := 48


func _cabin() -> CabinScene:
	var cabin := CabinScene.new()
	cabin.async_load = false
	cabin.hq = false
	cabin.forced_tier = "low"
	cabin.with_sound = false
	cabin.still = true
	tree.root.add_child(cabin)
	return cabin


## The nearest prop at or above `node` (itself included), or null.
static func _prop_of(node: Node, cabin: Node) -> Node3D:
	var n := node
	while n != null and n != cabin:
		if n.is_in_group(&"cabin_prop"):
			return n as Node3D
		n = n.get_parent()
	return null


static func _hidden(node: Node, cabin: Node) -> bool:
	var n := node
	while n != null and n != cabin:
		if n.has_meta(&"not_solid"):
			return true
		var n3 := n as Node3D
		if n3 != null and not n3.visible:
			return true
		n = n.get_parent()
	return false


## Colliders for every solid mesh; returns body RID -> the prop it belongs to (or null).
func _colliders(cabin: CabinScene) -> Dictionary:
	var owners: Dictionary = {}
	var stack: Array[Node] = [cabin]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c: Node in n.get_children():
			if not (c is SubViewport):   # the window's night scene is another world
				stack.append(c)
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or _hidden(mi, cabin) or (mi.layers & CabinScene.OUTSIDE_LAYER) != 0:
			continue
		# In world units (the physics welds points closer than 0.1 mm: small props in metres would collapse), real
		# triangles only.
		var xf := mi.global_transform
		var faces := mi.mesh.get_faces()
		var kept := PackedVector3Array()
		for t in range(0, faces.size() - 2, 3):
			var a := xf * faces[t]
			var b := xf * faces[t + 1]
			var c := xf * faces[t + 2]
			if (b - a).cross(c - a).length() > 1e-6:
				kept.append_array([a, b, c])
		if kept.size() < 3:
			continue
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(kept)
		var body := StaticBody3D.new()
		body.collision_layer = RAY_LAYER
		body.collision_mask = 0
		var cs := CollisionShape3D.new()
		cs.shape = shape
		body.add_child(cs)
		cabin.add_child(body)
		owners[body.get_rid()] = _prop_of(mi, cabin)
	return owners


## Every mesh vertex under `node` (solid parts only), in world space.
static func _points(node: Node3D, cabin: Node) -> PackedVector3Array:
	var out := PackedVector3Array()
	var stack: Array[Node] = [node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c: Node in n.get_children():
			stack.append(c)
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or _hidden(mi, cabin):
			continue
		var xf := mi.global_transform
		for s in range(mi.mesh.get_surface_count()):
			var arrays := mi.mesh.surface_get_arrays(s)
			if arrays.is_empty():
				continue
			for v: Vector3 in arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array:
				out.append(xf * v)
	return out


## The bodies a prop's own check leaves out: its own, and those of props resting on it (nested under it).
static func _own_bodies(prop: Node3D, owners: Dictionary) -> Array[RID]:
	var out: Array[RID] = []
	for rid: RID in owners:
		var p: Variant = owners[rid]
		if p == null:
			continue
		var pn := p as Node3D
		if pn == prop or prop.is_ancestor_of(pn):
			out.append(rid)
	return out


func test_nothing_in_the_cabin_floats() -> void:
	var cabin := _cabin()
	assert_true(cabin.built, "the cabin builds")
	var owners := _colliders(cabin)
	await tree.physics_frame
	await tree.physics_frame
	var space := cabin.get_world_3d().direct_space_state
	var u := CabinScene.UNIT
	var problems: Array[String] = []
	var checked := 0
	for node: Node in tree.get_nodes_in_group(&"cabin_prop"):
		if not cabin.is_ancestor_of(node):
			continue
		var prop := node as Node3D
		var support := String(prop.get_meta(&"support", "down"))
		var pts := _points(prop, cabin)
		if pts.is_empty():
			continue
		var exclude := _own_bodies(prop, owners)
		var label := "%s (%s)" % [prop.name, cabin.get_path_to(prop)]
		if support == "down":
			checked += 1
			var low := INF
			for p: Vector3 in pts:
				low = minf(low, p.y)
			var base := PackedVector3Array()
			for p: Vector3 in pts:
				if p.y < low + 0.01 * u:
					base.append(p)
			# Rays from base points, and from a fine grid over the base's footprint (a log touches its fire dog
			# between two of its mesh's rings).
			var starts: Array[Vector2] = []
			var step := maxi(1, base.size() / BASE_RAYS)
			var lo := Vector2(INF, INF)
			var hi := Vector2(-INF, -INF)
			for k in range(base.size()):
				lo = Vector2(minf(lo.x, base[k].x), minf(lo.y, base[k].z))
				hi = Vector2(maxf(hi.x, base[k].x), maxf(hi.y, base[k].z))
				if k % step == 0:
					starts.append(Vector2(base[k].x, base[k].z))
			for i in range(GRID):
				for j in range(GRID):
					starts.append(Vector2(lerpf(lo.x, hi.x, float(i) / float(GRID - 1)), lerpf(lo.y, hi.y, float(j) / float(GRID - 1))))
			var best := -INF
			for at: Vector2 in starts:
				var from := Vector3(at.x, low + (MAX_SINK + 0.01) * u, at.y)
				var q := PhysicsRayQueryParameters3D.create(from, from - Vector3(0, 1.0 * u, 0), RAY_LAYER, exclude)
				var hit := space.intersect_ray(q)
				if not hit.is_empty():
					best = maxf(best, (hit["position"] as Vector3).y)
			if best == -INF:
				problems.append("%s: nothing under it" % label)
				continue
			var gap := (low - best) / u
			if gap > MAX_GAP or gap < -MAX_SINK:
				problems.append("%s: base %.3f m %s its surface" % [label, absf(gap), "above" if gap > 0.0 else "into"])
		elif support == "wall":
			checked += 1
			var facing: Vector3 = (prop.get_meta(&"facing", Vector3.BACK) as Vector3).normalized()
			var centre := Vector3.ZERO
			for p: Vector3 in pts:
				centre += p
			centre /= pts.size()
			var back := -INF
			for p: Vector3 in pts:
				back = maxf(back, (p - centre).dot(-facing))
			var side := facing.cross(Vector3.UP).normalized()
			var nearest := INF
			for i in range(GRID):
				for j in range(GRID):
					var a := lerpf(-0.4, 0.4, float(i) / float(GRID - 1)) * 0.3 * u
					var b := lerpf(-0.4, 0.4, float(j) / float(GRID - 1)) * 0.3 * u
					var from := centre + side * a + Vector3.UP * b
					var q := PhysicsRayQueryParameters3D.create(from, from - facing * 1.5 * u, RAY_LAYER, exclude)
					var hit := space.intersect_ray(q)
					if not hit.is_empty():
						nearest = minf(nearest, from.distance_to(hit["position"] as Vector3) - back)
			if nearest == INF:
				problems.append("%s: no wall behind it" % label)
			elif nearest / u > MAX_GAP or nearest / u < -MAX_SINK:
				problems.append("%s: %.3f m from its wall" % [label, nearest / u])
	assert_true(checked >= 30, "the cabin's props are marked for this check (%d)" % checked)
	assert_eq(problems, [] as Array[String], "floating or sunken props")
	cabin.queue_free()
	await tree.process_frame
