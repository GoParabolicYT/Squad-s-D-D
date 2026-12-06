class_name SheetView
extends VBoxContainer
## The character sheet, as one embeddable Control: the full-screen route ("sheet"), the table's side panel
## (SheetPanel) and the "my stats" panel all use it. A header with who the hero is, XP, hit points and the
## vital numbers, then seven tabs (Overview, Combat, Spells, Inventory, Features, Notes, XP & Level).
##
## - Accurate and informative: every number is a Breakdown from the rules adapter; hover shows where it
##   comes from, click rolls it (through the table's dice), right-click offers advantage, disadvantage and
##   the DM's override.
## - Fully editable by whoever may edit: the DM everything (overrides allowed and marked), a player their
##   own hero (core applies the DM's locks and approvals). Every change is a core/character command, so it's
##   undoable (a toast offers Undo), in the audit trail and live on every screen, where it pulses gold.
## - Responsive: one column under 720 px (a side panel), two to 1100, three to 1900, four above.
##
##   var v := SheetView.new()
##   v.setup(link, character_id)

signal builder_requested(character_id: String)
signal level_up_requested(character_id: String)
signal rest_requested(character_id: String, kind: String)
signal open_full_requested(character_id: String)

const NARROW := 720
const MEDIUM := 1100
const HUGE := 1900

var link: SheetLink
var id := ""
## The old "my stats" panel mode: forces the narrow layout.
var compact := false
## The DM's in-place editing (the DM can switch it off to see the sheet as a player does).
var dm_mode := false
var current_tab := "overview"
var rec: Dictionary = {}
var d: Dictionary = {}
## May this viewer change this hero at all (the DM, or its own player)?
var editable := false
## Columns for the current width (1-4).
var cols := 3
## The values that pulsed at the latest refresh that changed anything, by key: "hp", "xp", "tile:ac"...
var last_pulsed: Array[String] = []

var _header: PanelContainer
var _header_class := -1
var _crest: SheetCrest
var _name: SheetValue
var _sub: Label
var _chips: HFlowContainer
var _xp: XpBar
var _ribbon: Button
var _award_line: Label
var _hp_cur: Label
var _hp_max: Label
var _hp_temp: Label
var _hp_bar: SheetHpBar
var _hp_amount: LineEdit
var _tiles: Dictionary = {}
var _rest_btn: Button
var _level_btn: Button
var _insp_btn: Button
var _banner: VBoxContainer
var _tabbar: TabBar
var _scroll: ScrollContainer
var _content: VBoxContainer
var _tab_ids: Array[String] = []
var _pending_refresh := false
var _reveal := true
var _vals: Dictionary = {}
var _new_vals: Dictionary = {}
var _marks: Dictionary = {}
var _width_class := -1
var _dtype: OptionButton
var _amount: LineEdit
var _breathing: Tween


func setup(l: SheetLink, character_id: String, compact_mode: bool = false) -> void:
	link = l
	id = character_id
	compact = compact_mode
	dm_mode = l.is_dm()
	if not link.changed.is_connected(_on_link_changed):
		link.changed.connect(_on_link_changed)
	if is_inside_tree():
		_build()


## Shows another hero in the same view (the side panel's hero switcher).
func set_character(character_id: String) -> void:
	if character_id == id:
		return
	id = character_id
	_vals.clear()
	_reveal = true
	if _header != null:
		_header_class = -1
		refresh()


func _ready() -> void:
	add_theme_constant_override("separation", UiTokens.SPACE_3)
	resized.connect(_on_resized)
	if link != null and get_child_count() == 0:
		_build()


func _exit_tree() -> void:
	if link != null and link.changed.is_connected(_on_link_changed):
		link.changed.disconnect(_on_link_changed)


func _on_link_changed(path: String) -> void:
	if StateStore.touches(path, "heroes/characters/" + id) or path.begins_with("heroes/stash") or path.begins_with("heroes/party_notes") or path.begins_with("heroes/policy") or path == "heroes":
		if not _pending_refresh:
			_pending_refresh = true
			refresh.call_deferred()


func _width_class_for(w: float) -> int:
	if compact or w < NARROW:
		return 0
	if w < MEDIUM:
		return 1
	if w < HUGE:
		return 2
	return 3


func _on_resized() -> void:
	if _content == null:
		return
	var wc := _width_class_for(size.x)
	if wc != _width_class:
		_width_class = wc
		_reveal = false
		refresh.call_deferred()


func _build() -> void:
	for c in get_children():
		c.queue_free()
	_width_class = _width_class_for(size.x if size.x > 0.0 else 1366.0)
	_header = PanelContainer.new()
	_header.add_theme_stylebox_override("panel", SheetStyle.header_band())
	add_child(_header)
	_banner = VBoxContainer.new()
	_banner.add_theme_constant_override("separation", UiTokens.SPACE_2)
	add_child(_banner)
	_tabbar = TabBar.new()
	_tabbar.clip_tabs = true
	_style_tabs(_tabbar)
	_tab_ids.clear()
	for tv: Variant in SheetKit.layout().get("tabs", []):
		var t: Dictionary = tv
		_tab_ids.append(String(t["id"]))
		_tabbar.add_tab(String(t.get("short", t["title"])) if _width_class == 0 else String(t["title"]))
		_tabbar.set_tab_tooltip(_tabbar.tab_count - 1, String(t.get("hint", "")))
	if _tab_ids.is_empty():
		_tab_ids.append("overview")
		_tabbar.add_tab("Overview")
	_tabbar.tab_changed.connect(func(i: int) -> void:
		if i >= 0 and i < _tab_ids.size() and _tab_ids[i] != current_tab:
			show_tab(_tab_ids[i]))
	add_child(_tabbar)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", UiTokens.SPACE_3)
	_scroll.add_child(_content)
	refresh()


## The tab strip: letter-spaced small caps, a gold underline on the open tab.
func _style_tabs(tb: TabBar) -> void:
	var pad := UiTokens.SPACE_3 if _width_class == 0 else UiTokens.SPACE_4
	var none := ThemeFactory.box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 0, pad, 7)
	var sel := ThemeFactory.box(Color(SheetStyle.gold(), 0.07), SheetStyle.gold(), 0, 0, pad, 7)
	sel.border_width_bottom = 2
	var hov := ThemeFactory.box(Color(SheetStyle.gold(), 0.05), Color(SheetStyle.gold(), 0.4), 0, 0, pad, 7)
	hov.border_width_bottom = 1
	tb.add_theme_stylebox_override("tab_unselected", none)
	tb.add_theme_stylebox_override("tab_selected", sel)
	tb.add_theme_stylebox_override("tab_hovered", hov)
	tb.add_theme_stylebox_override("tab_disabled", none)
	tb.add_theme_font_override("font", UiTokens.banner_font())
	tb.add_theme_font_size_override("font_size", 13 if _width_class == 0 else 14)
	tb.add_theme_color_override("font_selected_color", SheetStyle.gold_bright())
	tb.add_theme_color_override("font_unselected_color", SheetStyle.muted())
	tb.add_theme_color_override("font_hovered_color", SheetStyle.text())
	tb.add_theme_constant_override("h_separation", 2)


## Reads the character again and redraws (keeps the tab and scroll position; waits while you type).
func refresh() -> void:
	_pending_refresh = false
	if _content == null:
		return
	var focus := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if focus != null and (focus is TextEdit or focus is LineEdit) and is_ancestor_of(focus) and focus != _hp_amount and focus != _amount:
		if not focus.focus_exited.is_connected(_refresh_later):
			focus.focus_exited.connect(_refresh_later, CONNECT_ONE_SHOT)
		return
	rec = link.record(id)
	if rec.is_empty():
		for c in _content.get_children():
			c.queue_free()
		_header.visible = false
		_content.add_child(SheetStyle.label("This character isn't at the table any more.", UiTokens.SIZE_BODY, SheetStyle.muted()))
		return
	_header.visible = true
	d = RulesAdapter.derive(rec["sheet"])
	editable = SheetCore.may_edit(link, rec)
	cols = [1, 2, 3, 4][_width_class]
	_new_vals = {}
	_marks = {}
	_fill_header()
	_fill_banner()
	var keep := _scroll.scroll_vertical
	_build_tab()
	_restore_scroll.call_deferred(keep)
	var pulsed: Array[String] = []
	for k: Variant in _new_vals:
		if _vals.has(k) and String(_vals[k]) != String(_new_vals[k]) and _marks.has(k) and is_instance_valid(_marks[k]):
			pulsed.append(String(k))
			SheetFx.pulse(_marks[k] as CanvasItem)
	if not pulsed.is_empty():
		last_pulsed = pulsed
	_vals = _new_vals


func _refresh_later() -> void:
	refresh.call_deferred()


func _restore_scroll(v: int) -> void:
	if _scroll != null:
		_scroll.scroll_vertical = v


## Opens a tab (by id: overview, combat, spells, inventory, features, notes, xp). Old ids (main, actions,
## bio) still work.
func show_tab(tab_id: String) -> void:
	var t := String({"main": "overview", "actions": "combat", "bio": "notes"}.get(tab_id, tab_id))
	if not _tab_ids.has(t):
		t = _tab_ids[0]
	current_tab = t
	_reveal = true
	if _tabbar != null and _tabbar.current_tab != _tab_ids.find(t):
		_tabbar.set_current_tab(_tab_ids.find(t))
	if _content != null and not rec.is_empty():
		_new_vals = _vals.duplicate()  # the header's values stay known, so their next change still pulses
		_marks = {}
		_build_tab()
		_vals = _new_vals
		_scroll.scroll_vertical = 0


func _build_tab() -> void:
	for c in _content.get_children():
		_content.remove_child(c)
		c.queue_free()
	var cards: Array[Control] = []
	match current_tab:
		"overview":
			cards = _tab_overview()
		"combat":
			cards = _tab_combat()
		"spells":
			cards = SheetPages.spells(self)
		"inventory":
			cards = SheetPages.inventory(self)
		"features":
			cards = SheetPages.features(self)
		"notes":
			cards = SheetPages.notes(self)
		"xp":
			cards = SheetPages.xp(self)
	if _reveal:
		_reveal = false
		_reveal_cards.call_deferred(cards)


