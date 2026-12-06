class_name BoardView
extends Node3D
## The battle map as a diorama board on a wooden table: the map image with a crisp grid overlay, inside a
## carved, stepped wooden frame, on a planked table top. World units are metres; one cell = 5 ft = 1.524 m
## (or the map's own scale). Board top is at y = 0, so everything that stands on the map stands at y = 0.

const BOARD_SHADER := preload("res://game/table/shaders/board.gdshader")
const WOOD_SHADER := preload("res://game/table/shaders/wood.gdshader")
const TABLE_TOP_Y := -0.14
const FRAME_STEPS := [[0.34, 0.07], [0.32, 0.15], [0.42, 0.11]]  # [width, height above the table] inner -> outer
const TABLE_MARGIN := 7.0

var board: MeshInstance3D
var board_mat: ShaderMaterial
var frame_root: Node3D
var table: MeshInstance3D
var world_rect := Rect2()   # the map's area in world xz
var mpc := 1.524
## An outdoor map's realistic ground (EnvGround: PBR layers per terrain kind, carved water, grass and cover),
## drawn instead of the plain board plane; null when the map has an image, is indoors, or assets/ is missing.
var env_ground: Node3D


## Rebuilds the board for a map. `tex` is the map image (null = a plain board).
## `floor_set`: an interior's floor material (InteriorSurfaces.set_info) used when there's no map image;
## {} (or a set whose files aren't on this PC) keeps the plain board.
func build(map: Dictionary, tex: Texture2D, floor_set: Dictionary = {}) -> void:
	for c in get_children():
		c.queue_free()
	env_ground = null
	var grid: Dictionary = map.get("grid", {})
	mpc = TableGrid.meters_per_cell(grid)
	var b := TableGrid.bounds(map)
	world_rect = Rect2(b.position * mpc, b.size * mpc)
	board_mat = ShaderMaterial.new()
	board_mat.shader = BOARD_SHADER
	board_mat.set_shader_parameter("has_map", tex != null)
	if tex != null:
		board_mat.set_shader_parameter("map_tex", tex)
	board_mat.set_shader_parameter("map_origin", world_rect.position)
	board_mat.set_shader_parameter("map_size", world_rect.size)
	board_mat.set_shader_parameter("cell_m", mpc)
	board_mat.set_shader_parameter("grid_origin", Vector2.ZERO)
	var gtype := {TableGrid.SQUARE: 0, TableGrid.HEX: 1, TableGrid.GRIDLESS: 2}
	board_mat.set_shader_parameter("grid_type", int(gtype.get(TableGrid.type_of(grid), 0)))
	var maps := TableSurfaces.textures(floor_set)
	board_mat.set_shader_parameter("has_floor", tex == null and not maps.is_empty())
	if not maps.is_empty():
		board_mat.set_shader_parameter("floor_albedo", maps["albedo"])
		board_mat.set_shader_parameter("floor_normal", maps["normal"])
		board_mat.set_shader_parameter("floor_arm", maps["arm"])
		board_mat.set_shader_parameter("floor_tile_m", float(floor_set.get("tile_m", 2.0)))
	var plane := PlaneMesh.new()
	plane.size = world_rect.size + Vector2(0.1, 0.1)
	plane.material = board_mat
	board = MeshInstance3D.new()
	board.name = "Board"
	board.mesh = plane
	board.position = Vector3(world_rect.get_center().x, 0.0, world_rect.get_center().y)
	add_child(board)
	_build_frame()
	_build_table()


func set_grid_visible(on: bool) -> void:
	if board_mat != null:
		var was: Variant = board_mat.get_shader_parameter("grid_color")  # null until set: the shader's default
		var c: Color = was if was is Color else Color(0.05, 0.04, 0.06, 0.38)
		c.a = 0.38 if on else 0.0
		board_mat.set_shader_parameter("grid_color", c)
	var ground: MeshInstance3D = (env_ground.get_node_or_null("Ground") as MeshInstance3D) if env_ground != null else null
	if ground != null and ground.material_override is ShaderMaterial:
		(ground.material_override as ShaderMaterial).set_shader_parameter("grid_color", Color(0.05, 0.04, 0.06, 0.38 if on else 0.0))


