class_name PropBuilder
extends RefCounted
## Builds a scene-builder prop (game/table/data/props.json) from its parts: boxes, cylinders and cones,
## spheres, capsules, rings, flames and seeded scatters (stones, bones, grass), each with a colour and a
## surface. The same data-driven idea as the overland kit (world/scripts/world_prop_kit.gd, see
## world/PROP_KIT.md), at miniature scale: that kit's builders work at landscape size on terrain and
## stream through WorldData, so the table has its own small builder instead of a dependency on it.
## Every part casts a shadow; glowing parts and flames don't.

const CATALOGUE := "res://game/table/data/props.json"
const SURFACE_SETS := "res://game/table/data/prop_surfaces.json"
const FLAME := preload("res://game/table/shaders/flame.gdshader")
## How far a prop's lowest point is set into the floor (m): none floats, and no seam shows under it.
const GROUND_SINK := 0.004
const SURFACES := {
	"wood": {"rough": 0.78, "metal": 0.0}, "bark": {"rough": 0.95, "metal": 0.0}, "stone": {"rough": 0.9, "metal": 0.0},
	"rock": {"rough": 0.95, "metal": 0.0}, "metal": {"rough": 0.45, "metal": 0.75}, "gold": {"rough": 0.32, "metal": 0.95},
	"cloth": {"rough": 0.96, "metal": 0.0}, "leaf": {"rough": 0.85, "metal": 0.0}, "paper": {"rough": 0.9, "metal": 0.0},
	"plaster": {"rough": 0.8, "metal": 0.0}, "bone": {"rough": 0.7, "metal": 0.0}, "glass": {"rough": 0.08, "metal": 0.0},
	"water": {"rough": 0.04, "metal": 0.1}, "glow": {"rough": 0.5, "metal": 0.0}, "dark": {"rough": 1.0, "metal": 0.0},
}

const ENV_CATALOGS := {"buildings.json": "buildings", "nature.json": "nature"}

static var _catalogue: Dictionary = {}
static var _env_defs: Dictionary = {}
static var _materials: Dictionary = {}
static var _surfaces: Dictionary = {}
static var _textures: Dictionary = {}


static func catalogue() -> Dictionary:
	if _catalogue.is_empty():
		var r := JsonUtil.read_file(CATALOGUE)
		_catalogue = r.value if r.ok and r.value is Dictionary else {"categories": [], "props": {}}
	return _catalogue


static func defs() -> Dictionary:
	return catalogue().get("props", {})


static func def(id: String) -> Dictionary:
	return defs().get(id, env_defs().get(id, {}))


## The world's buildings and nature (game/env/data/buildings.json, nature.json) as palette entries, for kinds
## props.json doesn't already list: {kind: {label, category "buildings" | "nature", size (cells), blocks_move,
## blocks_sight, tags}}. A prop whose def is such a kind is drawn by build() through EnvLibrary on every PC.
static func env_defs() -> Dictionary:
	if _env_defs.is_empty():
		var own := defs()
		for kind: String in EnvLibrary.kinds():
			var e := EnvLibrary.def(kind)
			var cat := String(ENV_CATALOGS.get(String(e.get("_catalog", "")), ""))
			if cat.is_empty() or own.has(kind) or not kind.is_valid_ascii_identifier():
				continue
			var building := cat == "buildings"
			var cells: Variant = e.get("cells", [1, 1])
			_env_defs[kind] = {"label": String(e.get("label", kind.capitalize())), "category": cat,
				"size": cells if cells is Array and (cells as Array).size() == 2 else [1, 1],
				"blocks_move": bool(e.get("blocks_move", building)), "blocks_sight": bool(e.get("blocks_sight", building)),
				"tags": e.get("tags", []) if e.get("tags") is Array else [String(e.get("category", ""))]}
	return _env_defs


static func categories() -> Array:
	var out: Array = (catalogue().get("categories", []) as Array).duplicate()
	out.append({"id": "buildings", "label": "Buildings"})
	out.append({"id": "nature", "label": "Nature"})
	return out


## Prop ids matching a search (label, id, category or tags) within a category ("" = all), sorted by label.
## The world's buildings and nature come in too when their models are on this PC.
static func search(text: String, category: String = "") -> Array[String]:
	var q := text.strip_edges().to_lower()
	var out: Array[String] = []
	var all := defs().duplicate()
	var env := env_defs()
	for kind: String in env:
		if EnvLibrary.has(kind):
			all[kind] = env[kind]
	for id: String in all:
		var d: Dictionary = all[id]
		if not category.is_empty() and String(d.get("category", "")) != category:
			continue
		if not q.is_empty():
			var hay := "%s %s %s %s" % [id, String(d.get("label", "")), String(d.get("category", "")), " ".join(PackedStringArray(d.get("tags", [])))]
			if not hay.to_lower().contains(q):
				continue
		out.append(id)
	out.sort_custom(func(a: String, b: String) -> bool: return String((all[a] as Dictionary).get("label", a)) < String((all[b] as Dictionary).get("label", b)))
	return out


