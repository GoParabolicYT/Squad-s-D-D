class_name CabinScene
extends Node3D
## The main menu's world: a hunting cabin deep in the woods on a cold autumn night, where the friends sit down to play.
## A big window looks out on the night landscape (MenuScene3D: the arcane circle over the ridges and the castle), a
## stone fire burns in the corner, candles flicker on the game table (the dice board: game/dice, instanced as it is),
## and the menu music plays from an old radio on the wall. Built in code from Poly Haven materials and models
## (assets/hq/polyhaven/, CC0) and shaders in ui/theme/cabin/shaders/.
##
## One set camera looks across the room to the window; it breathes (a sub-centimetre drift, held by `still`) and
## never follows the pointer (a set point of view; `set_pointer` is kept for the backdrop). `glide_to_table()`
## carries it to a close-up of the table (the dice box, the candles, the board and the dice) over 1.6 s, eased in and
## out, and emits `arrived`; under Reduce motion it cuts with a short fade instead. `return_to_room()` goes back. The close-up is lit like the dice screen (game/dice/data/dice_board.json "lighting", read, never changed).
##
## Units: the dice board's (UNIT per metre), so the board instances at scale 1. The room's geometry is authored in
## metres under `room`, a node scaled by UNIT; lights, particles and sound live in `fx`, in units.
## Quality follows the Graphics autoload (or `forced_tier`): Low has no volumetric fog, no SSAO, fewer particles and
## no positional shadows except the moonlight through the window.

signal arrived
signal returned
signal loaded

const UNIT := 12.5
const ROOM_LAYER := 4
const OUTSIDE_LAYER := 8
const TABLE_LAYER := 2   # DiceBoard.SCENERY_LAYER: what the table's lamp lights
const TIERS: Array[String] = ["low", "medium", "high", "ultra"]
const GLIDE_SECONDS := 1.6
const FADE_OUT := 0.2
const FADE_IN := 0.3
const LOAD_TIMEOUT := 20.0
const FADE_SHADER := preload("res://ui/theme/cabin/shaders/cabin_fade.gdshader")
const BOARD_CONFIG := "res://game/dice/data/dice_board.json"

## The resting camera (metres): eye, and the point it looks at. The window sits right of centre, clear of the
## menu's banner on the left; the table is in the middle distance and the fire burns to the right.
const ROOM_EYE := Vector3(-2.3, 1.68, 2.25)
const ROOM_LOOK := Vector3(0.0, 1.2, -2.8)
const ROOM_FOV := 46.0
const TABLE_FOV := 38.0
## The table close-up (units, relative to the dice board's origin): eye, and the point it looks at.
const CLOSEUP_EYE := Vector3(2.0, 6.0, 8.0)
const CLOSEUP_LOOK := Vector3(-4.0, 0.0, -4.5)
## The chair model's own facing: added to a seat's yaw so the chair faces the table.
const CHAIR_YAW := 0.0
## The rocking chair model's facing offset (it sits by the fire, turned toward it).
const ROCKER_YAW := 205.0

## Breathing, in metres: a sub-centimetre drift (docs/data/cabin_spec.json: a set point of view, no free look).
const BREATHE := Vector2(0.006, 0.004)

var still := false: set = set_still
var forced_tier := ""
var hq := true
var async_load := true
var glide_seconds := GLIDE_SECONDS
var reduce_motion_override := -1   # -1: follow Settings; 0 or 1: forced (tests, demos)
## Play the cabin's sounds (the radio takes over the menu music while the cabin is shown).
var with_sound := true
## Fade in from the night's darkest colour once built (off when the backdrop fades the whole view in).
var fade_on_load := true

var camera: Camera3D
var environment: Environment
var world_env: WorldEnvironment
var attributes: CameraAttributesPractical
var room: Node3D
var fx: Node3D
var kit: CabinKit
var tray: DiceTray
var table: CabinTable
var outside: CabinOutside
var hearth: CabinHearth
var decor: CabinDecor
var life: CabinLife
var sound: CabinSound
var at_table := false
var gliding := false
var built := false
var board_lighting: Dictionary = {}

