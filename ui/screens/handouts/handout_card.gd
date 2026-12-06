class_name HandoutCard
extends PanelContainer
## A handout as the table sees it (Phase 9.5): a letter on parchment, vellum, a scroll or plain paper, in a
## handwritten or printed face, with a wax seal; maps and items get a framed look. Text in a language the
## reader doesn't know arrives as glyphs (HandoutModule.project) and is shown with a note saying so.

const PAPER := {"parchment": Color("e9d8b4"), "vellum": Color("f3ead8"), "scroll": Color("e2cc9c"), "plain": Color("f4f1ea")}
const INK := Color("2b2118")
const SEALS := {"red": Color("a3262a"), "black": Color("1d1a1f"), "gold": Color("c4952f"), "green": Color("2f6b3a"), "blue": Color("2a4a8a")}

var handout: Dictionary = {}
var compact := false

var _title: Label
var _body: Label
var _note: Label
var _seal := Color.TRANSPARENT


func _init(h: Dictionary = {}, small: bool = false) -> void:
	compact = small
	custom_minimum_size = Vector2(220, 150) if compact else Vector2(320, 260)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6 if compact else 10)
	add_child(column)
	_title = Label.new()
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.add_theme_font_override("font", UiTokens.heading_font())
	_title.add_theme_font_size_override("font_size", UiTokens.SIZE_LARGE if compact else UiTokens.SIZE_H3)
	column.add_child(_title)
	_body = Label.new()
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.custom_minimum_size.x = 120
	if compact:
		_body.max_lines_visible = 4
		_body.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	column.add_child(_body)
	_note = Label.new()
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.add_theme_font_size_override("font_size", UiTokens.SIZE_CAPTION)
	column.add_child(_note)
	if not h.is_empty():
		show_handout(h)


func show_handout(h: Dictionary) -> void:
	handout = h
	var style: Dictionary = h.get("style", {})
	var paper: Color = PAPER.get(String(style.get("paper", "parchment")), PAPER["parchment"])
	var kind := String(h.get("kind", "letter"))
	var sb := StyleBoxFlat.new()
	sb.bg_color = paper
	sb.border_color = paper.darkened(0.35) if kind == "letter" else Color("5b4630")
	sb.set_border_width_all(1 if kind == "letter" else 4)
	sb.set_corner_radius_all(3 if String(style.get("paper", "")) != "scroll" else 14)
	var pad := 14 if compact else 26
	sb.content_margin_left = pad
	sb.content_margin_right = pad + (18 if not compact else 8)
	sb.content_margin_top = pad
	sb.content_margin_bottom = pad + (24 if not compact else 8)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 10
	sb.shadow_offset = Vector2(2, 5)
	add_theme_stylebox_override("panel", sb)
	_title.text = String(h.get("title", ""))
	_title.add_theme_color_override("font_color", INK)
	_body.text = String(h.get("body", ""))
	var hand := String(style.get("font", "hand")) == "hand"
	var f := SystemFont.new()
	var faces := PackedStringArray(["Segoe Print", "Bradley Hand", "Georgia"]) if hand else PackedStringArray(["Georgia", "Times New Roman"])
	faces.append_array(PackedStringArray(["Segoe UI Historic", "Segoe UI Symbol", "Noto Sans Runic", "serif"]))  # glyph scripts
	f.font_names = faces
	_body.add_theme_font_override("font", f)
	_body.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL if compact else UiTokens.SIZE_BODY)
	_body.add_theme_color_override("font_color", INK.lightened(0.08))
	var notes := PackedStringArray()
	if bool(h.get("unreadable", false)):
		notes.append("Written in %s, which you can't read." % String(h.get("language", "an unknown language")).capitalize())
	elif not String(h.get("language", "")).is_empty():
		notes.append("Written in %s." % String(h["language"]).capitalize())
	if kind != "letter":
		notes.append(kind.capitalize())
	_note.text = "  ·  ".join(notes)
	_note.visible = not notes.is_empty()
	_note.add_theme_color_override("font_color", INK.lightened(0.35))
	_seal = SEALS.get(String(style.get("seal", "none")), Color.TRANSPARENT)
	queue_redraw()


func _draw() -> void:
	if _seal.a <= 0.0:
		return
	var r := 12.0 if compact else 20.0
	var c := Vector2(size.x - r - (10 if compact else 22), size.y - r - (8 if compact else 16))
	draw_circle(c + Vector2(1.5, 2.5), r + 2.0, Color(0, 0, 0, 0.25))
	for i in range(10):
		var a := TAU * float(i) / 10.0
		draw_circle(c + Vector2(cos(a), sin(a)) * r * 0.82, r * 0.34, _seal)
	draw_circle(c, r, _seal)
	draw_arc(c, r * 0.62, 0, TAU, 24, _seal.lightened(0.25), 2.0, true)
	draw_circle(c, r * 0.18, _seal.lightened(0.2))
