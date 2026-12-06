class_name SheetPanel
extends PanelContainer
## The character sheet as a side panel or drawer (the table's "my sheet", D2-SYS-10): the whole sheet,
## compact, beside the board. A slim bar (name, Open full sheet, Close) over a SheetView in compact mode
## (header with portrait, HP and XP, then every tab).
##
##   var panel := SheetPanel.new()
##   panel.setup(HeroLinks.current(), character_id)   # the table's link while a table is open
##   add_child(panel)                                  # size it: min 380 x 480, preferred 460 wide
##   panel.closed.connect(...)                         # Close or Esc (while the mouse or focus is inside)
##
## Edit rights follow the link: the DM edits everything, a player their own hero (others read-only).
## Rolls go through the link (the table's dice on the DM's PC); listen to panel.link.rolled for results.
## Unconnected, open_full_requested opens the "sheet" route and level_up_requested / rest_requested open
## LevelUpDialog / RestDialog here; connect them to handle those yourself.

signal closed
signal open_full_requested(character_id: String)
signal level_up_requested(character_id: String)
signal rest_requested(character_id: String, kind: String)

const MIN_SIZE := Vector2(380, 480)
const PREFERRED_WIDTH := 460
const MAX_WIDTH := 560

var link: SheetLink
var id := ""
var view: SheetView
var _title: Label
var _close: Button
var _open_full: Button


func setup(l: SheetLink, character_id: String) -> void:
	link = l
	id = character_id
	if view != null:
		view.setup(l, character_id, true)
		_update_title()


## Shows another hero in the same panel.
func set_character(character_id: String) -> void:
	id = character_id
	if view != null:
		view.set_character(character_id)
	_update_title()


## overview, combat, spells, inventory, features, notes or xp.
func show_tab(tab_id: String) -> void:
	if view != null:
		view.show_tab(tab_id)


func close() -> void:
	visible = false
	closed.emit()


func _init() -> void:
	custom_minimum_size = MIN_SIZE
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true


func _ready() -> void:
	var sb := ThemeFactory.box(Color(SheetStyle.VELLUM, 0.98), Color(SheetStyle.BRASS, 0.7), UiTokens.RADIUS_M, 1, 0, 0)
	sb.shadow_color = Color(0, 0, 0, 0.5)
	sb.shadow_size = 18
	add_theme_stylebox_override("panel", sb)
	add_child(SheetBackdrop.new())
	var margin := MarginContainer.new()
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_3)
	add_child(margin)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", UiTokens.SPACE_2)
	margin.add_child(col)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", UiTokens.SPACE_2)
	var head := VBoxContainer.new()
	head.add_theme_constant_override("separation", -2)
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(SheetStyle.banner("Character sheet", UiTokens.SIZE_CAPTION))
	_title = SheetStyle.label("", UiTokens.SIZE_SMALL, SheetStyle.muted())
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head.add_child(_title)
	bar.add_child(head)
	_open_full = Button.new()
	_open_full.text = "Open full sheet"
	SheetStyle.quiet_button(_open_full, UiTokens.GOLD)
	_open_full.tooltip_text = "The whole sheet as a screen."
	_open_full.pressed.connect(_on_open_full)
	bar.add_child(_open_full)
	_close = Button.new()
	_close.text = "×"
	SheetStyle.quiet_button(_close)
	_close.custom_minimum_size = Vector2(UiTokens.TARGET_MIN, UiTokens.TARGET_MIN)
	_close.tooltip_text = "Close (Esc)"
	_close.pressed.connect(close)
	bar.add_child(_close)
	col.add_child(bar)
	view = SheetView.new()
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	view.level_up_requested.connect(_on_level_up)
	view.rest_requested.connect(_on_rest)
	view.open_full_requested.connect(func(_c: String) -> void: _on_open_full())
	view.builder_requested.connect(func(c: String) -> void: Bus.go(&"builder", {"link": link, "id": c}))
	if link != null:
		view.setup(link, id, true)
	col.add_child(view)
	_update_title()


func _update_title() -> void:
	if _title == null or link == null:
		return
	var rec := link.record(id)
	_title.text = CharacterOps.name_of(rec) if not rec.is_empty() else "No character"


func _on_open_full() -> void:
	if open_full_requested.get_connections().is_empty():
		Bus.go(&"sheet", {"id": id, "link": link, "back_label": "Table", "tab": view.current_tab if view != null else "overview"})
	else:
		open_full_requested.emit(id)


func _on_level_up(c: String) -> void:
	if not level_up_requested.get_connections().is_empty():
		level_up_requested.emit(c)
		return
	var d := LevelUpDialog.new()
	d.setup(link, c)
	d.open()


func _on_rest(c: String, kind: String) -> void:
	if not rest_requested.get_connections().is_empty():
		rest_requested.emit(c, kind)
		return
	var d := RestDialog.new()
	d.setup(link, c, kind)
	d.open()


func _unhandled_input(event: InputEvent) -> void:
	if not visible or not event.is_action_pressed(&"ui_cancel"):
		return
	var focus := get_viewport().gui_get_focus_owner()
	var inside := get_global_rect().has_point(get_global_mouse_position()) or (focus != null and is_ancestor_of(focus))
	if inside:
		close()
		get_viewport().set_input_as_handled()
