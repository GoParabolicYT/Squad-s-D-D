class_name CabinKit
extends RefCounted
## Building blocks for the cabin (ui/theme/cabin/): Poly Haven PBR materials and models (assets/hq/polyhaven/<id>/,
## CC0, listed in assets/hq/manifest.json), meshes made in code (boxes, lathes, tubes, logs), and placing things by
## their measured base (docs/data/grounding_rules.json).
##
## Geometry is authored in metres under the cabin's "Room" node, which is scaled to the dice board's units
## (CabinScene.UNIT per metre), so the dice board instances at scale 1 with its locked lighting untouched.

const PH := "res://assets/hq/polyhaven/"
const RES := ["4k", "2k", "1k"]  # the game world is capped at 4K (docs/data/asset_quality.json v2)

## Load the library textures (off in quick tests: the shapes, and so the grounding, stay the same).
var hq := true
## Texture detail per tier: 1 = full (parallax on), 0 = plain.
var detail := 1.0
var _cache: Dictionary = {}   # key -> Material or Texture2D or PackedScene


# ------------------------------------------------------------------------------------------------ library files

## The file of one map of a Poly Haven texture set (map: "diff", "nor_gl", "arm", "disp"), or "" when absent.
## (Some sets name their colour map "albedo" or "diffuse": "diff" finds those too.)
func texture_path(id: String, map: String) -> String:
	var names: Array[String] = [map]
	if map == "diff":
		names.append("albedo")
		names.append("diffuse")
	for m: String in names:
		for r: String in RES:
			var p := "%s%s/%s_%s_%s.jpg" % [PH, id, id, m, r]
			if ResourceLoader.exists(p):
				return p
	return ""


func model_path(id: String) -> String:
	for r: String in ["4k", "2k", "1k"]:
		var p := "%s%s/%s_%s.gltf" % [PH, id, id, r]
		if ResourceLoader.exists(p):
			return p
	return ""


## Every library file the cabin uses, for loading them on threads before it is shown.
func library_paths(texture_ids: Array[String], model_ids: Array[String]) -> PackedStringArray:
	var out := PackedStringArray()
	if hq:
		for id: String in texture_ids:
			for map: String in ["diff", "nor_gl", "arm"]:   # no height maps: nothing uses parallax (VRAM)
				var p := texture_path(id, map)
				if not p.is_empty():
					out.append(p)
	for id: String in model_ids:
		var p := model_path(id)
		if not p.is_empty():
			out.append(p)
	return out


## Keeps a resource loaded ahead (on a thread) so tex() and model() find it.
func keep(path: String, res: Resource) -> void:
	if res != null:
		_cache[path] = res


## A file whose threaded load had not finished when the cabin stopped waiting: tex() and model() leave it out (a
## plain colour, or no model) rather than block the main thread on load() until that thread is done.
func give_up(path: String) -> void:
	if not _cache.has(path):
		_cache[path] = null


func tex(id: String, map: String) -> Texture2D:
	if not hq:
		return null
	var p := texture_path(id, map)
	if p.is_empty():
		return null
	if not _cache.has(p):
		_cache[p] = load(p)
	return _cache[p] as Texture2D


## An instance of a library model, or null when its files are missing.
func model(id: String) -> Node3D:
	var p := model_path(id)
	if p.is_empty():
		return null
	if not _cache.has(p):
		_cache[p] = load(p)
	var scene := _cache[p] as PackedScene
	if scene == null:
		return null
	var n := scene.instantiate() as Node3D
	if n != null:
		n.name = id
	return n