var _tier := "high"
var _time := 0.0
var _pointer := Vector2.ZERO
var _pointer_goal := Vector2.ZERO
var _room_pose := Transform3D.IDENTITY
var _table_pose := Transform3D.IDENTITY
var _glide_t := -1.0
var _glide_dir := 1
var _glide_from := Transform3D.IDENTITY
var _glide_to := Transform3D.IDENTITY
var _cut_t := -1.0
var _cut_dir := 1
var _look := 0.0   # 0 = room look, 1 = table look
var _flickers: Array[Dictionary] = []
var _motion: Array[ShaderMaterial] = []
var _particles: Array[GPUParticles3D] = []
var _tickers: Array[Callable] = []
var _fade: ShaderMaterial
var _fade_amount := 1.0
var _loading: PackedStringArray = []
var _load_wait := 0.0
var _rng := RandomNumberGenerator.new()
var _active := true
var stage_ms: Array[float] = []   # how long each build step took (the demo reports it)
var _hold_pose := false   # pose_glide: the camera stays where it was put
var _night_task := -1   # the window's night scene, built on a worker thread while the files load
var _night_made: MenuScene3D
var _dice_task := -1   # the dice's meshes and collision hulls, made once (cached by DieVisual) on a worker
var _stage := -1   # the build, one part a frame (no long stall while the menu is up)
const STAGES := 7


func _init() -> void:
	name = "CabinScene"
	process_priority = 10   # after the night scene's own camera move, which the window view overrides


func _ready() -> void:
	_rng.seed = 20261206
	_tier = current_tier()
	kit = CabinKit.new()
	kit.hq = hq
	kit.detail = 1.0 if _tier == "high" or _tier == "ultra" else 0.0
	var board_config: Dictionary = JsonUtil.read_file(BOARD_CONFIG).value_or({})
	board_lighting = board_config.get("lighting", {})
	_build_camera()
	if async_load:
		_loading = kit.library_paths(CabinScene.texture_ids(), CabinScene.model_ids())
		if ResourceLoader.exists(CabinTable.MAP_PATH):
			_loading.append(CabinTable.MAP_PATH)   # the board game's print: big, so off the main thread too
		_loading.append_array(CabinScene.library_files(board_config))   # the dice board's scanned wood and models
		# The night scene outside is built in code (about a second of work): on a worker thread, off the screen.
		_night_task = WorkerThreadPool.add_task(_make_night, false, "Cabin night view")
		# The first dice of a kind cost seconds (the pack's model, its collision hull): made on a worker too.
		_dice_task = WorkerThreadPool.add_task(CabinScene._warm_dice, false, "Cabin dice")
		for p: String in _loading:
			ResourceLoader.load_threaded_request(p, "", true)
		set_process(true)
	else:
		_build()


## The library files a config names (every "res://assets/..." path in it that exists), to load ahead.
static func library_files(config: Variant) -> PackedStringArray:
	var out := PackedStringArray()
	var stack: Array[Variant] = [config]
	while not stack.is_empty():
		var v: Variant = stack.pop_back()
		if v is Dictionary:
			stack.append_array((v as Dictionary).values())
		elif v is Array:
			stack.append_array(v as Array)
		elif v is String and String(v).begins_with("res://assets/") and ResourceLoader.exists(String(v)) and not out.has(String(v)):
			out.append(String(v))
	return out


func _make_night() -> void:
	_night_made = MenuScene3D.new()


## Makes (and drops) one die of every kind and set the table shows, so DieVisual's caches hold their meshes.
static func _warm_dice() -> void:
	var sets: Array[Dictionary] = [DiceSet.player_default(0), DiceSet.player_default(1), DiceSet.player_default(2),
		DiceSet.player_default(3), DiceSet.dm_default()]
	for s: Dictionary in sets:
		for kind: String in ["d20", "d12", "d10", "d8", "d6"]:
			var v := DieVisual.new()
			v.setup(kind, s, 0.024)
			v.free()


