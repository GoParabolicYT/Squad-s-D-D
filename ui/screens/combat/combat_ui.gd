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
