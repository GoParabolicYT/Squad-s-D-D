class_name CabinTable
extends RefCounted
## The game table in the cabin (ui/theme/cabin/cabin_scene.gd). Its top IS the dice board's table: the dice box,
## candles, lantern, books, coins and character sheet come from DiceTray/DiceBoard (game/dice, instanced as they are,
## at scale 1) and the top is drawn with the board's own table material. Around them: the table's frame, the board
## game (the public Iknoxia atlas printed on a folding board) with meeples and dice on it, a place set at each seat
## (character sheet, pencil, dice, a cup of coffee), the DM's screen and notes at the head, chairs pulled out as if
## friends just sat down, and the table's lamp: the dice screen's key, fill, rim and lamp lights (dice_board.json
## "lighting"), lighting only the table (render layer 2), so the close-up looks as the dice screen does.

const TOP_Y := 0.76                                     # the table top (metres)
const CENTRE := Vector2(0.35, -0.6)                     # x, z
const SIZE := Vector2(2.5, 1.65)
const THICK := 0.05
## The dice box's middle (metres): near the table's right end, in front of the player's seat.
const BOARD_AT := Vector3(0.86, TOP_Y - DiceBoard.TABLE_Y / CabinScene.UNIT, -0.22)
## The board game: centre (x, z), size, a slight turn.
const MAP_AT := Vector2(0.01, -0.62)
const MAP_SIZE := Vector2(0.93, 0.62)
const MAP_THICK := 0.012
const MAP_PATH := "res://world/atlas/iknoxia_atlas.jpg"
const COFFEE_SHADER := preload("res://ui/theme/cabin/shaders/cabin_coffee.gdshader")
const STEAM_SHADER := preload("res://ui/theme/cabin/shaders/cabin_steam.gdshader")
const MAP_SHADER := preload("res://ui/theme/cabin/shaders/cabin_board_map.gdshader")
const PARCHMENT_SHADER := preload("res://game/dice/shaders/board_parchment.gdshader")
const BOARD_FLAME := preload("res://game/dice/shaders/board_flame.gdshader")

var scene: CabinScene
var kit: CabinKit
var root: Node3D
var tray: DiceTray
var dice_root: Node3D
var key_light: DirectionalLight3D
var fill_light: DirectionalLight3D
var rim_light: DirectionalLight3D
var lamp: SpotLight3D
var probe: ReflectionProbe
var _wood: Material
var _rng := RandomNumberGenerator.new()


func _init(owner_scene: CabinScene) -> void:
	scene = owner_scene
	kit = owner_scene.kit
	_rng.seed = 1206


func build() -> void:
	root = Node3D.new()
	root.name = "Table"
	scene.room.add_child(root)
	_wood = kit.pbr("wood_table_worn", {"triplanar": true, "tile": 0.55, "tint": Color(0.7, 0.55, 0.45), "fallback": Color(0.2, 0.13, 0.08)})
	_dice_box()
	_frame()
	_board_game()
	_places()
	_dm_corner()
	_chairs()
	_lamp()
	_lights()


## The dice board (in units, scale 1) with its own flat table hidden: the cabin's table top takes its place.
func _dice_box() -> void:
	tray = DiceTray.new()
	tray.name = "DiceTray"
	tray.position = BOARD_AT * CabinScene.UNIT
	scene.add_child(tray)
	scene.tray = tray
	var flat := tray.board.get_node_or_null(^"Table") as Node3D
	if flat != null:
		flat.visible = false
	_no_haze(tray)
	dice_root = Node3D.new()
	dice_root.name = "TableDice"
	scene.add_child(dice_root)


## The board's candles and lamps get no heat haze here: in the cabin only the fire shimmers.
func _no_haze(node: Node) -> void:
	if node is Light3D:
		node.set_meta(&"no_haze", true)
	for c: Node in node.get_children():
		_no_haze(c)


