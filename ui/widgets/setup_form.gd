class_name SetupForm
extends VBoxContainer
## One section of the table setup (TableSetup), built from the field list: a heading per group, then a row
## per field with its label, its control and a line of help. A field that depends on a switch ("when") is
## dimmed until that switch is on, so the advanced options don't crowd the simple ones.
##
## The form never saves anything itself: it reports value_changed(key, value) with an already-checked
## value, and the screen decides (edit a draft on the host screen, or send it to the live table).

signal value_changed(key: String, value: Variant)

const LABEL_WIDTH := 300

var section := ""
var values: Dictionary = {}
var read_only := false

var _controls: Dictionary[String, Control] = {}
var _rows: Dictionary[String, Control] = {}
var _seats: SeatsEditor = null


func _init(section_name: String, start_values: Dictionary, locked: bool = false) -> void:
	section = section_name
	values = start_values.duplicate(true)
	read_only = locked
	name = section_name.replace(" ", "")
	add_theme_constant_override("separation", UiTokens.SPACE_3)
	var group := ""
	var have_group := false  # no group seen yet (a NUL sentinel would print Unicode errors)
	for f in TableSetup.fields_in(section):
		if bool(f.get("hidden", false)):
			continue
		if not have_group or String(f["group"]) != group:
			have_group = true
			group = String(f["group"])
			if not group.is_empty():
				var h := Screen.label(group, &"H3")
				if get_child_count() > 0:
					h.custom_minimum_size.y = 44
					h.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
				add_child(h)
		_add_row(f)
	_refresh_active()


## Shows new values without sending anything (another DM edited the table, or a preset was loaded).
func set_values(new_values: Dictionary) -> void:
	values = new_values.duplicate(true)
	for key in _controls:
		_show_value(key, values.get(key))
	if _seats != null:
		_seats.set_seats(values.get("seats", []) as Array)
	_refresh_active()


func control_for(key: String) -> Control:
	return _controls.get(key)


func _add_row(f: Dictionary) -> void:
	var key := String(f["key"])
	var type := String(f["type"])
	if type == "seats":
		_seats = SeatsEditor.new(values.get("seats", []) as Array, read_only)
		_seats.changed.connect(func(seats: Array) -> void: _commit("seats", seats))
		var help := Screen.label(String(f["help"]), &"Muted", true)
		add_child(help)
		add_child(_seats)
		_rows[key] = _seats
		return
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_4)
	row.name = key.replace("/", "_")
	var text_col := VBoxContainer.new()
	text_col.custom_minimum_size.x = LABEL_WIDTH
	text_col.add_theme_constant_override("separation", 0)
	var title := Screen.label(String(f["label"]), &"", true)
	text_col.add_child(title)
	if not String(f["help"]).is_empty():
		text_col.add_child(Screen.label(String(f["help"]), &"Caption", true))
	if not bool(f["players"]):
		var only := Screen.label("Only you see this.", &"Caption")
		only.add_theme_color_override("font_color", UiTokens.INFO)
		text_col.add_child(only)
	row.add_child(text_col)
	var c := _make_control(f)
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.tooltip_text = _explain(f)
	title.tooltip_text = c.tooltip_text
	title.mouse_filter = Control.MOUSE_FILTER_STOP
	row.add_child(c)
	add_child(row)
	_controls[key] = c
	_rows[key] = row
	_show_value(key, values.get(key, f["default"]))


## Hover text for a setting: its help, who sees it, and (for choices) every option spelled out.
static func _explain(f: Dictionary) -> String:
	var lines := PackedStringArray()
	lines.append(String(f["help"]) if not String(f["help"]).is_empty() else String(f["label"]) + ".")
	if String(f["type"]) == "choice":
		var opts := PackedStringArray()
		for o: Array in f.get("options", []):
			opts.append("• " + String(o[1]))
		lines.append("Choices:\n" + "\n".join(opts))
	lines.append("Players see this choice." if bool(f["players"]) else "Only you see this.")
	return "\n".join(lines)


func _make_control(f: Dictionary) -> Control:
	var key := String(f["key"])
	match String(f["type"]):
		"bool":
			var b := CheckButton.new()
			b.text = ""
			b.disabled = read_only
			b.toggled.connect(func(on: bool) -> void: _commit(key, on))
			return b
		"int":
			var n := NumberField.new(int(f["default"]), int(f.get("min", 0)), int(f.get("max", 999)))
			n.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			n.field.editable = not read_only
			n.minus.disabled = read_only
			n.plus.disabled = read_only
			n.value_changed.connect(func(v: int) -> void: _commit(key, v))
			return n
		"text":
			var e := LineEdit.new()
			e.max_length = int(f.get("max", 200))
			e.editable = not read_only
			e.placeholder_text = "(empty)"
			e.text_changed.connect(func(t: String) -> void: _commit(key, t, true))
			return e
		"multiline", "list":
			var t := TextEdit.new()
			t.custom_minimum_size.y = 110 if String(f["type"]) == "list" else 140
			t.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
			t.editable = not read_only
			t.placeholder_text = "One per line" if String(f["type"]) == "list" else ""
			t.text_changed.connect(func() -> void: _on_text_area(key, t))
			return t
		"choice":
			var o := OptionButton.new()
			for opt: Array in f["options"]:
				o.add_item(String(opt[1]))
				o.set_item_metadata(o.item_count - 1, String(opt[0]))
			o.disabled = read_only
			o.fit_to_longest_item = false
			# A long choice ("Tonight the heroes…") must not size the form past the window (1366 x 768): it's cut
			# with an ellipsis, and the full text is in the list and the tooltip.
			o.clip_text = true
			o.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			o.custom_minimum_size.x = 220  # as HostSetupScreen.CHOICE_MIN_WIDTH: its safety net never widens these
			o.item_selected.connect(func(i: int) -> void:
				if not o.has_meta(&"tip"):
					o.set_meta(&"tip", o.tooltip_text)
				o.tooltip_text = "%s\n\n%s" % [o.get_item_text(i), String(o.get_meta(&"tip"))]
				_commit(key, String(o.get_item_metadata(i))))
			return o
		"chapter":
			return _chapter_picker(key)
		"multi":
			var g := GridContainer.new()
			g.columns = 3
			g.add_theme_constant_override("h_separation", UiTokens.SPACE_4)
			for opt: Array in f["options"]:
				var cb := CheckBox.new()
				cb.text = String(opt[1])
				cb.set_meta(&"value", String(opt[0]))
				cb.disabled = read_only
				cb.toggled.connect(func(_on: bool) -> void: _on_multi(key, g))
				g.add_child(cb)
			return g
	return Label.new()


