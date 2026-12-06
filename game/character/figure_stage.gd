class_name FigureStage
extends SubViewport
## A little lit stage for one CharacterFigure in its own 3D world: the builder's live preview and the
## portrait renderer. `portrait = true` frames head and shoulders; otherwise the whole figure.
##
##   var stage := FigureStage.new()
##   stage.show_figure(appearance, inventory)
##   await stage.save_portrait("user://portraits/chr_x.png")   # false when headless

var figure: CharacterFigure
var portrait := false
var spin := 0.0
var _camera: Camera3D
var _pivot: Node3D


func _init() -> void:
	own_world_3d = true
	transparent_bg = true
	msaa_3d = Viewport.MSAA_4X
	size = Vector2i(256, 256)
	render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_CLEAR_COLOR
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.5, 0.45)
	e.ambient_light_energy = 0.6
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	add_child(env)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-35, -30, 0)
	key.light_color = Color(1.0, 0.9, 0.75)
	key.light_energy = 1.4
	add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-20, 150, 0)
	rim.light_color = Color(0.55, 0.65, 1.0)
	rim.light_energy = 0.8
	add_child(rim)
	_pivot = Node3D.new()
	add_child(_pivot)
	_camera = Camera3D.new()
	_camera.fov = 30.0
	add_child(_camera)


func show_figure(appearance: Dictionary, inventory: Array = [], size_category: String = "") -> void:
	if figure != null:
		figure.queue_free()
	figure = CharacterFigure.new()
	figure.setup(appearance, inventory, size_category)
	_pivot.add_child(figure)
	frame()


## Points the camera at the figure: the whole body, or head and shoulders for a portrait.
func frame() -> void:
	if figure == null:
		return
	var h := maxf(figure.height_m, 0.2)
	if portrait:
		var fov := float((AppearanceCatalog.data().get("portrait", {}) as Dictionary).get("camera_fov", 22.0))
		_camera.fov = fov
		var look := Vector3(0, h * 0.86, 0)
		var dist := (h * 0.42) / tan(deg_to_rad(fov * 0.5))
		_camera.position = look + Vector3(0.0, h * 0.04, dist)
		_camera.look_at_from_position(_camera.position, look, Vector3.UP)
	else:
		_camera.fov = 30.0
		var look2 := Vector3(0, h * 0.5, 0)
		var dist2 := (h * 0.62) / tan(deg_to_rad(15.0))
		_camera.look_at_from_position(look2 + Vector3(0, h * 0.15, dist2), look2, Vector3.UP)


func _process(delta: float) -> void:
	if spin != 0.0 and _pivot != null:
		_pivot.rotate_y(spin * delta)


## Renders the stage and writes a PNG. Returns false where nothing renders (headless runs).
func save_portrait(path: String) -> bool:
	if DisplayServer.get_name() == "headless" or not is_inside_tree():
		return false
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := get_texture().get_image()
	if img == null or img.is_empty():
		return false
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	return img.save_png(path) == OK


## Saves the portrait, calls `done` if it was written, then frees the stage.
func capture_then(path: String, done: Callable) -> void:
	var saved: bool = await save_portrait(path)
	if saved and done.is_valid():
		done.call()
	queue_free()