## The top (the board's table material on top, worn oak edges), aprons and four sturdy legs.
func _frame() -> void:
	var top_mat := tray.board.table_material
	var plane := PlaneMesh.new()
	plane.size = SIZE
	var top := kit.place(root, plane, Vector3(CENTRE.x, TOP_Y, CENTRE.y), top_mat, "Top")
	top.set_meta(&"support_surface", true)
	kit.box(root, Vector3(SIZE.x, THICK - 0.001, SIZE.y), Vector3(CENTRE.x, TOP_Y - 0.001 - (THICK - 0.001) * 0.5, CENTRE.y), _wood, "TopEdge")
	var leg_h := TOP_Y - THICK
	var inset := Vector2(0.12, 0.12)
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var at := Vector3(CENTRE.x + sx * (SIZE.x * 0.5 - inset.x), leg_h * 0.5, CENTRE.y + sz * (SIZE.y * 0.5 - inset.y))
			kit.box(root, Vector3(0.09, leg_h, 0.09), at, _wood, "Leg")
	for sz: float in [-1.0, 1.0]:
		kit.box(root, Vector3(SIZE.x - inset.x * 2.0, 0.11, 0.03), Vector3(CENTRE.x, leg_h - 0.055, CENTRE.y + sz * (SIZE.y * 0.5 - inset.y)), _wood, "Apron")
	for sx: float in [-1.0, 1.0]:
		kit.box(root, Vector3(0.03, 0.11, SIZE.y - inset.y * 2.0), Vector3(CENTRE.x + sx * (SIZE.x * 0.5 - inset.x), leg_h - 0.055, CENTRE.y), _wood, "Apron")
	for c: Node in root.get_children():
		_table_layers(c)


func _table_layers(node: Node) -> void:
	var g := node as GeometryInstance3D
	if g != null:
		g.layers = CabinScene.TABLE_LAYER
		g.set_meta(&"keep_layers", true)
	for c: Node in node.get_children():
		_table_layers(c)


## The board game: the atlas printed on a folding board, meeples and a few dice on it.
func _board_game() -> void:
	var game := Node3D.new()
	game.name = "BoardGame"
	game.position = Vector3(MAP_AT.x, TOP_Y, MAP_AT.y)
	game.rotation.y = deg_to_rad(-3.0)
	root.add_child(game)
	var edge := kit.plain(Color(0.09, 0.07, 0.06), 0.6, 0.0, {"noise": 0.2, "noise_strength": 0.25, "noise_scale": 30.0})
	kit.box(game, Vector3(MAP_SIZE.x, MAP_THICK, MAP_SIZE.y), Vector3(0, MAP_THICK * 0.5, 0), edge, "Board")
	var face := PlaneMesh.new()
	face.size = MAP_SIZE - Vector2(0.006, 0.006)
	var m := ShaderMaterial.new()
	m.shader = MAP_SHADER
	if ResourceLoader.exists(MAP_PATH):
		m.set_shader_parameter(&"map_tex", load(MAP_PATH))
	var print_face := kit.place(game, face, Vector3(0, MAP_THICK + 0.0006, 0), m, "Map")
	CabinKit.not_solid(print_face)
	CabinKit.mark_prop(game)
	var surface := TOP_Y + MAP_THICK
	# Meeples where the party might be (the board's own scale: a fingertip tall).
	var colors: Array[Color] = [Color(0.62, 0.08, 0.06), Color(0.08, 0.22, 0.55), Color(0.85, 0.62, 0.1), Color(0.12, 0.4, 0.16), Color(0.05, 0.05, 0.06)]
	var spots: Array[Vector2] = [Vector2(-0.06, 0.02), Vector2(-0.03, 0.05), Vector2(-0.085, 0.06), Vector2(-0.04, 0.085), Vector2(0.25, -0.16)]
	for i in range(spots.size()):
		var meeple := _meeple(colors[i])
		meeple.position = Vector3(spots[i].x, 0.0, spots[i].y)
		meeple.rotation.y = _rng.randf_range(-0.5, 0.5)
		game.add_child(meeple)
		CabinKit.rest_on(meeple, scene.room, surface)
		CabinKit.mark_prop(meeple)
	# The party's painted minis on the road, and something bigger waiting for them in the hills.
	var minis: Array[Array] = [[Vector2(0.02, -0.05), Color(0.2, 0.32, 0.62), 1.0], [Vector2(0.052, -0.03), Color(0.55, 0.12, 0.1), 1.0],
		[Vector2(0.036, -0.082), Color(0.25, 0.42, 0.22), 1.0], [Vector2(0.31, 0.03), Color(0.2, 0.18, 0.16), 1.6]]
	for e: Array in minis:
		var mini := _mini(e[1] as Color, float(e[2]))
		var mp: Vector2 = e[0]
		mini.position = Vector3(mp.x, 0.0, mp.y)
		mini.rotation.y = _rng.randf_range(-1.0, 1.0)
		game.add_child(mini, true)
		CabinKit.rest_on(mini, scene.room, surface)
		CabinKit.mark_prop(mini)
	# A compass and a pocket watch at the map's edge.
	kit.prop(root, scene.room, "seadogs_compass", Vector3(-0.38, 0.0, -0.36), 25.0, TOP_Y)
	# Dice rolled onto the map.
	var g := game.transform
	var on_map: Array[Array] = [["d20", 20, Vector2(0.12, 0.08), 0.4], ["d6", 4, Vector2(0.19, 0.12), 1.2], ["d8", 7, Vector2(-0.2, -0.12), 2.0]]
	var sets: Array[Dictionary] = [DiceSet.player_default(0), DiceSet.player_default(1), DiceSet.player_default(2)]
	var k := 0
	for d: Array in on_map:
		var p: Vector2 = d[2]
		var at := g * Vector3(p.x, 0, p.y)
		place_die(String(d[0]), sets[k % sets.size()], int(d[1]), Vector3(at.x, surface, at.z), float(d[3]))
		k += 1