func _reveal_cards(cards: Array[Control]) -> void:
	SheetFx.reveal(cards)


# ------------------------------------------------------------------------------------------------ helpers for the tabs

func sheet() -> Dictionary:
	return rec.get("sheet", {})


func hero_name() -> String:
	return CharacterOps.name_of(rec)


func bd(key: String) -> Breakdown:
	return SheetKit.breakdown_of(d.get(key))


## Can this viewer change things in a field group right now? (DM mode, or their own unlocked hero.)
func can(group_id: String = "") -> bool:
	if link.is_dm():
		return dm_mode
	if not editable:
		return false
	return SheetCore.lock_reason(link, rec, group_id).is_empty()


## A card titled `title`; a lock badge (with the DM's reason) when `group` is locked for this player, and a
## "to confirm" chip when a drafted value under `path` isn't confirmed yet.
func card(title: String, hint: String = "", group: String = "", path: String = "") -> SheetCard:
	var c := SheetCard.new(title, hint, UiTokens.SPACE_4 if cols > 1 else UiTokens.SPACE_3)
	var why := SheetCore.lock_reason(link, rec, group)
	if not why.is_empty():
		c.head.add_child(SheetKit.lock_badge(why))
	if not path.is_empty():
		var note: Variant = SheetCore.unconfirmed_note(rec, path)
		if note != null:
			c.head.add_child(_confirm_chip(path, String(note)))
	return c


func _confirm_chip(path: String, note: String) -> Control:
	var b := Button.new()
	b.text = "To confirm ✓" if editable else "To confirm"
	b.tooltip_text = ("Drafted by the DM, not confirmed yet%s.%s" % [(": " + note) if not note.is_empty() else "", "\nClick when it's right." if editable else ""])
	SheetStyle.quiet_button(b, UiTokens.INFO)
	b.add_theme_font_size_override("font_size", UiTokens.SIZE_CAPTION)
	b.custom_minimum_size.y = 22
	b.disabled = not editable
	b.pressed.connect(func() -> void:
		var paths: Array[String] = []
		for k: Variant in SheetCore.unconfirmed(rec):
			var mark := String(k)
			if mark == path or mark.begins_with(path + "/") or path.begins_with(mark + "/"):
				paths.append(mark)
		SheetCore.confirm(link, id, paths))
	return b


## Lays cards out in `cols` columns: explicit groups (one Array per column) or, with `groups` empty, a
## balanced masonry of `cards` in order.
func place(cards: Array[Control], groups: Array = []) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_3)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_child(row)
	var columns: Array[VBoxContainer] = []
	var n := maxi(1, groups.size() if not groups.is_empty() else cols)
	for i in range(n):
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", UiTokens.SPACE_3)
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(col)
		columns.append(col)
	if not groups.is_empty():
		for i in range(groups.size()):
			var g: Array = groups[i]
			for cv: Variant in g:
				if cv is Control:
					columns[i].add_child(cv as Control)
				if cv is Dictionary:  # {"ratio": 1.3}: this column's share of the width
					columns[i].size_flags_stretch_ratio = float((cv as Dictionary).get("ratio", 1.0))
		return
	var heights: Array[float] = []
	heights.resize(n)
	heights.fill(0.0)
	for c: Control in cards:
		var best := 0
		for i in range(n):
			if heights[i] < heights[best] - 1.0:
				best = i
		columns[best].add_child(c)
		heights[best] += c.get_combined_minimum_size().y + UiTokens.SPACE_3


## Remembers a shown value: when a refresh shows a different one, that node pulses.
func track(key: String, text_value: String, node: CanvasItem) -> void:
	_new_vals[key] = text_value
	_marks[key] = node


## A number you click to roll (or that just explains itself when `kind` is "").
func stat(b: Breakdown, kind: String, stat_id: String, caption: String = "", big: bool = false, mode: String = "normal", override_id: String = "") -> StatButton:
	var req := RollHook.from_breakdown(kind, b, id, stat_id, mode) if not kind.is_empty() else {}
	var sb := StatButton.new(b, req, caption, big)
	sb.stat = override_id
	sb.roll_requested.connect(_roll)
	sb.menu_requested.connect(_stat_menu)
	track("stat:" + stat_id, sb.value_label().text, sb.value_label())
	return sb


func mode_of(key: String) -> String:
	var m: Variant = (d.get("rolls", {}) as Dictionary).get(key)
	return String((m as Dictionary).get("mode", "normal")) if m is Dictionary else "normal"


func _roll(request: Dictionary) -> void:
	link.act(request)


## Right-click on a number: roll with advantage or disadvantage, or (the DM) set or clear an override.
func _stat_menu(button: Button) -> void:
	var sb: StatButton = button as StatButton
	if sb == null:
		return
	var pm := PopupMenu.new()
	var acts: Array[Callable] = []
	if not sb.request.is_empty():
		for m: String in ["normal", "advantage", "disadvantage"]:
			pm.add_item({"normal": "Roll", "advantage": "Roll with advantage", "disadvantage": "Roll with disadvantage"}[m])
			var req := sb.request.duplicate()
			req["mode"] = m
			acts.append(func() -> void: _roll(req))
	if link.is_dm() and dm_mode and not sb.stat.is_empty():
		if pm.item_count > 0:
			pm.add_separator()
			acts.append(Callable())
		pm.add_item("Set a DM override…")
		var st := sb.stat
		var label := sb.breakdown.label if sb.breakdown != null else st
		var now := sb.value()
		acts.append(func() -> void: override_dialog(st, label, now))
		if sb.overridden():
			pm.add_item("Clear the override (back to the rules)")
			acts.append(func() -> void: SheetCore.set_override(link, id, st, 0, "", true))
	if pm.item_count == 0:
		pm.queue_free()
		return
	pm.index_pressed.connect(func(i: int) -> void:
		if i >= 0 and i < acts.size() and acts[i].is_valid():
			acts[i].call())
	pm.popup_hide.connect(pm.queue_free)
	add_child(pm)
	pm.popup(Rect2i(Vector2i(get_global_mouse_position()), Vector2i.ZERO))


## The DM fixes a derived number: a value and a reason, or clears it.
func override_dialog(stat_id: String, label: String, now: int) -> void:
	var m := Modal.new()
	m.set_title("Override %s" % label)
	m.set_message("Your number replaces the rules' until you clear it. The breakdown shows it as a DM override, with your reason, and it's marked with a gold diamond.")
	var f := NumberField.new(now, -99, 999)
	m.body.add_child(f)
	var why := LineEdit.new()
	why.tooltip_text = "Why the number differs from the rules: shown in its breakdown and the change history."
	why.placeholder_text = "Why (e.g. cursed armour, a blessing, a house rule)"
	m.body.add_child(why)
	m.add_button("Cancel", false)
	if not SheetCore.override_of(rec, stat_id).is_empty():
		m.add_button("Clear override", false).pressed.connect(func() -> void: SheetCore.set_override(link, id, stat_id, 0, "", true))
	m.add_button("Set %s" % label, true, &"PrimaryButton").pressed.connect(func() -> void:
		f.commit()
		SheetCore.set_override(link, id, stat_id, f.value, why.text))
	m.open()


## A command for this hero, with an Undo toast (an edit someone made on purpose).
func cmd(type: StringName, payload: Dictionary = {}) -> Result:
	var p := payload.duplicate()
	p["id"] = id
	return link.edit(type, p)


## A command without the toast (toggles that show their own result).
func send(type: StringName, payload: Dictionary = {}) -> Result:
	var p := payload.duplicate()
	p["id"] = id
	return link.send(type, p)


## An edit of raw fields: the DM's goes through character.dm.edit (audited before/after, with the reason),
## a player's through character.edit (locks and approvals apply). Both offer Undo.
func edit(changes: Dictionary, reason: String = "edited on the sheet") -> Result:
	if link.is_dm():
		return cmd(CharacterModule.DM_EDIT, {"changes": changes, "reason": reason})
	return cmd(CharacterModule.EDIT, {"changes": changes})


## Kept for callers of the old sheet.
func _edit(changes: Dictionary, reason: String = "edited on the sheet") -> void:
	edit(changes, reason)


func small(text_value: String, on_press: Callable, tip: String = "", tint: Color = Color.TRANSPARENT) -> Button:
	var b := Button.new()
	b.text = text_value
	b.tooltip_text = tip if not tip.is_empty() else text_value
	b.custom_minimum_size.y = 28
	SheetStyle.quiet_button(b, tint)
	if on_press.is_valid():
		b.pressed.connect(on_press)
	return b


func caption(text_value: String) -> Label:
	var l := SheetStyle.banner(text_value, 11)
	l.add_theme_color_override("font_color", Color(SheetStyle.gold(), 0.85))
	return l


func row(sep: int = UiTokens.SPACE_2) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", sep)
	return h


func tip_label(text_value: String, tip: String, size: int = UiTokens.SIZE_SMALL, color: Color = Color.TRANSPARENT) -> Label:
	var l := SheetStyle.label(text_value, size, color)
	l.tooltip_text = tip
	l.mouse_filter = Control.MOUSE_FILTER_STOP
	return l


## An editable value bound to a raw field (`path`). Players' edits go through character.edit.
func field(path: String, numeric: bool = false, font_size: int = UiTokens.SIZE_SMALL, group: String = "", placeholder: String = "—") -> SheetValue:
	var now: Variant = CharacterData.read(rec, path, "")
	var shown := str(now) if now != null and str(now) != "" else placeholder
	var v := SheetValue.new(shown, numeric, font_size)
	v.dm = link.is_dm()
	v.set_editable(can(group), SheetCore.lock_reason(link, rec, group) if editable else "Only %s's player or the DM can change this." % hero_name())
	v.committed.connect(func(value: Variant) -> void: edit({path: value}, "set %s" % CharacterData.path_label(path)))
	return v


