class_name BuildingNode
extends Node3D
## The root of every building scene in game/env/buildings/scenes/. It builds itself from a recipe in
## game/env/data/buildings.json when it enters the tree (or when EnvLibrary calls env_build first) and
## shares the generated meshes with every copy that has the same recipe, params and seed.
##
## Levels of detail (Field Manual "visibility ranges / HLOD"): Body (silhouette) to `far_begin` metres,
## Detail (shutters, muntins, iron, pots; no shadows) to `detail_end` metres, Far (a few dozen triangles)
## beyond. An occluder box sits inside the walls for occlusion culling.
##
## Live controls, all through instance uniforms on shared materials (A053):
##   set_cutaway(0..1)  A143: the walls and roof above chest height (1.35 m, the table's cut-away walls)
##                      drop away so tokens inside stay visible.
##   set_lit(0..1)      warm glow in the windows at dusk and night.
##   set_door_open(id, 0..1)
## Params (EnvLibrary.build or env_build): footprint_m [w, d], doors [{side, at, w, h, open, id}],
## windows "auto" | "none" | [...], state intact|looted|burned|repair, roof, roof_mat, walls, floors,
## lived_in (default: state intact or repair; false = abandoned: no smoke, set_lit stays dark),
## smoke (chimney smoke on lived-in buildings unless false),
## interior "dark" | "none" (a walk-in on a table map: the table draws the inside, so no solid box and no
## occluder), walk_in, collision "box" | "none", lit, cut, door_open.

const CUT_H := 1.35
const SINK := 0.01

@export var recipe_id := ""
@export var seed_value := 0

static var _cache: Dictionary = {}

var params: Dictionary = {}
var height := 0.0
var footprint := Vector2.ZERO
var info: Dictionary = {}
var _built := false
var _instances: Array[GeometryInstance3D] = []
var _doors: Dictionary = {}    # id -> Array of {"pivot": Node3D, "swing": float, "sign": float}
var _occ: OccluderInstance3D
var _lamps: Array[OmniLight3D] = []
var _weather := 0.5
var _char := 0.0
var _cut := 0.0
var _lit := 0.0
var _lived := true   # lived-in: chimney smoke and lit windows (false for looted, burned or abandoned)


## Called by EnvLibrary before the node enters the tree.
func env_build(p: Dictionary, s: int) -> void:
	params = p.duplicate(true)
	seed_value = s
	_rebuild()


## Built as soon as the scene is instanced (its recipe_id is set by then), so EnvLibrary can measure and
## ground it; env_build rebuilds with params (a map's footprint, doors, state).
func _notification(what: int) -> void:
	if what == NOTIFICATION_SCENE_INSTANTIATED and not _built:
		_rebuild()


func _ready() -> void:
	if not _built:
		_rebuild()
	_apply_uniforms()


## The merged recipe this building is made from.
func recipe() -> Dictionary:
	var r := BuildingCatalog.recipe(recipe_id).duplicate(true)
	for k: String in params:
		if k in ["cut", "lit", "collision", "seed"]:
			continue
		r[k] = params[k]
	return r


