class_name TablesPanel
extends DmPanel
## Random tables (Phase 9.9): pick a generator (names, taverns, loot, trinkets, rumours, weather...), roll it
## secretly (only the DM sees it) or openly (the table sees it), and keep the last rolls at hand. A roll that
## lands on a fight (a road table, the prepared fights) offers "Set up this fight": the battle's setup opens
## with the monsters and their counts filled in. "New table" keeps the DM's own tables in the campaign.

var _filter: LineEdit
var _list: ItemList
var _times: SpinBox
var _log: VBoxContainer
var _ids: Array[String] = []
var _selected := ""
var _fights: VBoxContainer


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
		_selected = _ids[i] if i < _ids.size() else ""
		_fill_fights())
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
	buttons.add_child(DmUi.flat("New table", func() -> void: _edit_table(""), "Write your own table (one result per line)"))
	buttons.add_child(DmUi.flat("Edit", func() -> void: _edit_table(_selected), "Edit the selected campaign table"))
	_fights = DmUi.column(4)
	right.add_child(_fights)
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
		if e.get("encounter") is Dictionary:
			c.add_child(_fight_row(e["encounter"]))
		_log.add_child(box)
	if entries.is_empty():
		_log.add_child(DmUi.empty("Pick a table on the left and roll. Secret rolls stay with you; open rolls show to the table."))
	_fill_list()
	_fill_fights()


## A fight's monsters, its notes on hover, and "Set up this fight".
func _fight_row(enc: Dictionary) -> Control:
	var r := HFlowContainer.new()
	r.add_theme_constant_override("h_separation", 6)
	r.add_theme_constant_override("v_separation", 4)
	var what := DmUi.small("⚔ " + EncounterPrefill.describe(enc), UiTokens.SIZE_SMALL)
	what.add_theme_color_override("font_color", UiTokens.WARNING)
	what.tooltip_text = String(enc.get("notes", ""))
	what.mouse_filter = Control.MOUSE_FILTER_STOP
	what.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	what.custom_minimum_size.x = 120
	what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_child(what)
	r.add_child(DmUi.button("Set up this fight", func() -> void: set_up_fight(enc), &"PrimaryButton",
		"Opens the battle's setup with these monsters filled in (hidden until you reveal them)"))
	return r


## Queues the fight for the battle's setup and says where to go.
func set_up_fight(enc: Dictionary) -> void:
	var n := EncounterPrefill.offer(enc)
	if n == 0 or not is_inside_tree():
		return
	Bus.toast("%s is ready: start a fight from the table's Battle button and the monsters are filled in." % String(enc.get("name", "The fight")),
		Bus.SUCCESS, "Open the table", func() -> void: Bus.go(&"table"))


## The fights in the selected campaign table (the prepared fights): set one up without rolling.
func _fill_fights() -> void:
	if _fights == null:
		return
	DmUi.clear(_fights)
	var t := StoryUtil.dict_at(state(), RandomTableModule.CUSTOM + "/" + _selected) if not _selected.is_empty() else {}
	var listed := 0
	for e: Variant in t.get("entries", []):
		if not (e is Dictionary) or not ((e as Dictionary).get("encounter") is Dictionary):
			continue
		if listed == 0:
			_fights.add_child(DmUi.header("Fights in this table"))
		var enc: Dictionary = (e as Dictionary)["encounter"]
		var row := DmUi.row(6)
		var label := DmUi.small("%s: %s" % [String(enc.get("name", "Fight")), EncounterPrefill.describe(enc)], UiTokens.SIZE_SMALL)
		label.tooltip_text = String(enc.get("notes", ""))
		label.mouse_filter = Control.MOUSE_FILTER_STOP
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		label.custom_minimum_size.x = 80
		row.add_child(label)
		var rolled := RandomTables.new().roll_encounter(enc)
		row.add_child(DmUi.flat("Set up", func() -> void: set_up_fight(rolled), "Roll the counts and set this fight up"))
		_fights.add_child(row)
		listed += 1


## The table editor: a name, a category, and one result per line ("3 | text" gives a line weight 3).
func _edit_table(id: String) -> void:
	var t := StoryUtil.dict_at(state(), RandomTableModule.CUSTOM + "/" + id) if not id.is_empty() else {}
	if not id.is_empty() and t.is_empty():
		DmUi.toast(self, "Only your campaign's own tables (★) can be edited. Use New table to write one.")
		return
	var d := ConfirmationDialog.new()
	d.title = "Edit table" if not t.is_empty() else "New table"
	d.ok_button_text = "Save"
	var box := DmUi.column(UiTokens.SPACE_2)
	box.custom_minimum_size = Vector2(520, 420)
	d.add_child(box)
	var name_edit := LineEdit.new()
	name_edit.placeholder_text = "Name, e.g. \"Rumours at the inn\""
	name_edit.text = String(t.get("name", ""))
	name_edit.max_length = 80
	box.add_child(name_edit)
	var cat_edit := LineEdit.new()
	cat_edit.placeholder_text = "Category (Campaign)"
	cat_edit.text = String(t.get("category", "Campaign"))
	cat_edit.max_length = 40
	box.add_child(cat_edit)
	box.add_child(DmUi.small("One result per line. Start a line with a number and | to make it more likely (3 | a common result). Use [[1d6]] for dice and {this|that} for a choice.", UiTokens.SIZE_CAPTION, &"Caption"))
	var lines := TextEdit.new()
	lines.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lines.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	var rows := PackedStringArray()
	var fights := {}
	for e: Variant in t.get("entries", []):
		var ed: Dictionary = e
		if ed.get("encounter") is Dictionary:
			fights[String(ed.get("text", ""))] = ed["encounter"]
		var w := int(ed.get("weight", 1))
		rows.append(("%d | " % w if w != 1 else "") + String(ed.get("text", "")).replace("\n", " "))
	lines.text = "\n".join(rows)
	box.add_child(lines)
	d.confirmed.connect(func() -> void:
		var entries: Array = []
		for raw: String in lines.text.split("\n"):
			var line := raw.strip_edges()
			if line.is_empty():
				continue
			var weight := 1
			var bar := line.find("|")
			if bar > 0 and line.substr(0, bar).strip_edges().is_valid_int():
				weight = maxi(int(line.substr(0, bar).strip_edges()), 0)
				line = line.substr(bar + 1).strip_edges()
			var entry := {"text": line, "weight": weight}
			if fights.has(line):
				entry["encounter"] = fights[line]
			entries.append(entry)
		var tid := id if not id.is_empty() else "tbl_" + _slug(name_edit.text)
		var r := request(RandomTableModule.SAVE, {"table": {"id": tid, "name": name_edit.text.strip_edges(), "category": cat_edit.text.strip_edges() if not cat_edit.text.strip_edges().is_empty() else "Campaign",
			"entries": entries, "about": String(t.get("about", ""))}})
		if r.ok:
			_selected = tid
		d.queue_free())
	d.canceled.connect(d.queue_free)
	add_child(d)
	d.popup_centered()
	name_edit.grab_focus()


static func _slug(text: String) -> String:
	var out := ""
	for ch: String in text.to_lower():
		if StoryUtil.ID_CHARS.contains(ch):
			out += ch
		elif not out.ends_with("_"):
			out += "_"
	out = out.strip_edges().trim_suffix("_").trim_prefix("_")
	return (out if not out.is_empty() else "table").left(40)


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
