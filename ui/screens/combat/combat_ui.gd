class_name CombatUi
extends RefCounted
## Small builders the battle screen's parts share: chips, pips, rows and plain-English numbers.

const CONDITION_TINT := Color("e8b64f")


static func clear(node: Node) -> void:
	for c: Node in node.get_children():
		node.remove_child(c)
		c.queue_free()


static func row(sep: int = UiTokens.SPACE_2) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", sep)
	return r


static func column(sep: int = UiTokens.SPACE_2) -> VBoxContainer:
	var c := VBoxContainer.new()
	c.add_theme_constant_override("separation", sep)
	return c


static func label(text: String, variation: StringName = &"", wrap: bool = false, tip: String = "") -> Label:
	var l := Screen.label(text, variation, wrap)
	if not tip.is_empty():
		l.tooltip_text = tip
		l.mouse_filter = Control.MOUSE_FILTER_PASS
	return l


static func button(text: String, variation: StringName = &"", on_press: Callable = Callable(), tip: String = "") -> Button:
	var b := Screen.button(text, variation, on_press)
	b.tooltip_text = tip
	return b


## A small rounded chip ("Prone", "Bless"), with its tooltip.
static func chip(text: String, tip: String = "", tint: Color = Color(0, 0, 0, 0)) -> PanelContainer:
	var p := PanelContainer.new()
	p.theme_type_variation = &"Chip"
	p.tooltip_text = tip
	p.mouse_filter = Control.MOUSE_FILTER_PASS
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	if tint.a > 0.0:
		l.add_theme_color_override("font_color", tint)
	p.add_child(l)
	return p


## A pip for the action economy: "● Action" when it's there, "○ Action" when it's spent. A toggle button.
static func pip(text: String, available: bool, tip: String, on_toggle: Callable) -> Button:
	var b := Button.new()
	b.text = ("● " if available else "○ ") + text
	b.toggle_mode = true
	b.button_pressed = available
	b.theme_type_variation = &"FlatButton" if not available else &""
	b.custom_minimum_size.y = UiTokens.TARGET_MIN
	b.tooltip_text = tip
	if on_toggle.is_valid():
		b.pressed.connect(on_toggle)
	return b


## "23 / 28 HP (+5 temp)" or, when the HP is hidden, the look of it.
static func hp_text(c: Dictionary, hp: Dictionary) -> String:
	if hp.is_empty():
		return ""
	var t := "%d / %d" % [int(hp.get("cur", 0)), int(hp.get("max", 0))]
	if int(hp.get("temp", 0)) > 0:
		t += " (+%d)" % int(hp["temp"])
	return t


## How hurt a creature looks, for players who can't see the numbers.
static func hp_look(hp: Dictionary) -> String:
	var mx := int(hp.get("max", 0))
	if mx <= 0:
		return ""
	var f := float(hp.get("cur", 0)) / float(mx)
	if f <= 0.0:
		return "down"
	if f < 0.5:
		return "bloodied"
	return "unhurt" if f >= 1.0 else "hurt"


static func hp_color(hp: Dictionary) -> Color:
	var mx := int(hp.get("max", 0))
	if mx <= 0:
		return UiTokens.TEXT_MUTED
	var f := float(hp.get("cur", 0)) / float(mx)
	if f <= 0.0:
		return UiTokens.DANGER
	if f < 0.5:
		return UiTokens.WARNING
	return UiTokens.SUCCESS


## Every SRD condition: [{"id", "name"}], sorted by name.
static func condition_list() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Dictionary in RulesAdapter.library().entries("condition"):
		out.append({"id": String(e["id"]), "name": String(e.get("name", e["id"]))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a["name"]) < String(b["name"]))
	return out


static func condition_name(id: String) -> String:
	var e := RulesAdapter.library().get_entry("condition", id)
	return String(e.get("name", id.capitalize())) if not e.is_empty() else id.capitalize()