## A prop record ready for table.prop.create (cells), from a catalogue entry.
static func record(def_id: String, at: Vector2, rot: float = 0.0, scale: float = 1.0, seed: int = 0) -> Dictionary:
	var d := def(def_id)
	var light: Variant = d.get("light", {})
	return {"def": def_id, "label": String(d.get("label", def_id)), "x": at.x, "y": at.y, "rot": rot, "scale": scale,
		"size": d.get("size", [1, 1]), "blocks_move": bool(d.get("blocks_move", false)),
		"blocks_sight": bool(d.get("blocks_sight", false)), "light": light if light is Dictionary else {}, "seed": seed}


static func _material(color: Color, surface: String) -> Material:
	var key := "%s|%s" % [color.to_html(false), surface]
	if _materials.has(key):
		return _materials[key]
	var s: Dictionary = SURFACES.get(surface, SURFACES["wood"])
	var m: BaseMaterial3D = _pbr(color, surface)
	if m == null:
		m = StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = float(s["rough"])
	m.metallic = float(s["metal"])
	if surface == "glow":
		m.emission_enabled = true
		m.emission = color
		m.emission_energy_multiplier = 1.6
		m.albedo_color = color.darkened(0.3)
	elif surface == "water":
		m.albedo_color = color
		m.metallic_specular = 0.9
	elif surface == "glass":
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_color = Color(color, 0.35)
	elif surface == "leaf" or surface == "cloth":
		m.rim_enabled = true
		m.rim = 0.15
	_materials[key] = m
	return m


## The surface's Poly Haven PBR set (game/table/data/prop_surfaces.json) at this part's colour, mapped
## triplanar in the part's own space; null when the surface has no set or its textures aren't on this PC.
static func _pbr(color: Color, surface: String) -> BaseMaterial3D:
	var env := EnvPropSurfaces.material(surface, color)
	if env != null:
		return env
	if _surfaces.is_empty():
		var r := JsonUtil.read_file(SURFACE_SETS)
		_surfaces = (r.value as Dictionary).get("surfaces", {"-": {}}) if r.ok and r.value is Dictionary else {"-": {}}
	var e: Dictionary = _surfaces.get(surface, {})
	if e.is_empty():
		return null
	var normal := _tex(String(e.get("normal", "")))
	var orm := _tex(String(e.get("orm", "")))
	if normal == null or orm == null:
		return null
	var m := ORMMaterial3D.new()
	var albedo := _tex(String(e.get("albedo", "")))
	var mean := _v3(e.get("mean", [0.5, 0.5, 0.5]))
	if albedo != null:
		m.albedo_texture = albedo
		m.albedo_color = Color(clampf(color.r / maxf(mean.x, 0.05), 0.0, 3.0), clampf(color.g / maxf(mean.y, 0.05), 0.0, 3.0), clampf(color.b / maxf(mean.z, 0.05), 0.0, 3.0))
	else:
		m.albedo_color = color
	m.normal_enabled = true
	m.normal_texture = normal
	m.orm_texture = orm
	m.uv1_triplanar = true
	m.uv1_triplanar_sharpness = 3.0
	m.uv1_scale = Vector3.ONE / maxf(float(e.get("tile_m", 1.0)), 0.05)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


static func _tex(path: String) -> Texture2D:
	if path.is_empty():
		return null
	if not _textures.has(path):
		_textures[path] = load(path) as Texture2D if TableSurfaces.loadable(path) else null
	return _textures[path]


