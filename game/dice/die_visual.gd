class_name DieVisual
extends Node3D
## One die you can see: a procedural die (DieGeometry + DiceStyle) or a model pack die (DicePackLibrary), in a
## dice set's look. The node itself follows the physics body; its `pivot` child holds the die's symmetry turn
## (so the decided face lands on top) and its size.
##
## Both kinds of die expose the same face table, so the tray never needs to know which one it has.

var kind: String = "d6"
var table: Array[Dictionary] = []      # {"dir": Vector3 (die space), "label", "value"}
var hull: PackedVector3Array = []      # collision points in world units (already scaled)
var world_scale: float = 0.024         # die-space millimetres -> world units, size included
var radius_world: float = 0.3
var is_model := false
# Filled by the tray (DiceFeel reads them): whose die it is, whether it counts, what it shows, its look.
var roller_id: String = ""
var kept := true
var value: int = 0
var dice_set: Dictionary = {}
var glows := false               # only the DM's dice glow (owner's rule)
var speed: float = 0.0           # m/s, updated every frame while it moves
var angular_speed: float = 0.0
var pivot: Node3D
var mesh_instance: MeshInstance3D
var trail: GPUParticles3D

static var _mesh_cache: Dictionary = {}  # "kind|rounding" -> ArrayMesh
static var _hull_cache: Dictionary = {}  # model mesh -> PackedVector3Array
## Shared per look, so a 24-dice throw builds nothing new (per-die differences are instance uniforms).
static var _material_cache: Dictionary = {}  # look key -> Material
static var _shape_cache: Dictionary = {}     # hull key -> ConvexPolygonShape3D
static var _hooked := false


## Builds the die. `mm_to_world` comes from dice_physics.json.
func setup(die_kind: String, look: Dictionary, mm_to_world: float, may_glow: bool = false) -> void:
	kind = die_kind
	dice_set = look
	glows = may_glow
	var style := DiceSet.style_for(look, kind)
	world_scale = mm_to_world * clampf(float(style.get("size", 1.0)), 0.7, 1.5)
	pivot = Node3D.new()
	pivot.name = "Pivot"
	add_child(pivot)
	mesh_instance = MeshInstance3D.new()
	mesh_instance.name = "Mesh"
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	pivot.add_child(mesh_instance)
	var model := String(look.get("model", ""))
	var model_mesh: Mesh = null
	if not model.is_empty() and DicePackLibrary.has_die(model, kind):
		model_mesh = DicePackLibrary.die_mesh(model, kind)
	var points := PackedVector3Array()
	if model_mesh != null:
		is_model = true
		mesh_instance.mesh = model_mesh
		table = DicePackLibrary.up_table(model, kind)
		var info := DicePackLibrary.set_info(model)
		var roles: Dictionary = info.get("surfaces", {})
		var emissive := bool(info.get("emissive", false))
		for i in range(model_mesh.get_surface_count()):
			var src := model_mesh.surface_get_material(i)
			if src == null:
				mesh_instance.set_surface_override_material(i, _plain_material())
				continue
			var role := String(roles.get(String(src.resource_name), "body"))
			var mkey := "m|%d|%s|%s|%s|%s" % [src.get_instance_id(), role, JSON.stringify(style), emissive, glows]
			if not _material_cache.has(mkey):
				_material_cache[mkey] = DiceStyle.tweak_model_material(src, role, style, emissive, glows)
				_hook_exit()
			mesh_instance.set_surface_override_material(i, _material_cache[mkey] as Material)
		points = _model_hull(model_mesh)
	else:
		var shape_kind := kind
		var rounding := snappedf(float(style.get("rounding", 0.5)), 0.05)
		mesh_instance.mesh = _procedural_mesh(shape_kind, rounding)
		var pkey := "p|%s|%s|%s" % [shape_kind, JSON.stringify(style), glows]
		if not _material_cache.has(pkey):
			_material_cache[pkey] = DiceStyle.material_for(style, shape_kind, glows)
			_hook_exit()
		mesh_instance.material_override = _material_cache[pkey] as Material
		mesh_instance.set_instance_shader_parameter("variation", randf())
		var shared := _material_cache[pkey] as ShaderMaterial
		if shared != null and shared.shader == DiceStyle.GEM_SHADER:
			mesh_instance.set_instance_shader_parameter("allow_glow", 1.0 if glows else 0.0)  # only the DM's gems glow
		table = DieGeometry.up_table(shape_kind)
		points = DieGeometry.hull_points(shape_kind)
	pivot.scale = Vector3.ONE * world_scale
	hull = PackedVector3Array()
	radius_world = 0.0
	for p: Vector3 in points:
		hull.append(p * world_scale)
		radius_world = maxf(radius_world, p.length() * world_scale)