func _rebuild() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_instances.clear()
	_lamps.clear()
	_doors.clear()
	_built = true
	var r := recipe()
	var kind := String(r.get("type", "house"))
	if kind == "model":
		_build_model(r)
		return
	var key := "%s|%d" % [JsonUtil.stringify(r), seed_value]
	var built: Dictionary = _cache.get(key, {})
	if built.is_empty():
		var parts := generate(r, seed_value)
		built = {"body": parts.body.commit(), "detail": parts.detail.commit() if not parts.detail.is_empty() else null,
			"far": parts.far.commit() if not parts.far.is_empty() else null, "doors": [], "anchors": parts.anchors,
			"extras": parts.extras, "solid": parts.solid, "occluder": parts.occluder, "height": parts.height,
			"footprint": parts.footprint, "char": parts.char_amount, "weather": parts.weather, "detail_end": parts.detail_end,
			"far_begin": parts.far_begin, "meta": parts.meta, "tris": parts.triangle_count()}
		var doors: Array = built["doors"]
		for d: Dictionary in parts.doors:
			doors.append({"mesh": (d["mesh"] as BuildingMesh).commit(), "hinge": d["hinge"], "open": d["open"], "swing": d["swing"],
				"sign": d["sign"], "id": d["id"]})
		_cache[key] = built
	info = built
	height = float(built["height"])
	footprint = built["footprint"]
	_weather = float(built["weather"])
	_char = float(built["char"])
	var lods := Node3D.new()
	lods.name = "Lods"
	lods.position.y = -SINK
	add_child(lods)
	var far_begin := float(built["far_begin"])
	var body := _mi("Body", built["body"], lods)
	body.visibility_range_end = far_begin
	body.visibility_range_end_margin = 8.0
	if built["detail"] != null:
		var det := _mi("Detail", built["detail"], lods)
		det.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		det.visibility_range_end = float(built["detail_end"])
		det.visibility_range_end_margin = 5.0
	if built["far"] != null:
		var far := _mi("Far", built["far"], lods)
		far.visibility_range_begin = far_begin
		far.visibility_range_begin_margin = 8.0
	var di := 0
	for d: Dictionary in built["doors"]:
		var pivot := Node3D.new()
		pivot.name = "Door%d" % di
		pivot.transform = d["hinge"]
		lods.add_child(pivot)
		var leaf := _mi("Leaf", d["mesh"], pivot)
		leaf.visibility_range_end = far_begin * 0.6
		var id := String(d["id"])
		if not _doors.has(id):
			_doors[id] = []
		(_doors[id] as Array).append({"pivot": pivot, "hinge": d["hinge"], "swing": float(d["swing"]), "sign": float(d["sign"])})
		_set_leaf(pivot, d["hinge"], float(d["swing"]), float(d["sign"]), float(params.get("door_open", d["open"])))
		di += 1
	for a: Dictionary in built["anchors"]:
		var mk := Marker3D.new()
		mk.name = "Anchor_" + String(a["id"])
		mk.position = a["at"]
		mk.set_meta("side", a["side"])
		mk.set_meta("width", a["width"])
		add_child(mk)
	var ei := 0
	# Lived-in buildings smoke from their chimneys and light their windows; looted and burned ones don't, and
	# params "lived_in": false marks an abandoned one ("smoke": false only stops the smoke).
	_lived = bool(params.get("lived_in", r.get("lived_in", String(r.get("state", "intact")) in ["intact", "repair"])))
	var smoky := _lived and bool(params.get("smoke", r.get("smoke", true)))
	for e: Dictionary in built["extras"]:
		var mk := Marker3D.new()
		mk.name = "%s%d" % [String(e["kind"]).capitalize(), ei]
		mk.position = e["at"]
		add_child(mk)
		if String(e["kind"]) == "lamp":
			_lamps.append(_lamp(e["at"]))
		if String(e["kind"]) == "smoke" and smoky:
			add_child(BuildingSmoke.make(e["at"], seed_value * 31 + ei))
		ei += 1
	var solid: AABB = built["solid"]
	# A walk-in shell (the table draws its inside) has neither a solid box nor an occluder: tokens stand in it.
	var walk_in := bool(params.get("walk_in", false)) or String(params.get("interior", "")) == "none"
	if String(params.get("collision", "box")) != "none" and not walk_in and solid.size.length() > 0.01:
		var sb := StaticBody3D.new()
		sb.name = "Collision"
		sb.collision_layer = 1 << 4   # EnvLibrary's "environment" layer
		sb.collision_mask = 0
		var cs := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = solid.size
		cs.shape = shape
		cs.position = solid.get_center()
		sb.add_child(cs)
		add_child(sb)
	var occ_box: AABB = built["occluder"]
	if occ_box.size.x > 0.5 and occ_box.size.z > 0.5 and not walk_in:
		_occ = OccluderInstance3D.new()
		_occ.name = "Occluder"
		var bo := BoxOccluder3D.new()
		bo.size = occ_box.size
		_occ.occluder = bo
		_occ.position = occ_box.get_center()
		add_child(_occ)
	_cut = float(params.get("cut", 0.0))
	_lit = float(params.get("lit", 0.0)) if _lived else 0.0
	if is_inside_tree():
		_apply_uniforms()


func _build_model(r: Dictionary) -> void:
	var path := String(r.get("model", ""))
	if path.is_empty() or not ResourceLoader.exists(path):
		return
	var ps := load(path) as PackedScene
	if ps == null:
		return
	var m := ps.instantiate() as Node3D
	if m == null:
		return
	var holder := Node3D.new()
	holder.name = "Model"
	add_child(holder)
	holder.add_child(m)
	var box := _aabb_of(m, Transform3D.IDENTITY)
	var target := float(r.get("target_len", 0.0))
	var s := 1.0
	if target > 0.0 and box.size.length() > 0.0:
		s = target / maxf(box.size.x, box.size.z)
	holder.scale = Vector3.ONE * s
	var base := float(r.get("base_y", 0.0))
	holder.position = Vector3(-box.get_center().x * s, base - box.position.y * s - SINK, -box.get_center().z * s)
	if float(r.get("turn", 0.0)) != 0.0:
		var pivot := Node3D.new()
		remove_child(holder)
		pivot.add_child(holder)
		pivot.rotation_degrees.y = float(r["turn"])
		add_child(pivot)
	height = (box.size.y) * s
	footprint = Vector2(box.size.x, box.size.z) * s
	for g: Node in find_children("*", "GeometryInstance3D", true, false):
		_instances.append(g as GeometryInstance3D)


