class_name ClocksPanel
extends DmPanel
## Progress clocks (campaign feature C5): click a clock to tick it, right-click to tick back. A full clock
## turns red and raises an alert. Clocks are DM-only until revealed.

var _grid: HFlowContainer
var _new_name: LineEdit
var _new_size: OptionButton


func watches() -> PackedStringArray:
	return PackedStringArray([TrackModule.TRACKS, "session/roster"])


func build() -> void:
	var top := DmUi.row(6)
	add_child(top)
	_new_name = LineEdit.new()
	_new_name.placeholder_text = "New clock, e.g. \"The river floods\""
	_new_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_new_name.text_submitted.connect(func(_t: String) -> void: _create())
	top.add_child(_new_name)
	_new_size = OptionButton.new()
	_new_size.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	for n: int in [4, 6, 8]:
		_new_size.add_item("%d segments" % n)
	_new_size.selected = 1
	top.add_child(_new_size)
	top.add_child(DmUi.button("+ Add", _create))
	_grid = HFlowContainer.new()
	_grid.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	_grid.add_theme_constant_override("v_separation", UiTokens.SPACE_3)
	add_child(DmUi.scroll(_grid))


func refresh() -> void:
	DmUi.clear(_grid)
	var s := state()
	var names := DmUi.names(s)
	var clocks: Array = TrackMath.ranked(TrackModule.all(s), "clock")
	clocks.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("order", 0)) < int(b.get("order", 0)))
	for t: Variant in clocks:
		var td: Dictionary = t
		var id := String(td["id"])
		var card := DmUi.item_box(TrackMath.is_full(td))
		card.custom_minimum_size.x = 150
		var c := DmUi.column(4)
		card.add_child(c)
		var face := ClockFace.new()
		face.custom_minimum_size = Vector2(84, 84)
		face.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		var r := TrackMath.range_of(td)
		face.set_value(int(td.get("value", 0)) - r.x, r.y - r.x)
		face.ticked.connect(func(by: int) -> void: request(TrackModule.ADJUST, {"id": id, "by": by}))
		c.add_child(face)
		var name_label := DmUi.label(String(td.get("name", "")), &"", true)
		name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		name_label.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
		c.add_child(name_label)
		var foot := DmUi.row(4)
		foot.alignment = BoxContainer.ALIGNMENT_CENTER
		c.add_child(foot)
		foot.add_child(DmUi.small("%d/%d" % [int(td.get("value", 0)), r.y], UiTokens.SIZE_CAPTION, &"Caption"))
		foot.add_child(DmUi.vis_chip(td.get("vis"), names))
		var reveal := DmUi.audience_menu("Show ▾", s, func(v: Dictionary) -> void: request(TrackModule.REVEAL, {"id": id, "to": v, "display": "exact"}), "Show this clock to players")
		reveal.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		c.add_child(reveal)
		_grid.add_child(card)
	if clocks.is_empty():
		_grid.add_child(DmUi.empty("No clocks yet. A clock counts toward something happening: name it above and tick it as the story moves."))


func _create() -> void:
	var t := _new_name.text.strip_edges()
	if t.is_empty():
		_new_name.grab_focus()
		return
	if request(TrackModule.CREATE, {"preset": "clock", "name": t, "max": [4, 6, 8][maxi(_new_size.selected, 0)]}).ok:
		_new_name.text = ""
