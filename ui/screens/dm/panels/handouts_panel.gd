class_name HandoutsPanel
extends DmPanel
## Handouts for the DM (Phase 9.5, D2-SYS-35): write a letter, a map or a picture in prep (title, text, paper,
## wax seal, hand, language, picture), see each one as the players will, give it to everyone or chosen
## players, take it back, and copy its text (to read aloud or paste into a chat). A handout in a language
## shows real text only to characters who read it.

const KIND_NAMES := {"letter": "Letter", "image": "Picture", "map": "Map", "item": "Item"}
const PAPER_NAMES := {"parchment": "Parchment", "vellum": "Vellum", "scroll": "Scroll", "plain": "Plain paper"}
const SEAL_NAMES := {"none": "No seal", "red": "Red wax", "black": "Black wax", "gold": "Gold wax", "green": "Green wax", "blue": "Blue wax"}
const FONT_NAMES := {"hand": "Handwritten", "print": "Printed"}

var _list: VBoxContainer
var _preview: VBoxContainer
var _selected := ""
## The open editor's fields (tests fill them and call save_editor()).
var editor: ConfirmationDialog
var editor_fields: Dictionary = {}
var _editing := ""


func watches() -> PackedStringArray:
	return PackedStringArray([HandoutModule.ROOT, "session/roster"])


func build() -> void:
	var top := DmUi.row(6)
	add_child(top)
	top.add_child(DmUi.button("New handout", func() -> void: open_editor(""), &"PrimaryButton", "Write a letter, a map or a picture for the players"))
	top.add_child(DmUi.spacer())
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
		b.tooltip_text = "%s · %s" % [String(KIND_NAMES.get(String(hd.get("kind", "")), "")), Vis.describe(hd.get("vis"), DmUi.names(s))]
		if String(hd["id"]) == _selected:
			b.add_theme_color_override("font_color", UiTokens.ACCENT)
		_list.add_child(b)
	if ordered.is_empty():
		_list.add_child(DmUi.empty("No handouts yet. New handout writes one."))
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
	head.add_child(DmUi.audience_menu("Give to ▾", s, func(v: Dictionary) -> void: give(_selected, v)))
	if not Vis.is_hidden(h.get("vis")):
		head.add_child(DmUi.flat("Take back", func() -> void: request(HandoutModule.HIDE, {"id": _selected, "from": Vis.everyone()})))
	head.add_child(DmUi.flat("Edit", func() -> void: open_editor(_selected), "Change the text, look or picture"))
	head.add_child(DmUi.flat("Copy text", func() -> void: _copy(h), "Copy the title and text (to read aloud or paste into a chat)"))
	var card := HandoutCard.new(h)
	card.custom_minimum_size = Vector2(240, 200)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preview.add_child(card)
	if not String(h.get("notes", "")).is_empty():
		_preview.add_child(DmUi.header("DM notes"))
		_preview.add_child(DmUi.label(String(h["notes"]), &"Muted", true))


## Gives the handout to `who` (a Vis rule); players get a toast when it arrives (the journal shows it).
func give(id: String, who: Dictionary) -> Result:
	var r := request(HandoutModule.REVEAL, {"id": id, "to": who})
	if r.ok:
		DmUi.toast(self, "Given: %s (%s)." % [String(HandoutModule.handout(state(), id).get("title", "")), Vis.describe(who, DmUi.names(state()))], &"success")
	return r


func _copy(h: Dictionary) -> void:
	var text := "%s\n\n%s" % [String(h.get("title", "")), String(h.get("body", ""))]
	if is_inside_tree() and Clipboard.copy(text):
		DmUi.toast(self, "Copied the handout's text.")


# ------------------------------------------------------------------------------------------------ editor