## The night scene for the window: the one built on the worker thread when there is one, else built now.
func take_night() -> MenuScene3D:
	if _night_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_night_task)
		_night_task = -1
	var n := _night_made
	_night_made = null
	return n if n != null else MenuScene3D.new()


## Every Poly Haven texture set the cabin uses.
static func texture_ids() -> Array[String]:
	return ["dark_wooden_planks", "rough_wood", "stacked_stone_wall", "wood_table_worn", "slate_floor", "bark_brown_02",
		"dark_planks", "brown_leather"]


## Every Poly Haven model the cabin uses.
static func model_ids() -> Array[String]:
	return ["painted_wooden_chair_02", "Rockingchair_01", "Lantern_01", "brass_candleholders", "book_encyclopedia_set_01",
		"binder_notebook", "bolt_action_rifle_7_62", "hatchet", "mantel_clock_01", "vintage_binocular", "treasure_chest",
		"stationery_supplies", "rubber_boots", "wooden_crate_01", "seadogs_compass",
		"pocket_watch", "round_spectacles", "carved_wooden_plate", "hamburger_buns", "croissant", "wooden_bowl_01",
		"food_pears_asian_01"]


func _process(delta: float) -> void:
	if not built:
		if _stage >= 0:
			var i := _stage
			_stage += 1
			var t0 := Time.get_ticks_usec()
			_build_stage(i)
			stage_ms.append((Time.get_ticks_usec() - t0) / 1000.0)
		else:
			_poll_loading(delta)
		return
	_time += delta
	_step_glide(delta)
	_step_cut(delta)
	if _glide_t < 0.0 and _cut_t < 0.0 and not _hold_pose:
		_pointer = _pointer.lerp(_pointer_goal, 1.0 - exp(-delta * 1.6))
		camera.global_transform = _with_life(_table_pose if at_table else _room_pose, 0.45 if at_table else 1.0)
	if _fade_amount > 0.0 and _cut_t < 0.0:
		_fade_amount = maxf(0.0, _fade_amount - delta / 0.6)
		_fade.set_shader_parameter(&"amount", _fade_amount)
	if outside != null:
		outside.step(delta)
	if not _moving():
		return
	for f: Dictionary in _flickers:
		var light := f["light"] as Light3D
		var s := float(f["seed"])
		var sp := float(f["speed"])
		var t := _time * sp
		var n := 0.5 * sin(t * 7.3 + s) * sin(t * 3.1 + s * 2.0) + 0.3 * sin(t * 13.0 + s * 5.0) + 0.2 * sin(t * 1.3 + s)
		light.light_energy = float(f["energy"]) * (1.0 + float(f["amount"]) * n)
		if f.has("color"):
			var c: Color = f["color"]
			light.light_color = c.lerp(Color(1.0, 0.72, 0.42), clampf(0.5 + 0.5 * n, 0.0, 1.0) * 0.25)
	for c: Callable in _tickers:
		c.call(delta)


# ------------------------------------------------------------------------------------------------ public

## Where the pointer is, -1..1 across the view (kept for callers; the view no longer follows it).
func set_pointer(at: Vector2) -> void:
	_pointer_goal = at.clamp(-Vector2.ONE, Vector2.ONE)


## The pointer's eased position (what the camera leans toward now).
func pointer() -> Vector2:
	return _pointer


## Shown or hidden: a hidden cabin draws nothing, plays nothing and gives the music back.
func set_active(value: bool) -> void:
	_active = value
	if outside != null:
		outside.set_active(value)
	if sound != null:
		sound.set_active(value and with_sound)


func is_active() -> bool:
	return _active