## The die's collision shape, shared by every die of the same shape and size (no convex hull is rebuilt per throw).
func collision_shape() -> ConvexPolygonShape3D:
	var key := "%s|%s|%.5f|%d" % [String(dice_set.get("model", "")) if is_model else "", kind, world_scale, hull.size()]
	if not _shape_cache.has(key):
		var shape := ConvexPolygonShape3D.new()
		shape.points = hull
		_shape_cache[key] = shape
		_hook_exit()
	return _shape_cache[key]


## Turns the die inside its body by `r` (a symmetry of the shape), keeping its size.
func set_symmetry(r: Basis) -> void:
	pivot.basis = r.orthonormalized().scaled(Vector3.ONE * world_scale)


## The face table entry facing up right now.
func top_entry() -> Dictionary:
	var up_local := (global_transform.basis * pivot.basis.orthonormalized()).inverse() * Vector3.UP
	return DieGeometry.read_up(table, up_local)


## Dropped dice (the lower d20 of advantage) fade back.
func set_dim(amount: float) -> void:
	if is_model:
		mesh_instance.transparency = 0.45 * amount
	else:
		mesh_instance.set_instance_shader_parameter("dim", amount)


func set_flash(amount: float) -> void:
	if not is_model:
		mesh_instance.set_instance_shader_parameter("flash", amount)


## The lowest point of the die when its body has basis `b`, relative to its centre (for resting it on the felt).
func lowest_offset(b: Basis) -> float:
	var r := b * pivot.basis.orthonormalized()
	var low := INF
	for p: Vector3 in hull:
		low = minf(low, (r * p).y)
	return low


func _procedural_mesh(shape_kind: String, rounding: float) -> ArrayMesh:
	var key := "%s|%.2f" % [shape_kind, rounding]
	if not _mesh_cache.has(key):
		var built := DieGeometry.build_mesh(shape_kind, rounding)
		# Never a surface without a material: setting a per-die instance uniform (dim, flash, allow_glow) on
		# a mesh with an empty surface fails ("Parameter material is null").
		built.surface_set_material(0, _plain_material())
		_mesh_cache[key] = built
		_hook_exit()
	return _mesh_cache[key]


## Collision points for a model die: its convex hull, simplified (cached per mesh).
func _model_hull(m: Mesh) -> PackedVector3Array:
	var key := m.get_rid().get_id()
	if not _hull_cache.has(key):
		var shape := m.create_convex_shape(true, true)
		_hull_cache[key] = shape.points if shape != null else PackedVector3Array()
		_hook_exit()
	return _hull_cache[key]


static func _hook_exit() -> void:
	if _hooked:
		return
	_hooked = true
	# A worker thread (warming dice up off the main thread) may not touch the scene tree: hook up later.
	if OS.get_thread_caller_id() != OS.get_main_thread_id():
		_connect_exit.call_deferred()
		return
	_connect_exit()


static func _connect_exit() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		_hooked = false
		return
	if not tree.root.tree_exiting.is_connected(_release_caches):
		tree.root.tree_exiting.connect(_release_caches)


static func _plain_material() -> Material:
	if not _material_cache.has("plain"):
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.85, 0.82, 0.76)
		_material_cache["plain"] = m
		_hook_exit()
	return _material_cache["plain"]


static func _release_caches() -> void:
	_mesh_cache.clear()
	_hull_cache.clear()
	_material_cache.clear()
	_shape_cache.clear()
	_hooked = false
