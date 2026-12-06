class_name UiTokens
extends RefCounted
## Design tokens: the colours, spacing, sizes and motion every screen is built from. "Parchment on
## night": warm paper-coloured text on deep blue-black, with lantern gold for the one thing that matters
## most on each screen. Change a value here and the whole app follows (ThemeFactory reads these).

# Night (backgrounds and surfaces, darkest first)
const NIGHT := Color("0b0a10")
const BG := Color("13111a")
const SURFACE_SUNKEN := Color("0f0e15")
const SURFACE := Color("1a1723")
const SURFACE_RAISED := Color("231f2e")
const BORDER := Color("342e41")
const BORDER_STRONG := Color("4b4359")
# Parchment (text)
const TEXT := Color("efe5cf")
const TEXT_MUTED := Color("aca28c")
const TEXT_FAINT := Color("9189a0")  # 4.8:1 or better on every surface (WCAG AA for small text)
# Lantern (the accent: one primary action per screen)
const ACCENT := Color("e3ac5c")
const ACCENT_HOVER := Color("f2c27a")
const ACCENT_PRESSED := Color("c28d42")
const ON_ACCENT := Color("1c1409")
const FOCUS := Color("f6d9a2")
# Gilt and leather: the tabletop materials. Gold leaf trims frames and dividers; leather is the HUD's
# bars and trays. The DM's chrome is ember crimson, the players' is arcane blue, so a glance tells you
# whose screen you're looking at (each also carries a written badge, never colour alone).
const GOLD := Color("c9a25e")
const GOLD_BRIGHT := Color("f3d48f")
const GOLD_DEEP := Color("7d6236")
const LEATHER := Color("1d1520")
const LEATHER_RAISED := Color("2a1f2c")
const PARCHMENT := Color("e9dcc0")
const INK := Color("2a1d14")
const DM := Color("c8564b")
const PLAYER := Color("7f9fe0")
# Status
const SUCCESS := Color("86c48f")
const WARNING := Color("e8b64f")
const DANGER := Color("e2735f")
const INFO := Color("92b6e6")

# Spacing: a 4 px scale
const SPACE_1 := 4
const SPACE_2 := 8
const SPACE_3 := 12
const SPACE_4 := 16
const SPACE_5 := 24
const SPACE_6 := 32
const SPACE_7 := 48
const SPACE_8 := 72

const RADIUS_S := 4
const RADIUS_M := 8
const RADIUS_L := 14

## Smallest height for anything clickable (Fitts's law: frequent targets big and close).
const TARGET_MIN := 40

# Type scale, in pixels at 100% interface size
const SIZE_CAPTION := 13
const SIZE_SMALL := 15
const SIZE_BODY := 17
const SIZE_LARGE := 20
const SIZE_H3 := 22
const SIZE_H2 := 30
const SIZE_H1 := 42
const SIZE_DISPLAY := 76

# Motion, in seconds. Everything eases; nothing the player watches moves linearly.
const DUR_FAST := 0.12
const DUR := 0.22
const DUR_SLOW := 0.4


## Colours by role. High contrast brightens text, borders and focus, and darkens surfaces.
static func palette(high_contrast: bool = false) -> Dictionary[String, Color]:
	var hc: Dictionary[String, Color] = {
		"bg": Color("07070a"), "surface_sunken": Color("050507"), "surface": Color("0e0d13"), "surface_raised": Color("17151e"),
		"border": Color("8c829f"), "border_strong": Color("c2b8d4"),
		"text": Color("ffffff"), "text_muted": Color("e0d9ca"), "text_faint": Color("b4adbf"),
		"accent": Color("ffc169"), "accent_hover": Color("ffd28f"), "accent_pressed": Color("e8a64a"), "on_accent": Color("000000"),
		"focus": Color("ffffff"), "success": Color("9be3a5"), "warning": Color("ffd166"), "danger": Color("ff8a75"), "info": Color("a9ccff"),
		"gold": Color("ffd27a"), "gold_bright": Color("ffe7b0"), "gold_deep": Color("b8904a"), "leather": Color("0c0a0e"), "leather_raised": Color("1a161e"),
		"dm": Color("ff8577"), "player": Color("a9c3ff"),
	}
	var normal: Dictionary[String, Color] = {
		"bg": BG, "surface_sunken": SURFACE_SUNKEN, "surface": SURFACE, "surface_raised": SURFACE_RAISED,
		"border": BORDER, "border_strong": BORDER_STRONG,
		"text": TEXT, "text_muted": TEXT_MUTED, "text_faint": TEXT_FAINT,
		"accent": ACCENT, "accent_hover": ACCENT_HOVER, "accent_pressed": ACCENT_PRESSED, "on_accent": ON_ACCENT,
		"focus": FOCUS, "success": SUCCESS, "warning": WARNING, "danger": DANGER, "info": INFO,
		"gold": GOLD, "gold_bright": GOLD_BRIGHT, "gold_deep": GOLD_DEEP, "leather": LEATHER, "leather_raised": LEATHER_RAISED,
		"dm": DM, "player": PLAYER,
	}
	return hc if high_contrast else normal


## The colour for a toast or status of this kind (Bus.INFO, SUCCESS, WARNING, ERROR).
static func status_color(kind: StringName) -> Color:
	match kind:
		&"success":
			return SUCCESS
		&"warning":
			return WARNING
		&"error":
			return DANGER
	return INFO


static func body_font() -> Font:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Segoe UI", "Noto Sans", "Helvetica Neue", "Arial", "sans-serif"])
	f.hinting = TextServer.HINTING_LIGHT
	f.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_AUTO
	return f


static func heading_font() -> Font:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Georgia", "Palatino Linotype", "Book Antiqua", "Cambria", "Times New Roman", "serif"])
	f.font_weight = 700
	f.hinting = TextServer.HINTING_LIGHT
	return f


## Fixed-width, for codes and numbers that must line up (join codes, the F3 overlay).
static func mono_font() -> Font:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Cascadia Mono", "Consolas", "DejaVu Sans Mono", "Courier New", "monospace"])
	f.hinting = TextServer.HINTING_LIGHT
	return f


## The big "LANTERN" wordmark: the heading face, widely spaced.
static func display_font() -> Font:
	var v := FontVariation.new()
	v.base_font = heading_font()
	v.spacing_glyph = 10
	return v


## Small capitals for section banners ("GRAPHICS", "THE TABLE"): the heading face, letter-spaced.
static func banner_font() -> Font:
	var v := FontVariation.new()
	v.base_font = heading_font()
	v.spacing_glyph = 3
	return v


## The accent colour for a seat at the table: the DM's crimson or the players' blue.
static func role_color(role: StringName) -> Color:
	return DM if role == &"dm" else PLAYER


## Seconds for an animation, or 0 when the player asked for reduced motion.
static func dur(seconds: float) -> float:
	return 0.0 if reduce_motion() else seconds


static func reduce_motion() -> bool:
	return bool(Settings.get_value("access/reduce_motion"))


## A tween that eases out (fast start, gentle stop): the default for everything in the UI.
static func tween(node: Node) -> Tween:
	return node.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
