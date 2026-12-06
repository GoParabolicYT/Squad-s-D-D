class_name DockSplitter
extends Control
## The handle between two docked columns (or two areas in a column). Dragging it moves the boundary by
## changing the neighbours' stretch ratios, so the layout keeps its proportions when the window resizes.

signal moved

const THICKNESS := 8
const MIN_PIXELS := 160.0

var vertical := false   # true: between areas stacked in a column (drag up and down)
var _dragging := false
var _hover := false


func _init(stacked: bool = false) -> void:
	vertical = stacked
	custom_minimum_size = Vector2(0, THICKNESS) if vertical else Vector2(THICKNESS, 0)
	mouse_default_cursor_shape = Control.CURSOR_VSIZE if vertical else Control.CURSOR_HSIZE
	mouse_filter = Control.MOUSE_FILTER_STOP
	tooltip_text = "Drag to resize"
	mouse_entered.connect(func() -> void:
		_hover = true
		queue_redraw())
	mouse_exited.connect(func() -> void:
		_hover = false
		queue_redraw())


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		_dragging = (event as InputEventMouseButton).pressed
		if not _dragging:
			moved.emit()
		queue_redraw()
		accept_event()
	elif event is InputEventMouseMotion and _dragging:
		var delta := (event as InputEventMouseMotion).relative
		drag_by(delta.y if vertical else delta.x)
		accept_event()


## Moves the boundary by `pixels` (positive: right or down).
func drag_by(pixels: float) -> void:
	var parent := get_parent()
	if parent == null:
		return
	var i := get_index()
	if i <= 0 or i >= parent.get_child_count() - 1:
		return
	var a := parent.get_child(i - 1) as Control
	var b := parent.get_child(i + 1) as Control
	if a == null or b == null:
		return
	var size_a := a.size.y if vertical else a.size.x
	var size_b := b.size.y if vertical else b.size.x
	var total_px := size_a + size_b
	if total_px <= 0.0:
		return
	var total_ratio := a.size_flags_stretch_ratio + b.size_flags_stretch_ratio
	var new_a := clampf(size_a + pixels, minf(MIN_PIXELS, total_px * 0.5), total_px - minf(MIN_PIXELS, total_px * 0.5))
	a.size_flags_stretch_ratio = total_ratio * new_a / total_px
	b.size_flags_stretch_ratio = total_ratio - a.size_flags_stretch_ratio


func _draw() -> void:
	var c := UiTokens.ACCENT if (_dragging or _hover) else Color(UiTokens.BORDER, 0.0)
	if vertical:
		draw_line(Vector2(size.x * 0.5 - 24, size.y * 0.5), Vector2(size.x * 0.5 + 24, size.y * 0.5), c, 2.0)
	else:
		draw_line(Vector2(size.x * 0.5, size.y * 0.5 - 24), Vector2(size.x * 0.5, size.y * 0.5 + 24), c, 2.0)
