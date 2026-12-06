class_name CodexPanel
extends DmPanel
## The lore codex for the DM (Phase 9.3): instant search, pages from templates, [[links]] between pages, and
## a reveal control on every section ("the players know the name and appearance; the rest is secret").
## The players' own codex is the same data through the spoiler firewall (PlayerJournalScreen).

var _index := CodexIndex.new()
var _search: LineEdit
var _kind: OptionButton
var _list: VBoxContainer
var _page: VBoxContainer
var _new_kind: OptionButton
var _new_title: LineEdit
var _selected := ""
var _editing := ""   # the section being edited
var _kinds: PackedStringArray = []


func watches() -> PackedStringArray:
	return PackedStringArray([CodexModule.ROOT, "session/roster", "session/parties"])


func build() -> void:
	_kinds = CodexTemplates.ids()
	var top := DmUi.row()
	add_child(top)
	_search = LineEdit.new()
	_search.placeholder_text = "Search the codex (names, tags, text)..."
	_search.clear_button_enabled = true
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.text_changed.connect(func(_t: String) -> void: _fill_list())
	_search.text_submitted.connect(func(_t: String) -> void:
		var hits := _index.search(_search.text, 1, _kind_filter())
		if not hits.is_empty():
			_open(String(hits[0]["id"])))
	top.add_child(_search)
	_kind = OptionButton.new()
	_kind.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	_kind.add_item("All kinds")
	for k in _kinds:
		_kind.add_item(CodexTemplates.name_of(k))
	_kind.item_selected.connect(func(_i: int) -> void: _fill_list())
	top.add_child(_kind)
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.split_offset = 190
	add_child(split)
	var left := DmUi.column(UiTokens.SPACE_2)
	left.custom_minimum_size.x = 140
	split.add_child(left)
	_list = DmUi.column(2)
	left.add_child(DmUi.scroll(_list))
	left.add_child(DmUi.header("New page"))
	_new_kind = OptionButton.new()
	_new_kind.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	for k in _kinds:
		_new_kind.add_item(CodexTemplates.name_of(k))
	left.add_child(_new_kind)
	var nr := DmUi.row(4)
	left.add_child(nr)
	_new_title = LineEdit.new()
	_new_title.placeholder_text = "Title"
	_new_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_new_title.text_submitted.connect(func(_t: String) -> void: _create())
	nr.add_child(_new_title)
	nr.add_child(DmUi.button("+", _create, &"", "Add the page"))
	_page = DmUi.column(UiTokens.SPACE_3)
	split.add_child(DmUi.scroll(_page))
	_index.build(CodexModule.pages(state()))
	if link != null:
		link.changed.connect(_on_codex_path)


func _on_codex_path(path: String) -> void:
	if not path.begins_with(CodexModule.ROOT + "/"):
		if path == "story" or path == CodexModule.ROOT:
			_index.build(CodexModule.pages(state()))
		return
	var id := path.get_slice("/", 2)
	var p := CodexModule.page(state(), id)
	if p.is_empty():
		_index.remove(id)
	else:
		_index.update(p)


func refresh() -> void:
	if not CodexModule.pages(state()).has(_selected):
		var first := _index.search("", 1)
		_selected = String(first[0]["id"]) if not first.is_empty() else ""
	_fill_list()
	_fill_page()


func _kind_filter() -> String:
	return "" if _kind.selected <= 0 else _kinds[_kind.selected - 1]


func _fill_list() -> void:
	DmUi.clear(_list)
	var hits := _index.search(_search.text, 200, _kind_filter())
	var pages := CodexModule.pages(state())
	for h: Dictionary in hits:
		var p: Dictionary = pages.get(h["id"], {})
		var b := DmUi.flat(String(h["title"]), _open.bind(String(h["id"])))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		b.tooltip_text = "%s · %s" % [CodexTemplates.name_of(String(h["template"])), Vis.describe(p.get("vis"), DmUi.names(state()))]
		if not Vis.is_hidden(p.get("vis")):
			b.text = "◉ " + b.text  # players know this page
		if String(h["id"]) == _selected:
			b.add_theme_color_override("font_color", UiTokens.ACCENT)
		_list.add_child(b)
	if hits.is_empty():
		_list.add_child(DmUi.empty("Nothing found." if not _search.text.is_empty() else "The codex is empty. Add a page below."))


