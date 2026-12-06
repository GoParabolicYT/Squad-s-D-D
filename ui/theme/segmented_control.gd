class_name SegmentedControl
extends PanelContainer
## A row of choices where exactly one is picked: "1080p | 1440p | 4K". A gold highlight slides to the
## picked one. Options can be disabled with a reason, shown as the tooltip ("Turn FSR off to choose MSAA").
##
##   var s := SegmentedControl.new([{"value": "high", "label": "High"}, {"value": "low", "label": "Low"}])
##   s.selected.connect(func(v: Variant) -> void: ...)
##   s.set_value("low")            # shows it, no signal

signal selected(value: Variant)

var value: Variant = null
var _row: HBoxContainer
var _buttons: Array[Button] = []
var _values: Array = []
var _group := ButtonGroup.new()
var _highlight := Rect2()
var _tween: Tween
var _fill: StyleBoxFlat
var _outline: StyleBoxFlat
var _all_off := false


func _init(options: Array[Dictionary] = []) -> void:
	theme_type_variation = &"SegmentTrack"
	_row = HBoxContainer.new()
	_row.add_theme_constant_override("separation", 2)
	add_child(_row)
	_fill = ThemeFactory.glow(ThemeFactory.box(UiTokens.ACCENT, UiTokens.GOLD_BRIGHT, UiTokens.RADIUS_S, 1, 0, 0), Color(UiTokens.ACCENT, 0.3), 8)
	_outline = ThemeFactory.box(Color(UiTokens.GOLD_DEEP, 0.18), UiTokens.GOLD_DEEP, UiTokens.RADIUS_S, 1, 0, 0)
	for o: Dictionary in options:
		add_option(o["value"], String(o["label"]), String(o.get("tooltip", "")))
	_row.sort_children.connect(_place_highlight.bind(false))
	resized.connect(_place_highlight.bind(false))


func add_option(v: Variant, label_text: String, tooltip: String = "") -> Button:
	var b := Button.new()
	b.text = label_text
	b.theme_type_variation = &"Segment"
	b.toggle_mode = true
	b.button_group = _group
	b.tooltip_text = tooltip
	b.custom_minimum_size = Vector2(72, UiTokens.TARGET_MIN - 6)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(_on_pressed.bind(_buttons.size()))
	_row.add_child(b)
	_buttons.append(b)
	_values.append(v)
	return b


func button_for(v: Variant) -> Button:
	var i := _index(v)
	return _buttons[i] if i >= 0 else null


func set_value(v: Variant, animate: bool = true) -> void:
	var i := _index(v)
	if i < 0:
		return
	value = _values[i]
	# set_pressed_no_signal doesn't release the rest of the ButtonGroup (only a real press does), so do it
	# here: otherwise the old choice keeps its "on gold" text colour with no gold behind it.
	for j in range(_buttons.size()):
		_buttons[j].set_pressed_no_signal(j == i)
	_mark_kept()
	_place_highlight(animate)


func set_option_disabled(v: Variant, off: bool, reason: String = "") -> void:
	var b := button_for(v)
	if b == null:
		return
	b.disabled = off
	if not reason.is_empty() or not off:
		b.tooltip_text = reason


## Dims the whole control (for example MSAA while FSR is on), keeping the reason as its tooltip. The kept
## choice shows as a gold outline instead of a fill, so its dimmed label stays readable.
func set_all_disabled(off: bool, reason: String = "") -> void:
	_all_off = off
	for b in _buttons:
		b.disabled = off
		b.tooltip_text = reason if off else ""
	modulate.a = 0.8 if off else 1.0
	_mark_kept()
	queue_redraw()


## While everything is disabled, the kept choice's label stays readable in muted gold.
func _mark_kept() -> void:
	var kept := _index(value)
	for j in range(_buttons.size()):
		if _all_off and j == kept:
			_buttons[j].add_theme_color_override(&"font_disabled_color", Color(UiTokens.GOLD, 0.9))
		else:
			_buttons[j].remove_theme_color_override(&"font_disabled_color")


func _index(v: Variant) -> int:
	for i in range(_values.size()):
		if typeof(_values[i]) == typeof(v) and _values[i] == v:
			return i
	return -1


func _on_pressed(i: int) -> void:
	if typeof(_values[i]) == typeof(value) and _values[i] == value:
		return
	value = _values[i]
	_place_highlight(true)
	selected.emit(value)


func _place_highlight(animate: bool) -> void:
	var i := _index(value)
	if i < 0 or not is_inside_tree():
		return
	var b := _buttons[i]
	var target := Rect2(b.position + _row.position, b.size)
	if target.size.x <= 0.0:
		_place_highlight.call_deferred(false)
		return
	if _tween != null and _tween.is_valid():
		_tween.kill()
	var t := UiTokens.dur(UiTokens.DUR)
	if not animate or t <= 0.0 or _highlight.size.x <= 0.0:
		_set_highlight(target)
		return
	_tween = create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.tween_method(_set_highlight, _highlight, target, t)


func _set_highlight(r: Rect2) -> void:
	_highlight = r
	queue_redraw()


func _draw() -> void:
	if _highlight.size.x > 0.0 and _index(value) >= 0:
		draw_style_box(_outline if _all_off else _fill, _highlight)
