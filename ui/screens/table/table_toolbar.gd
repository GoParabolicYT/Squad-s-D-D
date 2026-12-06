class_name TableToolbar
extends VBoxContainer
## The table's tool palette (Phase 7.14): select, move, ruler, area templates, ping, draw, and for the DM
## walls and fog reveal, plus the view toggles (top-down, follow my token, photo, "Look here").
##
## Self-contained: it lays itself out inside whatever its parent gives it (made to sit in
## `table_frame.tool_slot`), never positions itself on the screen, and talks to the table only through the
## TableView passed to `attach()`. Tool options appear in a second row for the tool in use (template shape
## and size, wall kind, drawing colour), and the ruler/move distance reads out at the end of the row.

signal tool_picked(tool: StringName)

const TOOL_INFO := {
	&"select": {"text": "Select", "glyph": "◇", "tip": "Select and drag tokens. Shift+click adds, drag on empty floor for a box.  [1]"},
	&"move": {"text": "Move", "glyph": "➜", "tip": "Select your token, click squares to lay a path, then Enter or right-click to go.  [2]"},
	&"ruler": {"text": "Ruler", "glyph": "⟷", "tip": "Measure: drag from one square to another; Space starts a new leg, Esc clears.  [3]"},
	&"template": {"text": "Area", "glyph": "◎", "tip": "Spell areas: click the origin, then aim. Tokens inside light up.  [4]"},
	&"ping": {"text": "Ping", "glyph": "✦", "tip": "Ping a spot for everyone (Alt+click works with any tool).  [5]"},
	&"draw": {"text": "Draw", "glyph": "✎", "tip": "Draw on the table. Strokes fade unless 'Keep' is on.  [6]"},
	&"wall": {"text": "Walls", "glyph": "▥", "tip": "DM: drag to build walls, doors and windows.  [7]"},
	&"fog": {"text": "Reveal", "glyph": "☀", "tip": "DM: drag a box to reveal that part of the map to the players.  [8]"},
	&"prop": {"text": "Props", "glyph": "♜", "tip": "DM: build the scene from the prop palette. R turns, [ ] resize, Ctrl+D copies, Del removes, G snaps.  [9]"},
}
const SHAPES := ["sphere", "cone", "cube", "cylinder", "line"]
const WALL_KINDS := ["wall", "door", "window", "secret", "one_way", "curtain", "invisible"]
const INKS := ["e3ac5c", "e2735f", "86c48f", "92b6e6", "efe5cf"]

var view: TableView
var tool_row: HBoxContainer
var option_row: HBoxContainer
var readout: Label
var _buttons: Dictionary = {}        # tool -> Button
var _group := ButtonGroup.new()
var _shape_pick: OptionButton
var _size_pick: SpinBox
var _wall_pick: OptionButton
var _ink_row: HBoxContainer
var _keep: CheckBox
var _prop_hint: Label
var _tactical: Button
var _follow: Button
var _photo: Button
var _look: Button
## Undo and Redo, for everyone at the table: each says what it would undo or redo (or why it can't) and is
## greyed out when there's nothing in reach (the store decides how far: 25 steps either way).
var undo_button: Button
var redo_button: Button
var _store: StateStore  # whose history the two buttons follow


