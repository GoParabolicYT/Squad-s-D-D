class_name NumberField
extends HBoxContainer
## A whole number that's quick to change every way people reach for:
## - the − and + buttons (hold one to repeat);
## - Up/Down while the box has focus (Shift: steps of 10);
## - the mouse wheel over the focused box;
## - typing a number or a sum such as "=12+3", read by the safe Arith parser, never Godot's Expression.
##
## Text that isn't a number is explained in a toast and the old value stays. Values outside min/max are
## clamped, and the toast says so.

signal value_changed(value: int)  # every change, as it happens
signal submitted(value: int)      # Enter, or leaving the box after typing

const REPEAT_DELAY := 0.4
const REPEAT_EVERY := 0.07

var min_value := -999
var max_value := 999
var step := 1
var value := 0
var minus: Button
var plus: Button
var field: LineEdit

var _repeat_dir := 0
var _repeat_timer: Timer


func _init(start: int = 0, lowest: int = -999, highest: int = 999) -> void:
	min_value = lowest
	max_value = highest
	value = clampi(start, lowest, highest)
	add_theme_constant_override("separation", UiTokens.SPACE_1)
	minus = _button("−", -1, "Lower (hold to repeat)")
	add_child(minus)
	field = LineEdit.new()
	field.text = str(value)
	field.alignment = HORIZONTAL_ALIGNMENT_CENTER
	field.custom_minimum_size = Vector2(88, UiTokens.TARGET_MIN)
	field.select_all_on_focus = true
	field.tooltip_text = "Type a number or a sum such as =12+3. Up/Down or the mouse wheel change it (Shift: by 10)."
	field.text_submitted.connect(func(_t: String) -> void: commit())
	field.focus_exited.connect(commit)
	field.gui_input.connect(_on_field_input)
	add_child(field)
	plus = _button("+", 1, "Raise (hold to repeat)")
	add_child(plus)
	_repeat_timer = Timer.new()
	_repeat_timer.one_shot = true
	_repeat_timer.timeout.connect(_on_repeat)
	add_child(_repeat_timer)


## Sets the value (clamped). Emits value_changed when it actually changes, unless `quietly`.
func set_value(v: int, quietly: bool = false) -> void:
	var next := clampi(v, min_value, max_value)
	field.text = str(next)
	if next == value:
		return
	value = next
	if not quietly:
		value_changed.emit(value)


func nudge(direction: int, big: bool = false) -> void:
	set_value(value + direction * step * (10 if big else 1))


## Reads what was typed. Returns false (and explains in a toast) when it isn't a number.
func commit() -> bool:
	var typed := field.text.strip_edges()
	if typed == str(value):
		return true
	var r := Arith.evaluate(typed)
	if not r.ok:
		Bus.toast(r.message, Bus.WARNING)
		field.text = str(value)
		return false
	var n := roundi(float(r.value))
	if n > max_value or n < min_value:
		var kept := clampi(n, min_value, max_value)
		Bus.toast("%d is the %s allowed here, so it's set to that." % [kept, "highest" if n > max_value else "lowest"], Bus.INFO)
		n = kept
	set_value(n)
	submitted.emit(value)
	return true


func _button(text: String, direction: int, tip: String) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.custom_minimum_size = Vector2(UiTokens.TARGET_MIN, UiTokens.TARGET_MIN)
	b.focus_mode = Control.FOCUS_NONE  # keyboard users have Up/Down in the box
	b.button_down.connect(_start_repeat.bind(direction))
	b.button_up.connect(_stop_repeat)
	return b


func _start_repeat(direction: int) -> void:
	commit()
	_repeat_dir = direction
	nudge(direction, Input.is_key_pressed(KEY_SHIFT))
	_repeat_timer.start(REPEAT_DELAY)


func _stop_repeat() -> void:
	if _repeat_dir != 0:
		submitted.emit(value)
	_repeat_dir = 0
	_repeat_timer.stop()


func _on_repeat() -> void:
	if _repeat_dir == 0:
		return
	nudge(_repeat_dir, Input.is_key_pressed(KEY_SHIFT))
	_repeat_timer.start(REPEAT_EVERY)


func _on_field_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and (key.keycode == KEY_UP or key.keycode == KEY_DOWN):
		commit()
		nudge(1 if key.keycode == KEY_UP else -1, key.shift_pressed)
		submitted.emit(value)
		field.accept_event()
		return
	var wheel := event as InputEventMouseButton
	if wheel != null and wheel.pressed and field.has_focus() and (wheel.button_index == MOUSE_BUTTON_WHEEL_UP or wheel.button_index == MOUSE_BUTTON_WHEEL_DOWN):
		nudge(1 if wheel.button_index == MOUSE_BUTTON_WHEEL_UP else -1, wheel.shift_pressed)
		submitted.emit(value)
		field.accept_event()
