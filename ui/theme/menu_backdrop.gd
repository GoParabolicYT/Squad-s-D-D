class_name MenuBackdrop
extends Control
## The night scene behind the menus: MenuScene3D (the arcane circle in the sky over a castle on its ridge,
## in 3D, shot with a cinematic lens) in its own viewport, with a vignette over it and, for busy screens, a
## shade (`dim`) so the panels on top stay easy to read.
##
## LIVE moves and leans toward the pointer. STILL draws the scene for a moment and then holds the picture:
## for screens with 3D of their own (the lobby's hero stage), so the GPU isn't drawing two scenes at once.
## Reduced motion holds it too. A held picture is drawn again when the window or the graphics settings
## change. Purely decorative: it never takes the mouse.

enum Mode { LIVE, STILL }

## Long enough for temporal upscaling (FSR 2) and the depth of field to settle before the picture is held.
const HOLD_SECONDS := 0.8

var mode := Mode.LIVE
var scene: MenuScene3D
var viewport: SubViewport

var _hold_left := 0.0


func _init(start_mode: Mode = Mode.LIVE, dim: float = 0.0) -> void:
	mode = start_mode
	name = "Backdrop"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var view := SubViewportContainer.new()
	view.name = "View"
	view.stretch = true
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(view)
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.handle_input_locally = false
	viewport.gui_disable_input = true
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	view.add_child(viewport)
	scene = MenuScene3D.new()
	viewport.add_child(scene)
	# Over the scene: the left side a little darker (the menus sit there), a vignette, and the shade.
	add_child(_overlay(_left_shade()))
	add_child(_overlay(_vignette()))
	if dim > 0.0:
		var shade := ColorRect.new()
		shade.color = Color(UiTokens.NIGHT, dim)
		shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(shade)


func _ready() -> void:
	Settings.changed.connect(_on_setting_changed)
	Graphics.changed.connect(_draw_for_a_moment)
	resized.connect(_draw_for_a_moment)
	_apply_motion()


func _process(delta: float) -> void:
	if _hold_left > 0.0:
		_hold_left -= delta
		if _hold_left <= 0.0:
			viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
			set_process(not scene.still)
	if not scene.still and size.x > 0.0 and size.y > 0.0:
		scene.set_pointer(get_local_mouse_position() / size * 2.0 - Vector2.ONE)


func _on_setting_changed(key: String, _value: Variant) -> void:
	if key == "access/reduce_motion":
		_apply_motion()


func _apply_motion() -> void:
	scene.still = mode == Mode.STILL or UiTokens.reduce_motion()
	set_process(not scene.still)
	_draw_for_a_moment()


## A still scene renders only for a moment after something changed, then its picture is held.
func _draw_for_a_moment() -> void:
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	if scene.still:
		_hold_left = HOLD_SECONDS
		set_process(true)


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
	g.colors = PackedColorArray([Color(0, 0, 0, 0), Color(0, 0, 0, 0.16), Color(0, 0, 0, 0.7)])
	g.offsets = PackedFloat32Array([0.0, 0.6, 1.0])
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.08, 0.5)
	t.width = 256
	t.height = 256
	return t


static func _left_shade() -> GradientTexture2D:
	var g := Gradient.new()
	g.colors = PackedColorArray([Color(0.02, 0.016, 0.03, 0.55), Color(0.02, 0.016, 0.03, 0.0)])
	g.offsets = PackedFloat32Array([0.0, 1.0])
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill_from = Vector2(0.0, 0.5)
	t.fill_to = Vector2(0.5, 0.5)
	t.width = 256
	t.height = 4
	return t