## The prop as a node (metres, standing on y = 0, facing its record's rotation is up to the caller).
## Returns {"node": Node3D, "flames": Array[Vector3]} so the caller can light it.
static func build(def_id: String, rec: Dictionary) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%s:%d" % [def_id, int(rec.get("seed", 0))])
	var d := def(def_id)
	# a real model first: env_props' kinds (furniture, light sources: checks the models' files, keeps one
	# variant per record, tints), else env_nature's for kinds placed as props that env_props doesn't know
	# (trees, rocks); both fall back to the shapes below when assets/ isn't on this PC
	var env := EnvProps.build_for_table(def_id, rec)
	if env.is_empty() and EnvProps.kind(def_id).is_empty() and EnvLibrary.has(def_id):
		var fp := TableData.vec(rec.get("size", d.get("size", [1, 1])), Vector2.ONE) * 1.524
		var en := EnvLibrary.build(def_id, {"footprint_m": [fp.x, fp.y], "tint": String(rec.get("color", ""))}, int(rec.get("seed", 0)))
		if en != null:
			var fl: Array[Vector3] = []
			for f: Variant in (en.get_meta(&"flames", []) as Array):
				if f is Vector3:
					fl.append(f)
			if fl.is_empty():
				fl = EnvProps.flames(en)
			env = {"node": en, "flames": fl}
	if not env.is_empty():
		var size := 0.4
		for pv: Variant in (d.get("parts", []) as Array):
			if pv is Dictionary and String((pv as Dictionary).get("shape", "")) == "flame":
				size = float((pv as Dictionary).get("size", 0.4))
				break
		var efl: Array[Vector3] = env["flames"]
		for f: Vector3 in efl:
			_flame(env["node"] as Node3D, f, size, rng.randf() * 50.0)
		return env
	var root := Node3D.new()
	root.name = def_id
	var flames: Array[Vector3] = []
	var tint := String(rec.get("color", ""))
	var parts: Array = d.get("parts", [])
	if parts.is_empty():
		parts = [{"shape": "box", "size": [0.8, 0.8, 0.8], "at": [0, 0.4, 0], "color": "8a6a44", "surface": "wood"}]
	for pv: Variant in parts:
		if not (pv is Dictionary):
			continue
		var p: Dictionary = pv
		var shape := String(p.get("shape", "box"))
		var at := _v3(p.get("at", [0, 0, 0]))
		if shape == "flame":
			_flame(root, at, float(p.get("size", 0.5)), rng.randf() * 50.0)
			flames.append(at)
			continue
		var color := Color.from_string(String(p.get("color", "8a6a44")), Color(0.55, 0.42, 0.28))
		if not tint.is_empty():
			color = color.lerp(Color.from_string(tint, color), 0.5)
		var surface := String(p.get("surface", "wood"))
		var mat := _material(color, surface)
		if shape == "scatter":
			_scatter(root, p, mat, rng)
			continue
		var mesh := _mesh(shape, p)
		if mesh == null:
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = mat
		mi.position = at
		var r := _v3(p.get("rot", [0, 0, 0]))
		mi.rotation_degrees = r
		if p.get("scale") is Array:
			mi.scale = _v3(p["scale"])
		if surface == "glow" or surface == "water":
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if surface == "glow":
			mi.set_meta(&"not_solid", true)
		root.add_child(mi)
	_merge_parts(root)
	# the grounding rule: stand the prop on its measured lowest point (a hair into the floor, so no seam)
	var drop := lowest_point(root) + GROUND_SINK
	if absf(drop) > 0.001:
		for c in root.get_children():
			(c as Node3D).position.y -= drop
		for i in flames.size():
			flames[i].y -= drop
	return {"node": root, "flames": flames}


## Draw calls (QA PERF-005: a tavern floor was 5120): the prop's plain solid parts become one mesh per
## material, and parts smaller than SMALL_PART_M stop casting shadows. Glowing, watery and scattered parts
## stay as they are. The prop is still one node, so lifting and throwing it work the same.
const SMALL_PART_M := 0.15


static func _merge_parts(root: Node3D) -> void:
	var groups: Dictionary = {}   # [material, small] -> Array[MeshInstance3D]
	for c in root.get_children():
		var mi := c as MeshInstance3D
		if mi == null or mi.mesh == null or mi.has_meta(&"not_solid") or mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			continue
		var size := mi.mesh.get_aabb().size * mi.scale.abs()
		var small := maxf(size.x, maxf(size.y, size.z)) < SMALL_PART_M
		var key := [mi.material_override, small]
		if not groups.has(key):
			groups[key] = [] as Array[MeshInstance3D]
		(groups[key] as Array[MeshInstance3D]).append(mi)
	for key: Variant in groups:
		var list: Array[MeshInstance3D] = groups[key]
		var small := bool((key as Array)[1])
		if list.size() < 2:
			if small:
				list[0].cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			continue
		var st := SurfaceTool.new()
		for mi in list:
			st.append_from(mi.mesh, 0, mi.transform)
		var merged := MeshInstance3D.new()
		merged.name = "Merged"
		merged.mesh = st.commit()
		merged.material_override = list[0].material_override
		if small:
			merged.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for mi in list:
			root.remove_child(mi)
			mi.free()
		root.add_child(merged)


## The lowest point of a built prop's solid parts (metres, in the prop's own frame), for the grounding rule.
## Glowing parts (light cards, wisps) and flames don't count: they aren't solid.
static var _unit_sphere: SphereMesh


