class_name SheetStyle
extends RefCounted
## The party and character sheets' look, from UiTokens: dark tooled leather behind, warm vellum cards with a
## brass edge, gold small-caps headings and parchment ink. High contrast swaps in UiTokens' bright palette
## and drops the textures. Everything is a StyleBoxFlat or vector drawing, so it's crisp at any size.

## Card and plaque surfaces (warm, slightly translucent over the leather backdrop).
const VELLUM := Color("211a22")
const VELLUM_RAISED := Color("2b2129")
const VELLUM_SUNKEN := Color("171218")
const BRASS := Color("a8844a")
const BRASS_DIM := Color("5e4a2c")
const INK_SOFT := Color("cfc3a8")
## HP bar colours: healthy, hurt, critical, and temporary hit points.
const HP_GOOD := Color("6fb27a")
const HP_HURT := Color("d9a441")
const HP_LOW := Color("d2604c")
const HP_TEMP := Color("7fa8e0")
const XP_FILL := Color("d9a24e")
const XP_READY := Color("f3d48f")


static func high_contrast() -> bool:
	return bool(Settings.get_value("access/high_contrast"))


## UiTokens' palette for the current contrast setting.
static func p() -> Dictionary[String, Color]:
	return UiTokens.palette(high_contrast())


static func text() -> Color:
	return p()["text"]


static func muted() -> Color:
	return p()["text_muted"]


static func faint() -> Color:
	return p()["text_faint"]


static func gold() -> Color:
	return p()["gold"]


static func gold_bright() -> Color:
	return p()["gold_bright"]


## A section card: vellum, a brass hairline, rounded corners, a soft drop shadow.
static func card(pad: int = UiTokens.SPACE_4) -> StyleBoxFlat:
	var hc := high_contrast()
	var sb := ThemeFactory.box(p()["surface"] if hc else Color(VELLUM, 0.94), p()["border_strong"] if hc else Color(BRASS_DIM, 0.95), UiTokens.RADIUS_M + 2, 1, pad, pad - 2)
	sb.shadow_color = Color(0, 0, 0, 0.38)
	sb.shadow_size = 10
	sb.shadow_offset = Vector2(0, 3)
	return sb


## A card under the mouse: the brass edge brightens and catches a little lamp light.
static func card_hover(pad: int = UiTokens.SPACE_4) -> StyleBoxFlat:
	var sb := card(pad)
	sb.border_color = Color(gold(), 0.85)
	sb.bg_color = sb.bg_color.lightened(0.03)
	sb.shadow_color = Color(gold(), 0.16)
	sb.shadow_size = 14
	sb.shadow_offset = Vector2(0, 2)
	return sb


## A small recessed well (a stat plaque, a row of pips, an input).
static func well(radius: int = UiTokens.RADIUS_M, pad_h: int = UiTokens.SPACE_2, pad_v: int = UiTokens.SPACE_1) -> StyleBoxFlat:
	var hc := high_contrast()
	return ThemeFactory.box(p()["surface_sunken"] if hc else Color(VELLUM_SUNKEN, 0.92), p()["border"] if hc else Color(BRASS_DIM, 0.55), radius, 1, pad_h, pad_v)


## The header band: leather with a brass rule along the bottom.
static func header_band() -> StyleBoxFlat:
	var hc := high_contrast()
	var sb := ThemeFactory.box(p()["surface"] if hc else Color(UiTokens.LEATHER, 0.9), p()["border_strong"] if hc else Color(BRASS, 0.7), UiTokens.RADIUS_L, 1, UiTokens.SPACE_4, UiTokens.SPACE_3)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 16
	sb.shadow_offset = Vector2(0, 5)
	return sb


## A rounded tag in a colour ("Poisoned", "Inspired").
static func chip_box(color: Color) -> StyleBoxFlat:
	return ThemeFactory.box(Color(color, 0.16), Color(color, 0.6 if not high_contrast() else 0.95), 99, 1, UiTokens.SPACE_2, 2)


## A clickable value: invisible until hovered, then a warm well with a brass edge.
static func value_button(button: Button, pad_h: int = 6, pad_v: int = 2) -> void:
	var clear := ThemeFactory.box(Color.TRANSPARENT, Color.TRANSPARENT, UiTokens.RADIUS_S + 2, 0, pad_h, pad_v)
	var hover := ThemeFactory.box(Color(gold(), 0.12), Color(gold(), 0.55), UiTokens.RADIUS_S + 2, 1, pad_h, pad_v)
	ThemeFactory.glow(hover, Color(gold(), 0.14), 6)
	var down := ThemeFactory.box(Color(gold(), 0.2), Color(gold(), 0.7), UiTokens.RADIUS_S + 2, 1, pad_h, pad_v)
	button.add_theme_stylebox_override("normal", clear)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", down)
	button.add_theme_stylebox_override("hover_pressed", down)
	button.add_theme_stylebox_override("disabled", clear)
	var focus := ThemeFactory.box(Color.TRANSPARENT, p()["focus"], UiTokens.RADIUS_S + 2, 2, pad_h, pad_v)
	focus.draw_center = false
	button.add_theme_stylebox_override("focus", focus)
	button.add_theme_color_override("font_color", text())
	button.add_theme_color_override("font_hover_color", gold_bright())
	button.add_theme_color_override("font_pressed_color", gold_bright())
	button.add_theme_color_override("font_focus_color", text())
	button.add_theme_color_override("font_disabled_color", text())