static func _aabb_of(n: Node, xf: Transform3D) -> AABB:
	var out := AABB()
	var first := true
	var here := xf
	if n is Node3D:
		here = xf * (n as Node3D).transform
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		var b := here * (n as MeshInstance3D).mesh.get_aabb()
		out = b
		first = false
	for c: Node in n.get_children():
		var cb := _aabb_of(c, here)
		if cb.size.length() > 0.0:
			out = cb if first else out.merge(cb)
			first = false
	return out


## The generator for a recipe's type: houses, towers and the rest (walls, gates, bridges, ruins...).
static func generate(r: Dictionary, seed_value: int) -> BuildingParts:
	match String(r.get("type", "house")):
		"house":
			return HouseGenerator.build(r, seed_value)
		"tower":
			return TowerGenerator.build(r, seed_value)
		_:
			return StructureGenerator.build(r, seed_value)


func _mi(n: String, mesh: Mesh, parent: Node) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = n
	mi.mesh = mesh
	parent.add_child(mi)
	_instances.append(mi)
	return mi


func _apply_uniforms() -> void:
	var base := global_position.y if is_inside_tree() else position.y
	var cut_y := 10000.0
	if _cut > 0.001:
		cut_y = base + lerpf(height + 1.0, CUT_H, clampf(_cut, 0.0, 1.0))
	for g: GeometryInstance3D in _instances:
		if not is_instance_valid(g):
			continue
		g.set_instance_shader_parameter("weather", _weather)
		g.set_instance_shader_parameter("char_amount", _char)
		g.set_instance_shader_parameter("base_y", base)
		g.set_instance_shader_parameter("cut_y", cut_y)
		g.set_instance_shader_parameter("lit", _lit)
	if _occ != null:
		_occ.visible = _cut <= 0.001
	for l: OmniLight3D in _lamps:
		if is_instance_valid(l):
			l.visible = _lit > 0.01
			l.light_energy = 1.6 * _lit


## A143: 0 = whole building, 1 = cut at chest height so the inside shows.
func set_cutaway(amount: float) -> void:
	_cut = clampf(amount, 0.0, 1.0)
	_apply_uniforms()


func set_lit(amount: float) -> void:
	_lit = clampf(amount, 0.0, 1.0) if _lived else 0.0
	_apply_uniforms()


## Weathering (0 fresh .. 1 old: dirt, wear, moss) and char (0..1), overriding the recipe's.
func set_weathering(weather: float, char_amount: float = -1.0) -> void:
	_weather = clampf(weather, 0.0, 1.0)
	if char_amount >= 0.0:
		_char = clampf(char_amount, 0.0, 1.0)
	_apply_uniforms()


func door_ids() -> PackedStringArray:
	return PackedStringArray(_doors.keys())


func set_door_open(id: String, amount: float) -> void:
	for d: Dictionary in _doors.get(id, []):
		_set_leaf(d["pivot"], d["hinge"], float(d["swing"]), float(d["sign"]), amount)


func _set_leaf(pivot: Node3D, hinge: Transform3D, swing: float, sgn: float, amount: float) -> void:
	var turn := Basis(Vector3.UP, deg_to_rad(swing) * sgn * clampf(amount, 0.0, 1.0))
	pivot.transform = Transform3D(hinge.basis * turn, hinge.origin)


## The warm light of a door lantern: on with set_lit, no shadows, faded out with distance.
func _lamp(at: Vector3) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.name = "Lamp"
	l.position = at
	l.light_color = Color(1.0, 0.72, 0.42)
	l.omni_range = 6.5
	l.omni_attenuation = 1.4
	l.shadow_enabled = false
	l.light_energy = 0.0
	l.visible = false
	l.distance_fade_enabled = true
	l.distance_fade_begin = 45.0
	l.distance_fade_length = 15.0
	l.set_meta(&"no_haze", true)
	add_child(l)
	return l


## Triangles drawn near the camera (body + detail + doors), for budgets and tests.
func triangle_count() -> int:
	return int(info.get("tris", 0))


static func clear_cache() -> void:
	_cache.clear()