func pips(total: int, left: int, color: Color, on_click: Callable = Callable(), tip: String = "") -> HBoxContainer:
	return SheetKit.pips(total, left, color, on_click, tip)


# ------------------------------------------------------------------------------------------------ header

func _fill_header() -> void:
	var wc := _width_class
	if _header_class != wc or _header.get_child_count() == 0:
		_build_header(wc)
	_crest.set_record(rec)
	_name.set_text(hero_name())
	_name.dm = link.is_dm()
	_name.set_editable(can("identity"), "The name is %s's player's (or the DM's) to change." % hero_name())
	var bits: Array[String] = []
	var lvl := CharacterData.total_level(sheet())
	var sp := SheetCore.species_line(sheet())
	bits.append(("Level %d " % lvl if lvl > 0 else "") + ((sp + " ") if not sp.is_empty() else "") + SheetCore.class_line(sheet()))
	if not String(sheet().get("background", "")).is_empty():
		bits.append(RulesAdapter.name_of("background", String(sheet()["background"])))
	var align := String(CharacterData.read(rec, "sheet/details/alignment", ""))
	if not align.is_empty():
		bits.append(align)
	_sub.text = " · ".join(bits)
	_sub.tooltip_text = _sub.text
	_fill_chips()
	# XP
	var prog := SheetCore.progress(link, rec)
	_xp.set_track(prog)
	track("xp", str(int(prog["xp"])), _xp)
	var award: Dictionary = prog.get("last_award", {})
	_award_line.visible = not award.is_empty()
	_award_line.text = "★ Latest award  " + SheetCore.award_line(award)
	_award_line.tooltip_text = "The DM's latest XP award%s. Click for every award (XP & Level)." % ((" (from %s)" % SheetCore.actor_label(link, String(award.get("by", "")))) if not award.is_empty() else "")
	track("award", _award_line.text, _award_line)
	var ready := bool(prog["ready"])
	_ribbon.visible = ready
	_ribbon.disabled = not editable  # someone else's hero: it says so, but only its player or the DM levels it
	_ribbon.text = "Level up!" if String(prog["levelling"]) != "milestone" else "Level granted!"
	_ribbon.tooltip_text = ("Enough XP for level %d. Open the level-up to choose hit points and new features." % (int(prog["level"]) + 1)) if String(prog["levelling"]) != "milestone" else "The DM granted a milestone level."
	if ready and (_breathing == null or not _breathing.is_valid()):
		_breathing = SheetFx.breathe(_ribbon)
	elif not ready and _breathing != null and _breathing.is_valid():
		_breathing.kill()
		_ribbon.self_modulate = Color.WHITE
	# HP
	var mx := CharacterOps.hp_max(d)
	var cur := CharacterOps.hp_current(rec, d)
	var temp := CharacterOps.hp_temp(rec)
	_hp_cur.text = str(cur)
	_hp_cur.add_theme_color_override("font_color", SheetStyle.hp_color(float(cur) / maxf(1.0, mx)).lightened(0.15))
	_hp_max.text = "/ %d" % mx
	_hp_max.tooltip_text = bd("hp_max").explain()
	_hp_temp.visible = temp > 0
	_hp_temp.text = "+%d temp" % temp
	_hp_bar.set_hp(cur, mx, temp)
	_hp_bar.tooltip_text = "%d of %d hit points%s.\n%s" % [cur, mx, (" and %d temporary" % temp) if temp > 0 else "", bd("hp_max").explain()]
	track("hp", "%d/%d/%d" % [cur, mx, temp], _hp_cur)
	var hp_ok := editable and (link.is_dm() or SheetCore.lock_reason(link, rec, "hp").is_empty())
	for n: String in ["dmg", "heal", "temp"]:
		var b := _header.find_child("Hp" + n.capitalize(), true, false) as Button
		if b != null:
			b.disabled = not hp_ok
	_hp_amount.editable = hp_ok
	# tiles
	_tile("ac", bd("ac"), "", "ac")
	_tile("initiative", bd("initiative"), "initiative", "initiative", mode_of("initiative"))
	_tile("speed", bd("speed"), "", "speed")
	_tile("proficiency", bd("proficiency"), "", "")
	var pp := SheetKit.breakdown_of((d.get("passive", {}) as Dictionary).get("perception"))
	_tile("passive", pp, "", "passive.perception")
	# actions
	_rest_btn.disabled = not editable
	_level_btn.visible = editable and (ready or link.is_dm())
	_level_btn.theme_type_variation = &"PrimaryButton" if ready else &""
	if ready:
		_level_btn.remove_theme_stylebox_override("normal")
	_insp_btn.visible = true
	var insp := bool(CharacterData.read(rec, "sheet/inspiration", false))
	_insp_btn.text = ("★ Inspired" if insp else "☆ Inspiration")
	_insp_btn.add_theme_color_override("font_color", SheetStyle.gold_bright() if insp else SheetStyle.muted())
	_insp_btn.disabled = not (link.is_dm() or (editable and insp))
	_insp_btn.tooltip_text = "Inspiration: spend it for advantage on one roll. The DM grants it%s." % ("; click to spend it" if insp else "")


func _tile(key: String, b: Breakdown, kind: String, override_id: String, mode: String = "normal") -> void:
	var sb: StatButton = _tiles.get(key) as StatButton
	if sb == null:
		return
	sb.set_breakdown(b)
	sb.stat = override_id
	sb.request = RollHook.from_breakdown(kind, b, id, key, mode) if not kind.is_empty() else {}
	track("tile:" + key, sb.value_label().text, sb.value_label())


func _build_header(wc: int) -> void:
	_header_class = wc
	for c in _header.get_children():
		_header.remove_child(c)
		c.queue_free()
	_tiles.clear()
	var narrow := wc == 0
	_crest = SheetCrest.new(64 if narrow else 84)
	_crest.tooltip_text = "Portrait"
	_name = SheetValue.new("", false, 22 if narrow else 30, true)
	_name.display.add_theme_color_override("font_color", SheetStyle.text())
	_name.committed.connect(func(v: Variant) -> void:
		if not String(v).strip_edges().is_empty():
			edit({"sheet/name": String(v).strip_edges()}, "rename"))
	_sub = SheetStyle.label("", UiTokens.SIZE_SMALL, SheetStyle.muted(), true)
	_sub.max_lines_visible = 2
	_sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_sub.mouse_filter = Control.MOUSE_FILTER_STOP
	_chips = HFlowContainer.new()
	_chips.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	_chips.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	_xp = XpBar.new(narrow)
	_xp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_xp.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			show_tab("xp"))
	_xp.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_ribbon = Button.new()
	_ribbon.text = "Level up!"
	_ribbon.theme_type_variation = &"PrimaryButton"
	_ribbon.custom_minimum_size = Vector2(0, 26)
	_ribbon.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	_ribbon.pressed.connect(func() -> void: level_up_requested.emit(id))
	_ribbon.visible = false
	_award_line = SheetStyle.label("", UiTokens.SIZE_CAPTION, SheetStyle.gold_bright())
	_award_line.clip_text = true
	_award_line.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_award_line.mouse_filter = Control.MOUSE_FILTER_STOP
	_award_line.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_award_line.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			show_tab("xp"))
	# HP block
	var hp := VBoxContainer.new()
	hp.add_theme_constant_override("separation", 2)
	var top := row(UiTokens.SPACE_2)
	top.add_child(caption("Hit points"))
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(sp)
	_hp_temp = SheetStyle.label("", UiTokens.SIZE_CAPTION, SheetStyle.HP_TEMP.lightened(0.2))
	_hp_temp.tooltip_text = "Temporary hit points go first and don't stack."
	_hp_temp.mouse_filter = Control.MOUSE_FILTER_STOP
	top.add_child(_hp_temp)
	hp.add_child(top)
	var nums := row(UiTokens.SPACE_1)
	_hp_cur = SheetStyle.number_label("0", 26 if narrow else 30)
	nums.add_child(_hp_cur)
	_hp_max = SheetStyle.label("/ 0", UiTokens.SIZE_LARGE, SheetStyle.muted())
	_hp_max.add_theme_font_override("font", UiTokens.heading_font())
	_hp_max.mouse_filter = Control.MOUSE_FILTER_STOP
	_hp_max.size_flags_vertical = Control.SIZE_SHRINK_END
	nums.add_child(_hp_max)
	hp.add_child(nums)
	_hp_bar = SheetHpBar.new(10.0)
	_hp_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hp.add_child(_hp_bar)
	var quick := row(UiTokens.SPACE_1)
	_hp_amount = LineEdit.new()
	_hp_amount.text = "5"
	_hp_amount.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hp_amount.custom_minimum_size = Vector2(46, 28)
	_hp_amount.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	_hp_amount.add_theme_stylebox_override("normal", SheetStyle.well(UiTokens.RADIUS_M, 4, 2))
	_hp_amount.tooltip_text = "How much: type a number, then Damage, Heal or Temp."
	_hp_amount.select_all_on_focus = true
	quick.add_child(_hp_amount)
	var dmg := small("− Damage", func() -> void: _quick_hp("damage"), "Take this much damage (temporary HP go first).", SheetStyle.HP_LOW)
	dmg.name = "HpDmg"
	var heal := small("+ Heal", func() -> void: _quick_hp("heal"), "Heal this much, up to your maximum.", SheetStyle.HP_GOOD)
	heal.name = "HpHeal"
	var tmp := small("Temp", func() -> void: _quick_hp("temp"), "Gain this many temporary hit points (the higher amount wins).", SheetStyle.HP_TEMP)
	tmp.name = "HpTemp"
	for b: Button in [dmg, heal, tmp]:
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", UiTokens.SIZE_CAPTION)
		quick.add_child(b)
	hp.add_child(quick)
	# tiles
	var tiles := row(UiTokens.SPACE_1)
	for spec: Array in [["ac", "AC", "shield", false], ["initiative", "Init", "medallion", true], ["speed", "Speed", "medallion", false], ["proficiency", "Prof", "medallion", true], ["passive", "Passive", "medallion", false]]:
		var sb := StatButton.new(Breakdown.new(""), {}, String(spec[1]), true, bool(spec[3]))
		sb.frame = String(spec[2])
		sb.roll_requested.connect(_roll)
		sb.menu_requested.connect(_stat_menu)
		sb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		if narrow:
			sb.custom_minimum_size = Vector2(56, 56)
			sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		else:
			sb.custom_minimum_size = Vector2(58, 70) if String(spec[0]) == "ac" else Vector2(70 if String(spec[0]) == "passive" else 60, 66)
		_tiles[String(spec[0])] = sb
		if String(spec[0]) == "ac":
			sb.pressed.connect(func() -> void:
				if link.is_dm() and dm_mode:
					override_dialog("ac", "Armor class", sb.value()))
		tiles.add_child(sb)
	(_tiles["passive"] as StatButton).tooltip_text = "Passive Perception"
	# actions
	_rest_btn = small("Rest…", func() -> void: rest_requested.emit(id, ""), "A short or a long rest.")
	_level_btn = Button.new()
	_level_btn.text = "Level up"
	_level_btn.custom_minimum_size.y = 28
	_level_btn.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	_level_btn.tooltip_text = "See what the next level brings, then choose."
	_level_btn.pressed.connect(func() -> void: level_up_requested.emit(id))
	_insp_btn = small("☆ Inspiration", func() -> void:
		var on := bool(CharacterData.read(rec, "sheet/inspiration", false))
		cmd(CharacterModule.INSPIRATION, {"on": not on}))
	# assemble
	var who := VBoxContainer.new()
	who.add_theme_constant_override("separation", 1)
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	who.add_child(_name)
	who.add_child(_sub)
	who.add_child(_chips)
	if narrow:
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", UiTokens.SPACE_2)
		_header.add_child(col)
		var r1 := row(UiTokens.SPACE_3)
		r1.add_child(_crest)
		r1.add_child(who)
		col.add_child(r1)
		var xr := row(UiTokens.SPACE_2)
		xr.add_child(_xp)
		xr.add_child(_ribbon)
		col.add_child(xr)
		col.add_child(_award_line)
		hp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_child(hp)
		col.add_child(tiles)
		var acts := row(UiTokens.SPACE_1)
		for b: Button in [_rest_btn, _level_btn, _insp_btn]:
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			acts.add_child(b)
		col.add_child(acts)
		return
	var main := row(UiTokens.SPACE_3)
	_header.add_child(main)
	main.add_child(_crest)
	var xr2 := row(UiTokens.SPACE_2)
	xr2.add_child(_xp)
	xr2.add_child(_ribbon)
	who.add_child(xr2)
	who.add_child(_award_line)
	who.custom_minimum_size.x = 280
	main.add_child(who)
	hp.custom_minimum_size.x = 230
	hp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	main.add_child(_divider())
	main.add_child(hp)
	main.add_child(_divider())
	main.add_child(tiles)
	var acts2 := VBoxContainer.new()
	acts2.add_theme_constant_override("separation", UiTokens.SPACE_1)
	acts2.alignment = BoxContainer.ALIGNMENT_CENTER
	acts2.custom_minimum_size.x = 108
	acts2.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	for b: Button in [_rest_btn, _level_btn, _insp_btn]:
		acts2.add_child(b)
	main.add_child(acts2)