## A quiet button that sits on a card (Damage, Heal, Add...): a vellum well, brass on hover.
static func quiet_button(button: Button, tint: Color = Color.TRANSPARENT) -> void:
	var t := tint if tint.a > 0.0 else gold()
	var normal := ThemeFactory.box(Color(VELLUM_RAISED, 0.9) if not high_contrast() else p()["surface_raised"], Color(t, 0.45), UiTokens.RADIUS_M, 1, UiTokens.SPACE_3, 5)
	var hover := ThemeFactory.box(Color(VELLUM_RAISED.lightened(0.06), 0.95) if not high_contrast() else p()["surface_raised"].lightened(0.1), Color(t, 0.9), UiTokens.RADIUS_M, 1, UiTokens.SPACE_3, 5)
	ThemeFactory.glow(hover, Color(t, 0.18), 8)
	var down := ThemeFactory.box(Color(VELLUM_SUNKEN, 0.95), Color(t, 0.9), UiTokens.RADIUS_M, 1, UiTokens.SPACE_3, 5)
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", down)
	button.add_theme_stylebox_override("hover_pressed", down)
	button.add_theme_stylebox_override("disabled", ThemeFactory.box(Color(VELLUM_SUNKEN, 0.5), Color(t, 0.2), UiTokens.RADIUS_M, 1, UiTokens.SPACE_3, 5))
	button.add_theme_color_override("font_color", t.lerp(text(), 0.55))
	button.add_theme_color_override("font_hover_color", t.lerp(Color.WHITE, 0.35))
	button.add_theme_color_override("font_pressed_color", t.lerp(Color.WHITE, 0.35))
	button.add_theme_color_override("font_focus_color", t.lerp(text(), 0.55))
	button.add_theme_color_override("font_disabled_color", Color(muted(), 0.5))
	button.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)


## The heading face at a size, for big numbers (HP, AC, modifiers).
static func number_label(text_value: String, size: int, color: Color = Color.TRANSPARENT) -> Label:
	var l := Label.new()
	l.text = text_value
	l.add_theme_font_override("font", UiTokens.heading_font())
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color if color.a > 0.0 else text())
	return l


## Gold small caps: a card's title ("ABILITIES").
static func banner(text_value: String, size: int = UiTokens.SIZE_CAPTION) -> Label:
	var l := Label.new()
	l.text = text_value
	l.uppercase = true
	l.add_theme_font_override("font", UiTokens.banner_font())
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", gold())
	return l


static func label(text_value: String, size: int = UiTokens.SIZE_SMALL, color: Color = Color.TRANSPARENT, wrap: bool = false) -> Label:
	var l := Label.new()
	l.text = text_value
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color if color.a > 0.0 else text())
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


## HP colour for a fraction left.
static func hp_color(ratio: float) -> Color:
	if high_contrast():
		return p()["danger"] if ratio <= 0.25 else (p()["warning"] if ratio <= 0.5 else p()["success"])
	if ratio <= 0.25:
		return HP_LOW
	if ratio <= 0.5:
		return HP_HURT
	return HP_GOOD


## The colour a condition chip uses: danger for the ones that take you out, warning otherwise.
static func condition_color(cid: String) -> Color:
	if cid in ["unconscious", "paralyzed", "petrified", "stunned", "incapacitated"]:
		return p()["danger"]
	if cid in ["poisoned"]:
		return p()["success"]
	if cid in ["invisible"]:
		return p()["info"]
	return p()["warning"]


## A brass rivet: a small diamond with a highlight, for card corners.
static func rivet(c: CanvasItem, at: Vector2, r: float = 2.6) -> void:
	if high_contrast():
		return
	Ornaments.diamond(c, at, r + 0.8, Color(0, 0, 0, 0.35))
	Ornaments.diamond(c, at, r, Color(BRASS, 0.9))
	Ornaments.diamond(c, at + Vector2(-0.6, -0.6), r * 0.42, Color(UiTokens.GOLD_BRIGHT, 0.8))
