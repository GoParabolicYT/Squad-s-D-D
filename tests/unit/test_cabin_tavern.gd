extends TestCase
## The tavern, inn and home props (game/env/data/props_tavern.json, scenes in assets/cabin/tavern/, made by the cabin
## stream): every variant loads, EnvLibrary builds it standing on the ground, it fits the props.json footprint it
## was made for, its textures keep the asset caps (docs/data/asset_quality.json), and nothing in a composed scene
## floats (every part marked support "down" has a surface under its lowest point, 2 cm at most below it).

const CATALOG := "res://game/env/data/props_tavern.json"
const STAGED := "res://assets/cabin/tavern/props_tavern.json"
const SCALE := 10.0          # the physics check runs at 10x (Jolt welds points closer than 0.1 mm)
const RAY_LAYER := 1 << 19
const MAX_GAP := 0.02
const MAX_SINK := 0.05


func _catalog() -> Dictionary:
	var path := CATALOG if ResourceLoader.exists(CATALOG) or FileAccess.file_exists(CATALOG) else STAGED
	var r := JsonUtil.read_file(path)
	if not r.ok or not (r.value is Dictionary):
		return {}
	var kinds: Variant = (r.value as Dictionary).get("kinds", {})
	return kinds if kinds is Dictionary else {}


func test_every_variant_builds_grounded_and_fits() -> void:
	var kinds := _catalog()
	assert_true(kinds.size() >= 24, "the tavern, inn and home kinds (%d)" % kinds.size())
	var problems: Array[String] = []
	var built := 0
	var stage := Node3D.new()
	tree.root.add_child(stage)
	for kind: String in kinds:
		var d: Dictionary = kinds[kind]
		EnvLibrary.add_kind("tavern_test_" + kind, d)
		var variants: Array = d.get("variants", [])
		assert_true(variants.size() >= 1, "%s has variants" % kind)
		for i in range(variants.size()):
			var v: Dictionary = variants[i]
			var path := String(v.get("scene", ""))
			if not ResourceLoader.exists(path):
				problems.append("%s: %s is missing" % [kind, path])
				continue
			var fp: Array = v.get("footprint_m", [1.0, 1.0])
			var node := EnvLibrary.build("tavern_test_" + kind, {"variant": i, "footprint_m": fp}, 1)
			if node == null:
				problems.append("%s/%d: does not build" % [kind, i])
				continue
			built += 1
			stage.add_child(node)
			var size: Vector3 = node.get_meta(&"env_size", Vector3.ZERO)
			if size.x > float(fp[0]) * 1.03 + 0.01 or size.z > float(fp[1]) * 1.03 + 0.01:
				problems.append("%s/%d: %.2f x %.2f m is over its footprint %s" % [kind, i, size.x, size.z, fp])
			if size.y < 0.01:
				problems.append("%s/%d: flat" % [kind, i])
			var low := CabinKit.lowest_point(node, stage)
			if low > 0.001 or low < -0.05:
				problems.append("%s/%d: lowest point %.3f m (it must stand on y = 0)" % [kind, i, low])
			_check_textures(node, kind, i, problems)
			node.queue_free()
	stage.queue_free()
	await tree.process_frame
	assert_true(built >= 60, "variants built (%d)" % built)
	for pr: String in problems:
		print("tavern problem: ", pr)
	assert_eq(problems, [] as Array[String], "tavern props")


