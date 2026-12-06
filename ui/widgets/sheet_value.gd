class_name SheetValue
extends HBoxContainer
## A value you edit where it stands: it reads like text, and a click (when you may edit it) turns it into a
## box. Enter or clicking away saves, Esc puts it back. Numbers can be typed as sums ("=12+3").
##
## Validation helps but never blocks the DM: a number outside `lo`..`hi` is refused for a player (with
## the reason), and saved for the DM with a warning that it's beyond the usual rules (the sheet marks it).
##
##   var v := SheetValue.new("16", true)
##   v.range_hint(1, 30, "Ability scores run from 1 to 30.")
##   v.committed.connect(func(value: Variant) -> void: ...)

signal committed(value: Variant)

var text := ""
var numeric := false
var editable := true
## The DM edits: out-of-range numbers are allowed (and flagged), never refused.
var dm := false
var lo := -999999
var hi := 999999
var range_text := ""
var display: Button
var box: LineEdit
var _font_size := UiTokens.SIZE_SMALL
var _editing := false


func _init(value_text: String = "", is_number: bool = false, font_size: int = UiTokens.SIZE_SMALL, heading: bool = false) -> void:
	text = value_text
	numeric = is_number
	_font_size = font_size
	add_theme_constant_override("separation", 0)
	display = Button.new()
	display.text = value_text
	display.flat = false
	display.alignment = HORIZONTAL_ALIGNMENT_LEFT
	display.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	display.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	display.add_theme_font_size_override("font_size", font_size)
	if heading:
		display.add_theme_font_override("font", UiTokens.heading_font())
	SheetStyle.value_button(display, 4, 1)
	display.pressed.connect(begin)
	add_child(display)
	box = LineEdit.new()
	box.visible = false
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_font_size_override("font_size", font_size)
	box.select_all_on_focus = true
	box.text_submitted.connect(func(_t: String) -> void: _finish(true))
	box.focus_exited.connect(func() -> void: _finish(true))
	box.gui_input.connect(_on_box_input)
	add_child(box)


func range_hint(lowest: int, highest: int, why: String = "") -> void:
	lo = lowest
	hi = highest
	range_text = why


func set_editable(on: bool, why_not: String = "") -> void:
	editable = on
	display.disabled = false
	display.mouse_default_cursor_shape = Control.CURSOR_IBEAM if on else Control.CURSOR_ARROW
	if not on:
		display.focus_mode = Control.FOCUS_NONE
		if not why_not.is_empty():
			display.tooltip_text = why_not
		elif display.tooltip_text.is_empty() or display.tooltip_text == "Click to change.":
			display.tooltip_text = "Only this hero's player or the DM can change this."
	elif display.tooltip_text.is_empty():
		display.tooltip_text = "Click to change."


func set_text(t: String) -> void:
	text = t
	if not _editing:
		display.text = t


## Turns the value into a box (no-op when it isn't editable).
func begin() -> void:
	if not editable or _editing:
		return
	_editing = true
	box.text = text
	box.custom_minimum_size = Vector2(maxf(display.size.x, 56.0), display.size.y)
	display.visible = false
	box.visible = true
	box.grab_focus()
	box.select_all()


func is_editing() -> bool:
	return _editing


func _on_box_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"ui_cancel"):
		box.accept_event()
		_finish(false)


func _finish(save: bool) -> void:
	if not _editing:
		return
	_editing = false
	var typed := box.text.strip_edges()
	box.visible = false
	display.visible = true
	if not save or typed == text:
		return
	if not numeric:
		committed.emit(typed)
		return
	var n: Variant = _parse(typed)
	if n == null:
		Bus.toast("\"%s\" isn't a number. Type a number like 14, or a sum like =12+2." % typed, Bus.WARNING)
		return
	var v := int(n)
	if v < lo or v > hi:
		if not dm:
			Bus.toast("%s %s" % [("%d is outside %d-%d." % [v, lo, hi]), range_text], Bus.WARNING)
			return
		Bus.toast("%d is beyond the usual %d-%d: saved as your call (marked on the sheet)." % [v, lo, hi], Bus.INFO)
	committed.emit(v)


## A number, or a sum like "=12+3" / "12-2" (digits, + and - only). Null when it isn't one.
static func _parse(t: String) -> Variant:
	var s := t.trim_prefix("=").replace(" ", "")
	if s.is_valid_int():
		return s.to_int()
	var total := 0
	var term := ""
	var sign := 1
	for i in range(s.length()):
		var ch := s[i]
		if ch == "+" or ch == "-":
			if not term.is_empty():
				if not term.is_valid_int():
					return null
				total += sign * term.to_int()
			elif i > 0:
				return null
			sign = -1 if ch == "-" else 1
			term = ""
		else:
			term += ch
	if term.is_empty() or not term.is_valid_int():
		return null
	return total + sign * term.to_int()