func set_still(value: bool) -> void:
	still = value
	for m: ShaderMaterial in _motion:
		m.set_shader_parameter(&"motion", 0.0 if value else 1.0)
	for p: GPUParticles3D in _particles:
		p.speed_scale = 0.0 if value else 1.0
	if tray != null and tray.board != null:
		tray.board.still = value
	if outside != null:
		if outside.night != null:
			outside.night.still = value
		outside.refresh()
	if value:
		for f: Dictionary in _flickers:
			(f["light"] as Light3D).light_energy = float(f["energy"])


## Carries the camera to the table (1.6-2.2 s, eased), then emits `arrived`. Under Reduce motion: a short fade.
func glide_to_table() -> void:
	_go(1)


## Back to the room view (the reverse of glide_to_table), then emits `returned`.
func return_to_room() -> void:
	_go(-1)


## Jumps straight to the room or the table pose (screenshots, tests).
func snap_to(table_view: bool) -> void:
	_hold_pose = false
	_glide_t = -1.0
	_cut_t = -1.0
	gliding = false
	at_table = table_view
	_set_look(1.0 if table_view else 0.0)
	if camera != null:
		camera.global_transform = _table_pose if table_view else _room_pose
		camera.fov = CinematicView.lens_fov(camera, TABLE_FOV if table_view else ROOM_FOV)
	if outside != null:
		outside.refresh()


## Freezes the camera part-way through the glide (0..1), for the mid-glide screenshot.
func pose_glide(k: float) -> void:
	_hold_pose = true
	_glide_t = -1.0
	gliding = false
	camera.global_transform = _glide_pose(_room_pose, _table_pose, _ease(k))
	camera.fov = CinematicView.lens_fov(camera, lerpf(ROOM_FOV, TABLE_FOV, _ease(k)))
	_set_look(smoothstep(0.35, 1.0, k))
	if outside != null:
		outside.refresh()


func current_tier() -> String:
	if TIERS.has(forced_tier):
		return forced_tier
	var gfx := get_node_or_null(^"/root/Graphics")
	if gfx != null and gfx.has_method(&"tier"):
		return String(gfx.call(&"tier"))
	return "high"


func tier() -> String:
	return _tier


func reduced_motion() -> bool:
	if reduce_motion_override >= 0:
		return reduce_motion_override == 1
	var settings := get_node_or_null(^"/root/Settings")
	if settings == null or not settings.has_method(&"get_value"):
		return false
	return bool(settings.call(&"get_value", "access/reduce_motion"))


## Metres (room space) to the cabin's units.
static func u(metres: Vector3) -> Vector3:
	return metres * UNIT


# ------------------------------------------------------------------------------------------------ for the builders

## A light whose energy (and colour) flickers like flame. `speed` 1 = a candle's quick flutter.
func add_flicker(light: Light3D, amount: float, speed: float = 1.0, warm_shift: bool = false) -> void:
	var f := {"light": light, "energy": light.light_energy, "seed": _rng.randf() * 10.0, "amount": amount, "speed": speed}
	if warm_shift:
		f["color"] = light.light_color
	_flickers.append(f)


## A material with a `motion` uniform (0 holds it still).
func add_motion(m: ShaderMaterial) -> void:
	_motion.append(m)
	m.set_shader_parameter(&"motion", 0.0 if still else 1.0)


func add_particles(p: GPUParticles3D) -> void:
	_particles.append(p)
	if not forced_tier.is_empty():
		p.set_meta(&"gfx_ignore", true)   # the forced tier decides (demos, tests)
	p.amount_ratio = particle_scale()
	p.speed_scale = 0.0 if still else 1.0


## Called every frame with delta while the scene moves.
func add_ticker(c: Callable) -> void:
	_tickers.append(c)


func particle_scale() -> float:
	return {"low": 0.3, "medium": 0.55, "high": 0.8, "ultra": 1.0}.get(_tier, 0.8) as float


# ------------------------------------------------------------------------------------------------ loading and building

