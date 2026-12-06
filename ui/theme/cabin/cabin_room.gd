class_name CabinRoom
extends RefCounted
## The cabin's shell (ui/theme/cabin/cabin_scene.gd), in metres: a plank floor, walls of round logs with pale chinking
## between them, gable ends, a pitched plank ceiling on rafters with log tie beams and a ridge pole, and the great
## window in the back wall (three panes, frosted at the corners) with its sill, jambs and mullions.

const W := 3.2        # half the room's width (x)
const D := 2.8        # half its depth (z)
const EAVE := 2.4
const RIDGE := 4.0
const LOG_R := 0.14
const LOG_STEP := 0.285
## The window: centre x, width, sill and head heights, and the two side panes' width.
const WIN_X := 0.55
const WIN_W := 2.7
const WIN_SILL := 0.82
const WIN_HEAD := 2.27
const WIN_SIDE := 0.5
const MULLION := 0.075
## Beams the hanging lamp and others hang from (z of each tie beam).
const TIE_BEAMS: Array[float] = [-1.85, -0.2, 1.55]
const TIE_Y := 2.32
const GLASS_SHADER := preload("res://ui/theme/cabin/shaders/cabin_glass.gdshader")

var scene: CabinScene
var kit: CabinKit
var root: Node3D
var _logs: Material
var _beams: Material
var _seed := 1


func _init(owner_scene: CabinScene) -> void:
	scene = owner_scene
	kit = owner_scene.kit


## How far the logs' crowns stand into the room from each wall plane: the surface things hang on.
static func wall_inset() -> float:
	return LOG_R * 0.4


## The window's opening (x0, x1) on the back wall.
static func window_span() -> Vector2:
	return Vector2(WIN_X - WIN_W * 0.5, WIN_X + WIN_W * 0.5)


## Where the window's middle is (metres).
static func window_centre() -> Vector3:
	return Vector3(WIN_X, (WIN_SILL + WIN_HEAD) * 0.5, -D)


func build() -> void:
	root = Node3D.new()
	root.name = "Shell"
	scene.room.add_child(root)
	_logs = kit.pbr("rough_wood", {"uv": Vector2(LOG_R * TAU / 0.5, LOG_R * TAU / 0.5), "tint": Color(0.78, 0.6, 0.45), "fallback": Color(0.32, 0.22, 0.14)})
	_beams = kit.pbr("rough_wood", {"triplanar": true, "tile": 0.5, "tint": Color(0.5, 0.38, 0.3), "fallback": Color(0.2, 0.14, 0.1)})
	_floor()
	_walls()
	_roof()
	_window()


func _floor() -> void:
	var m := kit.pbr("dark_wooden_planks", {"triplanar": true, "tile": 2.0, "tint": Color(0.92, 0.82, 0.74), "fallback": Color(0.2, 0.14, 0.1)})
	kit.box(root, Vector3(W * 2.0 + 0.6, 0.12, D * 2.0 + 0.6), Vector3(0, -0.06, 0), m, "Floor")


## A course of logs along an axis, split where it crosses an opening. `along` 0 = x, 1 = z.
func _course(along: int, fixed: float, y: float, from: float, to: float, cuts: Array[Vector2]) -> void:
	var spans: Array[Vector2] = [Vector2(from, to)]
	for c: Vector2 in cuts:
		var next: Array[Vector2] = []
		for s: Vector2 in spans:
			if c.y <= s.x or c.x >= s.y:
				next.append(s)
				continue
			if c.x > s.x:
				next.append(Vector2(s.x, c.x))
			if c.y < s.y:
				next.append(Vector2(c.y, s.y))
		spans = next
	for s: Vector2 in spans:
		var length := s.y - s.x
		if length < 0.05:
			continue
		_seed += 1
		var mesh := kit.log_mesh(length, LOG_R, _seed, 18, maxi(2, int(length * 3.0)))
		var mid := (s.x + s.y) * 0.5
		var mi := kit.place(root, mesh, Vector3.ZERO, _log_material(length))
		if along == 0:
			mi.position = Vector3(mid, y, fixed)
		else:
			mi.position = Vector3(fixed, y, mid)
			mi.rotation.y = PI * 0.5


## The logs' wood: the grain runs along each log (one repeat of the 0.5 m texture per half metre).
func _log_material(_length: float) -> Material:
	return _logs


