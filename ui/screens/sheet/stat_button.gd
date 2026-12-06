class_name StatButton
extends Button
## "Everything is a button" (Phase 5.3): a number you click to roll, and hover to see where it comes from
## ("Stealth +7 = 3 Dex + 4 expertise"). Click → `roll_requested` with the roll request (the sheet hands it
## to its SheetLink, which rolls it on the table's dice or opens a declaration). Right-click →
## `menu_requested` (roll with advantage or disadvantage; the DM's override).
##
## A number the DM has overridden carries a small gold diamond, and its breakdown says so. `frame` draws a
## shape behind big numbers: "shield" (AC), "medallion" (initiative, speed...) or "" (none).

signal roll_requested(request: Dictionary)
signal menu_requested(button: Button)

var breakdown: Breakdown = null
var request: Dictionary = {}
var caption_text := ""
var signed := true
var big := false
var frame := ""
## The stat id the DM can override ("ac", "skill.stealth"); "" when it can't be.
var stat := ""
var _value: Label
var _caption: Label


## `big`: the large tile look (abilities, AC); otherwise a compact row button.
func _init(b: Breakdown = null, roll_request: Dictionary = {}, caption: String = "", big_tile: bool = false, show_sign: bool = true) -> void:
	breakdown = b
	request = roll_request
	caption_text = caption
	signed = show_sign
	big = big_tile
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if not roll_request.is_empty() else Control.CURSOR_HELP
	theme_type_variation = &"FlatButton"
	SheetStyle.value_button(self, 4 if big else 6, 2)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", -2 if big else 0)
	col.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(col)
	if big and not caption.is_empty():
		_caption = Label.new()
		_caption.text = caption.to_upper()
		_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_caption.add_theme_font_override("font", UiTokens.banner_font())
		_caption.add_theme_font_size_override("font_size", 11)
		_caption.add_theme_color_override("font_color", SheetStyle.gold())
		col.add_child(_caption)
	_value = Label.new()
	_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if big:
		_value.add_theme_font_override("font", UiTokens.heading_font())
		_value.add_theme_font_size_override("font_size", 26)
		custom_minimum_size = Vector2(68, 62)
	else:
		_value.add_theme_font_override("font", UiTokens.heading_font())
		_value.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
		custom_minimum_size = Vector2(42, 24)
	_value.add_theme_color_override("font_color", SheetStyle.text())
	col.add_child(_value)
	_refresh()
	pressed.connect(_on_pressed)
	gui_input.connect(_on_gui_input)
	resized.connect(queue_redraw)


func set_breakdown(b: Breakdown) -> void:
	breakdown = b
	_refresh()


func value() -> int:
	return breakdown.total() if breakdown != null else 0


## Does the breakdown include the DM's say-so?
func overridden() -> bool:
	if breakdown == null:
		return false
	for part: Dictionary in breakdown.parts:
		if String(part.get("label", "")).begins_with("DM override"):
			return true
	return false


## The value label (the sheet pulses it when the number changes).
func value_label() -> Label:
	return _value


func _refresh() -> void:
	if breakdown == null:
		_value.text = "–"
		tooltip_text = caption_text
		return
	_value.text = SheetKit.signed(breakdown.total()) if signed else str(breakdown.total())
	tooltip_text = breakdown.explain() + ("\nClick to roll." if not request.is_empty() else "")
	if overridden():
		_value.add_theme_color_override("font_color", SheetStyle.gold_bright())
	queue_redraw()


func _on_pressed() -> void:
	if not request.is_empty():
		roll_requested.emit(request)


func _on_gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
		accept_event()
		menu_requested.emit(self)


func _draw() -> void:
	var hc := SheetStyle.high_contrast()
	if frame == "shield":
		var w := minf(size.x - 6.0, 58.0)
		var h := size.y - 6.0
		var x0 := (size.x - w) * 0.5
		var y0 := 3.0
		var pts := PackedVector2Array([
			Vector2(x0, y0 + 4), Vector2(x0 + w * 0.5, y0), Vector2(x0 + w, y0 + 4),
			Vector2(x0 + w, y0 + h * 0.55), Vector2(x0 + w * 0.5, y0 + h), Vector2(x0, y0 + h * 0.55)])
		draw_colored_polygon(pts, Color(SheetStyle.VELLUM_SUNKEN, 0.9) if not hc else Color.BLACK)
		var outline := pts.duplicate()
		outline.append(pts[0])
		draw_polyline(outline, Color(SheetStyle.BRASS, 0.85) if not hc else Color.WHITE, 1.5, true)
	elif frame == "medallion":
		var r := Rect2(Vector2(3, 3), size - Vector2(6, 6))
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(SheetStyle.VELLUM_SUNKEN, 0.9) if not hc else Color.BLACK
		sb.border_color = Color(SheetStyle.BRASS_DIM, 0.95) if not hc else Color.WHITE
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(int(minf(r.size.x, r.size.y) * 0.22))
		sb.anti_aliasing = true
		draw_style_box(sb, r)
	if overridden():
		var at := Vector2(size.x - 7.0, 7.0)
		Ornaments.diamond(self, at, 3.4, SheetStyle.gold_bright())


func _make_custom_tooltip(_for_text: String) -> Object:
	if breakdown == null:
		return null
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", UiTokens.SPACE_1)
	var heading := Label.new()
	heading.text = ("%s %s" % [breakdown.label, SheetKit.signed(breakdown.total()) if signed else str(breakdown.total())]).strip_edges()
	heading.add_theme_font_override("font", UiTokens.heading_font())
	heading.add_theme_font_size_override("font_size", UiTokens.SIZE_LARGE)
	heading.add_theme_color_override("font_color", SheetStyle.gold_bright())
	column.add_child(heading)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	grid.add_theme_constant_override("v_separation", 2)
	for i in range(breakdown.parts.size()):
		var part := breakdown.parts[i]
		var amount := Label.new()
		var v := int(part["value"])
		amount.text = str(v) if i == 0 else "%+d" % v
		amount.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		amount.custom_minimum_size.x = 40
		var what := Label.new()
		what.text = String(part["label"])
		var dm := String(part["label"]).begins_with("DM override")
		what.add_theme_color_override("font_color", SheetStyle.gold_bright() if dm else SheetStyle.muted())
		amount.add_theme_color_override("font_color", SheetStyle.gold_bright() if dm else SheetStyle.text())
		grid.add_child(amount)
		grid.add_child(what)
	column.add_child(grid)
	var hint := Label.new()
	var hints: Array[String] = []
	if not request.is_empty():
		hints.append("Click to roll %s" % request.get("formula", ""))
	if not stat.is_empty() or not request.is_empty():
		hints.append("right-click for more")
	hint.text = " · ".join(hints)
	hint.theme_type_variation = &"Caption"
	hint.add_theme_color_override("font_color", SheetStyle.gold())
	hint.visible = not hints.is_empty()
	column.add_child(hint)
	return column
