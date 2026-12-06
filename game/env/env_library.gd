class_name EnvLibrary
extends RefCounted
## The shared environment library: detailed models for trees, rocks, plants, buildings and props, picked by
## kind from the catalogs in game/env/data/*.json (nature.json, buildings.json, props.json, ...), so every map,
## the scene builder and the overland place the same assets the same way.
##
## Catalog format (every file): {"kinds": {kind: {"category", "wind": bool, "variants": [{"scene": res path,
## "scale", "footprint_m": [x, z], "y_offset", "collision": "box"|"none", "lod"}]}}}; other top-level keys are
## the owning stream's own business (env_props keeps its "surfaces" there). Optional kind keys: "yaw"
## ("random" | "flip" | "none"), "scale_jitter" (0.1 = +-10 %), "tint_jitter", "scatter" ({"height_m": [a, b],
## "scale": [a, b], "aspect", "shadows": bool, "chunk_m"}), "label". Optional variant keys: "weight", "node"
## (use only this named node of the file: Poly Haven sets hold several trees or rocks side by side), "parts"
## (several models put together, see _instance), "patch" (many small models of another kind scattered over
## the footprint, see _build_patch; then no "scene" is needed), "collision_size"
## [x, y, z] (metres at the variant's own scale; default the model's bounds), "lod" ({"end": m, "begin": m,
## "margin": m, "fade": bool, "bias": f, "shadows": bool} or just the end distance in metres).
##
## API (all static):
##   has(kind) -> bool                 the kind is in a catalog AND at least one variant's file is on this PC
##   build(kind, params, seed) -> Node3D   one model, variant picked by seed, scaled to the footprint, standing
##                                     on its measured lowest point (the grounding rule), null when not has()
##   scatter(kind, points, params) -> MultiMeshInstance3D   many models: one MultiMeshInstance3D per variant
##                                     and chunk (the first is returned, the rest are its children)
##   set_wind(direction, strength, gust)   drives every wind-swayed material (foliage and water)
##   warm(kinds)                       starts loading the kinds' files on a thread before they're built
## Materials of "wind" kinds are swapped for the foliage shader (game/env/nature/foliage_*.gdshader): sway on
## the shared wind, alpha scissor with alpha to coverage, backlit leaves, a tint per instance.
## Field Manual entries: A072 (shared gusts), A081 (per-instance variation), A020/A076 (leaf backlight),
## O37/O38 (grass and tree sway), chunked MultiMesh and visibility ranges (performance section).

const DATA_DIR := "res://game/env/data"
const LEAF_SHADER := "res://game/env/nature/foliage_leaf.gdshader"
const SOLID_SHADER := "res://game/env/nature/foliage_solid.gdshader"
## How far a model's lowest point is set into the ground (m): never floats, no seam (max sink is 0.05).
const GROUND_SINK := 0.006
const MAX_SINK := 0.045
## Merged scatter meshes with at least this many triangles get generated LODs.
const LOD_MIN_TRIS := 300
## Physics layer of "box" colliders (layer 5, "environment"), unless params say otherwise.
const COLLISION_LAYER := 1 << 4
## "lod" scales every LOD bias: Low and Medium switch the film-dense Poly Haven trees to coarser LODs sooner.
const TIERS := {
	"low": {"density": 0.45, "range": 0.6, "shadows": false, "lod": 0.5},
	"medium": {"density": 0.7, "range": 0.8, "shadows": false, "lod": 0.75},
	"high": {"density": 1.0, "range": 1.0, "shadows": true, "lod": 1.0},
	"ultra": {"density": 1.25, "range": 1.2, "shadows": true, "lod": 1.3},  # range 1.4 -> 1.2 (perf 2026-12-06): small plants stop at 108-336 m, not 126-392
}

## Shared wind: x, z direction, strength (0 calm .. 1 breezy .. 3 storm), gust amount.
static var wind := Vector4(0.8, 0.6, 1.0, 1.0)
## The quality tier scatters and ranges follow (set by the table or the Graphics service).
static var tier := "high"

static var _kinds: Dictionary = {}       # kind -> def (plus "_catalog": file name)
static var _loaded := false
static var _exists: Dictionary = {}      # path -> bool
static var _scenes: Dictionary = {}      # path -> PackedScene (null when it can't load)
static var _shape: Dictionary = {}       # path -> {"aabb": AABB, "low": float} at native scale
static var _merged: Dictionary = {}      # "path|mode" -> Mesh (one mesh per variant for MultiMesh)
static var _mats: Dictionary = {}        # "material id|mode" -> Material
static var _wind_mats: Array[ShaderMaterial] = []
static var _shaders: Dictionary = {}


# --- catalogs -------------------------------------------------------------------------------------------

## Re-reads every catalog (game/env/data/*.json). Later files override earlier ones kind by kind.
static func reload() -> void:
	_kinds.clear()
	_exists.clear()
	_loaded = true
	var files := DirAccess.get_files_at(DATA_DIR)
	var names: Array[String] = []
	for f: String in files:
		if f.ends_with(".json"):
			names.append(f)
	names.sort()
	for f: String in names:
		var r := JsonUtil.read_file(DATA_DIR.path_join(f))
		if not r.ok or not (r.value is Dictionary):
			push_warning("EnvLibrary: %s can't be read (%s)" % [f, r.message if not r.ok else "not an object"])
			continue
		var k: Variant = (r.value as Dictionary).get("kinds", {})
		if not (k is Dictionary):
			continue
		for kind: String in (k as Dictionary):
			var d: Variant = (k as Dictionary)[kind]
			if d is Dictionary:
				var e: Dictionary = (d as Dictionary).duplicate()
				e["_catalog"] = f
				_kinds[kind] = e