func _walls() -> void:
	var off := LOG_R * 0.6   # log centres stand this far outside each wall plane
	var chink := kit.plain(Color(0.42, 0.37, 0.3), 0.95, 0.0, {"noise": 0.08, "noise_strength": 0.5, "noise_scale": 3.0})
	var span := window_span()
	var y := LOG_R * 0.9
	while y < EAVE + 0.01:
		var cuts_back: Array[Vector2] = []
		if y + LOG_R > WIN_SILL and y - LOG_R < WIN_HEAD:
			cuts_back.append(span)
		_course(0, -D - off, y, -W - 0.3, W + 0.3, cuts_back)
		_course(0, D + off, y, -W - 0.3, W + 0.3, [] as Array[Vector2])
		_course(1, -W - off, y + LOG_STEP * 0.5, -D - 0.3, D + 0.3, [] as Array[Vector2])
		_course(1, W + off, y + LOG_STEP * 0.5, -D - 0.3, D + 0.3, [] as Array[Vector2])
		y += LOG_STEP
	# Gable ends: shorter and shorter logs up to the ridge.
	y = EAVE + LOG_STEP * 0.5
	while y < RIDGE - 0.15:
		var half := W * (RIDGE - y) / (RIDGE - EAVE) + 0.15
		_course(0, -D - off, y, -half, half, [] as Array[Vector2])
		_course(0, D + off, y, -half, half, [] as Array[Vector2])
		y += LOG_STEP
	# Chinking behind the logs (it also keeps the night out: the moonlight only comes in by the window).
	var t := 0.06
	_chink_wall(Vector3(W * 2.0 + 0.6, EAVE + 0.2, t), Vector3(0, (EAVE + 0.2) * 0.5, -D - off), chink, true)
	kit.box(root, Vector3(W * 2.0 + 0.6, EAVE + 0.2, t), Vector3(0, (EAVE + 0.2) * 0.5, D + off), chink)
	kit.box(root, Vector3(t, EAVE + 0.4, D * 2.0 + 0.6), Vector3(-W - off, (EAVE + 0.4) * 0.5, 0), chink)
	kit.box(root, Vector3(t, EAVE + 0.4, D * 2.0 + 0.6), Vector3(W + off, (EAVE + 0.4) * 0.5, 0), chink)
	for z: float in [-D - off, D + off]:
		var gable := PrismMesh.new()
		gable.size = Vector3(W * 2.0 + 0.6, RIDGE - EAVE + 0.1, t)
		kit.place(root, gable, Vector3(0, EAVE + (RIDGE - EAVE + 0.1) * 0.5 - 0.05, z), chink)


## The back wall's chinking, with the window's hole left open.
func _chink_wall(size: Vector3, at: Vector3, mat: Material, back: bool) -> void:
	if not back:
		kit.box(root, size, at, mat)
		return
	var span := window_span()
	var x0 := at.x - size.x * 0.5
	var x1 := at.x + size.x * 0.5
	var top := at.y + size.y * 0.5
	kit.box(root, Vector3(span.x - x0, size.y, size.z), Vector3((x0 + span.x) * 0.5, at.y, at.z), mat)
	kit.box(root, Vector3(x1 - span.y, size.y, size.z), Vector3((span.y + x1) * 0.5, at.y, at.z), mat)
	kit.box(root, Vector3(span.y - span.x, WIN_SILL, size.z), Vector3(WIN_X, WIN_SILL * 0.5, at.z), mat)
	kit.box(root, Vector3(span.y - span.x, top - WIN_HEAD, size.z), Vector3(WIN_X, (WIN_HEAD + top) * 0.5, at.z), mat)