func _exit_tree() -> void:
	# A worker still building the night scene must finish before this node goes (it writes to it).
	if _night_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_night_task)
		_night_task = -1
	if _dice_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_dice_task)
		_dice_task = -1
	if _night_made != null:
		_night_made.free()
		_night_made = null


func _poll_loading(delta: float) -> void:
	_load_wait += delta
	var waiting := 0
	if _night_task >= 0 and not WorkerThreadPool.is_task_completed(_night_task):
		waiting += 1
	if _dice_task >= 0:
		if WorkerThreadPool.is_task_completed(_dice_task):
			WorkerThreadPool.wait_for_task_completion(_dice_task)
			_dice_task = -1
		else:
			waiting += 1
	for p: String in _loading:
		var status := ResourceLoader.load_threaded_get_status(p)
		if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			waiting += 1
	if waiting > 0 and _load_wait < LOAD_TIMEOUT:
		return
	for p: String in _loading:
		if ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_LOADED:
			kit.keep(p, ResourceLoader.load_threaded_get(p))
	_loading.clear()
	_stage = 0


## Builds everything at once (tests, and without threaded loading).
func _build() -> void:
	for i in range(STAGES):
		_build_stage(i)


func _build_stage(i: int) -> void:
	match i:
		0:
			_build_environment()
			room = Node3D.new()
			room.name = "Room"
			room.scale = Vector3.ONE * UNIT
			add_child(room)
			fx = Node3D.new()
			fx.name = "Fx"
			add_child(fx)
			var shell := CabinRoom.new(self)
			shell.build()
		1:
			hearth = CabinHearth.new(self)
			hearth.build()
		2:
			if _dice_task >= 0:   # never two threads in the dice caches at once
				WorkerThreadPool.wait_for_task_completion(_dice_task)
				_dice_task = -1
			table = CabinTable.new(self)
			table.build()
		3:
			decor = CabinDecor.new(self)
			decor.build()
		4:
			life = CabinLife.new(self)
			life.build()
		5:
			outside = CabinOutside.new(self)
			outside.build()
		6:
			sound = CabinSound.new()
			fx.add_child(sound)
			sound.build(self)
			_finish_build()


func _finish_build() -> void:
	_stage = -1
	_set_layers(room, ROOM_LAYER)
	_room_pose = Transform3D(Basis.looking_at(ROOM_LOOK - ROOM_EYE, Vector3.UP), ROOM_EYE * UNIT)
	_table_pose = table.closeup_pose()
	_apply_tier()
	built = true
	snap_to(false)
	set_process(true)
	set_still(still or reduced_motion())
	set_active(_active)
	if not fade_on_load:
		_fade_amount = 0.0
		_fade.set_shader_parameter(&"amount", 0.0)
	loaded.emit()


## Room geometry goes on its own render layer so the table lamp (key, fill, rim) lights only the table.
func _set_layers(node: Node, layers: int) -> void:
	var g := node as GeometryInstance3D
	if g != null and not g.has_meta(&"keep_layers"):
		g.layers = layers
	for c: Node in node.get_children():
		_set_layers(c, layers)


func _build_camera() -> void:
	camera = Camera3D.new()
	camera.name = "Camera"
	camera.fov = CinematicView.lens_fov(camera, ROOM_FOV)
	camera.near = 0.03 * UNIT
	camera.far = 60.0 * UNIT
	attributes = CameraAttributesPractical.new()
	attributes.dof_blur_far_enabled = false
	attributes.dof_blur_near_enabled = false
	camera.attributes = attributes
	if not forced_tier.is_empty():
		camera.set_meta(&"gfx_ignore", true)
	add_child(camera)
	camera.current = true
	_fade = ShaderMaterial.new()
	_fade.shader = FADE_SHADER
	_fade.render_priority = 127
	_fade.set_shader_parameter(&"amount", 1.0)
	var quad := QuadMesh.new()
	var card := MeshInstance3D.new()
	card.name = "Fade"
	card.mesh = quad
	card.material_override = _fade
	card.position = Vector3(0, 0, -camera.near * 2.0)
	card.extra_cull_margin = 16384.0
	card.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	CabinKit.not_solid(card)
	camera.add_child(card)