## A wooden meeple (the classic board-game figure), painted, about 2.2 cm tall.
func _meeple(color: Color) -> MeshInstance3D:
	var outline := PackedVector2Array([Vector2(-0.011, 0.0), Vector2(-0.004, 0.0), Vector2(0.0, 0.006), Vector2(0.004, 0.0), Vector2(0.011, 0.0),
		Vector2(0.007, 0.009), Vector2(0.011, 0.013), Vector2(0.01, 0.0155), Vector2(0.004, 0.0145), Vector2(0.0045, 0.018),
		Vector2(0.0, 0.0225), Vector2(-0.0045, 0.018), Vector2(-0.004, 0.0145), Vector2(-0.01, 0.0155), Vector2(-0.011, 0.013), Vector2(-0.007, 0.009)])
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := 0.004
	var tris := Geometry2D.triangulate_polygon(outline)
	for z: float in [half, -half]:
		for t in range(0, tris.size(), 3):
			var idx := [tris[t], tris[t + 1], tris[t + 2]] if z < 0.0 else [tris[t], tris[t + 2], tris[t + 1]]
			for i: int in idx:
				st.set_normal(Vector3(0, 0, signf(z)))
				st.add_vertex(Vector3(outline[i].x, outline[i].y, z))
	for i in range(outline.size()):
		var a := outline[i]
		var b := outline[(i + 1) % outline.size()]
		var n := Vector3(b.y - a.y, -(b.x - a.x), 0).normalized()
		var quad := [Vector3(a.x, a.y, half), Vector3(b.x, b.y, half), Vector3(b.x, b.y, -half), Vector3(a.x, a.y, -half)]
		for k: int in [0, 1, 2, 0, 2, 3]:
			st.set_normal(n)
			st.add_vertex(quad[k])
	st.index()
	var mi := MeshInstance3D.new()
	mi.name = "Meeple"
	mi.mesh = st.commit()
	var paint := kit.plain(color, 0.62, 0.0, {"noise": 0.3, "noise_strength": 0.15, "noise_scale": 60.0}).duplicate() as StandardMaterial3D
	paint.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = paint
	mi.layers = CabinScene.TABLE_LAYER
	mi.set_meta(&"keep_layers", true)
	return mi


## A die resting on a surface (units come from metres here), showing `value`.
func place_die(kind: String, dice_set: Dictionary, value: int, at_m: Vector3, yaw: float) -> DieVisual:
	var v := DieVisual.new()
	v.setup(kind, dice_set, float(tray.tunables.get("mm_to_world", 0.024)))
	dice_root.add_child(v)
	var up_dir: Vector3 = v.table[0]["dir"]
	v.set_symmetry(DieGeometry.symmetry_to(v.table, value, up_dir))
	var b := Basis(Vector3.UP, yaw) * Basis(Quaternion(up_dir, Vector3.UP))
	var p := at_m * CabinScene.UNIT
	v.transform = Transform3D(b, Vector3(p.x, p.y - v.lowest_offset(b) + 0.002, p.z))
	CabinKit.mark_prop(v)
	return v