## A PBR material from a Poly Haven set: albedo, OpenGL normal, packed AO/roughness/metal, height where it helps.
## opts: tile (metres one repeat covers), triplanar (world-space, for walls and stone), tint, rough_scale,
## normal (strength), parallax (height scale, UV-mapped surfaces only), uv (Vector2 repeats, UV-mapped), fallback.
func pbr(id: String, opts: Dictionary = {}) -> StandardMaterial3D:
	var key := id + JSON.stringify(opts)
	if _cache.has(key):
		return _cache[key] as StandardMaterial3D
	var m := StandardMaterial3D.new()
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var tint: Color = opts.get("tint", Color.WHITE)
	var diff := tex(id, "diff")
	if diff == null:
		m.albedo_color = opts.get("fallback", Color(0.3, 0.22, 0.16)) as Color
		m.roughness = 0.85
		_cache[key] = m
		return m
	m.albedo_texture = diff
	m.albedo_color = tint
	var nor := tex(id, "nor_gl")
	if nor != null:
		m.normal_enabled = true
		m.normal_texture = nor
		m.normal_scale = float(opts.get("normal", 1.0))
	var arm := tex(id, "arm")
	if arm != null:
		m.ao_enabled = true
		m.ao_texture = arm
		m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
		m.ao_light_affect = 0.35
		m.roughness_texture = arm
		m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
		m.roughness = float(opts.get("rough_scale", 1.0))
		m.metallic_texture = arm
		m.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
		m.metallic = float(opts.get("metal", 0.0))
	if bool(opts.get("triplanar", false)):
		var tile := float(opts.get("tile", 2.0)) * CabinScene.UNIT
		m.uv1_triplanar = true
		m.uv1_world_triplanar = true
		m.uv1_triplanar_sharpness = 6.0
		m.uv1_scale = Vector3.ONE / tile
	else:
		var uv: Vector2 = opts.get("uv", Vector2.ONE)
		m.uv1_scale = Vector3(uv.x, uv.y, 1.0)
		var height := float(opts.get("parallax", 0.0))
		var disp := tex(id, "disp")
		if height > 0.0 and disp != null and detail >= 1.0:
			m.heightmap_enabled = true
			m.heightmap_texture = disp
			m.heightmap_scale = height
			m.heightmap_deep_parallax = true
			m.heightmap_min_layers = 8
			m.heightmap_max_layers = 24
	_cache[key] = m
	return m


## A plain material (painted, ceramic, iron, glass...).
func plain(color: Color, roughness: float, metallic: float = 0.0, extra: Dictionary = {}) -> StandardMaterial3D:
	var key := "plain%s%f%f%s" % [color, roughness, metallic, JSON.stringify(extra)]
	if _cache.has(key):
		return _cache[key] as StandardMaterial3D
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.metallic = metallic
	if extra.has("clearcoat"):
		m.clearcoat_enabled = true
		m.clearcoat = float(extra["clearcoat"])
		m.clearcoat_roughness = float(extra.get("clearcoat_roughness", 0.2))
	if extra.has("emission"):
		m.emission_enabled = true
		m.emission = extra["emission"] as Color
		m.emission_energy_multiplier = float(extra.get("emission_energy", 1.0))
	if extra.has("noise"):
		m.normal_enabled = true
		m.normal_texture = noise_texture(float(extra["noise"]), true)
		m.normal_scale = float(extra.get("noise_strength", 0.3))
		m.uv1_triplanar = true
		m.uv1_scale = Vector3.ONE * float(extra.get("noise_scale", 4.0))
	_cache[key] = m
	return m


func noise_texture(frequency: float, as_normal: bool) -> NoiseTexture2D:
	var key := "noise%f%s" % [frequency, as_normal]
	if _cache.has(key):
		return _cache[key] as NoiseTexture2D
	var n := FastNoiseLite.new()
	n.frequency = frequency
	n.fractal_octaves = 4
	var t := NoiseTexture2D.new()
	t.width = 512
	t.height = 512
	t.seamless = true
	t.noise = n
	t.generate_mipmaps = true
	t.as_normal_map = as_normal
	t.bump_strength = 6.0
	_cache[key] = t
	return t


# ------------------------------------------------------------------------------------------------ nodes and meshes

func place(parent: Node3D, mesh: Mesh, at: Vector3, mat: Material, node_name: String = "") -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = at
	if mat != null:
		mi.material_override = mat
	if not node_name.is_empty():
		mi.name = node_name
	parent.add_child(mi)
	return mi


func box(parent: Node3D, size: Vector3, at: Vector3, mat: Material, node_name: String = "") -> MeshInstance3D:
	var b := BoxMesh.new()
	b.size = size
	return place(parent, b, at, mat, node_name)


func cylinder(parent: Node3D, radius: float, height: float, at: Vector3, mat: Material, sides: int = 24, top: float = -1.0) -> MeshInstance3D:
	var c := CylinderMesh.new()
	c.bottom_radius = radius
	c.top_radius = radius if top < 0.0 else top
	c.height = height
	c.radial_segments = sides
	c.rings = 1
	return place(parent, c, at, mat)


