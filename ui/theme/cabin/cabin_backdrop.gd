class_name CabinBackdrop
extends Control
## The main menu's backdrop: the hunting cabin on a cold autumn night (CabinScene) in its own viewport, with a
## soft shade on the left where the banner hangs and a vignette. The camera leans toward the pointer; Host and
## Join glide it to the table (`glide_to_table`, then `arrived`), and coming back to the menu glides it back to
## the room (`return_to_room`). While hidden it draws nothing, plays nothing and gives the menu music back to the
## Audio director. Purely decorative: it never takes the mouse.
##
## The cabin's library files load on threads (a few seconds); until it is built the menu's night scene
## (MenuBackdrop) shows in its place, and the cabin fades in over it.

signal arrived
signal returned

const FADE_IN := 0.8
const REVEAL_FRAMES := 4

## The cabin has drawn real frames and is fading in (or in).
var revealed := false

var scene: CabinScene
var viewport: SubViewport
## The night scene shown while the cabin loads (null once the cabin is in).
var night: MenuBackdrop

var _view: CinematicView
var _shade: TextureRect


func _init() -> void:
	name = "Backdrop"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	night = MenuBackdrop.new()
	night.name = "WhileLoading"
	add_child(night)
	var view := CinematicView.new()  # the cabin in a 2:1 band; the whole view, bars too, fades in
	view.container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	view.modulate.a = 0.0
	add_child(view)
	_view = view
	viewport = view.viewport
	viewport.name = "Cabin"
	viewport.own_world_3d = true
	viewport.audio_listener_enable_3d = true
	viewport.handle_input_locally = false
	viewport.gui_disable_input = true
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	scene = CabinScene.new()
	scene.fade_on_load = false   # the backdrop fades the whole view in instead
	viewport.add_child(scene)
	scene.loaded.connect(_on_loaded)
	scene.arrived.connect(_on_arrived)
	scene.returned.connect(_on_returned)
	_shade = _overlay(_left_shade())
	add_child(_shade)
	add_child(_overlay(_vignette()))


func _ready() -> void:
	visibility_changed.connect(_on_visibility_changed)
	var settings := get_node_or_null(^"/root/Settings")
	if settings != null and settings.has_signal(&"changed"):
		settings.connect(&"changed", _on_setting_changed)
	_on_visibility_changed()


func _process(_delta: float) -> void:
	if size.x > 0.0 and size.y > 0.0 and not scene.still:
		scene.set_pointer(get_local_mouse_position() / size * 2.0 - Vector2.ONE)
	# The banner's shade fades as the camera leaves the room for the table.
	_shade.modulate.a = 0.0 if scene.at_table else (0.5 if scene.gliding else 1.0)


## Carries the camera to the table; `arrived` follows (at once if it is there already).
func glide_to_table() -> void:
	scene.glide_to_table()


## Back to the room view; `returned` follows.
func return_to_room() -> void:
	scene.return_to_room()


## The cabin is built: once its viewport (and the window's night view) has drawn REVEAL_FRAMES real frames, fade
## it in over the night scene, then let the night scene go. Never its unrendered texture: before a viewport's
## first render it holds whatever was in video memory (black, or pink noise on AMD cards such as the RX 7600),
## and the first frames of a freshly built scene are the ones that compile shaders.
func _on_loaded() -> void:
	if not is_inside_tree():
		_show_cabin(1.0)
		return
	var drawn := 0
	while drawn < REVEAL_FRAMES:
		await RenderingServer.frame_post_draw
		if not is_inside_tree():
			return
		if is_visible_in_tree():
			drawn += 1
	revealed = true
	if scene.still:
		_show_cabin(1.0)
		return
	var t := create_tween()
	t.tween_method(_show_cabin, 0.0, 1.0, FADE_IN)


func _show_cabin(k: float) -> void:
	_view.modulate.a = k
	if k >= 1.0 and night != null:
		night.queue_free()
		night = null


func _on_arrived() -> void:
	arrived.emit()


func _on_returned() -> void:
	returned.emit()


func _on_visibility_changed() -> void:
	var shown := is_visible_in_tree()
	scene.set_active(shown)
	set_process(shown)


func _on_setting_changed(key: String, _value: Variant) -> void:
	if key == "access/reduce_motion":
		scene.still = scene.reduced_motion()


static func _overlay(texture: Texture2D) -> TextureRect:
	var t := TextureRect.new()
	t.texture = texture
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_SCALE
	t.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return t


static func _vignette() -> GradientTexture2D:
	var g := Gradient.new()
	g.colors = PackedColorArray([Color(0, 0, 0, 0), Color(0, 0, 0, 0.12), Color(0, 0, 0, 0.62)])
	g.offsets = PackedFloat32Array([0.0, 0.62, 1.0])
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.55, 0.5)
	t.fill_to = Vector2(1.12, 0.5)
	t.width = 256
	t.height = 256
	return t


static func _left_shade() -> GradientTexture2D:
	var g := Gradient.new()
	g.colors = PackedColorArray([Color(0.02, 0.016, 0.03, 0.5), Color(0.02, 0.016, 0.03, 0.0)])
	g.offsets = PackedFloat32Array([0.0, 1.0])
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill_from = Vector2(0.0, 0.5)
	t.fill_to = Vector2(0.45, 0.5)
	t.width = 256
	t.height = 4
	return t
