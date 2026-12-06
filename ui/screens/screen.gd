class_name Screen
extends Control
## Base for every full-window screen the Router shows. A screen asks for other screens and toasts through
## Bus, so it never needs to know who shows it.

## The screen has drawn its first real frame (its 3D loaded and rendered): the loading screen over it
## (ScreenTransition) may fade out. Screens whose content arrives late emit it and override is_ready_to_show.
signal ready_to_show

var screen_id: StringName = &""
var params: Dictionary = {}


## False while the screen is still putting itself together under the loading screen.
func is_ready_to_show() -> bool:
	return true


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


## Shown for the first time; `params` is set.
func on_enter() -> void:
	pass


## Shown again after the screen above it closed.
func on_resume() -> void:
	pass


## About to be removed for good.
func on_exit() -> void:
	pass


## Esc or Back. Return true when the screen handled it itself (for example, it closed a panel).
func handle_back() -> bool:
	return false


## The control that gets keyboard focus when the screen appears.
func default_focus() -> Control:
	return null


# ------------------------------------------------------------------------------------------------ helpers

## The usual layout: a full-window column whose first row is a top bar. Returns the column; the bar's
## row (for buttons on the right) is `bar_row`.
var bar_row: HBoxContainer


func layout_with_bar(title_text: String, back_label: String = "Back") -> VBoxContainer:
	var column := VBoxContainer.new()
	column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	column.add_theme_constant_override("separation", 0)
	add_child(column)
	bar_row = top_bar(column, title_text, back_label)
	return column


## A top bar with "← label" on the left and a title. Returns the bar's row, for adding buttons on the right.
func top_bar(parent: Control, title_text: String, back_label: String = "Back") -> HBoxContainer:
	var bar := PanelContainer.new()
	bar.theme_type_variation = &"TopBar"
	parent.add_child(bar)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_4)
	bar.add_child(row)
	var back := Button.new()
	back.name = "Back"
	back.text = "←  " + back_label
	back.theme_type_variation = &"FlatButton"
	back.tooltip_text = "Esc"
	back.custom_minimum_size.y = UiTokens.TARGET_MIN
	back.pressed.connect(Bus.back)
	row.add_child(back)
	var title := Label.new()
	title.text = title_text
	title.theme_type_variation = &"H3"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(title)
	return row


static func label(text: String, variation: StringName = &"", wrap: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = variation
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


static func button(text: String, variation: StringName = &"", on_press: Callable = Callable()) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = variation
	b.custom_minimum_size.y = UiTokens.TARGET_MIN
	if on_press.is_valid():
		b.pressed.connect(on_press)
	return b


static func card(title_text: String = "") -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"Card"
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", UiTokens.SPACE_3)
	panel.add_child(column)
	if not title_text.is_empty():
		column.add_child(label(title_text, &"H3"))
	return column


## The card's outer panel, for adding a card made by `card` to a layout.
static func panel_of(column: VBoxContainer) -> Control:
	return column.get_parent() as Control