func _open(id: String) -> void:
	_selected = id
	_editing = ""
	_fill_list()
	_fill_page()


func _create() -> void:
	var t := _new_title.text.strip_edges()
	if t.is_empty():
		_new_title.grab_focus()
		return
	var r := request(CodexModule.CREATE, {"title": t, "template": _kinds[maxi(_new_kind.selected, 0)]})
	if r.ok:
		_new_title.text = ""
		_open(String(((r.value as Array)[0] as GameEvent).payload.get("id", "")))


func _fill_page() -> void:
	DmUi.clear(_page)
	var s := state()
	var p := CodexModule.page(s, _selected)
	if p.is_empty():
		_page.add_child(DmUi.empty("Pick a page, or search for one. Every section can be revealed on its own."))
		return
	var names := DmUi.names(s)
	var head := DmUi.row()
	_page.add_child(head)
	var title := DmUi.label(String(p.get("title", "")), &"H2")
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var meta := DmUi.row(6)
	_page.add_child(meta)
	meta.add_child(DmUi.chip(CodexTemplates.name_of(String(p.get("template", ""))), UiTokens.ACCENT))
	meta.add_child(DmUi.vis_chip(p.get("vis"), names))
	for tag: Variant in p.get("tags", []):
		meta.add_child(DmUi.chip("#" + String(tag), UiTokens.TEXT_FAINT))
	var aka: Array = p.get("aka", [])
	if not aka.is_empty():
		_page.add_child(DmUi.small("Also known as: " + ", ".join(PackedStringArray(aka)), UiTokens.SIZE_SMALL, &"Muted"))
	var actions := HFlowContainer.new()
	actions.add_theme_constant_override("h_separation", 6)
	actions.add_theme_constant_override("v_separation", 6)
	_page.add_child(actions)
	var first := CodexTemplates.first_reveal(String(p.get("template", "")))
	if not first.is_empty():
		actions.add_child(DmUi.audience_menu("Reveal the basics ▾", s, func(v: Dictionary) -> void:
			request(CodexModule.REVEAL, {"id": _selected, "sections": first, "to": v}),
			"Reveals the page and its usual first sections (%s)" % ", ".join(PackedStringArray(first))))
	actions.add_child(DmUi.audience_menu("Reveal all ▾", s, func(v: Dictionary) -> void: request(CodexModule.REVEAL, {"id": _selected, "sections": ["*"], "to": v})))
	actions.add_child(DmUi.flat("Hide page", func() -> void: request(CodexModule.HIDE, {"id": _selected, "sections": [], "from": Vis.everyone()}), "Hide the page from everyone"))
	var sections: Dictionary = p.get("sections", {})
	var pages := CodexModule.pages(s)
	for sid: Variant in p.get("order", []):
		var sec: Dictionary = sections.get(sid, {})
		if sec.is_empty():
			continue
		_page.add_child(_section(String(sid), sec, String(p.get("template", "")), pages, names, s))