## Opens the handout editor: a new handout ("") or an existing one.
func open_editor(id: String) -> void:
	var h := HandoutModule.handout(state(), id) if not id.is_empty() else {}
	_editing = id if not h.is_empty() else ""
	if editor != null:
		editor.queue_free()
	editor = ConfirmationDialog.new()
	editor.title = "Edit handout" if not _editing.is_empty() else "New handout"
	editor.ok_button_text = "Save"
	var box := DmUi.column(UiTokens.SPACE_2)
	box.custom_minimum_size = Vector2(560, 520)
	editor.add_child(box)
	editor_fields = {}
	var title := LineEdit.new()
	title.placeholder_text = "Title, e.g. \"A letter with a broken seal\""
	title.max_length = 120
	title.text = String(h.get("title", ""))
	box.add_child(title)
	editor_fields["title"] = title
	var looks := HFlowContainer.new()
	looks.add_theme_constant_override("h_separation", 6)
	looks.add_theme_constant_override("v_separation", 6)
	box.add_child(looks)
	var style: Dictionary = h.get("style", {})
	editor_fields["kind"] = _choice(looks, KIND_NAMES, String(h.get("kind", "letter")), "What it is")
	editor_fields["paper"] = _choice(looks, PAPER_NAMES, String(style.get("paper", "parchment")), "The paper")
	editor_fields["seal"] = _choice(looks, SEAL_NAMES, String(style.get("seal", "none")), "A wax seal")
	editor_fields["font"] = _choice(looks, FONT_NAMES, String(style.get("font", "hand")), "Handwritten or printed")
	var lang := LineEdit.new()
	lang.placeholder_text = "Language (blank: anyone reads it)"
	lang.tooltip_text = "Written in a language (one word, e.g. elvish): only characters who read it see the words; everyone else sees its script."
	lang.text = String(h.get("language", ""))
	lang.custom_minimum_size.x = 220
	looks.add_child(lang)
	editor_fields["language"] = lang
	box.add_child(DmUi.small("Text (what the players read)", UiTokens.SIZE_CAPTION, &"Caption"))
	var body := TextEdit.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.custom_minimum_size.y = 160
	body.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	body.text = String(h.get("body", ""))
	box.add_child(body)
	editor_fields["body"] = body
	var pic := DmUi.row(6)
	box.add_child(pic)
	var image := LineEdit.new()
	image.placeholder_text = "Picture (optional)"
	image.text = String(h.get("image", ""))
	image.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	image.editable = false
	pic.add_child(image)
	editor_fields["image"] = image
	pic.add_child(DmUi.flat("Choose picture…", func() -> void: _pick_picture(image), "A map, a sketch or a portrait (PNG, JPG or WebP)"))
	pic.add_child(DmUi.flat("No picture", func() -> void: image.text = ""))
	box.add_child(DmUi.small("DM notes (only you see them)", UiTokens.SIZE_CAPTION, &"Caption"))
	var notes := TextEdit.new()
	notes.custom_minimum_size.y = 60
	notes.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	notes.text = String(h.get("notes", ""))
	box.add_child(notes)
	editor_fields["notes"] = notes
	editor.get_ok_button().pressed.connect(func() -> void: save_editor())
	editor.canceled.connect(func() -> void:
		editor.queue_free()
		editor = null)
	editor.dialog_hide_on_ok = false
	add_child(editor)
	if is_inside_tree():
		editor.popup_centered()
		title.grab_focus()


## Saves what the editor holds (creates or edits). Closes it when the table took it.
func save_editor() -> Result:
	if editor == null:
		return Result.fail(&"no_editor", "Open the handout editor first.")
	var payload := {
		"title": (editor_fields["title"] as LineEdit).text,
		"body": (editor_fields["body"] as TextEdit).text,
		"kind": _picked(editor_fields["kind"], KIND_NAMES),
		"language": (editor_fields["language"] as LineEdit).text,
		"image": (editor_fields["image"] as LineEdit).text,
		"notes": (editor_fields["notes"] as TextEdit).text,
		"style": {"paper": _picked(editor_fields["paper"], PAPER_NAMES), "seal": _picked(editor_fields["seal"], SEAL_NAMES), "font": _picked(editor_fields["font"], FONT_NAMES)},
	}
	var r: Result
	if _editing.is_empty():
		r = request(HandoutModule.CREATE, payload)
		if r.ok and r.value is Array and not (r.value as Array).is_empty() and (r.value as Array)[0] is GameEvent:
			_selected = String(((r.value as Array)[0] as GameEvent).payload.get("id", ""))
	else:
		payload["id"] = _editing
		r = request(HandoutModule.EDIT, payload)
		if not r.ok and r.code == &"no_change":
			r = Result.success([])
	if r.ok:
		editor.queue_free()
		editor = null
		mark_dirty()
	return r


func _choice(parent: Control, names: Dictionary, current: String, tip: String) -> OptionButton:
	var ob := OptionButton.new()
	ob.tooltip_text = tip
	ob.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	var i := 0
	for key: String in names:
		ob.add_item(String(names[key]))
		ob.set_item_metadata(i, key)
		if key == current:
			ob.selected = i
		i += 1
	parent.add_child(ob)
	return ob


static func _picked(ob: OptionButton, names: Dictionary) -> String:
	var i := ob.selected
	return String(ob.get_item_metadata(i)) if i >= 0 else String(names.keys()[0])


## A picture from this PC goes into the table's asset store; the handout points at it ("asset://<sha>"),
## and players' PCs fetch it once the handout is theirs.
func _pick_picture(target: LineEdit) -> void:
	var fd := FileDialog.new()
	fd.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.use_native_dialog = true
	fd.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp ; Pictures"])
	fd.file_selected.connect(func(path: String) -> void:
		var r := AssetStore.for_table().import_file(path)
		if r.ok:
			target.text = String((r.value as Dictionary).get("uri", ""))
		else:
			DmUi.toast(self, r.message, &"warning")
		fd.queue_free())
	fd.canceled.connect(fd.queue_free)
	add_child(fd)
	fd.popup_centered_ratio(0.6)
