class_name Modal
extends Control
## A dialog over a dimmed screen: a title, a message, any controls in `body`, and buttons.
##
## Esc cancels (when `dismissable`). Keyboard focus stays inside until it closes, then returns to where
## it was. The app shell keeps a layer for dialogs (group "lantern_modal_layer"); without one, for
## example in tests, a dialog opens on the window root.

signal closed(accepted: bool)

const LAYER_GROUP := &"lantern_modal_layer"
const OPEN_GROUP := &"lantern_modal"
const WIDTH := 480

var dismissable := true
var body: VBoxContainer
var buttons: HBoxContainer

var _card: PanelContainer
var _title: Label
var _message: Label
var _focus_first: Control
var _return_focus: Control
var _closing := false


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(_on_dim_input)
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	_card = PanelContainer.new()
	_card.theme_type_variation = &"Card"
	_card.custom_minimum_size.x = WIDTH
	center.add_child(_card)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", UiTokens.SPACE_4)
	_card.add_child(column)
	_title = Label.new()
	_title.theme_type_variation = &"H2"
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_title)
	_message = Label.new()
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message.custom_minimum_size.x = WIDTH - 2 * UiTokens.SPACE_5
	_message.theme_type_variation = &"Muted"
	_message.visible = false
	column.add_child(_message)
	body = VBoxContainer.new()
	column.add_child(body)
	buttons = HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override("separation", UiTokens.SPACE_2)
	column.add_child(buttons)


func set_title(text: String) -> void:
	_title.text = text


func set_message(text: String) -> void:
	_message.text = text
	_message.visible = not text.is_empty()


## Adds a button that closes the dialog. `accepted` is what `closed` reports. `variation` is a theme
## type variation such as &"PrimaryButton" or &"DangerButton".
func add_button(text: String, accepted: bool, variation: StringName = &"", focus_first: bool = false) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = variation
	b.custom_minimum_size = Vector2(110, UiTokens.TARGET_MIN)
	b.pressed.connect(close.bind(accepted))
	buttons.add_child(b)
	if focus_first or _focus_first == null:
		_focus_first = b
	return b


## Shows the dialog on the app's dialog layer (or on `parent`).
func open(parent: Node = null) -> void:
	var host := parent
	if host == null:
		var tree := Engine.get_main_loop() as SceneTree
		host = tree.get_first_node_in_group(LAYER_GROUP)
		if host == null:
			host = tree.root
	host.add_child(self)
	add_to_group(OPEN_GROUP)
	_return_focus = get_viewport().gui_get_focus_owner()
	get_viewport().gui_focus_changed.connect(_on_focus_changed)
	if _focus_first != null:
		_focus_first.grab_focus.call_deferred()
	modulate.a = 0.0
	var t := UiTokens.dur(UiTokens.DUR_FAST)
	UiTokens.tween(self).tween_property(self, "modulate:a", 1.0, t)


func close(accepted: bool = false) -> void:
	if _closing:
		return
	_closing = true
	remove_from_group(OPEN_GROUP)
	if get_viewport().gui_focus_changed.is_connected(_on_focus_changed):
		get_viewport().gui_focus_changed.disconnect(_on_focus_changed)
	closed.emit(accepted)
	if is_instance_valid(_return_focus) and _return_focus.is_inside_tree() and _return_focus.is_visible_in_tree():
		_return_focus.grab_focus()
	var t := UiTokens.dur(UiTokens.DUR_FAST)
	if t <= 0.0:
		queue_free()
		return
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tw := UiTokens.tween(self)
	tw.tween_property(self, "modulate:a", 0.0, t)
	tw.tween_callback(queue_free)


func is_top() -> bool:
	var open_now := get_tree().get_nodes_in_group(OPEN_GROUP)
	return not open_now.is_empty() and open_now[open_now.size() - 1] == self


func _input(event: InputEvent) -> void:
	if _closing or not is_top():
		return
	if event.is_action_pressed(&"ui_cancel") and not event.is_echo():
		get_viewport().set_input_as_handled()
		if dismissable:
			close(false)


func _on_dim_input(event: InputEvent) -> void:
	var click := event as InputEventMouseButton
	if dismissable and click != null and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
		close(false)


## Keeps keyboard focus inside the dialog while it's the top one.
func _on_focus_changed(focused: Control) -> void:
	if _closing or not is_top() or focused == null or is_ancestor_of(focused):
		return
	if _focus_first != null:
		_focus_first.grab_focus.call_deferred()