func _build_environment() -> void:
	world_env = WorldEnvironment.new()
	world_env.name = "Environment"
	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	var e: Dictionary = board_lighting.get("environment", {})
	environment.tonemap_white = float(e.get("white", 8.0))
	if "tonemap_agx_contrast" in environment:
		environment.set("tonemap_agx_contrast", float(e.get("agx_contrast", 1.3)))
	var glow: Dictionary = e.get("glow", {})
	environment.glow_normalized = false
	environment.glow_strength = float(glow.get("strength", 1.0))
	environment.glow_hdr_threshold = float(glow.get("hdr_threshold", 1.0))
	environment.glow_hdr_luminance_cap = float(glow.get("hdr_luminance_cap", 6.0))
	environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	var levels: Array = glow.get("levels", [0.0, 1.0, 1.0, 0.7, 0.35])
	for i in range(levels.size()):
		environment.set_glow_level(i, float(levels[i]))
	environment.set_glow_level(5, 0.2)
	var ssao: Dictionary = e.get("ssao", {})
	environment.ssao_power = float(ssao.get("power", 1.6))
	environment.ssao_detail = float(ssao.get("detail", 0.7))
	environment.ssao_horizon = float(ssao.get("horizon", 0.06))
	environment.ssao_sharpness = float(ssao.get("sharpness", 0.98))
	environment.ssao_light_affect = float(ssao.get("light_affect", 0.1))
	environment.ssil_radius = 1.6 * UNIT
	environment.ssil_intensity = 1.2
	environment.sdfgi_min_cell_size = 0.1 * UNIT
	environment.sdfgi_cascades = 3
	environment.sdfgi_use_occlusion = true
	environment.sdfgi_read_sky_light = false
	environment.sdfgi_energy = 0.9
	environment.fog_enabled = true
	environment.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	environment.fog_sky_affect = 0.0
	environment.fog_aerial_perspective = 0.0
	var vol: Dictionary = e.get("volumetric_fog", {})
	environment.volumetric_fog_albedo = Color(0.85, 0.8, 0.75)
	environment.volumetric_fog_anisotropy = float(vol.get("anisotropy", 0.6))
	environment.volumetric_fog_length = 9.0 * UNIT
	environment.volumetric_fog_detail_spread = 2.0
	environment.volumetric_fog_ambient_inject = 0.0
	environment.volumetric_fog_sky_affect = 0.15
	environment.volumetric_fog_gi_inject = 0.3
	environment.volumetric_fog_temporal_reprojection_enabled = true
	var adj: Dictionary = e.get("adjustments", {})
	environment.adjustment_contrast = float(adj.get("contrast", 1.06))
	environment.adjustment_saturation = float(adj.get("saturation", 1.06))
	environment.adjustment_color_correction = _grade_lut(adj.get("lut", []))
	world_env.environment = environment
	if not forced_tier.is_empty():
		world_env.set_meta(&"gfx_ignore", true)
	add_child(world_env)


## The art-direction grade (blacks lifted to navy/violet, warm highlights), as the dice board uses.
func _grade_lut(points: Array) -> GradientTexture1D:
	var g := Gradient.new()
	if points.size() >= 2:
		var offsets := PackedFloat32Array()
		var colors := PackedColorArray()
		for p: Array in points:
			offsets.append(float(p[0]))
			var c: Array = p[1]
			colors.append(Color(float(c[0]), float(c[1]), float(c[2])))
		g.offsets = offsets
		g.colors = colors
	var tex := GradientTexture1D.new()
	tex.gradient = g
	tex.width = 256
	return tex