## Each friend's place: a character sheet, a pencil, their dice and a cup of coffee.
func _places() -> void:
	# [sheet centre (x, z), sheet turn, mug (x, z), dice (x, z), seat index for dice colours]
	var places: Array[Array] = [
		[Vector2(-0.12, -0.02), 8.0, Vector2(0.17, -0.08), Vector2(-0.33, -0.1), 3],
		[Vector2(-0.16, -1.2), 172.0, Vector2(-0.48, -1.14), Vector2(0.06, -1.25), 1],
	]
	var pencils: Array[String] = ["stationery_supplies_pencil_used", "stationery_supplies_pencil_new_b"]
	var i := 0
	for p: Array in places:
		var at: Vector2 = p[0]
		_sheet(Vector3(at.x, TOP_Y, at.y), float(p[1]))
		_pencil(pencils[i], Vector3(at.x + 0.12, TOP_Y + 0.0012, at.y + 0.02), float(p[1]) + 70.0)
		var mug := CabinTable.make_mug(scene, kit, i % 3, 0.72 + 0.15 * i)
		var mat: Vector2 = p[2]
		mug.position = Vector3(mat.x, TOP_Y, mat.y)
		mug.rotation.y = _rng.randf_range(0.0, TAU)
		root.add_child(mug)
		CabinKit.rest_on(mug, scene.room, TOP_Y)
		CabinKit.mark_prop(mug)
		var dat: Vector2 = p[3]
		var dset := DiceSet.player_default(int(p[4]))
		# Each friend's own leather dice tray, their dice in it.
		var floor_y := _dice_tray(Vector3(dat.x + 0.025, TOP_Y, dat.y + 0.015), float(p[1]))
		place_die("d20", dset, _rng.randi_range(8, 19), Vector3(dat.x, floor_y, dat.y), _rng.randf() * TAU)
		place_die("d6", dset, _rng.randi_range(1, 6), Vector3(dat.x + 0.05, floor_y, dat.y + 0.03), _rng.randf() * TAU)
		i += 1
	# The player's dice, resting in the box after a roll.
	var mine := DiceSet.player_default(0)
	var felt := BOARD_AT
	place_die("d20", mine, 17, felt + Vector3(-0.07, 0.0, 0.05), 0.5)
	place_die("d10", mine, 8, felt + Vector3(0.04, 0.0, 0.0), 2.1)
	place_die("d6", mine, 5, felt + Vector3(-0.01, 0.0, 0.1), 1.0)
	# The player's own cup, by the dice box.
	var own := CabinTable.make_mug(scene, kit, 2, 0.85)
	own.position = Vector3(1.38, TOP_Y, 0.06)
	own.rotation.y = 2.2
	root.add_child(own)
	CabinKit.rest_on(own, scene.room, TOP_Y)
	CabinKit.mark_prop(own)


## A small rolling tray (leather walls, felt floor) on the table at `at`, turned `turn_deg`. Returns its floor's height.
func _dice_tray(at: Vector3, turn_deg: float) -> float:
	var t := Node3D.new()
	t.name = "DiceTrayPersonal"
	t.position = at
	t.rotation.y = deg_to_rad(turn_deg + _rng.randf_range(-8.0, 8.0))
	root.add_child(t, true)   # readable names (DiceTrayPersonal2...)
	var leather := kit.pbr("brown_leather", {"triplanar": true, "tile": 0.3, "tint": Color(0.6, 0.38, 0.26), "fallback": Color(0.22, 0.12, 0.07)})
	var felt := kit.plain(Color(0.08, 0.2, 0.14), 1.0, 0.0, {"noise": 8.0, "noise_strength": 0.3, "noise_scale": 30.0})
	var size := Vector2(0.21, 0.15)
	var base := 0.006
	var wall := 0.012
	var h := 0.028
	kit.box(t, Vector3(size.x, base, size.y), Vector3(0, base * 0.5, 0), leather, "Base")
	kit.box(t, Vector3(size.x - wall * 2.0, 0.002, size.y - wall * 2.0), Vector3(0, base + 0.001, 0), felt, "Felt")
	for sz: float in [-1.0, 1.0]:
		kit.box(t, Vector3(size.x, h, wall), Vector3(0, h * 0.5, sz * (size.y - wall) * 0.5), leather, "Wall")
	for sx: float in [-1.0, 1.0]:
		kit.box(t, Vector3(wall, h, size.y - wall * 2.0), Vector3(sx * (size.x - wall) * 0.5, h * 0.5, 0), leather, "Wall")
	CabinKit.mark_prop(t)
	return TOP_Y + base + 0.002


## A painted miniature (metres, base on the origin, about 3 cm tall): a round base, a cloaked figure, a head.
func _mini(paint: Color, big: float) -> Node3D:
	var m := Node3D.new()
	m.name = "Mini"
	var base_mat := kit.plain(Color(0.06, 0.06, 0.07), 0.5)
	var coat := kit.plain(paint, 0.55, 0.0, {"noise": 0.8, "noise_strength": 0.2, "noise_scale": 80.0})
	var skin := kit.plain(Color(0.78, 0.6, 0.48), 0.6)
	var r := 0.0125 * big
	kit.place(m, kit.lathe(PackedVector2Array([Vector2(0.0, 0.0), Vector2(r, 0.0), Vector2(r, 0.003 * big), Vector2(0.0, 0.003 * big)]), 24, false), Vector3.ZERO, base_mat, "Base")
	var body := PackedVector2Array([Vector2(0.0, 0.003), Vector2(0.008, 0.003), Vector2(0.0072, 0.012), Vector2(0.0056, 0.02),
		Vector2(0.0062, 0.023), Vector2(0.0035, 0.025), Vector2(0.0, 0.025)])
	for k in range(body.size()):
		body[k] = body[k] * big
	kit.place(m, kit.lathe(body, 16), Vector3.ZERO, coat, "Body")
	var head := SphereMesh.new()
	head.radius = 0.0034 * big
	head.height = 0.0068 * big
	kit.place(m, head, Vector3(0, 0.0283 * big, 0), skin, "Head")
	for g: Node in m.get_children():
		var gi := g as GeometryInstance3D
		if gi != null:
			gi.layers = CabinScene.TABLE_LAYER
			gi.set_meta(&"keep_layers", true)
	return m