func _divider() -> Control:
	var c := ColorRect.new()
	c.color = Color(SheetStyle.BRASS, 0.3)
	c.custom_minimum_size = Vector2(1, 0)
	c.size_flags_vertical = Control.SIZE_FILL
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


func _quick_hp(kind: String) -> void:
	var n: Variant = SheetValue._parse(_hp_amount.text)
	if n == null or int(n) <= 0:
		Bus.toast("Type how many hit points first (a number like 7).", Bus.INFO)
		_hp_amount.grab_focus()
		return
	match kind:
		"damage":
			cmd(CharacterModule.HP_DAMAGE, {"amount": int(n)})
		"heal":
			cmd(CharacterModule.HP_HEAL, {"amount": int(n)})
		"temp":
			cmd(CharacterModule.HP_TEMP, {"amount": int(n)})


func _chip(text_value: String, color: Color, tip: String = "", on_press: Callable = Callable()) -> Control:
	if on_press.is_valid():
		var b := Button.new()
		b.text = text_value
		b.tooltip_text = tip
		b.custom_minimum_size.y = 22
		b.add_theme_font_size_override("font_size", UiTokens.SIZE_CAPTION)
		var n := SheetStyle.chip_box(color)
		var h := SheetStyle.chip_box(color.lightened(0.15))
		h.bg_color = Color(color, 0.28)
		for st: String in ["normal", "focus"]:
			b.add_theme_stylebox_override(st, n)
		for st: String in ["hover", "pressed", "hover_pressed"]:
			b.add_theme_stylebox_override(st, h)
		b.add_theme_color_override("font_color", color.lightened(0.2))
		b.add_theme_color_override("font_hover_color", color.lightened(0.45))
		b.pressed.connect(on_press)
		return b
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", SheetStyle.chip_box(color))
	var l := SheetStyle.label(text_value, UiTokens.SIZE_CAPTION, color.lightened(0.2))
	p.add_child(l)
	p.tooltip_text = tip
	p.mouse_filter = Control.MOUSE_FILTER_STOP if not tip.is_empty() else Control.MOUSE_FILTER_IGNORE
	return p


func _fill_chips() -> void:
	for c in _chips.get_children():
		_chips.remove_child(c)
		c.queue_free()
	var status := String(CharacterData.read(rec, "meta/status", "draft"))
	if status != "approved":
		_chips.add_child(_chip(CharacterData.status_label(status), SheetStyle.p()["info"], String(CharacterData.read(rec, "meta/review_note", ""))))
	if bool(CharacterData.read(rec, "sheet/inspiration", false)):
		_chips.add_child(_chip("★ Inspired", SheetStyle.gold_bright(), "Inspiration: advantage on one roll."))
	var conc: Variant = CharacterData.read(rec, "sheet/spellcasting/concentrating_on")
	if conc != null and not String(conc).is_empty():
		var can_end := editable
		_chips.add_child(_chip("◉ Concentrating: %s" % RulesAdapter.name_of("spell", String(conc)), SheetStyle.p()["info"],
			"Concentration ends if you're incapacitated, cast another concentration spell, or fail a Con save when hit (DC 10 or half the damage)." + ("\nClick to end it." if can_end else ""),
			(func() -> void: cmd(CharacterModule.CONCENTRATION, {"spell": ""})) if can_end else Callable()))
	var exh := SheetCore.exhaustion(rec)
	if exh > 0:
		var lines: Array[String] = []
		for e: Dictionary in SheetCore.exhaustion_levels():
			if int(e["level"]) <= exh:
				lines.append("%d: %s" % [int(e["level"]), e["text"]])
		_chips.add_child(_chip("Exhaustion %d" % exh, SheetStyle.p()["danger"] if exh >= 4 else SheetStyle.p()["warning"], "Exhaustion level %d:\n%s" % [exh, "\n".join(lines)]))
	for cv: Variant in CharacterData.read(rec, "sheet/conditions", []):
		var c: Dictionary = cv
		var cid := String(c.get("id", ""))
		if cid == "exhaustion":
			continue
		_chips.add_child(_chip(cid.capitalize(), SheetStyle.condition_color(cid), condition_text(cid) + ((" (from %s)" % c["source"]) if c.has("source") else "")))
	var pilot := link.pilot_of(rec)
	if pilot == "dm":
		_chips.add_child(_chip("Piloted by the DM", SheetStyle.p()["accent"], "Their player is away: the DM plays this hero until they're back, then hands it over."))
	elif not pilot.is_empty():
		_chips.add_child(_chip("Stand-in: %s" % pilot, SheetStyle.p()["player"], "The DM asked another player to play this hero for now."))
	var owner := String(CharacterData.read(rec, "meta/owner", ""))
	if link.is_dm() and not owner.is_empty():
		_chips.add_child(_chip("Player: %s" % owner, SheetStyle.p()["player"]))
	elif not link.is_dm() and owner != link.actor:
		_chips.add_child(_chip("Read only", SheetStyle.muted(), "This is another player's hero: you can look, and roll nothing."))
	if editable and (not link.is_dm() or dm_mode):
		_chips.add_child(_chip("✎ Editable", SheetStyle.gold(), "Values with a frame (name, scores, HP, coins, quantities, notes) change when you click them: type, then Enter. Esc cancels. Every change shows a toast with Undo.%s" % (" As the DM you can also right-click a number to override it." if link.is_dm() else "")))
	var marks := SheetCore.unconfirmed(rec)
	if not marks.is_empty():
		var names: Array[String] = []
		for k: Variant in marks:
			names.append(CharacterData.path_label(String(k)))
		_chips.add_child(_chip("%d to confirm" % marks.size(), SheetStyle.p()["info"], "Drafted by the DM, not confirmed yet: %s.%s" % [", ".join(names), "\nClick to confirm them all." if editable else ""],
			(func() -> void: SheetCore.confirm(link, id)) if editable else Callable()))
	_chips.visible = _chips.get_child_count() > 0


func condition_text(cid: String) -> String:
	var e := RulesAdapter.entry("condition", cid)
	return String(e.get("summary", e.get("description", cid.capitalize())))


