class_name SheetKit
extends RefCounted
## Small building blocks the sheet, the HUD and the builder share, all from the theme tokens: section
## headings, chips, pips, stat tiles, and a lock badge that says why.

const LAYOUT_FILE := "res://ui/screens/sheet/data/sheet_layout.json"

static var _layout: Dictionary = {}


static func layout() -> Dictionary:
	if _layout.is_empty():
		var r := JsonUtil.read_file(LAYOUT_FILE)
		_layout = r.value if r.ok and r.value is Dictionary else {}
	return _layout


static func label(text: String, variation: StringName = &"", wrap: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = variation
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


static func caption(text: String) -> Label:
	var l := label(text.to_upper(), &"Caption")
	l.add_theme_color_override("font_color", UiTokens.GOLD)
	return l


static func hbox(sep: int = UiTokens.SPACE_2) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", sep)
	return h


static func vbox(sep: int = UiTokens.SPACE_2) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", sep)
	return v


static func spacer() -> Control:
	var c := Control.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


## A card with a gold small-caps heading; returns the column to fill. The card is its parent.
static func section(title: String, hint: String = "") -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"Card"
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var col := vbox(UiTokens.SPACE_2)
	panel.add_child(col)
	var head := hbox()
	var t := label(title.to_upper(), &"Banner")
	head.add_child(t)
	if not hint.is_empty():
		head.add_child(spacer())
		var h := label(hint, &"Caption")
		head.add_child(h)
	col.add_child(head)
	return col


static func card_of(col: Control) -> Control:
	return col.get_parent() as Control


static func button(text: String, on_press: Callable = Callable(), variation: StringName = &"", tip: String = "") -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = variation
	b.tooltip_text = tip
	b.custom_minimum_size.y = 32
	if on_press.is_valid():
		b.pressed.connect(on_press)
	return b


static func small_button(text: String, on_press: Callable = Callable(), tip: String = "") -> Button:
	var b := button(text, on_press, &"FlatButton", tip)
	b.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	b.custom_minimum_size = Vector2(30, 28)
	return b


## A rounded tag: "Poisoned", "Concentrating", "To fill in".
static func chip(text: String, color: Color = UiTokens.TEXT_MUTED, tip: String = "") -> PanelContainer:
	var p := PanelContainer.new()
	var sb := ThemeFactory.box(Color(color, 0.14), Color(color, 0.55), 99, 1, UiTokens.SPACE_2, 2)
	p.add_theme_stylebox_override("panel", sb)
	var l := label(text, &"Caption")
	l.add_theme_color_override("font_color", color.lightened(0.15))
	p.add_child(l)
	p.tooltip_text = tip
	if not tip.is_empty():
		p.mouse_filter = Control.MOUSE_FILTER_STOP
	return p


## A padlock badge with the plain-English reason as its tooltip.
static func lock_badge(reason: String) -> PanelContainer:
	return chip("LOCKED", UiTokens.WARNING, reason)


## Filled and empty pips: "●●○" for 2 of 3 left. Each pip is a button when `on_click` is given
## (on_click(index, filled)).
static func pips(total: int, left: int, color: Color = UiTokens.ACCENT, on_click: Callable = Callable(), tip: String = "") -> HBoxContainer:
	var row := hbox(3)
	for i in range(total):
		var filled := i < left
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(18, 18)
		b.tooltip_text = tip
		var sb := ThemeFactory.box(color if filled else Color(color, 0.08), color, 99, 2, 0, 0)
		for st: String in ["normal", "hover", "pressed", "focus", "disabled"]:
			var use := sb
			if st == "hover":
				use = ThemeFactory.box(color.lightened(0.2) if filled else Color(color, 0.3), color.lightened(0.2), 99, 2, 0, 0)
			b.add_theme_stylebox_override(st, use)
		if on_click.is_valid():
			b.pressed.connect(on_click.bind(i, filled))
		else:
			b.disabled = true
		row.add_child(b)
	return row


## A thin bar (HP, encumbrance). `ratio` 0..1.
static func bar(ratio: float, color: Color, height: int = 10, back: Color = UiTokens.SURFACE_SUNKEN) -> Control:
	var holder := Panel.new()
	holder.custom_minimum_size = Vector2(0, height)
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	holder.add_theme_stylebox_override("panel", ThemeFactory.box(back, UiTokens.BORDER, 99, 1, 0, 0))
	var fill := Panel.new()
	fill.add_theme_stylebox_override("panel", ThemeFactory.box(color, Color.TRANSPARENT, 99, 0, 0, 0))
	fill.anchor_right = clampf(ratio, 0.0, 1.0)
	fill.anchor_bottom = 1.0
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(fill)
	return holder


static func hp_color(cur: int, mx: int) -> Color:
	if mx <= 0 or cur <= 0:
		return UiTokens.DANGER
	var r := float(cur) / mx
	if r <= 0.25:
		return UiTokens.DANGER
	if r <= 0.5:
		return UiTokens.WARNING
	return UiTokens.SUCCESS


static func signed(n: int) -> String:
	return ("+%d" % n) if n >= 0 else str(n)


static func breakdown_of(v: Variant) -> Breakdown:
	return v as Breakdown if v is Breakdown else Breakdown.new("")


## A monogram disc standing in for a portrait until one is rendered.
static func monogram(name: String, size: int = 64, color: Color = UiTokens.GOLD) -> Control:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(size, size)
	p.add_theme_stylebox_override("panel", ThemeFactory.box(UiTokens.LEATHER_RAISED, color, 99, 2, 0, 0))
	var l := Label.new()
	l.text = name.strip_edges().left(1).to_upper() if not name.strip_edges().is_empty() else "?"
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_override("font", UiTokens.heading_font())
	l.add_theme_font_size_override("font_size", int(size * 0.5))
	l.add_theme_color_override("font_color", color.lightened(0.2))
	p.add_child(l)
	return p


## The portrait for a record: its rendered PNG (user://) when there is one, else a monogram.
static func portrait(rec: Dictionary, size: int = 64) -> Control:
	var path := String(CharacterData.read(rec, "meta/appearance/portrait", ""))
	if not path.is_empty() and path.begins_with("user://") and FileAccess.file_exists(path):
		var img := Image.load_from_file(path)
		if img != null and not img.is_empty():
			var frame := PanelContainer.new()
			frame.add_theme_stylebox_override("panel", ThemeFactory.box(UiTokens.LEATHER_RAISED, UiTokens.GOLD, 99, 2, 2, 2))
			var tr := TextureRect.new()
			tr.texture = ImageTexture.create_from_image(img)
			tr.custom_minimum_size = Vector2(size, size)
			tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
			frame.add_child(tr)
			return frame
	return monogram(String(CharacterData.read(rec, "sheet/name", "?")), size)