func _init() -> void:
	add_theme_constant_override("separation", UiTokens.SPACE_1)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tool_row = HBoxContainer.new()
	tool_row.add_theme_constant_override("separation", UiTokens.SPACE_1)
	add_child(tool_row)
	for t: StringName in TableController.TOOLS:
		var info: Dictionary = TOOL_INFO.get(t, {"text": String(t), "glyph": "", "tip": ""})
		var b := Button.new()
		b.name = "Tool_" + String(t)
		b.text = "%s %s" % [info["glyph"], info["text"]]
		b.tooltip_text = String(info["tip"])
		b.toggle_mode = true
		b.button_group = _group
		b.theme_type_variation = &"FlatButton"
		b.custom_minimum_size = Vector2(0, UiTokens.TARGET_MIN)
		_mark_pressed(b)
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(_on_tool.bind(t))
		tool_row.add_child(b)
		_buttons[t] = b
	tool_row.add_child(_separator())
	_tactical = _toggle("▦ Top-down", "Switch between the tilted diorama and a flat tactical view.  [T]", _on_tactical)
	_follow = _toggle("⌖ Follow", "Keep the camera on your token.  [F]", _on_follow)
	_photo = _toggle("◐ Photo", "Photo mode: low angle, depth of field, no tool marks.  [P]", _on_photo)
	_look = Button.new()
	_look.text = "☉ Look here"
	_look.tooltip_text = "DM: glide every player's camera to what you're looking at."
	_look.theme_type_variation = &"FlatButton"
	_look.custom_minimum_size = Vector2(0, UiTokens.TARGET_MIN)
	_look.focus_mode = Control.FOCUS_NONE
	_look.pressed.connect(_on_look_here)
	tool_row.add_child(_look)
	tool_row.add_child(_separator())
	undo_button = _action("Undo", "↶ Undo", _on_undo)
	redo_button = _action("Redo", "↷ Redo", _on_redo)
	_refresh_undo()
	option_row = HBoxContainer.new()
	option_row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	add_child(option_row)
	_shape_pick = OptionButton.new()
	_shape_pick.tooltip_text = "Area shape"
	for sh: String in SHAPES:
		_shape_pick.add_item(sh.capitalize())
	_shape_pick.item_selected.connect(_on_shape)
	option_row.add_child(_shape_pick)
	_size_pick = SpinBox.new()
	_size_pick.min_value = 5
	_size_pick.max_value = 120
	_size_pick.step = 5
	_size_pick.value = 20
	_size_pick.suffix = "ft"
	_size_pick.tooltip_text = "Radius, or length for cones and lines"
	_size_pick.value_changed.connect(_on_size)
	option_row.add_child(_size_pick)
	_wall_pick = OptionButton.new()
	_wall_pick.tooltip_text = "What the next wall segment is"
	for k: String in WALL_KINDS:
		_wall_pick.add_item(k.replace("_", "-").capitalize())
	_wall_pick.item_selected.connect(_on_wall_kind)
	option_row.add_child(_wall_pick)
	_ink_row = HBoxContainer.new()
	_ink_row.add_theme_constant_override("separation", UiTokens.SPACE_1)
	for ink: String in INKS:
		var sw := Button.new()
		sw.custom_minimum_size = Vector2(28, 28)
		sw.tooltip_text = "Ink"
		sw.focus_mode = Control.FOCUS_NONE
		var box := StyleBoxFlat.new()
		box.bg_color = Color(ink)
		box.set_corner_radius_all(14)
		box.set_border_width_all(2)
		box.border_color = Color(0, 0, 0, 0.5)
		sw.add_theme_stylebox_override("normal", box)
		var hov := box.duplicate() as StyleBoxFlat
		hov.border_color = UiTokens.GOLD_BRIGHT
		sw.add_theme_stylebox_override("hover", hov)
		sw.add_theme_stylebox_override("pressed", hov)
		sw.pressed.connect(_on_ink.bind(ink))
		_ink_row.add_child(sw)
	option_row.add_child(_ink_row)
	_keep = CheckBox.new()
	_keep.text = "Keep"
	_keep.tooltip_text = "Keep drawings instead of letting them fade"
	_keep.toggled.connect(_on_keep)
	option_row.add_child(_keep)
	_prop_hint = Label.new()
	_prop_hint.theme_type_variation = &"Caption"
	_prop_hint.text = "Click to place · drag to move · R turn · [ ] size · Ctrl+D copy · Del remove · G snap · Esc put down"
	option_row.add_child(_prop_hint)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	option_row.add_child(spacer)
	readout = Label.new()
	readout.name = "Readout"
	readout.theme_type_variation = &"Value"
	readout.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	option_row.add_child(readout)


## Connects to a table view (call after the view is bound to its link). Safe to call again.
func attach(v: TableView) -> void:
	detach()
	view = v
	view.controller.tool_changed.connect(_on_tool_changed)
	view.controller.measured.connect(_on_measured)
	view.map_changed.connect(_on_map_changed)
	_on_map_changed(view.map_id)
	_on_tool_changed(view.controller.tool)


func detach() -> void:
	if _store != null and _store.history_changed.is_connected(_refresh_undo):
		_store.history_changed.disconnect(_refresh_undo)
	_store = null
	if view == null or not is_instance_valid(view):
		view = null
		return
	if view.controller.tool_changed.is_connected(_on_tool_changed):
		view.controller.tool_changed.disconnect(_on_tool_changed)
		view.controller.measured.disconnect(_on_measured)
		view.map_changed.disconnect(_on_map_changed)
	view = null


func _exit_tree() -> void:
	detach()


func is_dm() -> bool:
	return view != null and view.link != null and view.link.is_dm


# ------------------------------------------------------------------------------------------------ building