func _fill_banner() -> void:
	for c in _banner.get_children():
		_banner.remove_child(c)
		c.queue_free()
	var todo := CharacterData.todo(rec)
	var pending: Array = CharacterData.read(rec, "meta/pending", [])
	if not todo.is_empty() and editable and _width_class > 0:
		var p := PanelContainer.new()
		p.add_theme_stylebox_override("panel", ThemeFactory.box(Color(UiTokens.GOLD, 0.08), Color(UiTokens.GOLD, 0.6), UiTokens.RADIUS_M, 1, UiTokens.SPACE_4, UiTokens.SPACE_2))
		var r := row(UiTokens.SPACE_3)
		p.add_child(r)
		r.add_child(SheetStyle.banner("To fill in"))
		var names: Array[String] = []
		var tips: Array[String] = []
		for t: Dictionary in todo:
			names.append(String(t["label"]))
			if not String(t["hint"]).is_empty():
				tips.append("%s: %s" % [t["label"], t["hint"]])
		var l := tip_label(" · ".join(names), "\n".join(tips), UiTokens.SIZE_SMALL, SheetStyle.muted())
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.clip_text = true
		r.add_child(l)
		r.add_child(small("Finish in the builder", func() -> void: builder_requested.emit(id), "Open this hero in the builder to finish the steps it still needs."))
		_banner.add_child(p)
	if not pending.is_empty() and (link.is_dm() or editable):
		var c := card("Waiting for the DM", "%d request%s" % [pending.size(), "" if pending.size() == 1 else "s"])
		for pv: Variant in pending:
			var pr: Dictionary = pv
			var r2 := row()
			var l2 := SheetStyle.label(String(pr.get("what", "")), UiTokens.SIZE_SMALL, Color.TRANSPARENT, true)
			l2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			r2.add_child(l2)
			if link.is_dm():
				var rid := String(pr.get("id", ""))
				r2.add_child(small("Approve", func() -> void: send(CharacterModule.DECIDE, {"request": rid, "approve": true}), "", SheetStyle.p()["success"]))
				r2.add_child(small("Decline", func() -> void: send(CharacterModule.DECIDE, {"request": rid, "approve": false})))
			c.body.add_child(r2)
		_banner.add_child(c)
	_banner.visible = _banner.get_child_count() > 0


# ------------------------------------------------------------------------------------------------ Overview

func _tab_overview() -> Array[Control]:
	var ab := _abilities_card()
	var sk := _skills_card()
	var senses := _senses_card()
	var cond := _conditions_card()
	var vit := _vitals_card()
	var res := _resources_card()
	var atk := _attacks_card(true)
	match cols:
		1:
			place([], [[ab, cond, vit, sk, res, atk, senses]])
		2:
			place([], [[ab, vit, senses, atk], [sk, cond, res]])
		3:
			place([], [[ab, senses], [sk, atk, {"ratio": 1.12}], [cond, vit, res]])
		_:
			place([], [[ab, senses], [sk], [cond, vit], [atk, res]])
	return [ab, sk, senses, cond, vit, res, atk]


func _abilities_card() -> SheetCard:
	var c := card("Abilities & saves", "click: roll · score: edit" if can("abilities") else "click to roll", "abilities", "sheet/abilities")
	var grid := GridContainer.new()
	grid.columns = 3 if cols != 1 or size.x > 380.0 else 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	grid.add_theme_constant_override("v_separation", UiTokens.SPACE_2)
	c.body.add_child(grid)
	var abilities: Dictionary = d.get("abilities", {})
	var saves: Dictionary = d.get("saves", {})
	var prof_saves: Dictionary = d.get("save_proficient", {})
	for ab: String in CharacterData.ABILITIES:
		var r: Dictionary = abilities.get(ab, {})
		var score := SheetKit.breakdown_of(r.get("score"))
		var mod := int(r.get("mod", 0))
		var plaque := PanelContainer.new()
		plaque.add_theme_stylebox_override("panel", SheetStyle.well(UiTokens.RADIUS_M, 4, 4))
		plaque.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 0)
		plaque.add_child(v)
		var nm := SheetStyle.banner(String(CharacterData.ABILITY_LABELS[ab]), 10)
		nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		v.add_child(nm)
		var check := Breakdown.new("%s check" % CharacterData.ABILITY_LABELS[ab]).add("%s modifier (score %d)" % [CharacterData.ABILITY_SHORT[ab].capitalize(), score.total()], mod)
		var mb := stat(check, "check", "check.%s" % ab, "", true, mode_of("check.%s" % ab), "")
		mb.custom_minimum_size = Vector2(0, 40)
		mb.value_label().add_theme_font_size_override("font_size", 26)
		mb.tooltip_text = "%s check %s\n%s\nClick to roll." % [CharacterData.ABILITY_LABELS[ab], SheetKit.signed(mod), score.explain()]
		v.add_child(mb)
		# the score: an oval you can edit (sets the base so the total becomes what you type)
		var srow := HBoxContainer.new()
		srow.alignment = BoxContainer.ALIGNMENT_CENTER
		var sv := SheetValue.new(str(score.total()), true, UiTokens.SIZE_SMALL, true)
		sv.display.alignment = HORIZONTAL_ALIGNMENT_CENTER
		sv.display.custom_minimum_size = Vector2(40, 22)
		sv.display.add_theme_stylebox_override("normal", ThemeFactory.box(Color(SheetStyle.VELLUM_RAISED, 0.9), Color(SheetStyle.BRASS_DIM, 0.9), 99, 1, 6, 0))
		sv.dm = link.is_dm()
		sv.range_hint(1, 30, "Ability scores run from 1 to 30.")
		sv.set_editable(can("abilities"), SheetCore.lock_reason(link, rec, "abilities"))
		sv.display.tooltip_text = score.explain() + ("\nClick to change the score." if can("abilities") else "")
		var base := int(CharacterData.read(rec, "sheet/abilities/" + ab, 10))
		var bonus := score.total() - base
		var ab_id := ab
		sv.committed.connect(func(n: Variant) -> void:
			var new_base := int(n) - bonus
			edit({"sheet/abilities/" + ab_id: new_base}, "set %s to %d" % [CharacterData.ABILITY_SHORT[ab_id], int(n)]))
		srow.add_child(sv)
		v.add_child(srow)
		track("score:" + ab, str(score.total()), sv.display)
		# the save
		var srow2 := HBoxContainer.new()
		srow2.alignment = BoxContainer.ALIGNMENT_CENTER
		srow2.add_theme_constant_override("separation", 2)
		var proficient := bool(prof_saves.get(ab, false))
		var mark := SheetStyle.label("●" if proficient else "○", 11, SheetStyle.gold() if proficient else SheetStyle.faint())
		mark.tooltip_text = "Proficient in %s saves" % CharacterData.ABILITY_LABELS[ab] if proficient else "Not proficient in %s saves" % CharacterData.ABILITY_LABELS[ab]
		mark.mouse_filter = Control.MOUSE_FILTER_STOP
		srow2.add_child(mark)
		srow2.add_child(SheetStyle.label("save", UiTokens.SIZE_CAPTION, SheetStyle.faint()))
		var sv2 := SheetKit.breakdown_of(saves.get(ab))
		var save_b := stat(sv2, "save", "save.%s" % ab, "", false, mode_of("save.%s" % ab), "save.%s" % ab)
		save_b.custom_minimum_size = Vector2(36, 22)
		srow2.add_child(save_b)
		v.add_child(srow2)
		grid.add_child(plaque)
	return c


func _skills_card() -> SheetCard:
	var c := card("Skills", "● proficient  ◆ expertise", "proficiencies", "sheet/proficiencies")
	var skills: Dictionary = d.get("skills", {})
	var levels: Dictionary = d.get("skill_proficiency", {})
	var ids: Array = skills.keys()
	ids.sort()
	var two := cols != 1 or size.x > 520.0
	var grid := GridContainer.new()
	grid.columns = 8 if two else 4
	grid.add_theme_constant_override("h_separation", 4)
	grid.add_theme_constant_override("v_separation", 0)
	c.body.add_child(grid)
	var order: Array = ids
	if two:
		# read down the first column, then the second
		order = []
		var half := int(ceil(ids.size() / 2.0))
		for i in range(half):
			order.append(ids[i])
			if i + half < ids.size():
				order.append(ids[i + half])
	var can_prof := can("proficiencies")
	for sk: Variant in order:
		var sid := String(sk)
		var lvl := String(levels.get(sid, "none"))
		var dot := Button.new()
		dot.focus_mode = Control.FOCUS_NONE
		dot.text = {"expertise": "◆", "proficient": "●", "half": "◐"}.get(lvl, "○")
		SheetStyle.value_button(dot, 2, 0)
		dot.add_theme_color_override("font_color", SheetStyle.gold() if lvl in ["proficient", "expertise"] else SheetStyle.faint())
		dot.add_theme_font_size_override("font_size", 12)
		dot.custom_minimum_size = Vector2(20, 22)
		var what: String = {"expertise": "expertise (proficiency ×2)", "proficient": "proficient", "half": "half proficiency (Jack of All Trades)"}.get(lvl, "not proficient")
		dot.tooltip_text = "%s: %s.%s" % [skill_name(sid), what, ("\nClick: " + _next_prof_text(lvl)) if can_prof else ""]
		dot.disabled = not can_prof
		dot.pressed.connect(func() -> void: _cycle_proficiency(sid, lvl))
		grid.add_child(dot)
		var ab := String(CharacterRules.SKILL_ABILITY.get(sid, ""))
		var nm := SheetStyle.label(skill_name(sid), UiTokens.SIZE_SMALL, SheetStyle.text() if lvl in ["proficient", "expertise"] else SheetStyle.muted())
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nm.clip_text = true
		nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		grid.add_child(nm)
		grid.add_child(SheetStyle.label(String(CharacterData.ABILITY_SHORT.get(ab, "")).to_lower(), 11, SheetStyle.faint()))
		var b := stat(SheetKit.breakdown_of(skills[sk]), "check", "skill.%s" % sid, "", false, mode_of("check.%s" % ab), "skill.%s" % sid)
		b.custom_minimum_size = Vector2(34, 22)
		grid.add_child(b)
	return c


## "Sleight of Hand", "Animal Handling": a skill's name from the rules data.
static func skill_name(sid: String) -> String:
	return RulesAdapter.name_of("skill", sid).replace(" Of ", " of ")


func _next_prof_text(lvl: String) -> String:
	match lvl:
		"proficient":
			return "make it expertise"
		"expertise":
			return "remove the proficiency"
	return "add proficiency"


