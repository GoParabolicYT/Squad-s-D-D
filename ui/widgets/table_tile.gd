class_name TableTile
extends Button
## A choice in the Host screen's list (a saved table, or a starting point): a crest with the table's
## initial, its name, and a line under it. Square and leather-dark like the lobby's cards; a gilt
## sheen sweeps across on hover, and the table being set up is framed in gold with a gem.

var selected := false: set = set_selected
var tint := UiTokens.GOLD
var initial := ""

var _title: Label
var _line: Label
var _content: MarginContainer
var _sheen := 0.0
var _tween: Tween


func _init(title_text: String, line_text: String, crest: String = "", color: Color = UiTokens.GOLD) -> void:
	theme_type_variation = &"TableTile"
	tint = color
	initial = crest if not crest.is_empty() else title_text.substr(0, 1).to_upper()
	tooltip_text = line_text
	focus_mode = Control.FOCUS_ALL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	custom_minimum_size.y = 62
	for state: String in ["normal", "hover", "pressed", "focus", "disabled", "hover_pressed"]:
		add_theme_stylebox_override(state, StyleBoxEmpty.new())
	_content = MarginContainer.new()
	_content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.add_theme_constant_override(&"margin_left", 64)
	_content.add_theme_constant_override(&"margin_right", 12)
	_content.add_theme_constant_override(&"margin_top", 9)
	_content.add_theme_constant_override(&"margin_bottom", 10)
	add_child(_content)
	var words := VBoxContainer.new()
	words.alignment = BoxContainer.ALIGNMENT_CENTER
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	words.add_theme_constant_override(&"separation", 1)
	_content.add_child(words)
	_title = Screen.label(title_text, &"H3", true)  # long names wrap rather than run off the tile
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	words.add_child(_title)
	_line = Screen.label(line_text, &"Caption", true)
	_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_line.visible = not line_text.is_empty()
	_line.max_lines_visible = 2  # the whole line is in the tooltip
	_line.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	words.add_child(_line)
	_content.minimum_size_changed.connect(_fit)
	mouse_entered.connect(_shine.bind(true))
	mouse_exited.connect(_shine.bind(false))
	focus_entered.connect(_shine.bind(true))
	focus_exited.connect(_shine.bind(false))


func set_selected(on: bool) -> void:
	selected = on
	queue_redraw()


func _fit() -> void:
	custom_minimum_size.y = maxf(62.0, _content.get_combined_minimum_size().y)


func _shine(on: bool) -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	var goal := 1.0 if (on or is_hovered() or has_focus()) else 0.0
	if UiTokens.reduce_motion():
		_set_sheen(goal)
		return
	_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_method(_set_sheen, _sheen, goal, 0.35 if goal > 0.5 else 0.2)


func _set_sheen(v: float) -> void:
	_sheen = v
	queue_redraw()


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	var base := UiTokens.LEATHER_RAISED if selected else UiTokens.LEATHER
	draw_rect(r, Color(base, 0.94))
	# The sheen: a soft band of gold light sweeping left to right.
	if _sheen > 0.01:
		var band := r.size.x * 0.45
		var x := -band + (r.size.x + band) * _sheen
		draw_rect(Rect2(Vector2(maxf(0.0, x), 0), Vector2(minf(band, r.size.x - maxf(0.0, x)), r.size.y)), Color(UiTokens.GOLD, 0.05 * _sheen))
	var edge := Color(tint, 0.95) if selected else Color(UiTokens.GOLD_DEEP, 0.55 + 0.35 * _sheen)
	draw_rect(r.grow(-0.5), edge, false, 2.0 if selected else 1.0)
	if selected:
		draw_rect(Rect2(0, 0, 3, r.size.y), tint)
		Ornaments.diamond(self, Vector2(r.size.x - 12.0, 12.0), 4.0, UiTokens.GOLD_BRIGHT)
	# The crest: a ring with the table's initial.
	var at := Vector2(32, r.size.y * 0.5)
	draw_circle(at, 20.0, Color(UiTokens.NIGHT, 0.9), true, -1.0, true)
	draw_arc(at, 20.0, 0.0, TAU, 40, Color(tint, 0.6 + 0.4 * maxf(_sheen, 1.0 if selected else 0.0)), 1.5, true)
	draw_arc(at, 16.5, 0.0, TAU, 40, Color(tint, 0.25), 1.0, true)
	# One letter in the display face; two characters ("14", "24") in the heading face, whose figures
	# aren't tracked wide, a little smaller.
	var font := get_theme_font(&"font", &"Display" if initial.length() == 1 else &"H3")
	var fs := 22 if initial.length() == 1 else 17
	var w := font.get_string_size(initial, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_string(font, at + Vector2(-w * 0.5, fs * 0.36), initial, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(tint, 0.95))
