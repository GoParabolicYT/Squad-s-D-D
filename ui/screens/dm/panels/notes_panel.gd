class_name NotesPanel
extends DmPanel
## The DM's notes (Phase 9.2), with pinned notes first and per-player secret notes (C11) that can be shared
## with exactly that player.

var _list: VBoxContainer
var _title_edit: LineEdit
var _text: TextEdit
var _about: Label
var _share: CheckButton
var _editor: VBoxContainer
var _selected := ""


func watches() -> PackedStringArray:
	return PackedStringArray([NotesModule.ROOT, "session/roster"])


func build() -> void:
	var top := DmUi.row()
	add_child(top)
	top.add_child(DmUi.button("+ New note", _new_note, &"PrimaryButton"))
	top.add_child(DmUi.spacer())
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.split_offset = 150
	add_child(split)
	_list = DmUi.column(UiTokens.SPACE_1)
	var sc := DmUi.scroll(_list)
	sc.custom_minimum_size.x = 140
	split.add_child(sc)
	_editor = DmUi.column(UiTokens.SPACE_2)
	_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(_editor)
	_title_edit = LineEdit.new()
	_title_edit.placeholder_text = "Title"
	_title_edit.text_submitted.connect(func(_t: String) -> void: _save())
	_editor.add_child(_title_edit)
	_about = DmUi.label("", &"Caption")
	_editor.add_child(_about)
	_text = TextEdit.new()
	_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_text.placeholder_text = "Write anything: beats for tonight, names you made up, things to remember."
	_text.focus_exited.connect(_save)
	_editor.add_child(_text)
	var row := DmUi.row()
	_editor.add_child(row)
	row.add_child(DmUi.button("Save", _save))
	row.add_child(DmUi.flat("Pin", _toggle_pin))
	_share = CheckButton.new()
	_share.text = "Share with that player"
	_share.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	_share.toggled.connect(func(on: bool) -> void: request(NotesModule.SHARE, {"id": _selected, "shared": on}))
	row.add_child(_share)
	row.add_child(DmUi.spacer())
	row.add_child(DmUi.flat("Delete", func() -> void: request(NotesModule.DELETE, {"id": _selected})))


func refresh() -> void:
	var notes := NotesModule.all(state())
	DmUi.clear(_list)
	var ordered: Array = notes.values()
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if bool(a.get("pinned", false)) != bool(b.get("pinned", false)):
			return bool(a.get("pinned", false))
		return int(a.get("order", 0)) > int(b.get("order", 0)))
	if not notes.has(_selected):
		_selected = String((ordered[0] as Dictionary)["id"]) if not ordered.is_empty() else ""
	for n: Variant in ordered:
		var nd: Dictionary = n
		var b := DmUi.flat(("★ " if bool(nd.get("pinned", false)) else "") + String(nd.get("title", "")), _select.bind(String(nd["id"])))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		if String(nd["id"]) == _selected:
			b.add_theme_color_override("font_color", UiTokens.ACCENT)
		_list.add_child(b)
	if ordered.is_empty():
		_list.add_child(DmUi.empty("No notes yet."))
	_editor.visible = not _selected.is_empty()
	if _selected.is_empty():
		return
	var note: Dictionary = notes[_selected]
	if not _title_edit.has_focus():
		_title_edit.text = String(note.get("title", ""))
	if not _text.has_focus():
		_text.text = String(note.get("text", ""))
	var about := String(note.get("about", ""))
	_about.text = ("About %s: never sent to anyone else unless you share it." % DmUi.names(state()).get(about, about)) if not about.is_empty() else "Only you can see this note."
	_share.visible = not about.is_empty()
	_share.set_pressed_no_signal(not Vis.is_hidden(note.get("vis")))


func _select(id: String) -> void:
	_save()
	_selected = id
	refresh()


func _new_note() -> void:
	var r := request(NotesModule.CREATE, {"title": "New note", "text": ""})
	if r.ok:
		var evts: Array = r.value
		if not evts.is_empty():
			_selected = String((evts[0] as GameEvent).payload.get("id", ""))
		refresh()
		_text.grab_focus()


func _save() -> void:
	if _selected.is_empty() or link == null:
		return
	var note := StoryUtil.dict_at(state(), NotesModule.ROOT + "/" + _selected)
	if note.is_empty():
		return
	var changes := {}
	if _title_edit.text.strip_edges() != String(note.get("title", "")) and not _title_edit.text.strip_edges().is_empty():
		changes["title"] = _title_edit.text.strip_edges()
	if _text.text != String(note.get("text", "")):
		changes["text"] = _text.text
	if not changes.is_empty():
		changes["id"] = _selected
		link.request(NotesModule.EDIT, changes)


func _toggle_pin() -> void:
	var note := StoryUtil.dict_at(state(), NotesModule.ROOT + "/" + _selected)
	request(NotesModule.EDIT, {"id": _selected, "pinned": not bool(note.get("pinned", false))})