## A character sheet (the dice board's parchment look) lying flat.
func _sheet(at: Vector3, turn_deg: float) -> void:
	var m := ShaderMaterial.new()
	m.shader = PARCHMENT_SHADER
	m.set_shader_parameter(&"sheet_size", Vector2(2.1, 2.8))
	var pm := PlaneMesh.new()
	pm.size = Vector2(0.21, 0.28)
	var sheet := kit.place(root, pm, at + Vector3(0, 0.0008, 0), m, "Sheet")
	sheet.rotation.y = deg_to_rad(turn_deg)
	sheet.layers = CabinScene.TABLE_LAYER
	sheet.set_meta(&"keep_layers", true)
	CabinKit.not_solid(sheet)


func _pencil(part: String, at: Vector3, turn_deg: float) -> void:
	var supplies := kit.model("stationery_supplies")
	if supplies == null:
		return
	var piece := supplies.get_node_or_null(NodePath(part)) as Node3D
	if piece == null:
		supplies.free()
		return
	supplies.remove_child(piece)
	piece.owner = null
	supplies.free()
	piece.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(turn_deg)), at)
	root.add_child(piece)
	CabinKit.rest_on(piece, scene.room, TOP_Y + 0.0012)
	CabinKit.mark_prop(piece)


## The DM's end: a screen standing toward the players, the notebook, spectacles and the DM's dice.
func _dm_corner() -> void:
	var screen := Node3D.new()
	screen.name = "DMScreen"
	screen.position = Vector3(-0.57, TOP_Y, -0.62)
	root.add_child(screen)
	var board := kit.plain(Color(0.28, 0.06, 0.05), 0.55, 0.0, {"noise": 0.3, "noise_strength": 0.2, "noise_scale": 40.0})
	var gold := kit.plain(Color(0.75, 0.55, 0.22), 0.35, 0.9)
	var w := 0.26
	var h := 0.22
	var angles: Array[float] = [-32.0, 0.0, 32.0]
	for k in range(3):
		var panel := Node3D.new()
		var a := deg_to_rad(angles[k])
		var off := float(k - 1) * w * 0.98
		panel.position = Vector3(-absf(sin(a)) * w * 0.5, 0.0, off * cos(a) * 1.0)
		panel.rotation.y = a
		screen.add_child(panel)
		kit.box(panel, Vector3(0.006, h, w), Vector3(0, h * 0.5, 0), board, "Panel")
		kit.box(panel, Vector3(0.0065, 0.012, w * 0.9), Vector3(0.0003, h - 0.02, 0), gold, "Trim")
	CabinKit.mark_prop(screen)
	kit.prop(root, scene.room, "binder_notebook", Vector3(-0.78, 0.0, -0.42), 95.0, TOP_Y)
	kit.prop(root, scene.room, "round_spectacles", Vector3(-0.8, 0.0, -0.86), 60.0, TOP_Y)
	kit.prop(root, scene.room, "pocket_watch", Vector3(-0.7, 0.0, -0.98), 0.0, TOP_Y)
	var dm := DiceSet.dm_default()
	place_die("d20", dm, 20, Vector3(-0.73, TOP_Y, -0.72), 0.6)
	place_die("d12", dm, 11, Vector3(-0.78, TOP_Y, -0.62), 1.7)
	var mug := CabinTable.make_mug(scene, kit, 1, 0.6)
	mug.position = Vector3(-0.8, TOP_Y, -0.2)
	root.add_child(mug)
	CabinKit.rest_on(mug, scene.room, TOP_Y)
	CabinKit.mark_prop(mug)


## Chairs pulled out at each seat, at easy angles, as if everyone just stood up for more coffee.
func _chairs() -> void:
	# [x, z, facing yaw (degrees, 0 = toward -z), pull-out (metres)]
	# (The player's own seat, at the dice box, has no chair: the camera sits there.)
	# (Nor the near side's: its friend is up making coffee, and the room view looks across the open side.)
	var seats: Array[Array] = [[-0.15, -1.5, 176.0, 0.28], [0.95, -1.5, 190.0, 0.4],
		[-1.0, -0.6, -90.0, 0.3]]
	for s: Array in seats:
		var yaw := float(s[2])
		var back := Vector3(sin(deg_to_rad(yaw)), 0, cos(deg_to_rad(yaw))) * float(s[3])
		var at := Vector3(float(s[0]), 0.0, float(s[1])) + back
		var chair := kit.prop(scene.room, scene.room, "painted_wooden_chair_02", at, yaw + CabinScene.CHAIR_YAW + _rng.randf_range(-6.0, 6.0), 0.0)
		if chair != null:
			chair.name = "Chair"


