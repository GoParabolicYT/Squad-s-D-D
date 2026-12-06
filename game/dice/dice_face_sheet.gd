extends Node
## Number audit contact sheets: every face of every die (d4, d6, d8, d10, d%, d12, d20) of every dice set,
## each face turned straight to the camera, one sheet per set, plus one sheet of every set's d20 seen at the
## tray camera's angle. For checking that numbers sit cleanly on their faces and read clearly.
##
##   Godot --path <repo> res://game/dice/dice_face_sheet.tscn -- --render <absolute folder> [--only <set id>]

const KINDS: Array[String] = ["d4", "d6", "d8", "d10", "d100", "d12", "d20"]
const CELL := 1.0          # world units per sheet cell
const CELL_PX := 128
const COLS := 20

var viewport: SubViewport
var root3d: Node3D
var camera: Camera3D


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var r := args.find("--render")
	var folder := args[r + 1] if r >= 0 and r + 1 < args.size() else OS.get_user_data_dir().path_join("face_sheets")
	var o := args.find("--only")
	var only := args[o + 1] if o >= 0 and o + 1 < args.size() else ""
	_build_world()
	_run(folder, only)


func _build_world() -> void:
	viewport = SubViewport.new()
	viewport.size = Vector2i(COLS * CELL_PX, KINDS.size() * CELL_PX)
	viewport.own_world_3d = true
	viewport.msaa_3d = Viewport.MSAA_8X
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.36, 0.37, 0.4)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.75, 0.8)
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.reflected_light_source = Environment.REFLECTION_SOURCE_BG
	var we := WorldEnvironment.new()
	we.environment = env
	viewport.add_child(we)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-58, -32, 0)
	key.light_energy = 1.3
	key.shadow_enabled = false
	viewport.add_child(key)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-40, 150, 0)
	fill.light_energy = 0.35
	fill.light_color = Color(0.7, 0.8, 1.0)
	viewport.add_child(fill)
	root3d = Node3D.new()
	viewport.add_child(root3d)
	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = KINDS.size() * CELL
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.position = Vector3(COLS * CELL * 0.5, 10.0, KINDS.size() * CELL * 0.5)
	camera.rotation_degrees = Vector3(-90, 0, 0)
	camera.current = true
	viewport.add_child(camera)


func _run(folder: String, only: String) -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	await _frames(5)
	var ids := DiceSet.preset_ids()
	var n := 0
	for id: String in ids:
		if not only.is_empty() and not only.split(",").has(id):
			continue
		var dice_set := DiceSet.preset(id)
		_lay_out(dice_set)
		await _frames(6)
		n += 1
		var file := "%02d_%s.png" % [n, id.replace("pack:", "pack_").replace("/", "_")]
		viewport.get_texture().get_image().save_png(folder.path_join(file))
		print("face_sheet: ", file)
	get_tree().quit()


## One row per die kind, one column per face, each face turned up to the camera (numbers upright when the
## face table knows which way is up).
func _lay_out(dice_set: Dictionary) -> void:
	for c: Node in root3d.get_children():
		root3d.remove_child(c)
		c.queue_free()
	var mm := float((JsonUtil.read_file(DiceTray.PHYSICS_PATH).value_or({}) as Dictionary).get("mm_to_world", 0.024))
	var glows := String(dice_set.get("model", "")) == DicePackLibrary.DM_DEFAULT_SET
	for row in range(KINDS.size()):
		var kind := KINDS[row]
		var probe := DieVisual.new()
		probe.setup(kind, dice_set, mm, glows)
		var table := probe.table.duplicate()
		var vertex_read := kind == "d4" and not probe.is_model
		probe.free()
		for col in range(mini(table.size(), COLS)):
			var e: Dictionary = table[col]
			var v := DieVisual.new()
			v.setup(kind, dice_set, mm, glows)
			root3d.add_child(v)
			var dir: Vector3 = e["dir"]
			if vertex_read:
				dir = -dir  # a d4 read at its top point: show the face opposite that point instead
			var b := Basis(Quaternion(dir.normalized(), Vector3.UP))
			v.transform = Transform3D(b, Vector3((col + 0.5) * CELL, 0.0, (row + 0.5) * CELL))
			var fit := 0.42 / maxf(v.radius_world, 0.01)
			v.scale = Vector3.ONE * fit


func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().process_frame