static func _all() -> Dictionary:
	if not _loaded:
		reload()
	return _kinds


## Adds or replaces one kind at run time (a homebrew pack, a test), in the catalog format.
static func add_kind(kind: String, d: Dictionary) -> void:
	var e := d.duplicate(true)
	e["_catalog"] = "runtime"
	_all()[kind] = e


## Every kind in every catalog (whether or not its files are on this PC), sorted.
static func kinds() -> Array[String]:
	var out: Array[String] = []
	for k: String in _all():
		out.append(k)
	out.sort()
	return out


## The kind's catalog entry ({} when unknown).
static func def(kind: String) -> Dictionary:
	return _all().get(kind, {})


## True when the kind is in a catalog and at least one of its variants can load on this PC.
static func has(kind: String) -> bool:
	return not available_variants(kind).is_empty()


## The kind's variants whose files are on this PC, each with "index" (its place in the catalog).
static func available_variants(kind: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var vs: Variant = def(kind).get("variants", [])
	if not (vs is Array):
		return out
	var i := 0
	for v: Variant in (vs as Array):
		if v is Dictionary and _variant_ok(v as Dictionary, kind):
			var e: Dictionary = (v as Dictionary).duplicate()
			e["index"] = i
			out.append(e)
		i += 1
	return out


## A variant can be built here: its file (or every part's file) is on this PC; a patch needs its kind.
static func _variant_ok(v: Dictionary, kind: String) -> bool:
	var patch: Variant = v.get("patch", null)
	if patch is Dictionary:
		var pk := String((patch as Dictionary).get("kind", ""))
		return pk != kind and not pk.is_empty() and has(pk)
	for path: String in _variant_paths(v):
		if not _file_ok(path):
			return false
	return not _variant_paths(v).is_empty()


## Every file a variant uses: its scene, or each of its parts' scenes (a part without one uses the variant's).
static func _variant_paths(v: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var parts: Variant = v.get("parts", null)
	if parts is Array:
		for pv: Variant in (parts as Array):
			if pv is Dictionary:
				var path := String((pv as Dictionary).get("scene", v.get("scene", "")))
				if not out.has(path):
					out.append(path)
		return out
	var one := String(v.get("scene", ""))
	if not one.is_empty():
		out.append(one)
	return out


static func _file_ok(path: String) -> bool:
	if path.is_empty():
		return false
	if not _exists.has(path):
		_exists[path] = deps_ok(path)
	return bool(_exists[path])


## Whether a file and everything it loads are on this PC: a wrapper .tscn whose glTF is missing (a clean checkout
## has no assets/hq) is not available, so it never loads empty. Uncached; has() caches the answer per path.
static func deps_ok(path: String) -> bool:
	if not ResourceLoader.exists(path):
		return false
	for d: String in ResourceLoader.get_dependencies(path):
		# "uid://...::Type::res://path" (older form: just the path)
		var parts := d.split("::")
		var p := parts[parts.size() - 1]
		if p.is_empty():
			p = parts[0]
		if p.begins_with("uid://"):
			var id := ResourceUID.text_to_id(p)
			if not ResourceUID.has_id(id):
				return false
			p = ResourceUID.get_id_path(id)
		if not p.is_empty() and not ResourceLoader.exists(p):
			return false
	return true


## A shared prop-surface material (forwarded to env_props' EnvPropSurfaces); null when not on this PC.
static func surface(name: String, color: Color) -> BaseMaterial3D:
	return EnvPropSurfaces.material(name, color)


## Starts loading these kinds' model files on a background thread, so build() later doesn't stall a frame.
static func warm(kind_list: Array) -> void:
	for kv: Variant in kind_list:
		for v: Dictionary in available_variants(String(kv)):
			var patch: Variant = v.get("patch", null)
			if patch is Dictionary:
				warm([String((patch as Dictionary).get("kind", ""))])
				continue
			for path: String in _variant_paths(v):
				if not _scenes.has(path) and ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
					ResourceLoader.load_threaded_request(path)


static func _scene(path: String) -> PackedScene:
	if _scenes.has(path):
		return _scenes[path]
	var ps: PackedScene = null
	var st := ResourceLoader.load_threaded_get_status(path)
	if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS or st == ResourceLoader.THREAD_LOAD_LOADED:
		ps = ResourceLoader.load_threaded_get(path) as PackedScene
	if ps == null and _file_ok(path):
		ps = load(path) as PackedScene
	_scenes[path] = ps
	return ps


# --- one model ------------------------------------------------------------------------------------------

## One model of `kind`, its variant picked by `seed` (stable: the same seed gives the same model).
## params (all optional):
##   "footprint_m": Vector2 or [x, z]  the area it should cover (e.g. a prop's size in cells * metres per
##                  cell); the model is scaled uniformly to fit it (by the variant's footprint_m, else its
##                  bounds) and turned 90 degrees when its long side would cross the footprint's
##   "scale": float  extra uniform scale;   "variant": int  force a catalog variant index
##   "tint": Color   multiplies foliage colour;   "collision": "box"|"none" overrides the variant's
##   "collision_layer": int;   "shadows": bool;   "lod_bias": float;   "visibility_end": float (m)
## A scene whose root has env_build(params: Dictionary, seed: int) gets that call with these params (its own
## keys too: doors, windows, state, cut) before it is measured, fitted and grounded; with the variant's "fit":
## "params" (env_buildings' BuildingNode) it builds itself to the footprint and is left exactly as built.
## The returned node's origin is the footprint's centre on the ground (y = 0 is the support surface): place it
## at the surface height. Meta: env_kind, env_variant, env_scene, env_size (Vector3, metres, after scaling).
static func build(kind: String, params: Dictionary = {}, seed: int = 0) -> Node3D:
	var vars := available_variants(kind)
	if vars.is_empty():
		return null
	var d := def(kind)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%s:%d" % [kind, seed])
	var v := _pick(vars, rng, int(params.get("variant", -1)))
	if v.get("patch", null) is Dictionary:
		return _build_patch(kind, v, params, rng)
	var path := String(v.get("scene", ""))
	var inst := _instance(v)
	if inst == null:
		return null
	# a self-building scene (env_buildings' BuildingNode) builds itself from the params first, and is then
	# measured as built (not cached: its shape depends on the params)
	var shape: Dictionary
	if inst.has_method(&"env_build"):
		inst.call(&"env_build", params, seed)
		shape = _measure(inst)
	else:
		shape = _shape_of(_vkey(v), inst)
	# "fit": "params": the scene built itself to params.footprint_m, centred and grounded (env_buildings'
	# BuildingNode: doors on the map's sides, bridges and stairs reaching below y = 0 on purpose), so it is not
	# turned, scaled, re-centred or re-grounded here (only params.scale applies)
	var self_built := String(v.get("fit", "")) == "params"
	var base := _scale3(v.get("scale", 1.0))
	var root := Node3D.new()
	root.name = kind.to_pascal_case()
	var model := Node3D.new()
	model.name = "Model"
	root.add_child(model)
	inst.scale *= base
	model.add_child(inst)
	var aabb: AABB = shape["aabb"]
	var size := aabb.size * base
	var fp := _vec2(v.get("footprint_m", null), Vector2(size.x, size.z))
	var yaw := 0.0
	var s := 1.0
	var target := _vec2(params.get("footprint_m", null), Vector2.ZERO)
	var turned := false
	if not self_built and target.x > 0.0 and target.y > 0.0 and fp.x > 0.001 and fp.y > 0.001:
		turned = (target.x >= target.y) != (fp.x >= fp.y) and absf(fp.x - fp.y) > 0.05 * maxf(fp.x, fp.y) \
			and absf(target.x - target.y) > 0.05 * maxf(target.x, target.y)
		if turned:
			yaw = PI * 0.5
			fp = Vector2(fp.y, fp.x)
		s = minf(target.x / fp.x, target.y / fp.y)
	var stretch := Vector2.ONE
	if String(v.get("fit", "")) == "stretch" and target.x > 0.0 and target.y > 0.0 and fp.x > 0.001 and fp.y > 0.001:
		# flat things (pools, puddles) take the footprint's shape: x and z scale apart, height by the smaller
		stretch = Vector2(target.x / fp.x, target.y / fp.y) / maxf(s, 0.0001)
	var jitter := float(d.get("scale_jitter", 0.0))
	if jitter > 0.0 and not self_built:
		s *= rng.randf_range(1.0 - jitter, 1.0 + jitter)
	s *= float(params.get("scale", 1.0))
	match String(d.get("yaw", "none")):
		"random":
			yaw += rng.randf() * TAU
		"flip":
			yaw += PI if rng.randf() < 0.5 else 0.0
			yaw += rng.randf_range(-0.08, 0.08)
	model.rotation.y = yaw
	model.scale = Vector3(s * stretch.x, s, s * stretch.y)
	# the centre of the model's bounds over the origin, its measured lowest point on the ground
	var centre := Vector3.ZERO if self_built else Vector3((aabb.position.x + aabb.size.x * 0.5) * base.x, 0.0, (aabb.position.z + aabb.size.z * 0.5) * base.z)
	inst.position -= centre
	var low := float(shape["low"]) * base.y * s
	# y_offset < 0 sinks a little more (roots, buried rock), never past MAX_SINK; > 0 lifts something that
	# isn't solid (a water surface over the board)
	var yo := clampf(float(v.get("y_offset", 0.0)), GROUND_SINK - MAX_SINK, 0.05)
	model.position.y = 0.0 if self_built else -low - GROUND_SINK + yo
	var world_size := Vector3(size.x * s * stretch.x, size.y * s, size.z * s * stretch.y)
	if turned:
		world_size = Vector3(world_size.z, world_size.y, world_size.x)
	_dress(inst, d, v, params, rng, self_built)
	if String(d.get("dress", "")) == "water":
		EnvWater.dress_pool(root, rng.randi(), String(d.get("water", "pool")))
	var col := String(params.get("collision", v.get("collision", "none")))
	if col == "box":
		_collider(root, v, size * s, s, yaw, int(params.get("collision_layer", COLLISION_LAYER)))
	root.set_meta(&"env_kind", kind)
	root.set_meta(&"env_variant", int(v.get("index", 0)))
	root.set_meta(&"env_scene", path)
	root.set_meta(&"env_size", world_size)
	return root


static func _pick(vars: Array[Dictionary], rng: RandomNumberGenerator, force: int) -> Dictionary:
	if force >= 0:
		for v: Dictionary in vars:
			if int(v.get("index", -1)) == force:
				return v
	var total := 0.0
	for v: Dictionary in vars:
		total += maxf(float(v.get("weight", 1.0)), 0.0)
	var r := rng.randf() * total
	for v: Dictionary in vars:
		r -= maxf(float(v.get("weight", 1.0)), 0.0)
		if r <= 0.0:
			return v
	return vars[vars.size() - 1]


## A patch variant: many small models of another kind (flowers, grass clumps) scattered over the footprint,
## each standing on the ground. {"patch": {"kind", "per_m2" or "count": [a, b], "area_m": [x, z] (when no
## footprint is given), "height_m": [a, b], "aspect": xz/y scale, "margin": share of the area left at the rim}}
static func _build_patch(kind: String, v: Dictionary, params: Dictionary, rng: RandomNumberGenerator) -> Node3D:
	var p: Dictionary = v["patch"]
	var area := _vec2(params.get("footprint_m", null), _vec2(p.get("area_m", null), Vector2(1.5, 1.5)))
	area *= float(params.get("scale", 1.0))
	var n := 0
	if p.has("per_m2"):
		n = maxi(1, roundi(float(p["per_m2"]) * area.x * area.y * rng.randf_range(0.85, 1.15)))
	else:
		var c: Array = p.get("count", [8, 12])
		n = rng.randi_range(int(c[0]), int(c[c.size() - 1]))
	var margin := clampf(float(p.get("margin", 0.08)), 0.0, 0.45)
	var pts: Array = []
	for i in n:
		# clumped, not uniform: half the points gather around a few centres
		var q := Vector2(rng.randf_range(-0.5, 0.5), rng.randf_range(-0.5, 0.5))
		if i % 2 == 1 and pts.size() > 0:
			var near: Vector3 = pts[rng.randi() % pts.size()]
			q = Vector2(near.x / maxf(area.x, 0.01), near.z / maxf(area.y, 0.01)) + Vector2(rng.randf_range(-0.12, 0.12), rng.randf_range(-0.12, 0.12))
		q = q.clamp(Vector2.ONE * (-0.5 + margin), Vector2.ONE * (0.5 - margin))
		pts.append(Vector3(q.x * area.x, 0.0, q.y * area.y))
	var sp := {"seed": rng.randi(), "chunk_m": 1000.0}
	for key: String in ["height_m", "scale", "aspect", "shadows", "visibility_end", "tint"]:
		if p.has(key):
			sp[key] = p[key]
		if params.has(key) and key != "scale":
			sp[key] = params[key]
	var root := Node3D.new()
	root.name = kind.to_pascal_case()
	var mmi := scatter(String(p.get("kind", "")), pts, sp)
	if mmi != null:
		root.add_child(mmi)
	root.set_meta(&"env_kind", kind)
	root.set_meta(&"env_variant", int(v.get("index", 0)))
	root.set_meta(&"env_scene", "")
	root.set_meta(&"env_size", Vector3(area.x, 0.0, area.y))
	return root


## The variant's model, instanced: the whole file, only its "node" (a set file holding several models side
## by side, as Poly Haven's tree and rock sets do), or its "parts" put together (each part {"scene", "node",
## "at": [x, y, z], "rot": degrees about y, "scale"} stands on y = 0 + at.y by its own lowest point).
## Null when it can't load.
static func _instance(v: Dictionary) -> Node3D:
	var parts: Variant = v.get("parts", null)
	if not (parts is Array):
		return _instance_one(v)
	var root := Node3D.new()
	root.name = "Parts"
	for pv: Variant in (parts as Array):
		if not (pv is Dictionary):
			continue
		var pd: Dictionary = pv
		var one := {"scene": String(pd.get("scene", v.get("scene", ""))), "node": String(pd.get("node", ""))}
		var inst := _instance_one(one)
		if inst == null:
			continue
		var shape := _shape_of(_vkey(one), inst)
		var aabb: AABB = shape["aabb"]
		var sc := float(pd.get("scale", 1.0))
		var holder := Node3D.new()
		holder.name = "Part%d" % root.get_child_count()
		holder.add_child(inst)
		inst.position -= Vector3(aabb.position.x + aabb.size.x * 0.5, float(shape["low"]), aabb.position.z + aabb.size.z * 0.5)
		holder.scale = Vector3.ONE * sc
		holder.rotation_degrees.y = float(pd.get("rot", 0.0))
		holder.position = _v3(pd.get("at", [0, 0, 0]))
		root.add_child(holder)
	if root.get_child_count() == 0:
		root.free()
		return null
	return root


static func _instance_one(v: Dictionary) -> Node3D:
	var ps := _scene(String(v.get("scene", "")))
	if ps == null:
		return null
	var inst := ps.instantiate() as Node3D
	if inst == null:
		return null
	var only := String(v.get("node", ""))
	if only.is_empty():
		return inst
	var keep := inst.find_child(only, true, false) as Node3D
	if keep == null:
		push_warning("EnvLibrary: %s has no node %s" % [String(v.get("scene", "")), only])
		inst.free()
		return null
	for mi: MeshInstance3D in _meshes(inst):
		if mi != keep and not keep.is_ancestor_of(mi):
			mi.get_parent().remove_child(mi)
			mi.free()
	return inst


## A variant's cache key: its file, and its node when it uses one model of a set.
static func _vkey(v: Dictionary) -> String:
	if v.get("parts", null) is Array:
		return "parts:%d" % hash(JSON.stringify(v["parts"]) + String(v.get("scene", "")))
	var only := String(v.get("node", ""))
	return String(v.get("scene", "")) + ("#" + only if not only.is_empty() else "")


## Bounds and the exact lowest point of a variant at its native scale (cached per file). Children turned off
## the vertical (a glTF's Y-up fix, a leaning trunk) are measured vertex by vertex, so nothing floats on a
## loose bounding box.
static func _shape_of(path: String, inst: Node3D) -> Dictionary:
	if _shape.has(path):
		return _shape[path]
	var e := _measure(inst)
	_shape[path] = e
	return e


## Bounds and exact lowest point of an instanced model, in its own frame (see _shape_of).
static func _measure(inst: Node3D) -> Dictionary:
	var aabb := AABB()
	var first := true
	var low := INF
	for mi: MeshInstance3D in _meshes(inst):
		var xf := _rel(mi, inst)
		var box := xf * mi.mesh.get_aabb()
		aabb = box if first else aabb.merge(box)
		first = false
		var upright := absf(xf.basis.x.y) < 1e-4 and absf(xf.basis.z.y) < 1e-4
		if upright:
			low = minf(low, box.position.y)
		else:
			for si in mi.mesh.get_surface_count():
				var verts: PackedVector3Array = mi.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]
				for p: Vector3 in verts:
					low = minf(low, (xf * p).y)
	return {"aabb": aabb, "low": low if is_finite(low) else aabb.position.y}


static func _meshes(n: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	var stack: Array[Node] = [n]
	while not stack.is_empty():
		var c: Node = stack.pop_back()
		var mi := c as MeshInstance3D
		if mi != null and mi.mesh != null and mi.visible:
			out.append(mi)
		for k in c.get_children():
			stack.append(k)
	return out


## The node's transform relative to `top` (works before the nodes are in the tree).
static func _rel(n: Node3D, top: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var c: Node = n
	while c != null and c != top:
		var c3 := c as Node3D
		if c3 != null:
			xf = c3.transform * xf
		c = c.get_parent()
	return xf


## Shadows, ranges, LOD bias and (for wind kinds) the foliage materials with this instance's tint.
static func _dress(inst: Node3D, d: Dictionary, v: Dictionary, params: Dictionary, rng: RandomNumberGenerator, keep_shadows: bool = false) -> void:
	var lod := _lod(v, params)
	var t: Dictionary = TIERS.get(tier, TIERS["high"])
	var shadows := bool(params.get("shadows", lod.get("shadows", true)))
	var windy := bool(d.get("wind", false))
	var tint := _tint(d, params, rng)
	for mi: MeshInstance3D in _meshes(inst):
		if not keep_shadows:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.lod_bias = float(lod.get("bias", 1.0)) * float(t.get("lod", 1.0))
		var end := float(lod.get("end", 0.0)) * float(t["range"])
		if end > 0.0:
			mi.visibility_range_begin = float(lod.get("begin", 0.0))
			mi.visibility_range_end = end
			mi.visibility_range_end_margin = float(lod.get("margin", end * 0.1))
			mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF if bool(lod.get("fade", false)) else GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
		if windy:
			for si in mi.mesh.get_surface_count():
				var src: Material = mi.get_surface_override_material(si)
				if src == null:
					src = mi.mesh.surface_get_material(si)
				var fm := foliage_material(src, false)
				if fm != null:
					mi.set_surface_override_material(si, fm)
			var box := mi.mesh.get_aabb()
			mi.set_instance_shader_parameter(&"sway_range", Vector2(box.position.y, maxf(box.size.y, 0.01)))
			mi.set_instance_shader_parameter(&"env_tint", tint)


static func _lod(v: Dictionary, params: Dictionary) -> Dictionary:
	var l: Variant = v.get("lod", {})
	var out: Dictionary = {}
	if l is Dictionary:
		out = (l as Dictionary).duplicate()
	elif l is float or l is int:
		out = {"end": float(l)}
	if params.has("visibility_end"):
		out["end"] = float(params["visibility_end"])
	if params.has("lod_bias"):
		out["bias"] = float(params["lod_bias"])
	return out


static func _tint(d: Dictionary, params: Dictionary, rng: RandomNumberGenerator) -> Color:
	var j := float(d.get("tint_jitter", 0.06))
	var k := rng.randf_range(1.0 - j, 1.0 + j)
	var c := Color(k * rng.randf_range(1.0 - j * 0.5, 1.0 + j * 0.5), k, k * rng.randf_range(1.0 - j, 1.0 + j * 0.3), 1.0)
	var p: Variant = params.get("tint", null)
	if p is Color:
		c *= p as Color
	elif p is String and not String(p).is_empty():
		c *= Color.from_string(String(p), Color.WHITE)
	return c


## A box collider standing on the ground: the variant's collision_size (its own metres, scaled like the model
## by `s`) or the model's full bounds (`size`, already scaled).
static func _collider(root: Node3D, v: Dictionary, size: Vector3, s: float, yaw: float, layer: int) -> void:
	var body := StaticBody3D.new()
	body.name = "Collision"
	body.collision_layer = layer
	body.collision_mask = 0
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	var given: Variant = v.get("collision_size", null)
	if given is Array and (given as Array).size() >= 3:
		var raw := _v3(given) * s
		box.size = Vector3(maxf(raw.x, 0.01), maxf(raw.y, 0.01), maxf(raw.z, 0.01))
	else:
		box.size = Vector3(maxf(size.x, 0.01), maxf(size.y, 0.01), maxf(size.z, 0.01))
	cs.shape = box
	cs.position.y = box.size.y * 0.5
	body.rotation.y = yaw
	body.add_child(cs)
	root.add_child(body)


# --- many models: MultiMesh scatter ------------------------------------------------------------------------

## Many models of `kind` at `points` (Vector3 positions on the ground, or Transform3D: its origin on the
## ground, its basis turns and scales the model), as MultiMeshInstance3Ds: one per variant and per chunk of
## the ground (so off-screen chunks are culled). The first is returned; the others are its children, so the
## caller adds one node. Null when the kind isn't available. Every instance stands on its own point.
## params: "seed", "height_m": [min, max] (target heights; else "scale": [min, max] of the native size),
## "density": 0..1 keep that share of the points (multiplied by the tier's), "shadows": bool,
## "chunk_m": chunk size (default 16 m), "visibility_end": m, "tint": Color.
static func scatter(kind: String, points: Array, params: Dictionary = {}) -> MultiMeshInstance3D:
	var plan := scatter_plan(kind, points, params)
	if plan.is_empty():
		return null
	var d := def(kind)
	var t: Dictionary = TIERS.get(tier, TIERS["high"])
	var sc: Dictionary = d.get("scatter", {}) if d.get("scatter", {}) is Dictionary else {}
	var shadows := bool(params.get("shadows", sc.get("shadows", false))) and bool(t["shadows"])
	var groups: Dictionary = plan["groups"]
	var tints: Dictionary = plan["tints"]
	var meshes: Dictionary = plan["meshes"]
	var keys := groups.keys()
	keys.sort()
	var root: MultiMeshInstance3D = null
	for kv: Variant in keys:
		var key := String(kv)
		var vi := int(key.get_slice("|", 0))
		var m: Dictionary = meshes[vi]
		var xfs: Array = groups[key]
		var cols: Array = tints[key]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = m["mesh"]
		mm.instance_count = xfs.size()
		for i in xfs.size():
			mm.set_instance_transform(i, xfs[i])
			mm.set_instance_custom_data(i, cols[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "%s_%s" % [kind.to_pascal_case(), key.replace("|", "_").replace("-", "m")]
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var lod := _lod(m["v"], params)
		var end := float(lod.get("end", 0.0)) * float(t["range"])
		if end > 0.0:
			mmi.visibility_range_end = end
			mmi.visibility_range_end_margin = float(lod.get("margin", end * 0.1))
		mmi.lod_bias = float(lod.get("bias", 1.0)) * float(t.get("lod", 1.0))
		if bool(d.get("wind", false)):
			var box: AABB = (m["mesh"] as Mesh).get_aabb()
			mmi.set_instance_shader_parameter(&"sway_range", Vector2(box.position.y, maxf(box.size.y, 0.01)))
		mmi.set_meta(&"env_kind", kind)
		if root == null:
			root = mmi
		else:
			root.add_child(mmi)
	return root


## Where a scatter puts every instance, without building nodes (tests read it headless, where MultiMesh
## data isn't kept): {"groups": {"variant|cx|cz": [Transform3D]}, "tints": {same: [Color]}, "meshes":
## {variant index: {"mesh", "low", "h", "v"}}}; {} when the kind isn't available.
static func scatter_plan(kind: String, points: Array, params: Dictionary = {}) -> Dictionary:
	var vars := available_variants(kind)
	if vars.is_empty() or points.is_empty():
		return {}
	var d := def(kind)
	var sc: Dictionary = d.get("scatter", {}) if d.get("scatter", {}) is Dictionary else {}
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%s:scatter:%d" % [kind, int(params.get("seed", 0))])
	var t: Dictionary = TIERS.get(tier, TIERS["high"])
	var keep := clampf(float(params.get("density", 1.0)) * float(t["density"]), 0.0, 1.0)
	var chunk := maxf(float(params.get("chunk_m", sc.get("chunk_m", 16.0))), 1.0)
	var hm: Variant = params.get("height_m", sc.get("height_m", null))
	var sr: Variant = params.get("scale", sc.get("scale", [0.85, 1.15]))
	var groups: Dictionary = {}   # "variant|cx|cz" -> Array[Transform3D]
	var meshes: Dictionary = {}   # variant index -> {"mesh", "low", "h", "v"}
	var tints: Dictionary = {}
	for pv: Variant in points:
		var at := Vector3.ZERO
		var basis := Basis.IDENTITY
		var given := false
		if pv is Vector3:
			at = pv
		elif pv is Transform3D:
			at = (pv as Transform3D).origin
			basis = (pv as Transform3D).basis
			given = true
		elif pv is Vector2:
			at = Vector3((pv as Vector2).x, 0.0, (pv as Vector2).y)
		else:
			continue
		if keep < 1.0 and rng.randf() > keep:
			continue
		var v := _pick(vars, rng, -1)
		var vi := int(v.get("index", 0))
		if not meshes.has(vi):
			var info := _merged_mesh(v, bool(d.get("wind", false)))
			if info.is_empty():
				continue
			meshes[vi] = info
		var m: Dictionary = meshes[vi]
		var native_h := maxf(float(m["h"]), 0.001)
		var s := 1.0
		if hm is Array and (hm as Array).size() >= 2:
			s = rng.randf_range(float((hm as Array)[0]), float((hm as Array)[1])) / native_h
		elif sr is Array and (sr as Array).size() >= 2:
			s = rng.randf_range(float((sr as Array)[0]), float((sr as Array)[1]))
		s *= float(params.get("scale_mul", 1.0))
		if not given:
			basis = Basis(Vector3.UP, rng.randf() * TAU)
		var aspect := float(params.get("aspect", sc.get("aspect", 1.0))) * rng.randf_range(0.9, 1.1)
		basis = basis * Basis.from_scale(Vector3(s * aspect, s, s * aspect))
		var y := at.y - float(m["low"]) * basis.get_scale().y - GROUND_SINK
		var key := "%d|%d|%d" % [vi, floori(at.x / chunk), floori(at.z / chunk)]
		if not groups.has(key):
			groups[key] = []
			tints[key] = []
		(groups[key] as Array).append(Transform3D(basis, Vector3(at.x, y, at.z)))
		(tints[key] as Array).append(_tint(d, params, rng))
	if groups.is_empty():
		return {}
	return {"groups": groups, "tints": tints, "meshes": meshes}


## How many instances a scatter result draws (all its chunks), for tests and the perf overlay.
static func scatter_count(root: MultiMeshInstance3D) -> int:
	if root == null:
		return 0
	var n := root.multimesh.instance_count if root.multimesh != null else 0
	for c in root.get_children():
		var mmi := c as MultiMeshInstance3D
		if mmi != null and mmi.multimesh != null:
			n += mmi.multimesh.instance_count
	return n


## One mesh for a variant (its meshes merged, transforms baked), with foliage materials in MultiMesh mode
## when the kind sways: {"mesh", "low", "h", "v"}; {} when the file can't load.
static func _merged_mesh(v: Dictionary, windy: bool) -> Dictionary:
	var key := "%s|%s|%s" % [_vkey(v), windy, v.get("scale", 1.0)]
	if _merged.has(key):
		return _merged[key]
	var inst := _instance(v)
	if inst == null:
		_merged[key] = {}
		return {}
	var base := _scale3(v.get("scale", 1.0))
	# built as an ImporterMesh so the merged mesh gets LODs again (the imported LODs don't survive the merge):
	# a scatter chunk seen from across the table draws a fraction of its triangles
	var im := ImporterMesh.new()
	var tris := 0
	var low := INF
	var high := -INF
	# a model of a set file keeps its place in the set (grass_medium_01's clumps stand up to 2.4 m apart): the
	# merged mesh is centred on its own footprint, so each instance grows where its point is
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for mi: MeshInstance3D in _meshes(inst):
		var xf0 := Transform3D(Basis.from_scale(base), Vector3.ZERO) * _rel(mi, inst)
		for si in mi.mesh.get_surface_count():
			for p: Vector3 in (mi.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
				var w := xf0 * p
				lo = Vector2(minf(lo.x, w.x), minf(lo.y, w.z))
				hi = Vector2(maxf(hi.x, w.x), maxf(hi.y, w.z))
	var mid := (lo + hi) * 0.5 if lo.x <= hi.x else Vector2.ZERO
	for mi: MeshInstance3D in _meshes(inst):
		var xf := Transform3D(Basis.IDENTITY, Vector3(-mid.x, 0.0, -mid.y)) * Transform3D(Basis.from_scale(base), Vector3.ZERO) * _rel(mi, inst)
		var nb := xf.basis.inverse().transposed()
		for si in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(si)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for i in verts.size():
				verts[i] = xf * verts[i]
				low = minf(low, verts[i].y)
				high = maxf(high, verts[i].y)
			arrays[Mesh.ARRAY_VERTEX] = verts
			if arrays[Mesh.ARRAY_NORMAL] is PackedVector3Array:
				var ns: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
				for i in ns.size():
					ns[i] = (nb * ns[i]).normalized()
				arrays[Mesh.ARRAY_NORMAL] = ns
			if arrays[Mesh.ARRAY_TANGENT] is PackedFloat32Array:
				var ts: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
				for i in range(0, ts.size() - 3, 4):
					var tv := (xf.basis * Vector3(ts[i], ts[i + 1], ts[i + 2])).normalized()
					ts[i] = tv.x
					ts[i + 1] = tv.y
					ts[i + 2] = tv.z
				arrays[Mesh.ARRAY_TANGENT] = ts
			var am := mi.mesh as ArrayMesh
			var prim := am.surface_get_primitive_type(si) if am != null else Mesh.PRIMITIVE_TRIANGLES
			arrays.resize(Mesh.ARRAY_MAX)
			var src: Material = mi.get_surface_override_material(si)
			if src == null:
				src = mi.mesh.surface_get_material(si)
			var mat: Material = foliage_material(src, true) if windy else src
			im.add_surface(prim, arrays, [], {}, mat)
			var ix: Variant = arrays[Mesh.ARRAY_INDEX]
			tris += int(((ix as PackedInt32Array).size() if ix is PackedInt32Array else verts.size()) / 3.0)
	inst.free()
	if im.get_surface_count() == 0:
		_merged[key] = {}
		return {}
	if tris >= LOD_MIN_TRIS:
		im.generate_lods(25.0, 60.0, [])
	var out := im.get_mesh()
	var e := {"mesh": out, "low": low, "h": high - low, "v": v}
	_merged[key] = e
	return e


# --- foliage materials and wind -----------------------------------------------------------------------------

## The foliage version of an imported material (cached): the same textures on the foliage shader, which sways
## on the shared wind, cuts alpha with alpha to coverage and lets light through leaves. `multimesh` picks the
## per-instance tint source (INSTANCE_CUSTOM for MultiMesh, the env_tint instance uniform otherwise).
static func foliage_material(src: Material, multimesh: bool) -> Material:
	var b := src as BaseMaterial3D
	if b == null:
		return src
	var key := "%d|%s" % [src.get_instance_id(), multimesh]
	if _mats.has(key):
		return _mats[key]
	var leaf := b.cull_mode == BaseMaterial3D.CULL_DISABLED or b.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
	var lname := (b.resource_name + " " + (b.albedo_texture.resource_path if b.albedo_texture != null else "")).to_lower()
	for word: String in ["leaf", "leaves", "needle", "grass", "fern", "flower", "petal", "foliage", "frond", "moss"]:
		if lname.contains(word):
			leaf = true
	var m := ShaderMaterial.new()
	m.shader = _shader(LEAF_SHADER if leaf else SOLID_SHADER)
	m.resource_name = "foliage_" + b.resource_name
	m.set_shader_parameter(&"albedo_tex", b.albedo_texture)
	m.set_shader_parameter(&"albedo_color", b.albedo_color)
	m.set_shader_parameter(&"has_albedo", b.albedo_texture != null)
	m.set_shader_parameter(&"normal_tex", b.normal_texture)
	m.set_shader_parameter(&"has_normal", b.normal_enabled and b.normal_texture != null)
	m.set_shader_parameter(&"normal_depth", b.normal_scale)
	var rough_tex: Texture2D = b.roughness_texture
	m.set_shader_parameter(&"rough_tex", rough_tex)
	m.set_shader_parameter(&"has_rough", rough_tex != null)
	m.set_shader_parameter(&"rough_channel", _channel(b.roughness_texture_channel))
	m.set_shader_parameter(&"roughness", b.roughness)
	m.set_shader_parameter(&"ao_tex", b.ao_texture)
	m.set_shader_parameter(&"has_ao", b.ao_enabled and b.ao_texture != null)
	m.set_shader_parameter(&"ao_channel", _channel(b.ao_texture_channel))
	m.set_shader_parameter(&"use_alpha", b.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED)
	m.set_shader_parameter(&"alpha_cut", b.alpha_scissor_threshold if b.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR else 0.5)
	m.set_shader_parameter(&"multimesh_tint", multimesh)
	m.set_shader_parameter(&"uv_scale", b.uv1_scale)
	m.set_shader_parameter(&"uv_offset", b.uv1_offset)
	m.set_shader_parameter(&"wind", wind)
	_wind_mats.append(m)
	_mats[key] = m
	return m


static func _channel(c: int) -> Vector4:
	match c:
		BaseMaterial3D.TEXTURE_CHANNEL_RED:
			return Vector4(1, 0, 0, 0)
		BaseMaterial3D.TEXTURE_CHANNEL_GREEN:
			return Vector4(0, 1, 0, 0)
		BaseMaterial3D.TEXTURE_CHANNEL_BLUE:
			return Vector4(0, 0, 1, 0)
		BaseMaterial3D.TEXTURE_CHANNEL_ALPHA:
			return Vector4(0, 0, 0, 1)
	return Vector4(1, 0, 0, 0)


static func _shader(path: String) -> Shader:
	if not _shaders.has(path):
		_shaders[path] = load(path) as Shader
	return _shaders[path]


## Sets the shared wind for every foliage and water material: direction on the ground (x, z), strength
## (0 calm, 1 a breeze, 3 a storm) and gust amount (0 steady .. 1 gusty). Sky/weather drives this.
static func set_wind(direction: Vector2, strength: float, gust: float = 1.0) -> void:
	var dn := direction.normalized() if direction.length() > 0.001 else Vector2(0.8, 0.6)
	wind = Vector4(dn.x, dn.y, maxf(strength, 0.0), clampf(gust, 0.0, 2.0))
	for m in _wind_mats:
		if m != null:
			m.set_shader_parameter(&"wind", wind)


## Foliage between the camera and these points (tokens' feet, world metres) fades out in a dither, so tree
## crowns never hide a hero (Field Manual A143). Up to 8 points; an empty list turns it off. Cheap: a handful
## of shared materials get the list.
static func set_reveal(points: Array, radius: float = 1.5) -> void:
	var arr := PackedVector4Array()
	for pv: Variant in points:
		if arr.size() >= 8:
			break
		if pv is Vector3:
			var p: Vector3 = pv
			arr.append(Vector4(p.x, p.y, p.z, radius))
	while arr.size() < 8:
		arr.append(Vector4.ZERO)
	var n := mini(points.size(), 8)
	for m in _wind_mats:
		if m != null and m.shader != null and m.shader.resource_path == LEAF_SHADER:
			m.set_shader_parameter(&"reveal", arr)
			m.set_shader_parameter(&"reveal_count", n)


## Adds a material (water, a banner) to the set that set_wind() drives; it gets the current wind now.
static func register_wind_material(m: ShaderMaterial) -> void:
	if m == null or _wind_mats.has(m):
		return
	m.set_shader_parameter(&"wind", wind)
	_wind_mats.append(m)


## Sets the quality tier scatters and ranges follow ("low", "medium", "high", "ultra").
static func set_tier(name: String) -> void:
	if TIERS.has(name):
		tier = name
		EnvWater.set_tier(name)


# --- small helpers ------------------------------------------------------------------------------------------

static func _vec2(v: Variant, fallback: Vector2) -> Vector2:
	if v is Vector2:
		return v
	if v is Array and (v as Array).size() >= 2:
		return Vector2(float((v as Array)[0]), float((v as Array)[1]))
	return fallback


static func _v3(v: Variant) -> Vector3:
	if v is Array and (v as Array).size() >= 3:
		var a: Array = v
		return Vector3(float(a[0]), float(a[1]), float(a[2]))
	return Vector3.ZERO


static func _scale3(v: Variant) -> Vector3:
	if v is float or v is int:
		return Vector3.ONE * float(v)
	if v is Array and (v as Array).size() >= 3:
		return _v3(v)
	return Vector3.ONE