func _check_textures(node: Node, kind: String, i: int, problems: Array[String]) -> void:
	var stack: Array[Node] = [node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for s in range(mi.mesh.get_surface_count()):
			var m := mi.mesh.surface_get_material(s) as BaseMaterial3D
			if m == null:
				continue
			for t: Texture2D in [m.albedo_texture, m.normal_texture, m.roughness_texture]:
				# Poly Haven's 4K sets are 4096 on the short side (wool_boucle's are 4096 x 5076).
				if t != null and mini(t.get_width(), t.get_height()) > 4096:
					problems.append("%s/%d: a texture over the 4K cap (%s)" % [kind, i, t.resource_path])


func test_nothing_floats_in_the_composed_props() -> void:
	var kinds := _catalog()
	var problems: Array[String] = []
	var checked := 0
	for kind: String in kinds:
		for v: Variant in (kinds[kind] as Dictionary).get("variants", []):
			var path := String((v as Dictionary).get("scene", ""))
			if not ResourceLoader.exists(path):
				continue
			var ps := load(path) as PackedScene
			if ps == null:
				continue
			var holder := Node3D.new()
			holder.scale = Vector3.ONE * SCALE
			tree.root.add_child(holder)
			var inst := ps.instantiate() as Node3D
			holder.add_child(inst)
			var marked: Array[Node3D] = []
			_marked(inst, marked)
			if marked.is_empty():
				holder.queue_free()
				continue
			# The bodies go under an unscaled node: their faces are already in world space (holder's 10x included).
			var phys := Node3D.new()
			tree.root.add_child(phys)
			var bodies := _colliders(phys, inst)
			await tree.physics_frame
			await tree.physics_frame
			var space := holder.get_world_3d().direct_space_state
			for prop: Node3D in marked:
				checked += 1
				var gap := _gap(prop, space, bodies)
				if gap == INF:
					problems.append("%s %s: nothing under it" % [path.get_file(), prop.name])
				elif gap > MAX_GAP or gap < -MAX_SINK:
					problems.append("%s %s: %.3f m %s its surface" % [path.get_file(), prop.name, absf(gap), "above" if gap > 0.0 else "into"])
			holder.queue_free()
			phys.queue_free()
			await tree.process_frame
	assert_true(checked >= 40, "dressing checked (%d)" % checked)
	for pr: String in problems:
		print("tavern problem: ", pr)
	assert_eq(problems, [] as Array[String], "floating or sunken dressing")


func _marked(n: Node, out: Array[Node3D]) -> void:
	if n is Node3D and String(n.get_meta(&"support", "")) == "down":
		out.append(n as Node3D)
	for c: Node in n.get_children():
		_marked(c, out)


static func _solid(n: Node, top: Node) -> bool:
	var c := n
	while c != null and c != top:
		if c.has_meta(&"not_solid"):
			return false
		c = c.get_parent()
	return true


## A collider per solid mesh (world space, real triangles only), under `holder` (unscaled); body RID -> the mesh.
func _colliders(holder: Node3D, inst: Node3D) -> Dictionary:
	var out: Dictionary = {}
	var stack: Array[Node] = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or not _solid(mi, inst):
			continue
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
		holder.add_child(body)
		out[body.get_rid()] = mi
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = RAY_LAYER
	var fs := CollisionShape3D.new()
	var plane := WorldBoundaryShape3D.new()
	fs.shape = plane
	floor_body.add_child(fs)
	holder.add_child(floor_body)
	return out


## How far the prop's lowest point stands above what is under it (metres; negative: sunk in), INF for nothing.
func _gap(prop: Node3D, space: PhysicsDirectSpaceState3D, bodies: Dictionary) -> float:
	var pts := PackedVector3Array()
	var stack: Array[Node] = [prop]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or not _solid(mi, prop.get_parent()):
			continue
		var xf := mi.global_transform
		for s in range(mi.mesh.get_surface_count()):
			var arrays := mi.mesh.surface_get_arrays(s)
			if arrays.is_empty():
				continue
			for p: Vector3 in arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array:
				pts.append(xf * p)
	if pts.is_empty():
		return 0.0
	var exclude: Array[RID] = []
	for rid: RID in bodies:
		var mi := bodies[rid] as MeshInstance3D
		if mi == prop or prop.is_ancestor_of(mi):
			exclude.append(rid)
	var low := INF
	for p: Vector3 in pts:
		low = minf(low, p.y)
	var best := -INF
	var k := 0
	for p: Vector3 in pts:
		if p.y > low + 0.01 * SCALE:
			continue
		k += 1
		if k > 64:
			break
		var from := Vector3(p.x, low + (MAX_SINK + 0.01) * SCALE, p.z)
		var q := PhysicsRayQueryParameters3D.create(from, from - Vector3(0, 1.0 * SCALE, 0), RAY_LAYER, exclude)
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			best = maxf(best, (hit["position"] as Vector3).y)
	if best == -INF:
		return INF
	return (low - best) / SCALE
