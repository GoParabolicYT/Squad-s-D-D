class_name EntryCard
extends PanelContainer
## A rich card for one content entry: a monster stat block, a spell, an item, a class... in the theme.
## The compendium shows one; the homebrew editor uses one as its live preview.
##
## API: show_entry(type, entry, library, origin_label) · clear_card(message)

var title_label: Label
var subtitle_label: Label
var chip_row: HFlowContainer
var ability_grid: GridContainer
var body_text: RichTextLabel
var footer_label: Label
var _column: VBoxContainer


func _init() -> void:
	theme_type_variation = &"Card"
	_column = VBoxContainer.new()
	_column.add_theme_constant_override("separation", UiTokens.SPACE_3)
	add_child(_column)
	title_label = Screen.label("", &"H2", true)
	_column.add_child(title_label)
	subtitle_label = Screen.label("", &"Muted", true)
	subtitle_label.add_theme_font_override("font", _italic_font())
	_column.add_child(subtitle_label)
	chip_row = HFlowContainer.new()
	chip_row.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	chip_row.add_theme_constant_override("v_separation", UiTokens.SPACE_2)
	_column.add_child(chip_row)
	ability_grid = GridContainer.new()
	ability_grid.columns = 6
	ability_grid.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	_column.add_child(ability_grid)
	var sep := HSeparator.new()
	_column.add_child(sep)
	body_text = RichTextLabel.new()
	body_text.bbcode_enabled = true
	body_text.fit_content = true
	body_text.scroll_active = false
	body_text.selection_enabled = true
	body_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_text.add_theme_font_override("bold_font", _bold_font())
	body_text.add_theme_font_override("italics_font", _italic_font())
	body_text.add_theme_font_override("bold_italics_font", _bold_italic_font())
	body_text.add_theme_font_size_override("normal_font_size", UiTokens.SIZE_BODY)
	body_text.add_theme_font_size_override("bold_font_size", UiTokens.SIZE_BODY)
	body_text.add_theme_font_size_override("italics_font_size", UiTokens.SIZE_BODY)
	body_text.add_theme_font_size_override("bold_italics_font_size", UiTokens.SIZE_BODY)
	body_text.add_theme_constant_override("line_separation", 4)
	_column.add_child(body_text)
	footer_label = Screen.label("", &"Caption", true)
	_column.add_child(footer_label)


func show_entry(type: String, e: Dictionary, lib: ContentLibrary = null, origin_label: String = "") -> void:
	title_label.text = String(e.get("name", e.get("id", "")))
	subtitle_label.text = EntryText.subtitle(type, e)
	for c: Node in chip_row.get_children():
		c.queue_free()
	for text: String in EntryText.chips(type, e):
		chip_row.add_child(_chip(text))
	chip_row.visible = chip_row.get_child_count() > 0 or not EntryText.chips(type, e).is_empty()
	for c: Node in ability_grid.get_children():
		c.queue_free()
	ability_grid.visible = type == "monster"
	if type == "monster":
		var ab: Dictionary = e.get("abilities", {})
		for key: String in EntryText.ABILITY_ORDER:
			ability_grid.add_child(_ability_box(String(EntryText.ABILITY_ABBR[key]).to_upper(), int(ab.get(key, 10))))
	body_text.text = EntryText.body(type, e, lib)
	footer_label.text = origin_label
	footer_label.visible = not origin_label.is_empty()


func clear_card(message: String) -> void:
	title_label.text = "Nothing selected"
	subtitle_label.text = message
	for c: Node in chip_row.get_children():
		c.queue_free()
	for c: Node in ability_grid.get_children():
		c.queue_free()
	ability_grid.visible = false
	body_text.text = ""
	footer_label.visible = false


func _chip(text: String) -> Control:
	var p := PanelContainer.new()
	p.theme_type_variation = &"Chip"
	var l := Screen.label(text)
	l.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	p.add_child(l)
	return p


func _ability_box(abbr: String, score: int) -> Control:
	var p := PanelContainer.new()
	p.theme_type_variation = &"Sunken"
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	p.add_child(v)
	var a := Screen.label(abbr, &"Caption")
	a.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(a)
	var s := Screen.label(str(score))
	s.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	s.add_theme_font_override("font", _bold_font())
	v.add_child(s)
	var m := Screen.label(EntryText.signed(RulesMath.ability_mod(score)), &"Muted")
	m.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	m.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	v.add_child(m)
	return p


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and ability_grid != null:
		ability_grid.columns = 6 if size.x >= 520 else 3


static var _fonts: Dictionary[String, Font] = {}


static func _bold_font() -> Font:
	return _font("bold", 700, false)


static func _italic_font() -> Font:
	return _font("italic", 400, true)


static func _bold_italic_font() -> Font:
	return _font("bold_italic", 700, true)


static func _font(key: String, weight: int, italic: bool) -> Font:
	if not _fonts.has(key):
		var f := UiTokens.body_font() as SystemFont
		f.font_weight = weight
		f.font_italic = italic
		_fonts[key] = f
	return _fonts[key]
