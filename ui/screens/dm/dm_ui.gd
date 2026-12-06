class_name DmUi
extends RefCounted
## Small building blocks shared by the Storyteller's panels and players' views, on the theme tokens:
## compact buttons, chips, headers, lists that teach when empty, and the "who sees this?" menu.

const COMPACT := 32  # in-panel buttons: dense panels at 1366x768 need a little less than TARGET_MIN
const KIND_COLORS := {"ally": Color("86c48f"), "rival": Color("e2735f"), "cooperation": Color("92b6e6")}


static func label(text: String, variation: StringName = &"", wrap: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = variation
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = 60
	return l


static func small(text: String, size: int = UiTokens.SIZE_SMALL, variation: StringName = &"") -> Label:
	var l := label(text, variation)
	l.add_theme_font_size_override("font_size", size)
	return l


static func button(text: String, on_press: Callable = Callable(), variation: StringName = &"", tip: String = "") -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = variation
	b.custom_minimum_size.y = COMPACT
	b.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_ALL
	if on_press.is_valid():
		b.pressed.connect(on_press)
	return b


static func flat(text: String, on_press: Callable = Callable(), tip: String = "") -> Button:
	return button(text, on_press, &"FlatButton", tip)


static func row(separation: int = UiTokens.SPACE_2) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", separation)
	return r


static func column(separation: int = UiTokens.SPACE_2) -> VBoxContainer:
	var c := VBoxContainer.new()
	c.add_theme_constant_override("separation", separation)
	return c


static func spacer() -> Control:
	var s := Control.new()
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return s


## A small rounded tag: "Everyone", "DM only", "Shared", "Hostile".
static func chip(text: String, color: Color = UiTokens.TEXT_MUTED, tip: String = "") -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(color, 0.16)
	sb.border_color = Color(color, 0.55)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(99)
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 1
	sb.content_margin_bottom = 1
	p.add_theme_stylebox_override("panel", sb)
	p.tooltip_text = tip
	p.mouse_filter = Control.MOUSE_FILTER_PASS if tip.is_empty() else Control.MOUSE_FILTER_STOP
	var l := small(text, UiTokens.SIZE_CAPTION)
	l.add_theme_color_override("font_color", color.lightened(0.1))
	p.add_child(l)
	return p


## The chip for a visibility rule: who can see this.
static func vis_chip(vis: Variant, names: Dictionary = {}) -> PanelContainer:
	var v := Vis.normalize(vis)
	match String(v["rule"]):
		Vis.EVERYONE:
			return chip("Everyone", UiTokens.SUCCESS, "Every player can see this.")
		Vis.DM_ONLY:
			return chip("DM only", UiTokens.TEXT_FAINT, "Only you can see this.")
	var text := Vis.describe(v, names)
	return chip(text.left(28) + ("…" if text.length() > 28 else ""), UiTokens.INFO, "Only %s can see this." % text)


## The same as vis_chip, as one small dot (for dense rows): green for everyone, blue for some, faint for
## the DM only; the hover says who.
static func vis_dot(vis: Variant, names: Dictionary = {}) -> Label:
	var v := Vis.normalize(vis)
	var l := small("●", UiTokens.SIZE_SMALL)
	var rule := String(v["rule"])
	l.add_theme_color_override("font_color", UiTokens.SUCCESS if rule == Vis.EVERYONE else (UiTokens.TEXT_FAINT if rule == Vis.DM_ONLY else UiTokens.INFO))
	l.tooltip_text = "Every player can see this." if rule == Vis.EVERYONE else ("Only you can see this." if rule == Vis.DM_ONLY else "Only %s can see this." % Vis.describe(v, names))
	l.mouse_filter = Control.MOUSE_FILTER_STOP
	return l


## A caption header: small, faint, upper-case.
static func header(text: String) -> Label:
	var l := small(text.to_upper(), UiTokens.SIZE_CAPTION, &"Caption")
	l.add_theme_constant_override("line_spacing", 0)
	return l


## What an empty list says: what goes here and how to add it (golden rule: teach in context).
static func empty(text: String) -> Label:
	var l := label(text, &"Caption", true)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.custom_minimum_size.y = 48
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return l


static func scroll(child: Control, horizontal: bool = false) -> ScrollContainer:
	var s := ScrollContainer.new()
	s.size_flags_vertical = Control.SIZE_EXPAND_FILL
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO if horizontal else ScrollContainer.SCROLL_MODE_DISABLED
	child.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.add_child(child)
	return s


static func clear(node: Node) -> void:
	for c in node.get_children():
		node.remove_child(c)
		c.queue_free()


## A sunken box for a list item.
static func item_box(selected: bool = false) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = UiTokens.SURFACE_RAISED if selected else UiTokens.SURFACE_SUNKEN
	sb.border_color = UiTokens.ACCENT if selected else UiTokens.BORDER
	sb.set_border_width_all(1)
	if selected:
		sb.border_width_left = 3
	sb.set_corner_radius_all(UiTokens.RADIUS_M)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	p.add_theme_stylebox_override("panel", sb)
	return p


## Display names for ids: players, characters and parties from the roster.
static func names(state: Dictionary) -> Dictionary:
	var out := {}
	var roster: Dictionary = StoryUtil.dict_at(state, "session/roster")
	for pid: String in roster:
		var r: Dictionary = roster[pid]
		out[pid] = String(r.get("character", pid)) if not String(r.get("character", "")).is_empty() else String(r.get("name", pid))
	var parties: Dictionary = StoryUtil.dict_at(state, "session/parties")
	for id: String in parties:
		out[id] = String((parties[id] as Dictionary).get("name", id))
	return out


## A "Reveal to..." menu button: Everyone, each party, each player. `on_pick(vis: Dictionary)`.
static func audience_menu(text: String, state: Dictionary, on_pick: Callable, tip: String = "Choose who sees it") -> MenuButton:
	var mb := MenuButton.new()
	mb.text = text
	mb.flat = false
	mb.tooltip_text = tip
	mb.custom_minimum_size.y = COMPACT
	mb.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	mb.theme_type_variation = &"OptionButton"
	var choices: Array = [Vis.everyone()]
	var popup := mb.get_popup()
	popup.add_item("Everyone")
	var parties: Dictionary = StoryUtil.dict_at(state, "session/parties")
	for id: String in parties:
		popup.add_item("Party: " + String((parties[id] as Dictionary).get("name", id)))
		choices.append(Vis.party([id]))
	var roster: Dictionary = StoryUtil.dict_at(state, "session/roster")
	if not roster.is_empty():
		popup.add_separator("Only")
	for pid: String in roster:
		var r: Dictionary = roster[pid]
		popup.add_item("%s (%s)" % [r.get("character", pid), r.get("name", pid)])
		choices.append(Vis.players([pid]))
	popup.index_pressed.connect(func(i: int) -> void:
		var item_ids: Array = []
		for k in range(popup.item_count):
			if not popup.is_item_separator(k):
				item_ids.append(k)
		var pos := item_ids.find(i)
		if pos >= 0 and pos < choices.size():
			on_pick.call(choices[pos]))
	return mb


## Toasts a message when the Bus exists (not in bare tests).
static func toast(node: Node, text: String, kind: StringName = &"info") -> void:
	if node.is_inside_tree():
		Bus.toast(text, kind)


static func ago(ms: int, now_ms: int) -> String:
	var s := maxi(0, (now_ms - ms) / 1000)
	if s < 60:
		return "just now"
	if s < 3600:
		return "%d min ago" % (s / 60)
	if s < 86400:
		return "%d h ago" % (s / 3600)
	return "%d days ago" % (s / 86400)