static func lowest_point(root: Node3D) -> float:
	var low := INF
	var stack: Array[Array] = [[root, Transform3D.IDENTITY]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var n: Node = item[0]
		var xf: Transform3D = item[1]
		for c in n.get_children():
			var c3 := c as Node3D
			if c3 == null:
				continue
			var cx := xf * c3.transform
			var mi := c3 as MeshInstance3D
			if mi != null and mi.mesh != null and not mi.has_meta(&"not_solid"):
				# every surface: a real model's legs are often a surface of their own (a table top is surface 0)
				for si in mi.mesh.get_surface_count():
					var arrays := mi.mesh.surface_get_arrays(si)
					for v: Vector3 in (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array):
						low = minf(low, (cx * v).y)
			var mm := c3 as MultiMeshInstance3D
			if mm != null and mm.multimesh != null and mm.multimesh.mesh != null and not mm.has_meta(&"not_solid"):
				for si in mm.multimesh.mesh.get_surface_count():
					var verts: PackedVector3Array = mm.multimesh.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]
					for i in mm.multimesh.instance_count:
						var ix := cx * mm.multimesh.get_instance_transform(i)
						for v: Vector3 in verts:
							low = minf(low, (ix * v).y)
			stack.append([c3, cx])
	return low if is_finite(low) else 0.0


static func _v3(v: Variant) -> Vector3:
	if v is Array and (v as Array).size() >= 3:
		var a: Array = v
		return Vector3(float(a[0]), float(a[1]), float(a[2]))
	return Vector3.ZERO


static func _mesh(shape: String, p: Dictionary) -> Mesh:
	match shape:
		"box":
			var b := BoxMesh.new()
			b.size = _v3(p.get("size", [1, 1, 1]))
			return b
		"cyl":
			var c := CylinderMesh.new()
			c.top_radius = float(p.get("r", 0.5))
			c.bottom_radius = float(p.get("r2", p.get("r", 0.5)))
			c.height = float(p.get("h", 1.0))
			c.radial_segments = int(p.get("sides", 32))
			c.rings = 1
			return c
		"sphere":
			var s := SphereMesh.new()
			s.radius = float(p.get("r", 0.5))
			s.height = s.radius * 2.0
			s.radial_segments = 32
			s.rings = 16
			return s
		"capsule":
			var k := CapsuleMesh.new()
			k.radius = float(p.get("r", 0.25))
			k.height = float(p.get("h", 1.0))
			return k
		"torus":
			var t := TorusMesh.new()
			var r := float(p.get("r", 0.5))
			var th := float(p.get("t", 0.05))
			t.inner_radius = r - th
			t.outer_radius = r + th
			t.rings = 48
			t.ring_segments = 16
			return t
	return null


## Clumps (leaves, grass, rubble): one MultiMeshInstance3D sharing a low-poly unit sphere, so a field of
## tufts costs one node and one draw call per tuft instead of one per sphere.
static func _scatter(root: Node3D, p: Dictionary, mat: Material, rng: RandomNumberGenerator) -> void:
	var n := int(p.get("n", 6))
	var rr: Array = p.get("r", [0.1, 0.3])
	var area := TableData.vec(p.get("area", [1, 1]))
	var squash := float(p.get("squash", 0.7))
	if _unit_sphere == null:
		_unit_sphere = SphereMesh.new()
		_unit_sphere.radius = 1.0
		_unit_sphere.height = 2.0
		_unit_sphere.radial_segments = 7
		_unit_sphere.rings = 4
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _unit_sphere
	mm.instance_count = n
	for i in n:
		var r := rng.randf_range(float(rr[0]), float(rr[1]))
		# every clump rests on the floor, pressed in a centimetre: sinking each by half its own height left the
		# small ones floating once the whole prop was lifted onto the floor by its deepest clump (QA-030)
		var y := maxf(r * squash - 0.01, r * squash * 0.5)
		var at := Vector3(rng.randf_range(-0.5, 0.5) * area.x, y, rng.randf_range(-0.5, 0.5) * area.y)
		var sc := Vector3(rng.randf_range(0.8, 1.25), squash, rng.randf_range(0.8, 1.25)) * r
		var b := Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(sc)
		mm.set_instance_transform(i, Transform3D(b, at))
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = mat
	root.add_child(mi)


static func _flame(root: Node3D, at: Vector3, size: float, seed: float) -> void:
	var card := QuadMesh.new()
	card.size = Vector2(0.42, 0.78) * size
	var fm := ShaderMaterial.new()
	fm.shader = FLAME
	fm.set_shader_parameter("energy", 1.45)
	fm.set_shader_parameter("seed", seed)
	var mi := MeshInstance3D.new()
	mi.mesh = card
	mi.material_override = fm
	mi.position = at + Vector3(0, 0.36 * size, 0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.set_meta(&"not_solid", true)
	root.add_child(mi)