func _toggle(text: String, tip: String, handler: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.toggle_mode = true
	b.theme_type_variation = &"FlatButton"
	b.custom_minimum_size = Vector2(0, UiTokens.TARGET_MIN)
	b.focus_mode = Control.FOCUS_NONE
	_mark_pressed(b)
	b.toggled.connect(handler)
	tool_row.add_child(b)
	return b


## A plain action button in the tool row (not a toggle).
func _action(node_name: String, text: String, handler: Callable) -> Button:
	var b := Button.new()
	b.name = node_name
	b.text = text
	b.theme_type_variation = &"FlatButton"
	b.custom_minimum_size = Vector2(0, UiTokens.TARGET_MIN)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(handler)
	tool_row.add_child(b)
	return b


## The tool in use: a gilt-edged tile with bright text (FlatButton alone has no "pressed" look).
static func _mark_pressed(b: Button) -> void:
	var on := StyleBoxFlat.new()
	on.bg_color = Color(UiTokens.GOLD_DEEP, 0.55)
	on.border_color = UiTokens.GOLD
	on.set_border_width_all(1)
	on.set_corner_radius_all(UiTokens.RADIUS_M)
	on.content_margin_left = UiTokens.SPACE_3
	on.content_margin_right = UiTokens.SPACE_3
	b.add_theme_stylebox_override("pressed", on)
	b.add_theme_stylebox_override("hover_pressed", on)
	b.add_theme_color_override("font_pressed_color", UiTokens.GOLD_BRIGHT)
	b.add_theme_color_override("font_hover_pressed_color", UiTokens.GOLD_BRIGHT)


static func _separator() -> VSeparator:
	var s := VSeparator.new()
	s.custom_minimum_size = Vector2(UiTokens.SPACE_2, 0)
	return s


# ------------------------------------------------------------------------------------------------ events

func _on_tool(t: StringName) -> void:
	if view == null:
		return
	view.controller.set_tool(t)
	tool_picked.emit(t)


func _on_tool_changed(t: StringName) -> void:
	for k: StringName in _buttons:
		(_buttons[k] as Button).set_pressed_no_signal(k == t)
	_shape_pick.visible = t == TableController.TEMPLATE
	_size_pick.visible = t == TableController.TEMPLATE
	_wall_pick.visible = t == TableController.WALL
	_ink_row.visible = t == TableController.DRAW
	_keep.visible = t == TableController.DRAW
	_prop_hint.visible = t == TableController.PROP
	if view != null:
		_shape_pick.select(maxi(SHAPES.find(view.controller.template_shape), 0))
		_size_pick.set_value_no_signal(view.controller.template_size_ft)
		_wall_pick.select(maxi(WALL_KINDS.find(view.controller.wall_kind), 0))
		_keep.set_pressed_no_signal(view.controller.permanent_drawings)
	readout.text = ""


func _on_map_changed(_id: String) -> void:
	var dm := is_dm()
	for t: StringName in TableController.DM_TOOLS:
		(_buttons[t] as Button).visible = dm
	_look.visible = dm
	if view != null:
		_tactical.set_pressed_no_signal(view.camera.tactical)
		_photo.set_pressed_no_signal(view.camera.photo)


## Keeps the view toggles honest when the keyboard (T, F, P) changes them, and the Undo/Redo buttons on the
## table's current store (the practice table's own, or the seat's at a hosted table).
func _process(_delta: float) -> void:
	if view == null or not is_instance_valid(view):
		return
	_tactical.set_pressed_no_signal(view.camera.tactical)
	_photo.set_pressed_no_signal(view.camera.photo)
	_follow.set_pressed_no_signal(view.camera.follow != null)
	var store: StateStore = view.link.store if view.link != null else null
	if store != _store:
		_follow_store(store)


func _on_undo() -> void:
	if view != null:
		view.controller.undo(false)


func _on_redo() -> void:
	if view != null:
		view.controller.undo(true)


func _follow_store(store: StateStore) -> void:
	if _store != null and _store.history_changed.is_connected(_refresh_undo):
		_store.history_changed.disconnect(_refresh_undo)
	_store = store
	if _store != null:
		_store.history_changed.connect(_refresh_undo)
	_refresh_undo()


## Labels the two buttons from the history: "Undo: Moved Greythorn  [Ctrl+Z]", or why it's unavailable.
func _refresh_undo() -> void:
	if undo_button == null:
		return
	if _store == null or view == null or view.link == null:
		undo_button.disabled = true
		redo_button.disabled = true
		undo_button.tooltip_text = "Nothing to undo yet."
		redo_button.tooltip_text = "Nothing to redo yet."
		return
	var role := CommandContext.DM if view.link.is_dm else CommandContext.PLAYER
	var u := _store.undo_target(view.link.actor, role)
	undo_button.disabled = not u.ok
	undo_button.tooltip_text = ("Undo: %s  [%s]" % [_store.describe_tx(u.value as Dictionary), Settings.shortcut_text("input/undo")]) if u.ok else u.message
	var r := _store.redo_target(view.link.actor)
	redo_button.disabled = not r.ok
	redo_button.tooltip_text = ("Redo: %s  [%s]" % [_store.describe_tx(r.value as Dictionary), Settings.shortcut_text("input/redo")]) if r.ok else r.message


func _on_measured(text: String) -> void:
	readout.text = text


func _on_shape(i: int) -> void:
	if view != null:
		view.controller.template_shape = SHAPES[i]


func _on_size(v: float) -> void:
	if view != null:
		view.controller.template_size_ft = v


func _on_wall_kind(i: int) -> void:
	if view != null:
		view.controller.wall_kind = WALL_KINDS[i]


func _on_ink(ink: String) -> void:
	if view != null:
		view.controller.draw_color = ink


func _on_keep(on: bool) -> void:
	if view != null:
		view.controller.permanent_drawings = on


func _on_tactical(on: bool) -> void:
	if view != null:
		view.camera.set_tactical(on)


func _on_follow(on: bool) -> void:
	if view == null:
		return
	if on != (view.camera.follow != null):
		view.controller.follow_mine()


func _on_photo(on: bool) -> void:
	if view != null:
		view.camera.set_photo(on)
		view.overlay.visible = not on


func _on_look_here() -> void:
	if view == null:
		return
	var at := view.cell_of(view.camera.target)
	view.request(TableModule.LOOK, {"map": view.map_id, "x": at.x, "y": at.y, "zoom": view.camera.distance})