## none → proficient → expertise → none.
func _cycle_proficiency(skill: String, lvl: String) -> void:
	var skills: Array = (CharacterData.read(rec, "sheet/proficiencies/skills", []) as Array).duplicate()
	var expert: Array = (CharacterData.read(rec, "sheet/proficiencies/expertise", []) as Array).duplicate()
	match lvl:
		"proficient":
			if not skills.has(skill):
				skills.append(skill)  # proficient from a background or race: make it explicit so expertise counts
			expert.append(skill)
			edit({"sheet/proficiencies/skills": skills, "sheet/proficiencies/expertise": expert}, "%s expertise" % skill_name(skill))
		"expertise":
			expert.erase(skill)
			skills.erase(skill)
			edit({"sheet/proficiencies/skills": skills, "sheet/proficiencies/expertise": expert}, "%s proficiency removed" % skill_name(skill))
		_:
			skills.append(skill)
			edit({"sheet/proficiencies/skills": skills}, "%s proficiency" % skill_name(skill))


func _senses_card() -> SheetCard:
	var c := card("Senses & defenses")
	var passive: Dictionary = d.get("passive", {})
	var r := row(UiTokens.SPACE_2)
	for k: String in ["perception", "insight", "investigation"]:
		var b := SheetKit.breakdown_of(passive.get(k))
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", -2)
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var sb := stat(b, "", "passive.%s" % k, "", false, "normal", "passive.%s" % k)
		sb.signed = false
		sb.set_breakdown(b)
		sb.value_label().add_theme_font_size_override("font_size", 22)
		sb.custom_minimum_size = Vector2(0, 34)
		box.add_child(sb)
		var l := SheetStyle.label("Passive %s" % k.capitalize(), 11, SheetStyle.faint())
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(l)
		r.add_child(box)
	c.body.add_child(r)
	var lines: Array[String] = []
	var race := RulesAdapter.entry("race", String(sheet().get("species", "")))
	var dv := int(race.get("darkvision", 0))
	if dv > 0:
		lines.append("Darkvision %d ft" % dv)
	var res: Array = d.get("resistances", [])
	if not res.is_empty():
		lines.append("Resistant: %s" % ", ".join(PackedStringArray(res.map(func(x: Variant) -> String: return String(x)))))
	var imm: Array = d.get("immunities", [])
	if not imm.is_empty():
		lines.append("Immune: %s" % ", ".join(PackedStringArray(imm.map(func(x: Variant) -> String: return String(x)))))
	var langs := _languages()
	if not langs.is_empty():
		lines.append("Speaks %s" % ", ".join(langs))
	for l2: String in lines:
		c.body.add_child(SheetStyle.label(l2, UiTokens.SIZE_CAPTION, SheetStyle.muted(), true))
	return c


func _languages() -> Array[String]:
	var race := RulesAdapter.entry("race", String(sheet().get("species", "")))
	var out: Array[String] = []
	for v: Variant in (race.get("languages", []) as Array) + (CharacterData.read(rec, "sheet/proficiencies/languages", []) as Array):
		var s := String(v).replace("_", " ").capitalize()
		if not out.has(s):
			out.append(s)
	return out


func _conditions_card() -> SheetCard:
	var c := card("Conditions & exhaustion", "", "conditions", "sheet/conditions")
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	flow.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	var conds: Array = CharacterData.read(rec, "sheet/conditions", [])
	var shown := 0
	var may := can("conditions")
	for cv: Variant in conds:
		var cd: Dictionary = cv
		var cid := String(cd.get("id", ""))
		if cid == "exhaustion":
			continue
		shown += 1
		var tip := condition_text(cid) + ((" (from %s)" % cd["source"]) if cd.has("source") else "") + ("\nClick to remove." if may else "")
		flow.add_child(_chip("%s%s" % [cid.capitalize(), "  ×" if may else ""], SheetStyle.condition_color(cid), tip,
			(func() -> void: cmd(CharacterModule.CONDITION_REMOVE, {"condition": cid})) if may else Callable()))
	if shown == 0:
		flow.add_child(SheetStyle.label("No conditions.", UiTokens.SIZE_SMALL, SheetStyle.faint()))
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var cr := row(UiTokens.SPACE_2)
	cr.add_child(flow)
	c.body.add_child(cr)
	if may:
		var add := OptionButton.new()
		add.add_item("+ Add…")
		add.tooltip_text = "Add a condition"
		add.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		for cid: String in RulesAdapter.condition_ids():
			if cid == "exhaustion":
				continue
			add.add_item(cid.capitalize())
			add.set_item_metadata(add.item_count - 1, cid)
			add.set_item_tooltip(add.item_count - 1, condition_text(cid))
		add.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
		add.item_selected.connect(func(i: int) -> void:
			if i > 0:
				cmd(CharacterModule.CONDITION_ADD, {"condition": String(add.get_item_metadata(i))}))
		cr.add_child(add)
	# exhaustion: six steps; click one to set it (click the current one to lower it)
	var exh := SheetCore.exhaustion(rec)
	var levels := SheetCore.exhaustion_levels()
	var er := row(3)
	er.add_child(SheetStyle.label("Exhaustion", UiTokens.SIZE_CAPTION, SheetStyle.muted()))
	for e: Dictionary in levels:
		var n := int(e["level"])
		var b := Button.new()
		b.text = str(n)
		b.custom_minimum_size = Vector2(26, 24)
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_size_override("font_size", UiTokens.SIZE_CAPTION)
		var on := n <= exh
		var col := SheetStyle.p()["danger"] if n >= 4 else SheetStyle.p()["warning"]
		var normal := ThemeFactory.box(Color(col, 0.75) if on else Color(SheetStyle.VELLUM_SUNKEN, 0.9), Color(col, 0.9) if on else Color(SheetStyle.BRASS_DIM, 0.7), 5, 1, 2, 0)
		var hover := ThemeFactory.box(Color(col, 0.9) if on else Color(col, 0.25), col, 5, 1, 2, 0)
		for st: String in ["normal", "disabled", "focus"]:
			b.add_theme_stylebox_override(st, normal)
		for st: String in ["hover", "pressed", "hover_pressed"]:
			b.add_theme_stylebox_override(st, hover)
		b.add_theme_color_override("font_color", Color("1c1409") if on else SheetStyle.faint())
		b.add_theme_color_override("font_disabled_color", Color("1c1409") if on else SheetStyle.faint())
		b.add_theme_color_override("font_hover_color", Color.WHITE)
		b.tooltip_text = "Level %d: %s%s" % [n, e["text"], ("\nClick to set exhaustion to %d." % (n - 1 if n == exh else n)) if may else ""]
		b.disabled = not may
		b.pressed.connect(func() -> void: _set_exhaustion(n - 1 if n == exh else n))
		er.add_child(b)
	c.body.add_child(er)
	er.tooltip_text = "Exhaustion: a long rest with food and drink removes one level."
	if exh > 0:
		var effects: Array[String] = []
		for e: Dictionary in levels:
			if int(e["level"]) <= exh:
				effects.append(String(e["text"]))
		c.body.add_child(SheetStyle.label("; ".join(effects) + ".", UiTokens.SIZE_CAPTION, SheetStyle.p()["warning"], true))
	track("exhaustion", str(exh), er)
	for rem: String in d.get("conditions", PackedStringArray()):
		if rem.begins_with("Exhaustion"):
			continue
		c.body.add_child(SheetStyle.label(rem, UiTokens.SIZE_CAPTION, SheetStyle.muted(), true))
	return c


func _set_exhaustion(level: int) -> void:
	if level >= 6:
		var dlg := Confirm.ask("Exhaustion 6 is death", "At exhaustion level 6 %s dies. Set it anyway?" % hero_name(), "Set level 6", true)
		dlg.closed.connect(func(ok: bool) -> void:
			if ok:
				_exhaustion_done(SheetCore.set_exhaustion(link, id, 6, true)))
		return
	_exhaustion_done(SheetCore.set_exhaustion(link, id, level))


func _exhaustion_done(r: Result) -> void:
	if r != null and r.ok:
		Bus.toast("%s: exhaustion %d." % [hero_name(), SheetCore.exhaustion(link.record(id))], Bus.SUCCESS, "Undo", link.undo)


