class_name StatLabel
extends Label
## A number that explains itself (golden UX rule): it shows a Breakdown's total, and hovering it shows
## every part ("AC 17 = 10 base + 3 Dex + 2 shield + 2 Defense style").

var breakdown: Breakdown = null:
	set(value):
		breakdown = value
		_refresh()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP  # labels ignore the mouse by default, which hides tooltips
	mouse_default_cursor_shape = Control.CURSOR_HELP
	_refresh()


func _refresh() -> void:
	if breakdown == null:
		text = "–"
		tooltip_text = ""
		return
	text = str(breakdown.total())
	tooltip_text = breakdown.explain()  # the plain-text version, for screen readers and as a fallback


func _make_custom_tooltip(_for_text: String) -> Object:
	if breakdown == null:
		return null
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", UiTokens.SPACE_2)
	var heading := Label.new()
	heading.text = ("%s %d" % [breakdown.label, breakdown.total()]).strip_edges()
	heading.theme_type_variation = &"H3"
	column.add_child(heading)
	if breakdown.parts.is_empty():
		return column
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	grid.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	for i in range(breakdown.parts.size()):
		var part := breakdown.parts[i]
		var amount := Label.new()
		var v := int(part["value"])
		amount.text = str(v) if i == 0 else "%+d" % v
		amount.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		amount.custom_minimum_size.x = 44
		var what := Label.new()
		what.text = String(part["label"])
		what.theme_type_variation = &"Muted"
		grid.add_child(amount)
		grid.add_child(what)
	column.add_child(grid)
	return column