## A solid of revolution around +y from a profile of (radius, height) points, bottom to top. UV: u around, v up.
func lathe(profile: PackedVector2Array, sides: int = 40, smooth: bool = true) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var total := 0.0
	var lengths := PackedFloat32Array([0.0])
	for i in range(1, profile.size()):
		total += profile[i].distance_to(profile[i - 1])
		lengths.append(total)
	for i in range(profile.size() - 1):
		var a := profile[i]
		var b := profile[i + 1]
		if a.is_equal_approx(b):
			continue
		var tangent := (b - a).normalized()
		var n2 := Vector2(tangent.y, -tangent.x)  # outward for a profile going up the outside
		for s in range(sides):
			var t0 := float(s) / sides
			var t1 := float(s + 1) / sides
			var q := [[a, t0, lengths[i]], [a, t1, lengths[i]], [b, t1, lengths[i + 1]], [b, t0, lengths[i + 1]]]
			var verts: Array[Vector3] = []
			var norms: Array[Vector3] = []
			var uvs: Array[Vector2] = []
			for c: Array in q:
				var p: Vector2 = c[0]
				var ang := float(c[1]) * TAU
				var dir := Vector3(cos(ang), 0.0, sin(ang))
				verts.append(dir * p.x + Vector3.UP * p.y)
				norms.append((dir * n2.x + Vector3.UP * n2.y).normalized())
				uvs.append(Vector2(float(c[1]), float(c[2]) / maxf(total, 1e-4)))
			for tri: Array in [[0, 1, 2], [0, 2, 3]]:
				for k: int in tri:
					st.set_normal(norms[k])
					st.set_uv(uvs[k])
					st.add_vertex(verts[k])
	if not smooth:
		st.generate_normals()
	st.generate_tangents()
	return st.commit()


## A tube along a path of points with a radius per point (antlers, a coat hook, a handle). Capped at both ends.
func tube(points: PackedVector3Array, radii: PackedFloat32Array, sides: int = 10) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var frames: Array[Basis] = []
	var up := Vector3.UP
	for i in range(points.size()):
		var fwd := (points[mini(i + 1, points.size() - 1)] - points[maxi(i - 1, 0)]).normalized()
		if absf(fwd.dot(up)) > 0.95:
			up = Vector3.RIGHT
		var side := up.cross(fwd).normalized()
		up = fwd.cross(side).normalized()
		frames.append(Basis(side, up, fwd))
	var length := 0.0
	for i in range(points.size() - 1):
		var l0 := length
		length += points[i].distance_to(points[i + 1])
		for s in range(sides):
			var a0 := TAU * s / sides
			var a1 := TAU * (s + 1) / sides
			var ring := [[i, a0, l0], [i + 1, a0, length], [i + 1, a1, length], [i, a1, l0]]
			var vs: Array[Vector3] = []
			var ns: Array[Vector3] = []
			var us: Array[Vector2] = []
			for r: Array in ring:
				var k := int(r[0])
				var f: Basis = frames[k]
				var dir := f.x * cos(float(r[1])) + f.y * sin(float(r[1]))
				vs.append(points[k] + dir * radii[k])
				ns.append(dir)
				us.append(Vector2(float(r[1]) / TAU, float(r[2])))
			for tri: Array in [[0, 1, 2], [0, 2, 3]]:
				for k: int in tri:
					st.set_normal(ns[k])
					st.set_uv(us[k])
					st.add_vertex(vs[k])
	st.generate_tangents()
	return st.commit()


## A rough round log along +x, `length` long: slightly irregular radius, UV u around the log, v along it (in
## circumferences), so a texture's vertical grain runs along the log.
func log_mesh(length: float, radius: float, seed_value: int, sides: int = 18, rings: int = 10) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var bumps: Array[float] = []
	for s in range(sides):
		bumps.append(rng.randf_range(0.94, 1.04))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var taper := rng.randf_range(-0.06, 0.06)
	for r in range(rings):
		for s in range(sides):
			var quad := [[r, s], [r + 1, s], [r + 1, s + 1], [r, s + 1]]
			var vs: Array[Vector3] = []
			var us: Array[Vector2] = []
			for q: Array in quad:
				var rr := int(q[0])
				var ss := int(q[1])
				var x := -length * 0.5 + length * float(rr) / rings
				var ang := TAU * float(ss) / sides
				var rad := radius * bumps[ss % sides] * (1.0 + taper * (float(rr) / rings - 0.5)) * (1.0 + 0.02 * sin(float(rr) * 1.7 + seed_value))
				vs.append(Vector3(x, cos(ang) * rad, sin(ang) * rad))
				us.append(Vector2(float(ss) / sides, x / (radius * TAU)))
			for tri: Array in [[0, 1, 2], [0, 2, 3]]:
				for k: int in tri:
					st.set_uv(us[k])
					st.add_vertex(vs[k])
	st.generate_normals()
	st.generate_tangents()
	return st.commit()