## A lantern hanging from the tie beam over the table: the lamp the table light seems to come from.
func _lamp() -> void:
	var beam_z: float = CabinRoom.TIE_BEAMS[1]
	var at := Vector3(0.55, 0.0, beam_z)
	var lantern := kit.model("Lantern_01")
	if lantern == null:
		return
	lantern.scale = Vector3.ONE * 1.25
	lantern.position = at
	scene.room.add_child(lantern)
	var box := CabinKit.solid_aabb(lantern, scene.room)
	var top_y := 1.88
	lantern.position.y += top_y - box.end.y
	var chain_top := CabinRoom.TIE_Y - 0.1
	var chain := kit.cylinder(scene.room, 0.004, chain_top - top_y + 0.01, Vector3(at.x, (chain_top + top_y) * 0.5, at.z), kit.plain(Color(0.08, 0.07, 0.06), 0.5, 0.9), 6)
	chain.name = "Chain"
	CabinKit.mark_prop(lantern, "hang")
	var glow := box.get_center() + Vector3(0, top_y - box.end.y, 0)
	var fm := ShaderMaterial.new()
	fm.shader = BOARD_FLAME
	fm.set_shader_parameter(&"energy", 4.0)
	fm.set_shader_parameter(&"flicker_seed", 3.3)
	scene.add_motion(fm)
	var q := QuadMesh.new()
	q.size = Vector2(0.018, 0.04) * CabinScene.UNIT
	var flame := MeshInstance3D.new()
	flame.mesh = q
	flame.material_override = fm
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flame.position = (glow - Vector3(0, 0.03, 0)) * CabinScene.UNIT
	CabinKit.not_solid(flame)
	scene.fx.add_child(flame)
	var l := OmniLight3D.new()
	l.name = "HangingLantern"
	l.light_color = Color(1.0, 0.66, 0.34)
	l.light_energy = 3.0
	l.omni_range = 3.2 * CabinScene.UNIT
	l.omni_attenuation = 1.1
	l.shadow_enabled = false
	l.set_meta(&"no_haze", true)
	l.position = glow * CabinScene.UNIT
	scene.fx.add_child(l)
	scene.add_flicker(l, 0.06, 0.9)


## The dice screen's lights, aimed as there, lighting only the table (its top, the board, the dice and what is on
## them), plus local reflections captured once.
func _lights() -> void:
	var L := scene.board_lighting
	var holder := Node3D.new()
	holder.name = "TableLights"
	holder.position = BOARD_AT * CabinScene.UNIT
	scene.add_child(holder)
	key_light = _directional("KeyLight", L.get("key", {}))
	key_light.shadow_enabled = true
	var k: Dictionary = L.get("key", {})
	key_light.shadow_bias = float(k.get("shadow_bias", 0.03))
	key_light.shadow_normal_bias = float(k.get("shadow_normal_bias", 1.2))
	key_light.shadow_opacity = float(k.get("shadow_opacity", 0.9))
	key_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	key_light.directional_shadow_max_distance = 70.0
	key_light.light_cull_mask = 1 | CabinScene.TABLE_LAYER
	if "shadow_caster_mask" in key_light:
		key_light.set("shadow_caster_mask", 1 | CabinScene.TABLE_LAYER)   # the roof must not shade the table lamp
	holder.add_child(key_light)
	fill_light = _directional("FillLight", L.get("fill", {}))
	fill_light.light_cull_mask = 1 | CabinScene.TABLE_LAYER
	holder.add_child(fill_light)
	rim_light = _directional("RimLight", L.get("rim", {}))
	rim_light.light_cull_mask = 1   # dice and the tray only, as on the dice screen
	holder.add_child(rim_light)
	var s: Dictionary = L.get("lamp", {})
	lamp = SpotLight3D.new()
	lamp.name = "Lamp"
	lamp.light_color = CabinScene._col(s.get("color"), Color(1.0, 0.76, 0.5))
	lamp.light_energy = float(s.get("energy", 7.0))
	lamp.spot_range = float(s.get("range", 15.0))
	lamp.spot_angle = float(s.get("angle", 36.0))
	lamp.spot_angle_attenuation = float(s.get("attenuation", 2.4))
	lamp.shadow_enabled = false
	lamp.light_cull_mask = 1 | CabinScene.TABLE_LAYER
	lamp.set_meta(&"no_haze", true)
	var lp: Array = s.get("position", [-1.6, 8.0, 0.8])
	var aim: Array = s.get("aim", [0.3, 0.0, 0.1])
	lamp.position = Vector3(float(lp[0]), float(lp[1]), float(lp[2]))
	holder.add_child(lamp)
	lamp.look_at_from_position(lamp.position, Vector3(float(aim[0]), float(aim[1]), float(aim[2])), Vector3.FORWARD)
	var t := tier_settings()
	key_light.shadow_blur = float(t.get("key_shadow_blur", 1.0))
	key_light.light_angular_distance = float(t.get("key_angular", 0.0))
	lamp.light_volumetric_fog_energy = float(s.get("volumetric_fog_energy", 1.6)) if bool(t.get("haze", false)) else 0.0
	if scene.tier() != "low":
		probe = ReflectionProbe.new()
		probe.name = "TableReflections"
		probe.update_mode = ReflectionProbe.UPDATE_ONCE
		probe.box_projection = true
		probe.size = Vector3(3.6, 2.2, 2.8) * CabinScene.UNIT
		probe.position = Vector3(CENTRE.x, 1.1, CENTRE.y) * CabinScene.UNIT
		probe.origin_offset = Vector3(0.3, 0.0, 0.4) * CabinScene.UNIT
		probe.max_distance = 12.0 * CabinScene.UNIT
		probe.ambient_mode = ReflectionProbe.AMBIENT_DISABLED
		probe.cull_mask = CabinScene.ROOM_LAYER | CabinScene.TABLE_LAYER
		scene.add_child(probe)