## Hit dice and death saves.
func _vitals_card() -> SheetCard:
	var c := card("Hit dice & death saves", "", "hp", "sheet/hp")
	var may := can("hp")
	var dice := CharacterData.hit_dice(sheet(), RulesAdapter.class_defs(sheet()))
	var con := int(((d.get("abilities", {}) as Dictionary).get("con", {}) as Dictionary).get("mod", 0))
	if dice.is_empty():
		c.body.add_child(SheetStyle.label("No hit dice until a class is chosen.", UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	for die: Variant in dice:
		var info: Dictionary = dice[die]
		var total := int(info["total"])
		var left := total - int(info["spent"])
		var die_n := int(die)
		var r := row(UiTokens.SPACE_2)
		r.add_child(SheetStyle.label("d%d" % die_n, UiTokens.SIZE_SMALL, SheetStyle.text()))
		r.add_child(pips(total, left, SheetStyle.gold(), Callable(), "%d of %d d%d hit dice left. A long rest gives back half." % [left, total, die_n]))
		var sp := Control.new()
		sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		r.add_child(sp)
		var spend := small("Spend", func() -> void: _spend_hit_die(die_n, con), "Roll a d%d %+d (Con) and heal that much (on a short rest)." % [die_n, con])
		spend.disabled = left <= 0 or not may
		r.add_child(spend)
		c.body.add_child(r)
	var ds: Dictionary = CharacterData.read(rec, "sheet/death_saves", {})
	var cur := CharacterOps.hp_current(rec, d)
	var dr := row(UiTokens.SPACE_2)
	dr.add_child(SheetStyle.label("Death saves", UiTokens.SIZE_SMALL, SheetStyle.muted() if cur > 0 else SheetStyle.text()))
	var succ := int(ds.get("successes", 0))
	var fail := int(ds.get("failures", 0))
	dr.add_child(SheetStyle.label("✓", UiTokens.SIZE_CAPTION, SheetStyle.p()["success"]))
	dr.add_child(pips(3, succ, SheetStyle.p()["success"], (func(i: int, filled: bool) -> void: _set_death("successes", i, filled)) if link.is_dm() and dm_mode else Callable(), "Successes: three and you're stable."))
	dr.add_child(SheetStyle.label("✗", UiTokens.SIZE_CAPTION, SheetStyle.p()["danger"]))
	dr.add_child(pips(3, fail, SheetStyle.p()["danger"], (func(i: int, filled: bool) -> void: _set_death("failures", i, filled)) if link.is_dm() and dm_mode else Callable(), "Failures: three and the character dies."))
	c.body.add_child(dr)
	track("death", "%d/%d" % [succ, fail], dr)
	if cur <= 0 and CharacterData.total_level(sheet()) > 0:
		var roll := Button.new()
		roll.text = "Roll a death save"
		roll.tooltip_text = "Roll a d20: 10 or more is a success, 1 counts twice, 20 brings you back with 1 HP."
		roll.theme_type_variation = &"PrimaryButton"
		roll.disabled = not may
		roll.pressed.connect(_roll_death_save)
		c.body.add_child(roll)
	dr.tooltip_text = "At 0 hit points, roll a d20 each turn: 10 or more succeeds; a 20 brings you back with 1 HP."
	return c


func _set_death(key: String, i: int, filled: bool) -> void:
	var n := i if filled else i + 1
	edit({"sheet/death_saves/" + key: n}, "death saves")


## Class resources, custom counters and spell slots as pips.
func _resources_card() -> SheetCard:
	var c := card("Resources", "click a pip to use or restore", "resources", "sheet/resources")
	var any := _slot_rows(c.body)
	any = _uses_rows(c.body) or any
	if not any:
		c.body.add_child(SheetStyle.label("No limited uses at this level.", UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	return c


## Spell slot rows (level n: pips). True when there were any.
func _slot_rows(col: Control, label_w: int = 96) -> bool:
	var slots: Array = d.get("spell_slots", [])
	var used: Array = CharacterData.read(rec, "sheet/spellcasting/slots_used", [])
	var any := false
	var may := can("resources")
	for i in range(slots.size()):
		var total := int(slots[i])
		if total <= 0:
			continue
		any = true
		var lvl := i + 1
		var u := int(used[i]) if i < used.size() else 0
		var r := row()
		var l := SheetStyle.label("Level %d slots" % lvl, UiTokens.SIZE_SMALL, SheetStyle.muted())
		l.custom_minimum_size.x = label_w
		r.add_child(l)
		r.add_child(pips(total, total - u, SheetStyle.p()["info"], (func(_i: int, filled: bool) -> void: _use_slot(lvl, false, filled)) if may else Callable(),
			"%d of %d left. Click a filled pip to use a slot, an empty one to get it back." % [total - u, total]))
		col.add_child(r)
		track("slot:%d" % lvl, str(total - u), r)
	var pact: Dictionary = d.get("pact_slots", {})
	if int(pact.get("slots", 0)) > 0:
		any = true
		var pu := int(CharacterData.read(rec, "sheet/spellcasting/pact_slots_used", 0))
		var pr := row()
		var pl := SheetStyle.label("Pact (level %d)" % int(pact.get("slot_level", 1)), UiTokens.SIZE_SMALL, SheetStyle.muted())
		pl.custom_minimum_size.x = label_w
		pr.add_child(pl)
		pr.add_child(pips(int(pact["slots"]), int(pact["slots"]) - pu, SheetStyle.p()["player"], (func(_i: int, filled: bool) -> void: _use_slot(1, true, filled)) if may else Callable(), "Pact slots come back on a short rest."))
		col.add_child(pr)
	return any


## Class resources and custom counters as pips (or a number for big pools like Lay on Hands).
func _uses_rows(col: Control) -> bool:
	var uses := RulesAdapter.feature_uses(sheet(), d)
	var saved: Dictionary = CharacterData.read(rec, "sheet/resources", {})
	var rows: Array[Dictionary] = []
	for k: Variant in uses:
		var u: Dictionary = uses[k]
		rows.append({"key": String(k), "label": String(u["label"]), "max": int(u["max"]), "used": int((saved.get(k, {}) as Dictionary).get("used", 0)), "recharge": String(u["recharge"])})
	var counters: Dictionary = CharacterData.read(rec, "meta/counters", {})
	for k: Variant in counters:
		var cd: Dictionary = counters[k]
		rows.append({"key": "counter:" + String(k), "label": String(cd.get("label", k)), "max": int(cd.get("max", 1)), "used": int(cd.get("used", 0)), "recharge": String(cd.get("recharge", "")), "custom": String(k)})
	var may := can("resources")
	for r: Dictionary in rows:
		var h := row()
		var l := tip_label(String(r["label"]), "Comes back: %s" % String(r["recharge"]).replace("_", " "), UiTokens.SIZE_SMALL, SheetStyle.muted())
		l.custom_minimum_size.x = 96
		l.clip_text = true
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(l)
		var key := String(r["key"])
		var mx := int(r["max"])
		var left := mx - int(r["used"])
		if mx <= 10:
			h.add_child(pips(mx, left, SheetStyle.gold(), (func(_i: int, filled: bool) -> void: cmd(CharacterModule.RESOURCE_USE, {"key": key, "n": 1 if filled else -1})) if may else Callable(), "%d of %d left. Click a filled pip to use, an empty one to restore." % [left, mx]))
		else:
			h.add_child(SheetStyle.label("%d / %d" % [left, mx], UiTokens.SIZE_SMALL))
			if may:
				h.add_child(small("−5", func() -> void: cmd(CharacterModule.RESOURCE_USE, {"key": key, "n": 5}), "Use 5"))
				h.add_child(small("−1", func() -> void: cmd(CharacterModule.RESOURCE_USE, {"key": key, "n": 1}), "Use 1"))
				h.add_child(small("+1", func() -> void: cmd(CharacterModule.RESOURCE_USE, {"key": key, "n": -1}), "Restore 1"))
		if r.has("custom") and may:
			var cid := String(r["custom"])
			h.add_child(small("×", func() -> void: cmd(CharacterModule.COUNTER_REMOVE, {"counter": cid}), "Remove this counter"))
		col.add_child(h)
		track("use:" + key, str(left), h)
	return not rows.is_empty()


func _use_slot(level: int, pact: bool, filled: bool) -> void:
	var p := {"level": level, "n": 1 if filled else -1}
	if pact:
		p["pact"] = true
	cmd(CharacterModule.SLOT_USE, p)


# ------------------------------------------------------------------------------------------------ Combat

func _tab_combat() -> Array[Control]:
	var atk := _attacks_card(false)
	var hp := _hp_card()
	var ac := _ac_card()
	var vit := _vitals_card()
	var acts := _actions_card()
	var res := card("Limited uses", "", "resources", "sheet/resources")
	if not _uses_rows(res.body):
		res.body.add_child(SheetStyle.label("No limited-use features at this level.", UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	match cols:
		1:
			place([], [[atk, hp, ac, vit, res, acts]])
		2:
			place([], [[atk, ac, res], [hp, vit, acts]])
		3:
			place([], [[atk, {"ratio": 1.5}], [hp, vit], [ac, res, acts]])
		_:
			place([], [[atk, {"ratio": 1.4}], [hp, vit], [ac, res], [acts]])
	return [atk, hp, ac, vit, res, acts]


func _attacks_card(brief: bool) -> SheetCard:
	var c := card("Attacks", "%d per Attack action" % int(d.get("attacks_per_action", 1)), "inventory")
	var attacks: Array = d.get("attacks", [])
	if attacks.is_empty():
		c.body.add_child(SheetStyle.label("Equip a weapon on the Inventory tab to see its attack here.", UiTokens.SIZE_CAPTION, SheetStyle.faint(), true))
	var shown := 0
	for av: Variant in attacks:
		if brief and shown >= 3:
			break
		shown += 1
		var a: Dictionary = av
		var r := row(UiTokens.SPACE_2)
		var info := VBoxContainer.new()
		info.add_theme_constant_override("separation", 0)
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var nm := SheetStyle.label(String(a.get("name", "")), UiTokens.SIZE_SMALL, SheetStyle.text())
		nm.clip_text = true
		nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		info.add_child(nm)
		var props: Array = a.get("properties", [])
		var rng: Dictionary = a.get("range", {})
		var reach := ("range %s ft" % "/".join(PackedStringArray(rng.values().map(func(x: Variant) -> String: return str(x))))) if not rng.is_empty() else "reach %d ft" % int(a.get("reach", 5))
		var sub := reach
		if not brief and not props.is_empty():
			sub += " · " + ", ".join(PackedStringArray(props.map(func(x: Variant) -> String: return String(x).replace("_", " "))))
		var sl := SheetStyle.label(sub, 11, SheetStyle.faint())
		sl.clip_text = true
		sl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		info.add_child(sl)
		r.add_child(info)
		var mode := String((a.get("mode", {}) as Dictionary).get("mode", "normal"))
		var atkb := SheetKit.breakdown_of(a.get("attack"))
		var sb := stat(atkb, "attack", "attack.%s" % a.get("item", ""), "", false, mode, "")
		sb.request["crit_on"] = int(a.get("crit_on", 20))
		sb.custom_minimum_size = Vector2(46, 28)
		sb.value_label().add_theme_font_size_override("font_size", UiTokens.SIZE_LARGE)
		sb.tooltip_text = atkb.explain() + "\nClick to roll to hit%s." % ((" (crits on %d+)" % int(a.get("crit_on", 20))) if int(a.get("crit_on", 20)) < 20 else "")
		r.add_child(sb)
		var dmg_text := "%s %s" % [a.get("damage", ""), a.get("damage_type", "")]
		var dreq := RollHook.damage("%s damage" % a.get("name", ""), String(a.get("damage", "")), String(a.get("damage_type", "")), id, SheetKit.breakdown_of(a.get("damage_parts")).explain())
		var notes := PackedStringArray(a.get("notes", []))
		var parts := SheetKit.breakdown_of(a.get("damage_parts"))
		var db := Button.new()
		db.text = dmg_text.strip_edges()
		SheetStyle.value_button(db, 6, 2)
		db.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
		db.tooltip_text = "Damage %s %s\nDice: %s · fixed part: %s%s\nClick to roll damage." % [a.get("damage", ""), a.get("damage_type", ""), a.get("damage", ""), parts.explain(), ("\n" + "\n".join(notes)) if not notes.is_empty() else ""]
		db.custom_minimum_size.x = 112 if not brief else 92
		db.alignment = HORIZONTAL_ALIGNMENT_RIGHT
		db.pressed.connect(func() -> void: link.act(dreq))
		r.add_child(db)
		c.body.add_child(r)
		if not brief and not String(a.get("versatile", "")).is_empty():
			c.body.add_child(SheetStyle.label("Two-handed: %s" % a["versatile"], UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	if brief and attacks.size() > shown:
		c.body.add_child(small("All %d attacks…" % attacks.size(), func() -> void: show_tab("combat"), "Open the Combat tab with every attack and its breakdown."))
	# spell attack, if any, as a line under the weapons
	var casting: Array = d.get("spellcasting", [])
	if not casting.is_empty():
		var sc: Dictionary = casting[0]
		var r2 := row(UiTokens.SPACE_2)
		var l := SheetStyle.label("Spell attack (%s)" % RulesAdapter.name_of("class", String(sc["class"])), UiTokens.SIZE_SMALL, SheetStyle.muted())
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		r2.add_child(l)
		var sb2 := stat(SheetKit.breakdown_of(sc.get("attack")), "attack", "spell.attack", "", false, mode_of("attack"), "spell.attack")
		sb2.custom_minimum_size = Vector2(46, 26)
		r2.add_child(sb2)
		var dc := SheetKit.breakdown_of(sc.get("dc"))
		var dcl := tip_label("DC %d" % dc.total(), dc.explain(), UiTokens.SIZE_SMALL, SheetStyle.text())
		dcl.custom_minimum_size.x = 92 if brief else 112
		dcl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		r2.add_child(dcl)
		c.body.add_child(r2)
	return c


func _hp_card() -> SheetCard:
	var c := card("Hit points", "resistances apply automatically", "hp", "sheet/hp")
	var may := can("hp")
	var r := row()
	_amount = LineEdit.new()
	_amount.text = "5"
	_amount.custom_minimum_size = Vector2(56, 30)
	_amount.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_amount.select_all_on_focus = true
	_amount.tooltip_text = "How much: type a number (or a sum like 7+4), then Damage, Heal or Temp HP."
	_amount.editable = may
	r.add_child(_amount)
	_dtype = OptionButton.new()
	_dtype.fit_to_longest_item = false
	_dtype.clip_text = true
	_dtype.custom_minimum_size.x = 110
	_dtype.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dtype.add_item("untyped")
	for t: Variant in SheetKit.layout().get("damage_types", []):
		_dtype.add_item(String(t))
	_dtype.tooltip_text = "Damage type: resistances, immunities and vulnerabilities apply automatically."
	r.add_child(_dtype)
	c.body.add_child(r)
	var btns := row(UiTokens.SPACE_1)
	var dmg := small("Damage", _on_damage, "Temporary HP go first; resistance halves it.", SheetStyle.HP_LOW)
	var heal := small("Heal", func() -> void: _amount_cmd(CharacterModule.HP_HEAL), "Up to the maximum; brings you back from 0.", SheetStyle.HP_GOOD)
	var tmp := small("Temp HP", func() -> void: _amount_cmd(CharacterModule.HP_TEMP), "They don't stack: the higher amount wins.", SheetStyle.HP_TEMP)
	for b: Button in [dmg, heal, tmp]:
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.disabled = not may
		btns.add_child(b)
	c.body.add_child(btns)
	var mx := CharacterOps.hp_max(d)
	var cur := CharacterOps.hp_current(rec, d)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	grid.add_theme_constant_override("v_separation", 2)
	grid.add_child(SheetStyle.label("Current", UiTokens.SIZE_SMALL, SheetStyle.muted()))
	var cv := SheetValue.new(str(cur), true, UiTokens.SIZE_SMALL, true)
	cv.dm = link.is_dm()
	cv.range_hint(0, mx, "Current hit points run from 0 to the maximum (%d)." % mx)
	cv.set_editable(may, SheetCore.lock_reason(link, rec, "hp"))
	cv.committed.connect(func(n: Variant) -> void: cmd(CharacterModule.HP_SET, {"current": int(n)}))
	grid.add_child(cv)
	grid.add_child(SheetStyle.label("Maximum", UiTokens.SIZE_SMALL, SheetStyle.muted()))
	var hpm := stat(bd("hp_max"), "", "hp_max", "", false, "normal", "hp_max")
	hpm.signed = false
	hpm.set_breakdown(bd("hp_max"))
	hpm.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	if link.is_dm() and dm_mode:
		hpm.pressed.connect(func() -> void: override_dialog("hp_max", "Hit point maximum", hpm.value()))
	grid.add_child(hpm)
	grid.add_child(SheetStyle.label("Temporary", UiTokens.SIZE_SMALL, SheetStyle.muted()))
	var tv := SheetValue.new(str(CharacterOps.hp_temp(rec)), true, UiTokens.SIZE_SMALL, true)
	tv.dm = link.is_dm()
	tv.range_hint(0, 999)
	tv.set_editable(link.is_dm() and dm_mode)
	tv.committed.connect(func(n: Variant) -> void: edit({"sheet/hp/temp": int(n)}, "set temporary HP"))
	grid.add_child(tv)
	c.body.add_child(grid)
	return c


func _amount_value() -> int:
	var n: Variant = SheetValue._parse(_amount.text if _amount != null else "")
	return int(n) if n != null else 0


func _amount_cmd(type: StringName) -> void:
	var n := _amount_value()
	if n <= 0:
		Bus.toast("Type how many hit points first.", Bus.INFO)
		return
	cmd(type, {"amount": n})


func _on_damage() -> void:
	var n := _amount_value()
	if n <= 0:
		Bus.toast("Type how much damage first.", Bus.INFO)
		return
	var t := "" if _dtype.selected <= 0 else _dtype.get_item_text(_dtype.selected)
	cmd(CharacterModule.HP_DAMAGE, {"amount": n, "type": t})


## Armor class with its breakdown written out, speed, initiative.
func _ac_card() -> SheetCard:
	var c := card("Armor class & movement", "right-click a number for more" if link.is_dm() else "")
	var r := row(UiTokens.SPACE_3)
	var acb := stat(bd("ac"), "", "ac", "AC", true, "normal", "ac")
	acb.signed = false
	acb.set_breakdown(bd("ac"))
	acb.frame = "shield"
	if link.is_dm() and dm_mode:
		acb.pressed.connect(func() -> void: override_dialog("ac", "Armor class", acb.value()))
	r.add_child(acb)
	var parts := VBoxContainer.new()
	parts.add_theme_constant_override("separation", 0)
	parts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var b := bd("ac")
	for i in range(b.parts.size()):
		var p: Dictionary = b.parts[i]
		var v := int(p["value"])
		var dm := String(p["label"]).begins_with("DM override")
		var l := SheetStyle.label("%s  %s" % [str(v) if i == 0 else "%+d" % v, p["label"]], UiTokens.SIZE_SMALL, SheetStyle.gold_bright() if dm else SheetStyle.muted())
		parts.add_child(l)
	r.add_child(parts)
	c.body.add_child(r)
	var r2 := row(UiTokens.SPACE_3)
	var sp := stat(bd("speed"), "", "speed", "Speed", true, "normal", "speed")
	sp.signed = false
	sp.set_breakdown(bd("speed"))
	sp.frame = "medallion"
	r2.add_child(sp)
	r2.add_child(stat(bd("initiative"), "initiative", "initiative", "Init", true, mode_of("initiative"), "initiative"))
	(r2.get_child(1) as StatButton).frame = "medallion"
	var carry: Dictionary = d.get("carrying", {})
	var cl := SheetStyle.label(String(carry.get("text", "")), UiTokens.SIZE_CAPTION, SheetStyle.faint(), true)
	cl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r2.add_child(cl)
	c.body.add_child(r2)
	return c


func _actions_card() -> SheetCard:
	var c := card("In combat", "click to declare or describe")
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	flow.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	for av: Dictionary in RulesAdapter.standard_actions():
		var act_name := String(av.get("name", ""))
		var summary := String(av.get("summary", ""))
		var b := small(act_name, func() -> void: _standard_action(act_name, summary), summary)
		b.add_theme_font_size_override("font_size", UiTokens.SIZE_CAPTION)
		b.disabled = not editable
		flow.add_child(b)
	c.body.add_child(flow)
	return c


func _standard_action(act_name: String, summary: String) -> void:
	if link.declarer.is_valid():
		var was := link.mode
		link.mode = "declare"
		link.act({"kind": "custom", "label": act_name, "character": id, "formula": ""}, "%s: %s" % [hero_name(), act_name])
		link.mode = was
	else:
		Bus.toast("%s: %s" % [act_name, summary], Bus.INFO)


# ------------------------------------------------------------------------------------------------ rolls that change the sheet

func _first_die(r: Dictionary) -> int:
	var kept: Array = r.get("kept", [])
	return int(kept[0]) if not kept.is_empty() else int(r.get("total", 0))


## Both rolls are recorded when the result is known: at once here, or when the DM's PC answers a player's
## roll at a table (SheetLink.roll_then).
func _roll_death_save() -> void:
	link.roll_then({"kind": "death_save", "label": "%s: death save" % hero_name(), "formula": "1d20", "mode": "normal", "character": id, "stat": "death_save"},
		func(r: Dictionary) -> void: cmd(CharacterModule.DEATH_SAVE, {"roll": _first_die(r)}), true)


func _spend_hit_die(die: int, con: int) -> void:
	link.roll_then({"kind": "hit_die", "label": "Hit die (d%d %+d Con)" % [die, con], "formula": "1d%d" % die, "mode": "normal", "character": id, "stat": "hit_die"},
		func(r: Dictionary) -> void: cmd(CharacterModule.HIT_DIE, {"die": die, "roll": _first_die(r)}), true)