func _section(sid: String, sec: Dictionary, template: String, pages: Dictionary, names: Dictionary, s: Dictionary) -> Control:
	var box := DmUi.item_box()
	var c := DmUi.column(UiTokens.SPACE_2)
	box.add_child(c)
	var head := DmUi.row(6)
	c.add_child(head)
	var t := DmUi.label(String(sec.get("title", sid)), &"")
	t.add_theme_font_override("font", UiTokens.heading_font())
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(t)
	head.add_child(DmUi.vis_chip(sec.get("vis"), names))
	var tools := DmUi.row(4)
	tools.alignment = BoxContainer.ALIGNMENT_END
	c.add_child(tools)
	var reveal := DmUi.audience_menu("Reveal ▾", s, func(v: Dictionary) -> void: request(CodexModule.REVEAL, {"id": _selected, "sections": [sid], "to": v}))
	tools.add_child(reveal)
	if not Vis.is_hidden(sec.get("vis")):
		tools.add_child(DmUi.flat("Hide", func() -> void: request(CodexModule.HIDE, {"id": _selected, "sections": [sid], "from": Vis.everyone()})))
	tools.add_child(DmUi.flat("Edit", func() -> void:
		_editing = sid
		_fill_page()))
	if _editing == sid:
		var te := TextEdit.new()
		te.text = String(sec.get("body", ""))
		te.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		te.custom_minimum_size.y = 140
		te.placeholder_text = "Write the section. Link pages with [[Page title]]."
		c.add_child(te)
		var er := DmUi.row()
		c.add_child(er)
		er.add_child(DmUi.button("Save", func() -> void:
			var r := request(CodexModule.EDIT_SECTION, {"id": _selected, "section": sid, "body": te.text})
			if r.ok or r.code == &"no_change":
				_editing = ""
				_fill_page(), &"PrimaryButton"))
		er.add_child(DmUi.flat("Cancel", func() -> void:
			_editing = ""
			_fill_page()))
		te.grab_focus.call_deferred()
		return box
	var defs := CodexTemplates.fields_of(template, sid)
	var fields: Dictionary = sec.get("fields", {})
	for f: Variant in defs:
		var fd: Dictionary = f
		var key := String(fd.get("key", ""))
		var v: Variant = fields.get(key)
		var shown := field_control(String(fd.get("label", key)), String(fd.get("type", "text")), v, pages)
		if shown != null:
			c.add_child(shown)
	var body := String(sec.get("body", ""))
	if not body.is_empty():
		c.add_child(StoryText.rich(body, pages, _open_title))
	elif defs.is_empty():
		c.add_child(DmUi.small("Empty. Press Edit to write it.", UiTokens.SIZE_CAPTION, &"Caption"))
	return box


## One field of a section as "Label: value" (null when empty). The journal shows fields the same way.
static func field_control(label_text: String, type: String, v: Variant, pages: Dictionary) -> Control:
	if v == null or (v is String and (v as String).is_empty()) or (v is Array and (v as Array).is_empty()):
		return null
	if type == "number" and int(v) == 0:
		return null
	var row := DmUi.row(6)
	var l := DmUi.small(label_text + ":", UiTokens.SIZE_SMALL, &"Muted")
	l.custom_minimum_size.x = 96
	row.add_child(l)
	match type:
		"colors":
			for col: Variant in v:
				if Color.html_is_valid(String(col)):
					var sw := ColorRect.new()
					sw.color = Color(String(col))
					sw.custom_minimum_size = Vector2(22, 16)
					sw.tooltip_text = String(col)
					row.add_child(sw)
		"refs":
			var titles := PackedStringArray()
			for id: Variant in v:
				titles.append(String((pages.get(id, {}) as Dictionary).get("title", id)))
			row.add_child(DmUi.label(", ".join(titles), &"", true))
		"list":
			row.add_child(DmUi.label(", ".join(PackedStringArray(v as Array)), &"", true))
		"table":
			return StoryText.table(v)
		"number":
			row.add_child(DmUi.label(StoryText.thousands(int(v)), &""))
		_:
			row.add_child(DmUi.label(str(v), &"", true))
	(row.get_child(row.get_child_count() - 1) as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return row


func _open_title(title_text: String) -> void:
	var id := CodexModule.find_by_title(state(), title_text)
	if id.is_empty():
		DmUi.toast(self, "There's no page called \"%s\" yet." % title_text)
	else:
		_open(id)
