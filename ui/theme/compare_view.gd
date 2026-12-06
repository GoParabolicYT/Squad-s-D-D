class_name CompareView
extends Control
## Two pictures of the same view, split by a gilt divider you can drag: "your setting" on the left, the
## one it's compared with on the right. Click or drag anywhere to move the divider; Left/Right arrows
## move it when focused. A new pair wipes in from the left. Double-click asks to see it bigger.

signal expand_requested

const KNOB := 13.0

var left_texture: Texture2D
var right_texture: Texture2D
var left_label := ""
var right_label := ""
var empty_text := "No picture for this setting."
var split := 0.5:
	set(v):
		split = clampf(v, 0.0, 1.0)
		queue_redraw()

var _dragging := false
var _tween: Tween
var _pill: StyleBoxFlat
var _frame: StyleBoxFlat


func _init() -> void:
	custom_minimum_size = Vector2(480, 270)
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_HSPLIT
	tooltip_text = "Drag to compare. Double-click to see it bigger."
	_pill = ThemeFactory.box(Color(UiTokens.LEATHER, 0.82), Color(UiTokens.GOLD_DEEP, 0.9), 99, 1, 10, 3)
	_frame = ThemeFactory.box(Color.TRANSPARENT, Color(UiTokens.GOLD_DEEP, 0.9), UiTokens.RADIUS_S, 1, 0, 0)
	_frame.draw_center = false
	resized.connect(queue_redraw)


## Shows a new pair. `animate` wipes the right-hand picture in from the left edge to the middle.
func show_pair(left: Texture2D, right: Texture2D, left_text: String, right_text: String, animate: bool = true) -> void:
	var changed := left != left_texture or right != right_texture
	left_texture = left
	right_texture = right
	left_label = left_text
	right_label = right_text
	if _tween != null and _tween.is_valid():
		_tween.kill()
	if changed and animate and not UiTokens.reduce_motion():
		split = 1.0
		_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_tween.tween_property(self, "split", 0.5, 0.55)
	elif changed:
		split = 0.5
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.double_click:
			expand_requested.emit()
			accept_event()
			return
		_dragging = mb.pressed
		if mb.pressed:
			_stop_tween()
			split = mb.position.x / maxf(size.x, 1.0)
		accept_event()
		return
	var mm := event as InputEventMouseMotion
	if mm != null and _dragging:
		split = mm.position.x / maxf(size.x, 1.0)
		accept_event()
		return
	if event.is_action_pressed(&"ui_left", true):
		_stop_tween()
		split -= 0.05
		accept_event()
	elif event.is_action_pressed(&"ui_right", true):
		_stop_tween()
		split += 0.05
		accept_event()


func _stop_tween() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	draw_rect(r, UiTokens.SURFACE_SUNKEN)
	if left_texture == null:
		var font := get_theme_font(&"font", &"Label")
		var fs := UiTokens.SIZE_SMALL
		var w := font.get_string_size(empty_text, HORIZONTAL_ALIGNMENT_CENTER, size.x - 40.0, fs).x
		draw_string(font, Vector2((size.x - w) * 0.5, size.y * 0.5), empty_text, HORIZONTAL_ALIGNMENT_CENTER, size.x - 40.0, fs, UiTokens.TEXT_FAINT)
		draw_style_box(_frame, r)
		return
	var src := _cover_region(left_texture.get_size(), size)
	draw_texture_rect_region(left_texture, r, src)
	var x := size.x * split
	if right_texture != null and x < size.x:
		# The right picture, from the divider on: the same source region, so the two line up exactly.
		var src_r := _cover_region(right_texture.get_size(), size)
		var fx := x / size.x
		draw_texture_rect_region(right_texture, Rect2(x, 0, size.x - x, size.y),
			Rect2(src_r.position.x + src_r.size.x * fx, src_r.position.y, src_r.size.x * (1.0 - fx), src_r.size.y))
	# Divider: a gold line with a gem knob and two little arrows.
	if right_texture != null:
		draw_line(Vector2(x, 0), Vector2(x, size.y), Color(0, 0, 0, 0.5), 4.0)
		draw_line(Vector2(x, 0), Vector2(x, size.y), UiTokens.GOLD_BRIGHT, 1.6, true)
		var k := Vector2(x, size.y * 0.5)
		draw_circle(k, KNOB, Color(UiTokens.LEATHER, 0.9), true, -1.0, true)
		draw_arc(k, KNOB, 0.0, TAU, 32, UiTokens.GOLD, 1.5, true)
		for dir: float in [-1.0, 1.0]:
			var tip := k + Vector2(dir * 7.0, 0)
			draw_colored_polygon(PackedVector2Array([tip, tip + Vector2(-dir * 4.0, -4.0), tip + Vector2(-dir * 4.0, 4.0)]), UiTokens.GOLD_BRIGHT)
	_label_pill(left_label, Vector2(10, 10), false)
	if right_texture != null:
		_label_pill(right_label, Vector2(size.x - 10, 10), true)
	draw_style_box(_frame, r)


func _label_pill(text: String, at: Vector2, from_right: bool) -> void:
	if text.is_empty():
		return
	var font := get_theme_font(&"font", &"Label")
	var fs := UiTokens.SIZE_CAPTION
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var box := Rect2(at - Vector2(w + 20.0 if from_right else 0.0, 0), Vector2(w + 20.0, fs + 10.0))
	draw_style_box(_pill, box)
	draw_string(font, box.position + Vector2(10, fs + 2.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, UiTokens.PARCHMENT)


## The part of a picture that fills `target` without stretching (cropping the overflow, centred).
static func _cover_region(tex_size: Vector2, target: Vector2) -> Rect2:
	if target.x <= 0.0 or target.y <= 0.0:
		return Rect2(Vector2.ZERO, tex_size)
	var scale := maxf(target.x / tex_size.x, target.y / tex_size.y)
	var used := target / scale
	return Rect2((tex_size - used) * 0.5, used)
