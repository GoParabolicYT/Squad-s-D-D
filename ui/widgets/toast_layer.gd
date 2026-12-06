class_name ToastLayer
extends Control
## Short messages in the bottom-right corner: what just happened, with an optional action such as Undo
## (instant feedback; golden rule "nothing is final"). The app shell feeds it from Bus.toast.
##
## Info and success stay 4 s, warnings 6 s, errors 8 s. An action adds 3 s, and nothing fades while the
## mouse is over it. At most four show at once: the oldest makes room.

const MAX_VISIBLE := 4
const WIDTH := 400
const ACTION_EXTRA := 3.0
const LIFETIME := {&"info": 4.0, &"success": 4.0, &"warning": 6.0, &"error": 8.0}

var _column: VBoxContainer
var _life: Dictionary[Control, float] = {}  # toast -> seconds left


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side: String in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_5)
	add_child(margin)
	_column = VBoxContainer.new()
	_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.size_flags_horizontal = Control.SIZE_SHRINK_END
	_column.size_flags_vertical = Control.SIZE_SHRINK_END
	_column.add_theme_constant_override("separation", UiTokens.SPACE_2)
	margin.add_child(_column)


func count() -> int:
	return _life.size()


## Shows a toast and returns it (tests read it). `action` runs when its button is pressed.
func show_toast(text: String, kind: StringName = Bus.INFO, action_label: String = "", action: Callable = Callable()) -> Control:
	while _life.size() >= MAX_VISIBLE:
		var oldest: Control = _life.keys()[0]  # dictionaries keep insertion order
		dismiss(oldest, true)
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"Toast"
	panel.custom_minimum_size.x = WIDTH
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_3)
	panel.add_child(row)
	var stripe := ColorRect.new()
	stripe.color = UiTokens.status_color(kind)
	stripe.custom_minimum_size.x = 4
	stripe.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(stripe)
	var label := Label.new()
	label.name = "Text"
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.custom_minimum_size.x = WIDTH - 150
	row.add_child(label)
	var life: float = LIFETIME.get(kind, 4.0)
	if not action_label.is_empty() and action.is_valid():
		var act := Button.new()
		act.name = "Action"
		act.text = action_label
		act.theme_type_variation = &"FlatButton"
		act.add_theme_color_override("font_color", UiTokens.ACCENT)
		act.pressed.connect(func() -> void:
			dismiss(panel)
			action.call())
		row.add_child(act)
		life += ACTION_EXTRA
	var close := Button.new()
	close.text = "×"
	close.tooltip_text = "Dismiss"
	close.theme_type_variation = &"FlatButton"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(dismiss.bind(panel))
	row.add_child(close)
	_column.add_child(panel)
	_life[panel] = life
	panel.modulate.a = 0.0
	UiTokens.tween(panel).tween_property(panel, "modulate:a", 1.0, UiTokens.dur(UiTokens.DUR))
	return panel


func dismiss(toast: Control, instantly: bool = false) -> void:
	if toast == null or not _life.has(toast):
		return
	_life.erase(toast)
	var t := UiTokens.dur(UiTokens.DUR_FAST)
	if instantly or t <= 0.0:
		toast.queue_free()
		_column.remove_child(toast)
		return
	var tw := UiTokens.tween(toast)
	tw.tween_property(toast, "modulate:a", 0.0, t)
	tw.tween_callback(toast.queue_free)


func clear() -> void:
	for toast: Control in _life.keys():
		dismiss(toast, true)


func _process(delta: float) -> void:
	if _life.is_empty():
		return
	for toast: Control in _life.keys():
		if toast.get_global_rect().has_point(toast.get_global_mouse_position()):
			continue  # being read: wait
		_life[toast] -= delta
		if _life[toast] <= 0.0:
			dismiss(toast)
