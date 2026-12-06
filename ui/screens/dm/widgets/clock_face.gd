class_name ClockFace
extends Control
## A progress clock (campaign feature C5): a circle cut into segments, filled ones in lantern gold, red when
## full. Left click ticks it up, right click ticks it down (`ticked`).

signal ticked(by: int)

var segments := 6
var filled := 0
var interactive := true


func _init() -> void:
	custom_minimum_size = Vector2(72, 72)
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tooltip_text = "Click to tick up, right-click to tick down"


func set_value(value: int, of: int) -> void:
	filled = value
	segments = maxi(of, 1)
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if not interactive:
		return
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed:
		if mb.button_index == MOUSE_BUTTON_LEFT:
			ticked.emit(1)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			ticked.emit(-1)
			accept_event()


func _draw() -> void:
	var c := size * 0.5
	var r := minf(size.x, size.y) * 0.5 - 3.0
	var full := filled >= segments
	var fill_color := UiTokens.DANGER if full else UiTokens.ACCENT
	draw_circle(c, r + 2.0, UiTokens.BORDER_STRONG)
	draw_circle(c, r, UiTokens.SURFACE_SUNKEN)
	var step := TAU / float(segments)
	for i in range(segments):
		if i < filled:
			var a0 := -PI / 2.0 + step * i
			var pts := PackedVector2Array([c])
			for k in range(13):
				var a := a0 + step * float(k) / 12.0
				pts.append(c + Vector2(cos(a), sin(a)) * (r - 1.0))
			draw_colored_polygon(pts, fill_color)
	for i in range(segments):
		var a := -PI / 2.0 + step * i
		draw_line(c, c + Vector2(cos(a), sin(a)) * r, UiTokens.BG, 2.0)
	draw_arc(c, r, 0, TAU, 48, UiTokens.BORDER_STRONG, 1.5, true)