## The words on a log line's outcome badge, by its fx kind, with the badge's colour. The word carries the
## meaning (colour-blind safe); the colour only helps the eye.
const OUTCOMES := {
	"crit": {"text": "CRIT", "colour": Color("f3d48f"), "tip": "A critical hit: the damage dice are doubled."},
	"hit": {"text": "HIT", "colour": Color("e2735f"), "tip": "The attack hits."},
	"miss": {"text": "MISS", "colour": Color("8d8698"), "tip": "The attack misses."},
	"save": {"text": "SAVE", "colour": Color("92b6e6"), "tip": "A saving throw."},
	"heal": {"text": "HEAL", "colour": Color("86c48f"), "tip": "Hit points regained."},
	"condition": {"text": "COND", "colour": Color("e8b64f"), "tip": "A condition."},
	"reveal": {"text": "AMBUSH", "colour": Color("e2735f"), "tip": "A hidden creature shows itself."},
}


## A small outcome badge ("HIT", "MISS", "CRIT"...) for a log line, or null for kinds without one.
static func outcome_badge(fx_kind: String) -> Control:
	if not OUTCOMES.has(fx_kind):
		return null
	var o: Dictionary = OUTCOMES[fx_kind]
	var col: Color = o["colour"]
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(col, 0.2 if fx_kind != "crit" else 0.32)
	sb.border_color = col
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(UiTokens.RADIUS_S)
	sb.content_margin_left = 6
	sb.content_margin_right = 6
	sb.content_margin_top = 1
	sb.content_margin_bottom = 1
	p.add_theme_stylebox_override("panel", sb)
	p.tooltip_text = String(o["tip"])
	p.mouse_filter = Control.MOUSE_FILTER_PASS
	p.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	p.custom_minimum_size.x = 52
	var l := Label.new()
	l.text = String(o["text"])
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", UiTokens.SIZE_CAPTION)
	l.add_theme_color_override("font_color", col.lightened(0.15) if fx_kind != "miss" else UiTokens.TEXT_MUTED)
	p.add_child(l)
	return p


## A damage chip: the type's glyph and "9 slashing" in the type's colour, with "resisted", "immune" or
## "vulnerable" spelled out. `part`: {type, amount, tag}.
static func damage_chip(part: Dictionary) -> Control:
	var dtype := String(part.get("type", ""))
	var tag := String(part.get("tag", ""))
	var r := row(UiTokens.SPACE_1)
	r.mouse_filter = Control.MOUSE_FILTER_PASS
	r.tooltip_text = "%d %s damage%s" % [int(part.get("amount", 0)), dtype, {"resisted": " (resisted: halved)", "immune": " (immune: none)",
		"vulnerable": " (vulnerable: doubled)"}.get(tag, "")]
	r.add_child(DamageGlyph.new(dtype, 16))
	var l := Label.new()
	l.text = "%d %s%s" % [int(part.get("amount", 0)), dtype if not dtype.is_empty() else "damage", (" · " + tag) if not tag.is_empty() else ""]
	l.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	l.add_theme_color_override("font_color", DamageGlyph.colour_of(dtype))
	r.add_child(l)
	return r


## The damage types, for the damage box.
const DAMAGE_TYPES: Array[String] = ["", "acid", "bludgeoning", "cold", "fire", "force", "lightning", "necrotic", "piercing",
	"poison", "psychic", "radiant", "slashing", "thunder"]


static func option(items: Array, labels: Array = [], selected: int = 0) -> OptionButton:
	var o := OptionButton.new()
	o.custom_minimum_size.y = UiTokens.TARGET_MIN
	for i in items.size():
		o.add_item(String(labels[i]) if i < labels.size() else String(items[i]))
		o.set_item_metadata(i, items[i])
	if o.item_count > 0:
		o.select(clampi(selected, 0, o.item_count - 1))
	return o


static func picked(o: OptionButton) -> Variant:
	return o.get_item_metadata(o.selected) if o.selected >= 0 else null


static func scroll(child: Control) -> ScrollContainer:
	var s := ScrollContainer.new()
	s.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	s.size_flags_vertical = Control.SIZE_EXPAND_FILL
	child.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.add_child(child)
	return s
