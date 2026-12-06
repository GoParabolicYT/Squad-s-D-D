class_name EnvProps
extends RefCounted
## Props and furniture as real models (the env_props stream). game/env/data/props.json maps scene-builder
## prop kinds (game/table/data/props.json) to 2-4 variants, loaded and built by EnvLibrary
## (game/env/env_library.gd) like every other env catalog. Each variant is a small wrapper scene in
## game/env/props/scenes/ that holds a Poly Haven model, a kitbash of several, or a model built in Blender
## (assets/hq/envprops/). The wrapper already stands on y = 0 by its measured lowest vertex, is centred and
## turned to the kind's footprint at the right size, and its "footprint_m" is the kind's footprint, so
## EnvLibrary.build(kind, {"footprint_m": size_in_cells * 1.524}, seed) keeps it at scale 1.
##
## This class holds what the table needs on top of EnvLibrary:
## - flames(node): light sources (campfire, brazier, torch stand, lanterns) carry Marker3D children with meta
##   "flame", so the table's light and flame cards and the VFX fire attach where the fire really is;
## - apply_tint(node, kind, color): the table's "color" for tintable kinds (banner cloth, rugs, totem paint);
## - deps_ok(path): whether a wrapper scene's models are on this PC (assets/hq/ is not in git).

const CATALOG := "res://game/env/data/props.json"
const FLAME_META := &"flame"

static var _catalog: Dictionary = {}
static var _deps: Dictionary = {}     # scene path -> bool
static var _tints: Dictionary = {}    # material instance id + colour -> tinted copy


static func catalog() -> Dictionary:
	if _catalog.is_empty():
		var r := JsonUtil.read_file(CATALOG)
		_catalog = r.value if r.ok and r.value is Dictionary else {"kinds": {}, "surfaces": {}}
	return _catalog


static func kinds() -> Dictionary:
	var k: Variant = catalog().get("kinds", {})
	return k if k is Dictionary else {}


static func kind(id: String) -> Dictionary:
	var k: Variant = kinds().get(id, {})
	return k if k is Dictionary else {}


## Where a built prop's fires are (metres, in the given node's own frame): its Marker3D children with meta
## "flame", through every transform between (EnvLibrary's turn and scale included).
static func flames(node: Node3D) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var stack: Array[Array] = [[node, Transform3D.IDENTITY]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var n: Node = item[0]
		var xf: Transform3D = item[1]
		for c: Node in n.get_children():
			var c3 := c as Node3D
			if c3 == null:
				continue
			var cx := xf * c3.transform
			if c3.has_meta(FLAME_META):
				out.append(cx.origin)
			stack.append([c3, cx])
	return out


## The table's entry point (PropBuilder.build delegates here first): the kind as a real model, or {} when the
## kind has no model variant on this PC (then the table builds its shapes as before). rec is the table's prop
## record ("seed", "id", "color"); size comes from the kind's table def (cells). Returns {"node": Node3D,
## "flames": Array[Vector3]} in the same frame PropBuilder.build uses: standing on y = 0, facing +z.
static func build_for_table(def_id: String, rec: Dictionary) -> Dictionary:
	var vs: Variant = kind(def_id).get("variants", [])
	if not (vs is Array):
		return {}
	var ready: Array[int] = []
	for i in (vs as Array).size():
		var v: Variant = (vs as Array)[i]
		if v is Dictionary and deps_ok(String((v as Dictionary).get("scene", ""))):
			ready.append(i)
	if ready.is_empty():
		return {}
	var size: Variant = PropBuilder.def(def_id).get("size", [1, 1])
	var cells := Vector2.ONE
	if size is Array and (size as Array).size() >= 2:
		cells = Vector2(float((size as Array)[0]), float((size as Array)[1]))
	var seed := int(rec.get("seed", 0))
	if seed == 0:
		seed = hash(String(rec.get("id", def_id)))
	var pick: int = ready[absi(seed) % ready.size()]
	var node := EnvLibrary.build(def_id, {"footprint_m": cells * 1.524, "variant": pick}, seed)
	if node == null:
		return {}
	apply_tint(node, def_id, String(rec.get("color", "")))
	return {"node": node, "flames": flames(node)}


## Tints the cloth (or paint) of a tintable kind to the table's "color" (hex, "" leaves it). The kind's
## "tint" list names the materials it applies to; other kinds are left alone.
static func apply_tint(node: Node, kind_id: String, color_hex: String) -> void:
	if color_hex.is_empty() or node == null:
		return
	var names: Variant = kind(kind_id).get("tint", [])
	if not (names is Array) or (names as Array).is_empty():
		return
	_tint(node, Color.from_string(color_hex, Color.WHITE), PackedStringArray(names as Array))


## The lowest point of a node's solid meshes in its own frame (metres), for the grounding rule.
static func lowest_point(node: Node3D) -> float:
	var low := INF
	var stack: Array[Array] = [[node, Transform3D.IDENTITY]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var n: Node = item[0]
		var xf: Transform3D = item[1]
		for c: Node in n.get_children():
			var c3 := c as Node3D
			if c3 == null:
				continue
			var cx := xf * c3.transform
			var mi := c3 as MeshInstance3D
			if mi != null and mi.mesh != null and mi.visible and not mi.has_meta(&"not_solid"):
				for s in mi.mesh.get_surface_count():
					var verts: PackedVector3Array = mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]
					for p: Vector3 in verts:
						low = minf(low, (cx * p).y)
			stack.append([c3, cx])
	return low if is_finite(low) else 0.0


## True when a scene and every file it depends on are on this PC. A wrapper scene whose model is missing
## still "exists", but loads with errors and comes up empty.
static func deps_ok(path: String) -> bool:
	if _deps.has(path):
		return _deps[path]
	var ok := ResourceLoader.exists(path)
	if ok:
		for d: String in ResourceLoader.get_dependencies(path):
			var p := d.get_slice("::", 2) if d.contains("::") else d
			if p.is_empty():
				p = d.get_slice("::", 0)
			if p.begins_with("uid://"):
				continue
			if not ResourceLoader.exists(p):
				ok = false
				break
	_deps[path] = ok
	return ok


static func _tint(n: Node, color: Color, names: PackedStringArray) -> void:
	var mi := n as MeshInstance3D
	if mi != null and mi.mesh != null:
		for i in mi.mesh.get_surface_count():
			var m := mi.get_active_material(i) as BaseMaterial3D
			if m == null:
				continue
			var hit := false
			for w: String in names:
				if m.resource_name.to_lower().contains(w):
					hit = true
					break
			if not hit:
				continue
			var key := "%d|%s" % [m.get_instance_id(), color.to_html(false)]
			if not _tints.has(key):
				var d := m.duplicate() as BaseMaterial3D
				d.albedo_color = color
				_tints[key] = d
			mi.set_surface_override_material(i, _tints[key])
	for c: Node in n.get_children():
		_tint(c, color, names)