## The DM's story outline as a list (StoryOutline). Titles are hidden unless "Show details" is ticked, in
## case a player hosts a test table on their own PC.
func _chapter_picker(key: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	var pick := OptionButton.new()
	pick.name = "ChapterPick"
	var spoil := CheckBox.new()
	spoil.text = "Show details (spoilers: DM only)"
	var summary := Screen.label("", &"Caption", true)
	box.add_child(pick)
	box.add_child(spoil)
	box.add_child(summary)
	var fill := func() -> void:
		var keep := str(values.get(key, ""))
		pick.clear()
		pick.add_item("Not set")
		pick.set_item_metadata(0, "")
		var list := StoryOutline.chapters()
		list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return [int(a["day"]), int(a["number"])] < [int(b["day"]), int(b["number"])])
		for ch in list:
			pick.add_item(StoryOutline.label(ch, spoil.button_pressed))
			pick.set_item_metadata(pick.item_count - 1, String(ch["id"]))
			if String(ch["id"]) == keep:
				pick.select(pick.item_count - 1)
		pick.disabled = read_only or list.is_empty()
		summary.text = "No story outline on this PC yet, so only the day can be set. Your outline goes in campaign/story_outline.json (see core/lobby/story_outline.gd)." if list.is_empty() else ""
		if spoil.button_pressed:
			for ch in list:
				if String(ch["id"]) == keep:
					summary.text = String(ch.get("summary", ""))
	fill.call()
	spoil.toggled.connect(func(_on: bool) -> void: fill.call())
	pick.item_selected.connect(func(i: int) -> void:
		_commit(key, String(pick.get_item_metadata(i)))
		fill.call())
	return box


func _show_value(key: String, v: Variant) -> void:
	var c: Control = _controls.get(key)
	if c == null:
		return
	if c is CheckButton:
		(c as CheckButton).set_pressed_no_signal(bool(v))
	elif c is NumberField:
		(c as NumberField).set_value(int(v), true)
	elif c is LineEdit:
		var e := c as LineEdit
		if e.text != str(v):
			e.text = str(v)
	elif c is TextEdit:
		var t := c as TextEdit
		var text := "\n".join(PackedStringArray(v as Array)) if v is Array else str(v)
		if t.text != text:
			t.text = text
	elif c is OptionButton:
		var o := c as OptionButton
		for i in o.item_count:
			if String(o.get_item_metadata(i)) == str(v):
				o.select(i)
	elif c is GridContainer:
		var picked: Array = v as Array if v is Array else []
		for child in c.get_children():
			var cb := child as CheckBox
			cb.set_pressed_no_signal(picked.has(cb.get_meta(&"value")))


func _on_text_area(key: String, t: TextEdit) -> void:
	if String(TableSetup.field(key)["type"]) == "list":
		_commit(key, Array(t.text.split("\n")), true)
	else:
		_commit(key, t.text, true)


func _on_multi(key: String, g: GridContainer) -> void:
	var picked: Array = []
	for child in g.get_children():
		var cb := child as CheckBox
		if cb.button_pressed:
			picked.append(String(cb.get_meta(&"value")))
	_commit(key, picked)


## Checks the value; a bad one is explained under the field instead of being stored. `typing` keeps the
## box as the person typed it (no tidying while they're still writing).
func _commit(key: String, v: Variant, typing: bool = false) -> void:
	if read_only:
		return
	var r := TableSetup.validate(key, v)
	_show_problem(key, "" if r.ok else r.message)
	if not r.ok:
		return
	values[key] = r.value
	if not typing:
		_show_value(key, r.value)
	_refresh_active()
	value_changed.emit(key, r.value)


func _show_problem(key: String, message: String) -> void:
	var row: Control = _rows.get(key)
	if row == null:
		return
	var existing := row.get_parent().get_node_or_null(NodePath(row.name + "_problem")) as Label
	if message.is_empty():
		if existing != null:
			existing.queue_free()
		return
	if existing == null:
		existing = Screen.label("", &"", true)
		existing.name = row.name + "_problem"
		existing.add_theme_color_override("font_color", UiTokens.DANGER)
		row.get_parent().add_child(existing)
		row.get_parent().move_child(existing, row.get_index() + 1)
	existing.text = message


func _refresh_active() -> void:
	for key in _rows:
		var on := TableSetup.is_active(key, values)
		_rows[key].modulate.a = 1.0 if on else 0.45
		var c: Control = _controls.get(key)
		if c != null:
			c.tooltip_text = _explain(TableSetup.field(key)) if on else "Turn on \"%s\" first." % String(TableSetup.field(String(TableSetup.field(key).get("when", ""))).get("label", ""))