## The look, 0 = the room by firelight, 1 = the dice screen's locked table look; the glide blends them.
func _set_look(k: float) -> void:
	_look = clampf(k, 0.0, 1.0)
	var e: Dictionary = board_lighting.get("environment", {})
	var amb_t := _col(e.get("ambient_color"), Color(0.32, 0.36, 0.56))
	environment.ambient_light_color = Color(0.2, 0.22, 0.36).lerp(amb_t, _look)
	environment.ambient_light_energy = lerpf(0.16, float(e.get("ambient_energy", 0.38)), _look)
	environment.tonemap_exposure = lerpf(1.18, float(e.get("exposure", 1.1)), _look)
	var fog: Dictionary = e.get("fog", {})
	environment.fog_light_color = Color(0.05, 0.04, 0.06).lerp(_col(fog.get("color"), Color("100d16")), _look)
	environment.fog_density = lerpf(0.0018, float(fog.get("density", 0.018)), _look)
	var ssao: Dictionary = e.get("ssao", {})
	environment.ssao_radius = lerpf(0.3 * UNIT, float(ssao.get("radius", 0.6)), _look)
	_apply_wishes()
	if attributes != null:
		var t := table.tier_settings() if table != null else {}
		var dof := bool(t.get("dof", true)) and _look > 0.02
		var gfx := get_node_or_null(^"/root/Graphics")
		if forced_tier.is_empty() and gfx != null and gfx.has_method(&"feature"):
			dof = dof and bool(gfx.call(&"feature", "dof"))
		attributes.dof_blur_far_enabled = dof
		attributes.dof_blur_amount = float(t.get("dof_amount", 0.12)) * _look
		if table != null:
			var focus := table.focus_distance(camera.global_position) if camera.is_inside_tree() else 10.0
			attributes.dof_blur_far_distance = focus
			attributes.dof_blur_far_transition = 0.8 + focus * 0.14


## What this scene asks of the environment for its tier; Graphics then scales it (unless the tier is forced).
func _apply_wishes() -> void:
	var e: Dictionary = board_lighting.get("environment", {})
	var glow: Dictionary = e.get("glow", {})
	var low := _tier == "low"
	environment.glow_enabled = true
	environment.glow_intensity = float(glow.get("intensity", 0.75))
	environment.glow_bloom = 0.02
	environment.ssao_enabled = not low
	environment.ssao_intensity = float((e.get("ssao", {}) as Dictionary).get("intensity", 2.2))
	environment.ssil_enabled = _tier == "high" or _tier == "ultra"
	environment.sdfgi_enabled = _tier == "ultra"
	environment.ssr_enabled = false
	environment.volumetric_fog_enabled = _tier == "high" or _tier == "ultra"
	environment.volumetric_fog_density = lerpf(0.0014, 0.0035, _look) * (0.8 if _tier == "high" else 1.0)
	environment.adjustment_enabled = true
	var gfx := get_node_or_null(^"/root/Graphics")
	if forced_tier.is_empty() and gfx != null and gfx.has_method(&"apply_to_environment"):
		gfx.call(&"apply_to_environment", environment, true)


func _apply_tier() -> void:
	_apply_wishes()
	if tray != null and tray.board != null:
		tray.board.set_quality(_tier)
	if life != null:
		life.apply_tier()
	for p: GPUParticles3D in _particles:
		p.amount_ratio = particle_scale()


static func _col(v: Variant, fallback: Color) -> Color:
	if v is String and Color.html_is_valid(String(v)):
		return Color.html(String(v))
	if v is Array and (v as Array).size() >= 3:
		var a: Array = v
		return Color(float(a[0]), float(a[1]), float(a[2]))
	return fallback


# ------------------------------------------------------------------------------------------------ the camera's moves

func _moving() -> bool:
	return not still