# ------------------------------------------------------------------------------------------------ measuring and grounding

## The transform of `node` relative to `root` (works before either is in the tree).
static func relative_xform(node: Node3D, root: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != root:
		var n3 := n as Node3D
		if n3 != null:
			t = n3.transform * t
		n = n.get_parent()
	return t


## The box around every mesh under `node` (itself included), in `root`'s space. Lights, particles and other
## non-solid visuals (meta "not_solid") are left out.
static func solid_aabb(node: Node3D, root: Node3D) -> AABB:
	var out := AABB()
	var first := true
	var stack: Array[Node] = [node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.has_meta(&"not_solid"):
			continue
		var gi := n as GeometryInstance3D
		if gi != null and (gi is MeshInstance3D or gi is MultiMeshInstance3D or gi is CSGShape3D):
			var box_l := gi.get_aabb()
			if box_l.size.length() > 0.0:
				var box_r := relative_xform(gi, root) * box_l
				if first:
					out = box_r
					first = false
				else:
					out = out.merge(box_r)
		for c: Node in n.get_children():
			stack.append(c)
	return out


## The lowest point of every mesh vertex under `node`, in `root`'s space (tighter than the box for turned objects).
static func lowest_point(node: Node3D, root: Node3D) -> float:
	var low := INF
	var stack: Array[Node] = [node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.has_meta(&"not_solid"):
			continue
		var mi := n as MeshInstance3D
		if mi != null and mi.mesh != null:
			var xf := relative_xform(mi, root)
			for s in range(mi.mesh.get_surface_count()):
				var arrays := mi.mesh.surface_get_arrays(s)
				if arrays.is_empty():
					continue
				var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				for v: Vector3 in verts:
					low = minf(low, (xf * v).y)
		for c: Node in n.get_children():
			stack.append(c)
	return low


## Moves `node` (under the room, metres) up or down so its lowest point rests at `y` (metres). Upright things use
## their measured box (exact when only turned about the vertical); tilted ones (`precise`) every vertex.
static func rest_on(node: Node3D, room: Node3D, y: float, precise: bool = false) -> void:
	var low := INF
	if precise:
		low = lowest_point(node, room)
	else:
		var box := solid_aabb(node, room)
		if box.size != Vector3.ZERO:
			low = box.position.y
	if low == INF:
		return
	node.position.y += (y - low) / _parent_scale(node, room)


## How much the node's parent chain scales its position, relative to the room (1 for direct children).
static func _parent_scale(node: Node3D, room: Node3D) -> float:
	var p := node.get_parent() as Node3D
	if p == null or p == room:
		return 1.0
	return relative_xform(p, room).basis.get_scale().y


## A library model placed in the room: turned `yaw_deg`, scaled, its base resting on `surface_y` (metres), and
## marked for the grounding check. Null when the model's files are missing.
func prop(parent: Node3D, room: Node3D, id: String, at: Vector3, yaw_deg: float, surface_y: float, size: float = 1.0) -> Node3D:
	var n := model(id)
	if n == null:
		return null
	n.position = at
	n.rotation.y = deg_to_rad(yaw_deg)
	n.scale = Vector3.ONE * size
	parent.add_child(n)
	rest_on(n, room, surface_y)
	mark_prop(n)
	return n


## Marks a solid prop for the grounding check: "down" (it rests on what is under it) or "wall" (fixed to the wall
## behind it, `facing` = the direction away from the wall).
static func mark_prop(node: Node3D, support: String = "down", facing: Vector3 = Vector3.ZERO) -> void:
	node.add_to_group(&"cabin_prop")
	node.set_meta(&"support", support)
	if facing != Vector3.ZERO:
		node.set_meta(&"facing", facing)


static func not_solid(node: Node) -> void:
	node.set_meta(&"not_solid", true)
