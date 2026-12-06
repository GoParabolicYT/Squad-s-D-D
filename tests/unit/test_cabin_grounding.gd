extends TestCase
## Nothing in the menu cabin floats (docs/data/grounding_rules.json): every prop that rests on something (meta
## support "down") has a surface under its lowest point no more than 2 cm below it and no more than 5 cm into it,
## found by rays cast down from just above its base; everything hung on a wall (support "wall") is within 2 cm of
## the wall behind it. The cabin's solid meshes get temporary trimesh colliders for the rays (on their own physics
## layer), each prop's own (and what rests on it) left out of its own check.

const MAX_GAP := 0.02
const MAX_SINK := 0.05
const RAY_LAYER := 1 << 19
const GRID := 5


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
			stack.append(c)
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or _hidden(mi, cabin) or (mi.layers & CabinScene.OUTSIDE_LAYER) != 0:
			continue
		var shape := mi.mesh.create_trimesh_shape()
		if shape == null:
			continue
		var body := StaticBody3D.new()
		body.collision_layer = RAY_LAYER
		body.collision_mask = 0
		var cs := CollisionShape3D.new()
		cs.shape = shape
		body.add_child(cs)
		mi.add_child(body)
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
			var lo := Vector2(INF, INF)
			var hi := Vector2(-INF, -INF)
			for p: Vector3 in pts:
				low = minf(low, p.y)
				lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.z))
				hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.z))
			var best := -INF
			for i in range(GRID):
				for j in range(GRID):
					var fx := lerpf(0.05, 0.95, float(i) / float(GRID - 1))
					var fz := lerpf(0.05, 0.95, float(j) / float(GRID - 1))
					var from := Vector3(lerpf(lo.x, hi.x, fx), low + (MAX_SINK + 0.01) * u, lerpf(lo.y, hi.y, fz))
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
