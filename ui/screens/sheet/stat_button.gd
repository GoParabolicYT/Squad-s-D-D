class_name StatButton
extends Button
## "Everything is a button" (Phase 5.3): a number you click to roll, and hover to see where it comes from
## ("Stealth +7 = 3 Dex + 4 expertise"). Click → `rolled` with the roll request (the sheet hands it to its
## SheetLink, which rolls it or opens a declaration).

signal roll_requested(request: Dictionary)

var breakdown: Breakdown = null
var request: Dictionary = {}
var caption_text := ""
var signed := true
var _value: Label
var _caption: Label


## `big`: the large tile look (abilities, AC); otherwise a compact row button.
func _init(b: Breakdown = null, roll_request: Dictionary = {}, caption: String = "", big: bool = false, show_sign: bool = true) -> void:
	breakdown = b
	request = roll_request
	caption_text = caption
	signed = show_sign
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if not roll_request.is_empty() else Control.CURSOR_HELP
	theme_type_variation = &"FlatButton"
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	col.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(col)
	if big and not caption.is_empty():
		_caption = Label.new()
		_caption.text = caption.to_upper()
		_caption.theme_type_variation = &"Caption"
		_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_caption.add_theme_color_override("font_color", UiTokens.GOLD)
		col.add_child(_caption)
	_value = Label.new()
	_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if big:
		_value.add_theme_font_override("font", UiTokens.heading_font())
		_value.add_theme_font_size_override("font_size", UiTokens.SIZE_H2)
		custom_minimum_size = Vector2(76, 70)
	else:
		_value.add_theme_font_size_override("font_size", UiTokens.SIZE_BODY)
		custom_minimum_size = Vector2(52, 30)
	col.add_child(_value)
	_refresh()
	pressed.connect(_on_pressed)


func set_breakdown(b: Breakdown) -> void:
	breakdown = b
	_refresh()


func value() -> int:
	return breakdown.total() if breakdown != null else 0


func _refresh() -> void:
	if breakdown == null:
		_value.text = "–"
		tooltip_text = caption_text
		return
	_value.text = SheetKit.signed(breakdown.total()) if signed else str(breakdown.total())
	tooltip_text = breakdown.explain() + ("\nClick to roll." if not request.is_empty() else "")


func _on_pressed() -> void:
	if not request.is_empty():
		roll_requested.emit(request)


func _make_custom_tooltip(_for_text: String) -> Object:
	if breakdown == null:
		return null
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", UiTokens.SPACE_1)
	var heading := Label.new()
	heading.text = ("%s %s" % [breakdown.label, SheetKit.signed(breakdown.total()) if signed else str(breakdown.total())]).strip_edges()
	heading.theme_type_variation = &"H3"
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
		what.theme_type_variation = &"Muted"
		grid.add_child(amount)
		grid.add_child(what)
	column.add_child(grid)
	if not request.is_empty():
		var hint := Label.new()
		hint.text = "Click to roll %s" % request.get("formula", "")
		hint.theme_type_variation = &"Caption"
		hint.add_theme_color_override("font_color", UiTokens.GOLD)
		column.add_child(hint)
	return column
