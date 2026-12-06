class_name HandoutGallery
extends HSplitContainer
## Every handout a player has been given (Phase 9.5): a grid of small cards on the left, the chosen one full
## size on the right. Fed with the player's projected state, so handouts in a language they can't read
## arrive as glyphs and nothing they haven't been given is ever here.

var _grid: HFlowContainer
var _viewer: VBoxContainer
var _selected := ""
var _handouts: Dictionary = {}


func _init() -> void:
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split_offset = 260
	_grid = HFlowContainer.new()
	_grid.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	_grid.add_theme_constant_override("v_separation", UiTokens.SPACE_3)
	var left := DmUi.scroll(_grid)
	left.custom_minimum_size.x = 470
	left.size_flags_horizontal = Control.SIZE_FILL  # the open handout takes the rest
	add_child(left)
	_viewer = DmUi.column(UiTokens.SPACE_3)
	add_child(DmUi.scroll(_viewer))


## Shows the handouts in `state` (already projected for the viewer).
func show_state(state: Dictionary) -> void:
	_handouts = HandoutModule.all(state)
	if not _handouts.has(_selected):
		_selected = ""
	var ordered: Array = _handouts.values()
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("order", 0)) > int(b.get("order", 0)))
	if _selected.is_empty() and not ordered.is_empty():
		_selected = String((ordered[0] as Dictionary)["id"])
	DmUi.clear(_grid)
	for h: Variant in ordered:
		var hd: Dictionary = h
		var card := HandoutCard.new(hd, true)
		card.custom_minimum_size = Vector2(220, 140)
		card.mouse_filter = Control.MOUSE_FILTER_STOP
		card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		card.tooltip_text = String(hd.get("title", ""))
		var id := String(hd["id"])
		card.gui_input.connect(func(e: InputEvent) -> void:
			if e is InputEventMouseButton and (e as InputEventMouseButton).pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
				_selected = id
				_show_selected())
		if id == _selected:
			card.modulate = Color(1.0, 1.0, 1.0)
		else:
			card.modulate = Color(0.82, 0.82, 0.82)
		_grid.add_child(card)
	if ordered.is_empty():
		_grid.add_child(DmUi.empty("No handouts yet. Letters, maps and items the DM gives you appear here."))
	_show_selected()


func _show_selected() -> void:
	DmUi.clear(_viewer)
	for c: Node in _grid.get_children():
		if c is HandoutCard:
			(c as HandoutCard).modulate = Color(1, 1, 1) if String((c as HandoutCard).handout.get("id", "")) == _selected else Color(0.82, 0.82, 0.82)
	if _selected.is_empty():
		return
	var h: Dictionary = _handouts[_selected]
	var card := HandoutCard.new(h)
	card.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	card.custom_minimum_size.x = 440
	_viewer.add_child(card)