func _roof() -> void:
	var planks := kit.pbr("dark_planks", {"triplanar": true, "tile": 2.0, "tint": Color(0.62, 0.5, 0.42), "fallback": Color(0.14, 0.1, 0.08)})
	var slope := atan2(RIDGE - EAVE, W)
	var run := sqrt(W * W + (RIDGE - EAVE) * (RIDGE - EAVE)) + 0.5
	var thick := 0.06
	for side: float in [-1.0, 1.0]:
		var slab := kit.box(root, Vector3(run, thick, D * 2.0 + 0.8), Vector3.ZERO, planks, "Roof")
		var mid := Vector3(side * W * 0.5, (EAVE + RIDGE) * 0.5, 0)
		slab.rotation.z = -side * slope
		# Lift the slab by half its thickness along its normal, so its underside meets the rafters' tops.
		var n := Vector3(sin(side * slope), cos(slope), 0)
		slab.position = mid + n * (thick * 0.5 + 0.08)
		# Rafters down the slope.
		var z := -D + 0.25
		while z < D:
			var rafter := kit.box(root, Vector3(run - 0.4, 0.16, 0.09), mid + Vector3(0, 0, z), _beams)
			rafter.rotation.z = -side * slope
			z += 0.9
	# Tie beams across the room, the ridge pole and two purlins.
	for zb: float in TIE_BEAMS:
		_seed += 1
		var beam := kit.place(root, kit.log_mesh(W * 2.0 + 0.4, 0.11, _seed, 16, 6), Vector3(0, TIE_Y, zb), _logs, "TieBeam")
		beam.rotation.x = 0.3
	_seed += 1
	var ridge := kit.place(root, kit.log_mesh(D * 2.0 + 0.6, 0.12, _seed, 16, 8), Vector3(0, RIDGE - 0.06, 0), _logs, "Ridge")
	ridge.rotation.y = PI * 0.5
	for side: float in [-1.0, 1.0]:
		_seed += 1
		var purlin := kit.place(root, kit.log_mesh(D * 2.0 + 0.6, 0.1, _seed, 14, 8), Vector3(side * W * 0.5, (EAVE + RIDGE) * 0.5 - 0.05, 0), _logs)
		purlin.rotation.y = PI * 0.5


func _window() -> void:
	var span := window_span()
	var frame := kit.pbr("wood_table_worn", {"triplanar": true, "tile": 0.55, "tint": Color(0.85, 0.72, 0.6), "fallback": Color(0.25, 0.17, 0.11)})
	var wall_out := -D - LOG_R * 1.6
	var wall_in := -D + wall_inset()
	var depth := wall_in - wall_out
	var zc := (wall_in + wall_out) * 0.5
	var win := Node3D.new()
	win.name = "Window"
	root.add_child(win)
	# Sill (a deep board standing proud of the wall: the lantern sits on it), apron below, head above.
	var sill := kit.box(win, Vector3(WIN_W + 0.24, 0.05, depth + 0.16), Vector3(WIN_X, WIN_SILL - 0.025, zc + 0.08), frame, "Sill")
	sill.set_meta(&"support_surface", true)
	kit.box(win, Vector3(WIN_W + 0.1, 0.12, 0.035), Vector3(WIN_X, WIN_SILL - 0.11, wall_in + 0.02), frame, "Apron")
	kit.box(win, Vector3(WIN_W + 0.24, 0.12, depth + 0.04), Vector3(WIN_X, WIN_HEAD + 0.06, zc + 0.02), frame, "Head")
	for sx: float in [span.x - 0.05, span.y + 0.05]:
		kit.box(win, Vector3(0.1, WIN_HEAD - WIN_SILL, depth + 0.04), Vector3(sx, (WIN_SILL + WIN_HEAD) * 0.5, zc + 0.02), frame, "Jamb")
	# Two mullions make a wide picture pane between two narrow ones.
	var m0 := span.x + WIN_SIDE
	var m1 := span.y - WIN_SIDE
	for mx: float in [m0, m1]:
		kit.box(win, Vector3(MULLION, WIN_HEAD - WIN_SILL, 0.12), Vector3(mx, (WIN_SILL + WIN_HEAD) * 0.5, -D - 0.02), frame, "Mullion")
	# The side panes have a glazing bar across.
	for px: Vector2 in [Vector2(span.x, m0 - MULLION * 0.5), Vector2(m1 + MULLION * 0.5, span.y)]:
		kit.box(win, Vector3(px.y - px.x, 0.04, 0.05), Vector3((px.x + px.y) * 0.5, WIN_SILL + (WIN_HEAD - WIN_SILL) * 0.55, -D - 0.02), frame, "Bar")
	var panes: Array[Vector2] = [Vector2(span.x, m0 - MULLION * 0.5), Vector2(m0 + MULLION * 0.5, m1 - MULLION * 0.5), Vector2(m1 + MULLION * 0.5, span.y)]
	var i := 0
	for p: Vector2 in panes:
		var glass := ShaderMaterial.new()
		glass.shader = GLASS_SHADER
		glass.set_shader_parameter(&"seed", float(i) * 3.7 + 1.0)
		var quad := QuadMesh.new()
		quad.size = Vector2(p.y - p.x, WIN_HEAD - WIN_SILL)
		var pane := kit.place(win, quad, Vector3((p.x + p.y) * 0.5, (WIN_SILL + WIN_HEAD) * 0.5, -D - 0.03), glass, "Glass")
		pane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		CabinKit.not_solid(pane)
		i += 1