func _go(direction: int) -> void:
	if not built:
		_go_when_built.call_deferred(direction)
		return
	if (direction > 0 and at_table and not gliding) or (direction < 0 and not at_table and not gliding):
		(arrived if direction > 0 else returned).emit()
		return
	gliding = true
	_hold_pose = false
	if outside != null:
		outside.refresh()
	if reduced_motion():
		_cut_t = 0.0
		_cut_dir = direction
		return
	_glide_dir = direction
	_glide_t = 0.0
	_glide_from = camera.global_transform
	_glide_to = _table_pose if direction > 0 else _room_pose


func _go_when_built(direction: int) -> void:
	if built:
		_go(direction)
	else:
		loaded.connect(_go.bind(direction), CONNECT_ONE_SHOT)


func _step_glide(delta: float) -> void:
	if _glide_t < 0.0:
		return
	_glide_t += delta / maxf(glide_seconds, 0.01)
	var k := clampf(_glide_t, 0.0, 1.0)
	var e := _ease(k)
	camera.global_transform = _glide_pose(_glide_from, _glide_to, e)
	var look_k := smoothstep(0.3, 1.0, k) if _glide_dir > 0 else 1.0 - smoothstep(0.0, 0.7, k)
	camera.fov = CinematicView.lens_fov(camera, lerpf(ROOM_FOV, TABLE_FOV, look_k))
	_set_look(look_k)
	if k >= 1.0:
		_glide_t = -1.0
		gliding = false
		at_table = _glide_dir > 0
		_pointer = Vector2.ZERO
		_set_look(1.0 if at_table else 0.0)
		if outside != null:
			outside.refresh()
		(arrived if at_table else returned).emit()


func _step_cut(delta: float) -> void:
	if _cut_t < 0.0:
		return
	_cut_t += delta
	if _cut_t < FADE_OUT:
		_fade_amount = _cut_t / FADE_OUT
	else:
		if not (at_table == (_cut_dir > 0)):
			at_table = _cut_dir > 0
			_set_look(1.0 if at_table else 0.0)
			camera.global_transform = _table_pose if at_table else _room_pose
			camera.fov = CinematicView.lens_fov(camera, TABLE_FOV if at_table else ROOM_FOV)
		_fade_amount = 1.0 - clampf((_cut_t - FADE_OUT) / FADE_IN, 0.0, 1.0)
	_fade.set_shader_parameter(&"amount", _fade_amount)
	if _cut_t >= FADE_OUT + FADE_IN:
		_cut_t = -1.0
		gliding = false
		_fade_amount = 0.0
		if outside != null:
			outside.refresh()
		(arrived if at_table else returned).emit()


static func _ease(k: float) -> float:
	return 0.5 - 0.5 * cos(PI * clampf(k, 0.0, 1.0))


## A curved path (up a little and over), with the turn eased in step.
func _glide_pose(a: Transform3D, b: Transform3D, e: float) -> Transform3D:
	var p0 := a.origin
	var p3 := b.origin
	var lift := Vector3(0, 0.22 * UNIT, 0)
	var p1 := p0.lerp(p3, 0.35) + lift
	var p2 := p3.lerp(p0, 0.3) + lift * 0.6
	var q := 1.0 - e
	var pos := q * q * q * p0 + 3.0 * q * q * e * p1 + 3.0 * q * e * e * p2 + e * e * e * p3
	var rot := a.basis.get_rotation_quaternion().slerp(b.basis.get_rotation_quaternion(), smoothstep(0.0, 1.0, e))
	return Transform3D(Basis(rot), pos)


## The resting pose with its breath (nothing when still).
func _with_life(pose: Transform3D, amount: float) -> Transform3D:
	if still:
		return pose
	var t := _time
	var local := Vector3(sin(t * 0.21) * BREATHE.x + sin(t * 0.083) * BREATHE.x * 0.6, sin(t * 0.17) * BREATHE.y, 0.0)
	local *= UNIT * amount
	var turn := Basis(Vector3.RIGHT, deg_to_rad(sin(t * 0.13) * 0.06 * amount))
	return Transform3D(pose.basis * turn, pose.origin + pose.basis * local)
