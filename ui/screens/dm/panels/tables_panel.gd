class_name TablesPanel
extends DmPanel
## Random tables (Phase 9.9): pick a generator (names, taverns, loot, trinkets, rumours, weather...), roll it
## secretly (only the DM sees it) or openly (the table sees it), and keep the last rolls at hand.

var _filter: LineEdit
var _list: ItemList
var _times: SpinBox
var _log: VBoxContainer
var _ids: Array[String] = []
var _selected := ""


func watches() -> PackedStringArray:
	return PackedStringArray(["tables"])


func build() -> void:
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.split_offset = 170
	add_child(split)
	var left := DmUi.column(4)
	left.custom_minimum_size.x = 140
	split.add_child(left)
	_filter = LineEdit.new()
	_filter.placeholder_text = "Find a table"
	_filter.clear_button_enabled = true
	_filter.text_changed.connect(func(_t: String) -> void: _fill_list())
	left.add_child(_filter)
	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	_list.item_selected.connect(func(i: int) -> void:
		_selected = _ids[i] if i < _ids.size() else "")
	_list.item_activated.connect(func(_i: int) -> void: _roll(true))
	left.add_child(_list)
	var right := DmUi.column(UiTokens.SPACE_2)
	split.add_child(right)
	var buttons := HFlowContainer.new()
	buttons.add_theme_constant_override("h_separation", 6)
	buttons.add_theme_constant_override("v_separation", 6)
	right.add_child(buttons)
	buttons.add_child(DmUi.button("Secret roll", func() -> void: _roll(true), &"PrimaryButton", "Only you see the result (double-click a table does this too)"))
	buttons.add_child(DmUi.button("Open roll", func() -> void: _roll(false), &"", "Everyone at the table sees the result"))
	_times = SpinBox.new()
	_times.min_value = 1
	_times.max_value = RandomTableModule.MAX_TIMES
	_times.value = 1
	_times.tooltip_text = "How many results"
	_times.prefix = "×"
	buttons.add_child(_times)
	_log = DmUi.column(UiTokens.SPACE_2)
	right.add_child(DmUi.scroll(_log))
	_fill_list()


func refresh() -> void:
	DmUi.clear(_log)
	var s := state()
	var entries: Array = RandomTableModule.log_entries(s)
	for i in range(entries.size() - 1, maxi(entries.size() - 20, 0) - 1, -1):
		var e: Dictionary = entries[i]
		var box := DmUi.item_box(i == entries.size() - 1)
		var c := DmUi.column(2)
		box.add_child(c)
		var head := DmUi.row(6)
		c.add_child(head)
		var n := DmUi.small(String(e.get("name", "")), UiTokens.SIZE_CAPTION, &"Caption")
		n.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(n)
		var secret := bool(e.get("secret", true))
		head.add_child(DmUi.chip("Secret" if secret else "Open", UiTokens.TEXT_FAINT if secret else UiTokens.SUCCESS,
			"Only you saw this." if secret else "The table saw this."))
		var text := String(e.get("text", ""))
		head.add_child(DmUi.flat("Copy", func() -> void: _copy(text), "Copy the result"))
		var body := DmUi.label(text, &"", true)
		body.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
		body.tooltip_text = _rolls_tip(e.get("rolls", []))
		body.mouse_filter = Control.MOUSE_FILTER_STOP
		c.add_child(body)
		_log.add_child(box)
	if entries.is_empty():
		_log.add_child(DmUi.empty("Pick a table on the left and roll. Secret rolls stay with you; open rolls show to the table."))
	_fill_list()


func _fill_list() -> void:
	var keep := _selected
	_list.clear()
	_ids.clear()
	var q := _filter.text.strip_edges().to_lower()
	var category := ""
	for t: Variant in RandomTableModule.list(state()):
		var td: Dictionary = t
		var name := String(td.get("name", ""))
		if not q.is_empty() and not name.to_lower().contains(q) and not String(td.get("category", "")).to_lower().contains(q):
			continue
		if String(td.get("category", "")) != category:
			category = String(td.get("category", ""))
			var h := _list.add_item(category.to_upper())
			_list.set_item_disabled(h, true)
			_list.set_item_selectable(h, false)
			_list.set_item_custom_fg_color(h, UiTokens.TEXT_FAINT)
			_ids.append("")
		var i := _list.add_item("  " + name + ("  ★" if bool(td.get("custom", false)) else ""))
		_list.set_item_tooltip(i, "%s%s" % [name, ("  (" + String(td["dice"]) + ")") if not String(td.get("dice", "")).is_empty() else ""])
		_ids.append(String(td["id"]))
		if String(td["id"]) == keep:
			_list.select(i)
	_selected = keep if _ids.has(keep) else ""


func _roll(secret: bool) -> void:
	if _selected.is_empty():
		DmUi.toast(self, "Pick a table to roll on first.")
		return
	request(RandomTableModule.ROLL, {"table": _selected, "secret": secret, "times": int(_times.value)})


func _copy(text: String) -> void:
	if is_inside_tree():
		Clipboard.copy(text)


static func _rolls_tip(rolls: Variant) -> String:
	var lines := PackedStringArray()
	for r: Variant in (rolls as Array if rolls is Array else []):
		var rd: Dictionary = r
		lines.append("%s: %s rolled %s" % [rd.get("table", ""), rd.get("dice", "pick"), rd.get("roll", "")])
	return "\n".join(lines)
