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
				continue
			var role := String(roles.get(String(src.resource_name), "body"))
			mesh_instance.set_surface_override_material(i, DiceStyle.tweak_model_material(src, role, style, emissive, glows))
		points = _model_hull(model_mesh)
	else:
		var shape_kind := kind
		var rounding := snappedf(float(style.get("rounding", 0.5)), 0.05)
		mesh_instance.mesh = _procedural_mesh(shape_kind, rounding)
		mesh_instance.material_override = DiceStyle.material_for(style, shape_kind, glows)
		mesh_instance.set_instance_shader_parameter("variation", randf())
		table = DieGeometry.up_table(shape_kind)
		points = DieGeometry.hull_points(shape_kind)
	pivot.scale = Vector3.ONE * world_scale
	hull = PackedVector3Array()
	radius_world = 0.0
	for p: Vector3 in points:
		hull.append(p * world_scale)
		radius_world = maxf(radius_world, p.length() * world_scale)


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
		_mesh_cache[key] = DieGeometry.build_mesh(shape_kind, rounding)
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
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return
	_hooked = true
	tree.root.tree_exiting.connect(func() -> void:
		_mesh_cache.clear()
		_hull_cache.clear()
		_hooked = false)