## An outdoor map with no image of its own stands on EnvGround's realistic ground (its terrain areas painted
## in: rivers, paths, mud, tall grass) instead of the plain board; anything else keeps the board. Falls back
## to the board when the ground's files aren't on this PC. `tier` is the table's quality tier name.
func set_env_ground(map: Dictionary, outdoor: bool, tier: String) -> void:
	if env_ground != null:
		env_ground.queue_free()
		env_ground = null
	if board != null:
		board.visible = true
	if not outdoor or not EnvGround.available():
		return
	EnvLibrary.set_tier(tier)
	EnvGround.set_tier(tier)
	var gtype := {TableGrid.SQUARE: 0, TableGrid.HEX: 1, TableGrid.GRIDLESS: 2}
	var grid: Dictionary = map.get("grid", {})
	env_ground = EnvGround.build_for_map(TableData.items(map, "terrain"), mpc, world_rect,
		{"grid": {"type": int(gtype.get(TableGrid.type_of(grid), 0)), "cell_m": mpc, "origin": Vector2.ZERO, "visible": true},
		"tall_grass": true, "cover": true, "density": 1.0, "seed": hash(String(map.get("name", "")))})
	if env_ground != null:
		if board != null:
			board.visible = false
		add_child(env_ground)


func _wood(dark: Color, light: Color, axis: int, planks: float, scale: float = 0.35) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = WOOD_SHADER
	m.set_shader_parameter("dark", dark)
	m.set_shader_parameter("light", light)
	m.set_shader_parameter("grain_axis", axis)
	m.set_shader_parameter("plank_m", planks)
	m.set_shader_parameter("scale", scale)
	return m


## A stepped (carved) moulding on all four sides: each step a little taller and further out.
func _build_frame() -> void:
	frame_root = Node3D.new()
	frame_root.name = "Frame"
	add_child(frame_root)
	var mat_x := _wood(Color(0.13, 0.06, 0.03), Color(0.38, 0.2, 0.09), 0, 0.0, 0.6)
	var mat_z := _wood(Color(0.13, 0.06, 0.03), Color(0.38, 0.2, 0.09), 1, 0.0, 0.6)
	var r := world_rect
	var inset := -0.03  # overlap the board edge a little so no seam shows
	var jitter := 0.0
	for step: Array in FRAME_STEPS:
		var w := float(step[0])
		var top := float(step[1]) + jitter
		jitter += 0.0007
		var h := top - TABLE_TOP_Y
		var y := TABLE_TOP_Y + h * 0.5
		var long_x := r.size.x + 2.0 * (inset + w)
		# north and south pieces run along x
		_box(Vector3(long_x, h, w), Vector3(r.get_center().x, y, r.position.y - inset - w * 0.5), mat_x)
		_box(Vector3(long_x, h, w), Vector3(r.get_center().x, y, r.end.y + inset + w * 0.5), mat_x)
		# east and west pieces run along z, between the north and south pieces
		_box(Vector3(w, h, r.size.y + 2.0 * inset), Vector3(r.position.x - inset - w * 0.5, y, r.get_center().y), mat_z)
		_box(Vector3(w, h, r.size.y + 2.0 * inset), Vector3(r.end.x + inset + w * 0.5, y, r.get_center().y), mat_z)
		inset += w
	# a thin brass inlay along the inner lip
	var brass := StandardMaterial3D.new()
	brass.albedo_color = Color(0.78, 0.6, 0.3)
	brass.metallic = 0.9
	brass.roughness = 0.32
	var lip := float(FRAME_STEPS[0][1]) + 0.004
	var bw := 0.045
	_box(Vector3(r.size.x + 0.02, 0.01, bw), Vector3(r.get_center().x, lip, r.position.y + 0.06 - bw), brass)
	_box(Vector3(r.size.x + 0.02, 0.01, bw), Vector3(r.get_center().x, lip, r.end.y - 0.06 + bw), brass)
	_box(Vector3(bw, 0.01, r.size.y + 0.02), Vector3(r.position.x + 0.06 - bw, lip, r.get_center().y), brass)
	_box(Vector3(bw, 0.01, r.size.y + 0.02), Vector3(r.end.x - 0.06 + bw, lip, r.get_center().y), brass)


func _build_table() -> void:
	var r := world_rect.grow(TABLE_MARGIN)
	var mesh := BoxMesh.new()
	mesh.size = Vector3(r.size.x, 0.8, r.size.y)
	table = MeshInstance3D.new()
	table.name = "Table"
	table.mesh = mesh
	table.material_override = _wood(Color(0.1, 0.05, 0.028), Color(0.3, 0.16, 0.075), 0, 2.6, 0.22)
	table.position = Vector3(r.get_center().x, TABLE_TOP_Y - 0.4 - 0.0015, r.get_center().y)
	add_child(table)


func _box(size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	frame_root.add_child(mi)
	return mi