func _directional(node_name: String, d: Dictionary) -> DirectionalLight3D:
	var l := DirectionalLight3D.new()
	l.name = node_name
	l.light_color = CabinScene._col(d.get("color"), Color.WHITE)
	l.light_energy = float(d.get("energy", 1.0))
	l.light_specular = float(d.get("specular", 0.5))
	l.rotation = Vector3(deg_to_rad(float(d.get("pitch", -45.0))), deg_to_rad(float(d.get("yaw", 0.0))), 0.0)
	l.shadow_enabled = false
	l.set_meta(&"gfx_ignore", true)
	return l


## The dice board's settings for the scene's tier (depth of field, haze, shadow softness).
func tier_settings() -> Dictionary:
	if tray == null or tray.board == null:
		return {}
	return tray.board.tier_settings()


## The close-up: from the player's seat, over the dice box toward the board game and the candles.
func closeup_pose() -> Transform3D:
	var o := BOARD_AT * CabinScene.UNIT
	var eye := o + CabinScene.CLOSEUP_EYE
	var look := o + CabinScene.CLOSEUP_LOOK
	return Transform3D(Basis.looking_at(look - eye, Vector3.UP), eye)


## Focus for the close-up: the far side of the dice box (as the dice screen does), a little past it.
func focus_distance(from: Vector3) -> float:
	var far_edge := BOARD_AT * CabinScene.UNIT + Vector3(-2.0, 0.3, -tray.tray_size().y * 0.5 - 0.4)
	return from.distance_to(far_edge) + 0.3


# ------------------------------------------------------------------------------------------------ cups of coffee

