class_name HandoutsPanel
extends DmPanel
## Handouts for the DM (Phase 9.5): see each one as the players will, give it to everyone or chosen players,
## take it back. A handout in a language shows real text only to characters who read it.

var _list: VBoxContainer
var _preview: VBoxContainer
var _selected := ""


func watches() -> PackedStringArray:
	return PackedStringArray([HandoutModule.ROOT, "session/roster"])


func build() -> void:
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.split_offset = 180
	add_child(split)
	_list = DmUi.column(2)
	var sc := DmUi.scroll(_list)
	sc.custom_minimum_size.x = 130
	split.add_child(sc)
	_preview = DmUi.column(UiTokens.SPACE_3)
	split.add_child(DmUi.scroll(_preview))


func refresh() -> void:
	var s := state()
	var all := HandoutModule.all(s)
	if not all.has(_selected):
		_selected = String(all.keys()[0]) if not all.is_empty() else ""
	DmUi.clear(_list)
	var ordered: Array = all.values()
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("order", 0)) < int(b.get("order", 0)))
	for h: Variant in ordered:
		var hd: Dictionary = h
		var b := DmUi.flat(("◉ " if not Vis.is_hidden(hd.get("vis")) else "") + String(hd.get("title", "")), func() -> void:
			_selected = String(hd["id"])
			refresh())
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		b.tooltip_text = "%s · %s" % [String(hd.get("kind", "")).capitalize(), Vis.describe(hd.get("vis"), DmUi.names(s))]
		if String(hd["id"]) == _selected:
			b.add_theme_color_override("font_color", UiTokens.ACCENT)
		_list.add_child(b)
	if ordered.is_empty():
		_list.add_child(DmUi.empty("No handouts yet."))
	DmUi.clear(_preview)
	if _selected.is_empty():
		return
	var h: Dictionary = all[_selected]
	var head := HFlowContainer.new()
	head.add_theme_constant_override("h_separation", 6)
	head.add_theme_constant_override("v_separation", 6)
	_preview.add_child(head)
	head.add_child(DmUi.vis_chip(h.get("vis"), DmUi.names(s)))
	if not String(h.get("language", "")).is_empty():
		head.add_child(DmUi.chip("In %s" % String(h["language"]).capitalize(), UiTokens.INFO, "Only characters who read it see the words."))
	head.add_child(DmUi.audience_menu("Give to ▾", s, func(v: Dictionary) -> void: request(HandoutModule.REVEAL, {"id": _selected, "to": v})))
	if not Vis.is_hidden(h.get("vis")):
		head.add_child(DmUi.flat("Take back", func() -> void: request(HandoutModule.HIDE, {"id": _selected, "from": Vis.everyone()})))
	var card := HandoutCard.new(h)
	card.custom_minimum_size = Vector2(240, 200)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preview.add_child(card)
	if not String(h.get("notes", "")).is_empty():
		_preview.add_child(DmUi.header("DM notes"))
		_preview.add_child(DmUi.label(String(h["notes"]), &"Muted", true))