## A cup of coffee (metres, its base at y = 0): `style` 0 white enamel with a blue rim, 1 brown stoneware,
## 2 green glaze; `milk` 0 black .. 1 latte. Creamy liquid (cabin_coffee.gdshader) and faint steam.
static func make_mug(owner_scene: CabinScene, k: CabinKit, style: int, milk: float) -> Node3D:
	var mug := Node3D.new()
	mug.name = "Mug"
	var r_out := 0.042
	var r_in := 0.0385
	var h := 0.092
	var profile := PackedVector2Array([Vector2(0.0, 0.0), Vector2(r_out - 0.006, 0.0), Vector2(r_out - 0.002, 0.002), Vector2(r_out, 0.008),
		Vector2(r_out, h - 0.004), Vector2(r_out + 0.0012, h - 0.0015), Vector2(r_out - 0.0005, h), Vector2(r_in + 0.0005, h - 0.0005),
		Vector2(r_in, h - 0.004), Vector2(r_in, 0.01), Vector2(r_in - 0.004, 0.006), Vector2(0.0, 0.006)])
	var colors: Array[Color] = [Color(0.86, 0.84, 0.78), Color(0.33, 0.2, 0.12), Color(0.17, 0.27, 0.2)]
	var glaze := k.plain(colors[clampi(style, 0, 2)], 0.2 if style == 0 else 0.3, 0.0, {"clearcoat": 0.8, "clearcoat_roughness": 0.15, "noise": 0.4, "noise_strength": 0.08, "noise_scale": 40.0})
	var body := MeshInstance3D.new()
	body.name = "Cup"
	body.mesh = k.lathe(profile, 40)
	body.material_override = glaze
	mug.add_child(body)
	if style == 0:
		var rim := TorusMesh.new()
		rim.inner_radius = r_in + 0.0004
		rim.outer_radius = r_out + 0.0014
		rim.rings = 40
		rim.ring_segments = 8
		var band := MeshInstance3D.new()
		band.mesh = rim
		band.material_override = k.plain(Color(0.08, 0.14, 0.32), 0.22, 0.0, {"clearcoat": 0.7})
		band.position.y = h - 0.0016
		band.scale = Vector3(1.0, 0.9, 1.0)
		mug.add_child(band)
		# Enamel chipped off the rim: the black iron shows.
		var dot := SphereMesh.new()
		dot.radius = 0.0032
		dot.height = 0.0045
		dot.radial_segments = 10
		dot.rings = 5
		var chip := MeshInstance3D.new()
		chip.name = "Chip"
		chip.mesh = dot
		chip.material_override = k.plain(Color(0.03, 0.03, 0.035), 0.45, 0.6)
		var a := 0.9
		var at := Vector3(cos(a) * (r_out + 0.0004), h - 0.002, sin(a) * (r_out + 0.0004))
		chip.transform = Transform3D(Basis.looking_at(Vector3(cos(a), 0.0, sin(a)), Vector3.UP) * Basis.from_scale(Vector3(1.0, 1.0, 0.4)), at)
		CabinKit.not_solid(chip)
		mug.add_child(chip)
	var handle := PackedVector3Array()
	var radii := PackedFloat32Array()
	for i in range(11):
		var a := PI * float(i) / 10.0
		handle.append(Vector3(r_out - 0.002 + sin(a) * 0.022, 0.05 + cos(a) * 0.024, 0.0))
		radii.append(0.0055)
	var grip := MeshInstance3D.new()
	grip.name = "Handle"
	grip.mesh = k.tube(handle, radii, 10)
	grip.material_override = glaze
	mug.add_child(grip)
	# The coffee, its surface three quarters up.
	var disc := CabinTable._disc(r_in - 0.0004, 24, 48)
	var coffee := ShaderMaterial.new()
	coffee.shader = COFFEE_SHADER
	coffee.set_shader_parameter(&"radius", r_in - 0.0004)
	coffee.set_shader_parameter(&"milk", milk)
	coffee.set_shader_parameter(&"seed", randf() * 10.0)
	owner_scene.add_motion(coffee)
	var liquid := MeshInstance3D.new()
	liquid.name = "Coffee"
	liquid.mesh = disc
	liquid.material_override = coffee
	liquid.position.y = h * 0.78
	CabinKit.not_solid(liquid)
	mug.add_child(liquid)
	var steam := ShaderMaterial.new()
	steam.shader = STEAM_SHADER
	steam.set_shader_parameter(&"seed", randf() * 10.0)
	steam.set_shader_parameter(&"strength", 0.16)
	owner_scene.add_motion(steam)
	var wisp := QuadMesh.new()
	wisp.size = Vector2(0.08, 0.16)
	var vapour := MeshInstance3D.new()
	vapour.name = "Steam"
	vapour.mesh = wisp
	vapour.material_override = steam
	vapour.position.y = h + 0.075
	vapour.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	CabinKit.not_solid(vapour)
	mug.add_child(vapour)
	return mug


## A flat disc of radius r facing up, with rings and segments for the wobble, UVs and tangents.
static func _disc(r: float, rings: int, segments: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for ring in range(rings):
		var r0 := r * float(ring) / rings
		var r1 := r * float(ring + 1) / rings
		for s in range(segments):
			var a0 := TAU * float(s) / segments
			var a1 := TAU * float(s + 1) / segments
			var quad := [Vector3(cos(a0) * r0, 0, sin(a0) * r0), Vector3(cos(a0) * r1, 0, sin(a0) * r1), Vector3(cos(a1) * r1, 0, sin(a1) * r1), Vector3(cos(a1) * r0, 0, sin(a1) * r0)]
			for k: int in [0, 1, 2, 0, 2, 3]:
				var v: Vector3 = quad[k]
				st.set_normal(Vector3.UP)
				st.set_uv(Vector2(v.x / r * 0.5 + 0.5, v.z / r * 0.5 + 0.5))
				st.add_vertex(v)
	st.generate_tangents()
	return st.commit()
