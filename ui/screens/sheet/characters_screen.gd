class_name CharactersScreen
extends Screen
## Route "characters": the party screen. A card per hero (up to six at a table, every character of yours away
## from one) with portrait, name, class and level, HP, AC, passive Perception, conditions and exhaustion,
## and the XP bar, all live. The DM ticks heroes (or none, for everyone) to award XP with a reason, grant a
## milestone level or call a rest, sees who's ready to level, and opens any sheet. Players see the whole
## party and open their own sheet to edit it (others' read-only), or claim a free hero.
## "+ Add a hero" builds a new one, adds one of the party's starters, or imports a character file.

var link: SheetLink
var _grid: GridContainer
var _cards: Dictionary = {}     # id -> SheetPartyCard
var _selected: Dictionary = {}  # id -> true
var _add_card: Control
var _award: Button
var _grant: Button
var _rest: MenuButton
var _sel_label: Label
var _mode_pick: OptionButton
var _mode_label: Label
var _count: Label
var _ready_label: Label
var _scroll: ScrollContainer
var _pending := false
var _first := true


func on_enter() -> void:
	link = params.get("link") as SheetLink if params.get("link") is SheetLink else HeroLinks.current()
	add_child(SheetBackdrop.new())
	var at_table := Store.is_open()
	var title := "The party" if at_table or link.is_dm() else "Characters"
	var column := layout_with_bar(title)
	(column.get_child(0) as PanelContainer).add_theme_stylebox_override("panel", _bar_box())
	bar_row.add_child(Screen.button("Import character…", &"FlatButton", _import))
	bar_row.add_child(Screen.button("New character", &"PrimaryButton", func() -> void: Bus.go(&"builder", {"link": link})))
	var margin := MarginContainer.new()
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_5)
	margin.add_theme_constant_override("margin_top", UiTokens.SPACE_3)
	margin.add_theme_constant_override("margin_bottom", UiTokens.SPACE_4)
	column.add_child(margin)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", UiTokens.SPACE_3)
	margin.add_child(body)
	body.add_child(_toolbar())
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(_scroll)
	var inner := VBoxContainer.new()
	inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inner.add_theme_constant_override("separation", UiTokens.SPACE_4)
	_scroll.add_child(inner)
	_grid = GridContainer.new()
	_grid.add_theme_constant_override("h_separation", UiTokens.SPACE_4)
	_grid.add_theme_constant_override("v_separation", UiTokens.SPACE_4)
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inner.add_child(_grid)
	link.changed.connect(_on_changed)
	_scroll.resized.connect(_layout)
	_fill()
	if link.is_dm():
		Actions.add("Party/Short rest (selected or everyone)", "A short rest for the heroes ticked on the party screen, or everyone.", act_short_rest,
			{"roles": "dm", "keywords": ["short rest", "rest", "hit dice"]})
		Actions.add("Party/Long rest (selected or everyone)", "A long rest for the heroes ticked on the party screen, or everyone.", act_long_rest,
			{"roles": "dm", "keywords": ["long rest", "rest", "sleep"]})
		Actions.add("Party/Grant a milestone level", "Milestone levelling: the ticked heroes (or everyone) may level up once.", act_grant_level,
			{"roles": "dm", "keywords": ["milestone", "level", "level up"]})


func act_short_rest() -> void:
	_group_rest("short_rest")


func act_long_rest() -> void:
	_group_rest("long_rest")


func act_grant_level() -> void:
	var r := SheetCore.grant_level(link, _targets())
	if r.ok:
		Bus.toast("Granted a level: %s." % _names(_targets()), Bus.SUCCESS, "Undo", link.undo)


func on_resume() -> void:
	_fill()


func on_exit() -> void:
	if link != null and link.changed.is_connected(_on_changed):
		link.changed.disconnect(_on_changed)


func _bar_box() -> StyleBoxFlat:
	var sb := ThemeFactory.box(Color(UiTokens.LEATHER, 0.92), Color(SheetStyle.BRASS, 0.6), 0, 0, UiTokens.SPACE_5, UiTokens.SPACE_2)
	sb.border_width_bottom = 1
	sb.shadow_color = Color(0, 0, 0, 0.4)
	sb.shadow_size = 12
	sb.shadow_offset = Vector2(0, 3)
	return sb


func _toolbar() -> Control:
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", UiTokens.SPACE_3)
	var head := VBoxContainer.new()
	head.add_theme_constant_override("separation", -2)
	_count = SheetStyle.banner("", UiTokens.SIZE_SMALL)
	head.add_child(_count)
	_ready_label = SheetStyle.label("", UiTokens.SIZE_CAPTION, SheetStyle.gold_bright())
	head.add_child(_ready_label)
	bar.add_child(head)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(gap)
	_mode_label = SheetStyle.label("", UiTokens.SIZE_CAPTION, SheetStyle.muted())
	bar.add_child(_mode_label)
	if not link.is_dm():
		return bar
	_mode_pick = OptionButton.new()
	_mode_pick.add_item("Levels by XP")
	_mode_pick.add_item("Levels by milestone")
	_mode_pick.tooltip_text = "How this table levels up: XP from your awards (2014 table), or milestones you grant."
	_mode_pick.item_selected.connect(func(i: int) -> void: SheetCore.set_levelling(link, "milestone" if i == 1 else "xp"))
	bar.add_child(_mode_pick)
	_sel_label = SheetStyle.label("", UiTokens.SIZE_CAPTION, SheetStyle.muted())
	bar.add_child(_sel_label)
	var all := Button.new()
	all.text = "Select all"
	all.tooltip_text = "Tick every hero, for an award, a level or a rest."
	SheetStyle.quiet_button(all)
	all.pressed.connect(func() -> void: _select_all(true))
	bar.add_child(all)
	var none := Button.new()
	none.text = "Clear"
	none.tooltip_text = "Untick every hero (then actions apply to everyone)."
	SheetStyle.quiet_button(none)
	none.pressed.connect(func() -> void: _select_all(false))
	bar.add_child(none)
	_rest = MenuButton.new()
	_rest.text = "Rest ▾"
	_rest.flat = false
	_rest.focus_mode = Control.FOCUS_ALL  # a MenuButton is not Tab/controller-reachable by default
	SheetStyle.quiet_button(_rest)
	_rest.tooltip_text = "A short or long rest for the selected heroes (or everyone)."
	_rest.get_popup().add_item("Short rest")
	_rest.get_popup().add_item("Long rest")
	_rest.get_popup().index_pressed.connect(func(i: int) -> void: _group_rest("short_rest" if i == 0 else "long_rest"))
	bar.add_child(_rest)
	_grant = Button.new()
	_grant.text = "Grant a level"
	SheetStyle.quiet_button(_grant, UiTokens.GOLD)
	_grant.tooltip_text = "Milestone levelling: the selected heroes (or everyone) may level up once."
	_grant.pressed.connect(act_grant_level)
	bar.add_child(_grant)
	_award = Button.new()
	_award.text = "Award XP…"
	_award.theme_type_variation = &"PrimaryButton"
	_award.custom_minimum_size.y = UiTokens.TARGET_MIN
	_award.tooltip_text = "Give XP to the selected heroes (or everyone), with a reason for their award history."
	_award.pressed.connect(open_award)
	bar.add_child(_award)
	return bar


## The DM's XP award for the selection (everyone when nothing is selected).
func open_award() -> XpAwardDialog:
	var dlg := XpAwardDialog.new()
	dlg.setup(link, _selected_ids())
	dlg.open()
	return dlg


func _selected_ids() -> Array[String]:
	var out: Array[String] = []
	for k: Variant in _selected:
		if _cards.has(k):
			out.append(String(k))
	return out


func _targets() -> Array[String]:
	var ids := _selected_ids()
	return ids if not ids.is_empty() else SheetCore.ids_of(_heroes())


func _names(ids: Array[String]) -> String:
	var out: Array[String] = []
	for i: String in ids:
		out.append(CharacterOps.name_of(link.record(i)))
	return ", ".join(out)


func _select_all(on: bool) -> void:
	for k: Variant in _cards:
		(_cards[k] as SheetPartyCard).select.button_pressed = on
	_update_toolbar()


func _group_rest(kind: String) -> void:
	var ids := _targets()
	var r := link.send(SheetCore.GROUP_REST, {"ids": ids, "kind": kind})
	if r.ok:
		Bus.toast("%s for %s." % ["Short rest" if kind == "short_rest" else "Long rest", _names(ids)], Bus.SUCCESS, "Undo", link.undo)


func _on_changed(path: String) -> void:
	if path.begins_with("heroes") or path.is_empty():
		if not _pending:
			_pending = true
			_fill.call_deferred()


func _heroes() -> Array[Dictionary]:
	var limit := 6 if Store.is_open() else 99
	return SheetCore.party(link, limit)


func _fill() -> void:
	_pending = false
	if _grid == null:
		return
	var heroes := _heroes()
	var keep: Dictionary = {}
	var fresh: Array[Control] = []
	for r: Dictionary in heroes:
		var cid := String(r["id"])
		keep[cid] = true
		var card: SheetPartyCard = _cards.get(cid) as SheetPartyCard
		if card == null:
			card = SheetPartyCard.new(cid)
			card.open_requested.connect(func(c: String) -> void: Bus.go(&"sheet", {"id": c, "link": link, "back_label": "Party" if Store.is_open() or link.is_dm() else "Characters"}))
			card.selected_changed.connect(func(c: String, on: bool) -> void:
				if on:
					_selected[c] = true
				else:
					_selected.erase(c)
				_update_toolbar())
			card.claim_requested.connect(func(c: String) -> void: link.send(CharacterModule.CLAIM, {"id": c}))
			_grid.add_child(card)
			_cards[cid] = card
			fresh.append(card)
		card.show_record(r, link)
	for k: Variant in _cards.keys():
		if not keep.has(k):
			(_cards[k] as Control).queue_free()
			_cards.erase(k)
			_selected.erase(k)
	var i := 0
	for r: Dictionary in heroes:
		_grid.move_child(_cards[String(r["id"])] as Control, i)
		i += 1
	if _add_card == null and (link.is_dm() or not Store.is_open()):
		_add_card = _adder()
		_grid.add_child(_add_card)
	if _add_card != null:
		_grid.move_child(_add_card, -1)
		_add_card.visible = heroes.size() < 6 or not Store.is_open()
	var ready := 0
	for r: Dictionary in heroes:
		if bool(SheetCore.progress(link, r)["ready"]):
			ready += 1
	_count.text = "%d hero%s%s" % [heroes.size(), "" if heroes.size() == 1 else "es", " at the table" if Store.is_open() else ""]
	_ready_label.text = ("★ %d ready to level up" % ready) if ready > 0 else "Everyone's XP, HP and conditions, live."
	_ready_label.add_theme_color_override("font_color", SheetStyle.gold_bright() if ready > 0 else SheetStyle.faint())
	var mode := SheetCore.levelling(link)
	if _mode_pick != null:
		_mode_pick.select(1 if mode == "milestone" else 0)
		_mode_label.visible = false
	else:
		_mode_label.text = "This table levels by %s" % ("milestones" if mode == "milestone" else "XP")
	_update_toolbar()
	_layout()
	if _first:
		_first = false
		var all: Array[Control] = []
		for r: Dictionary in heroes:
			all.append(_cards[String(r["id"])] as Control)
		if _add_card != null:
			all.append(_add_card)
		_reveal.call_deferred(all)


func _reveal(items: Array[Control]) -> void:
	SheetFx.reveal(items, 0.05, 0.06)


func _update_toolbar() -> void:
	if _award == null:
		return
	var n := _selected_ids().size()
	_sel_label.text = ("%d selected" % n) if n > 0 else "none selected: everyone"
	_award.text = "Award XP to %d…" % n if n > 0 else "Award XP…"
	_grant.visible = SheetCore.levelling(link) == "milestone"
	_rest.text = "Rest (%d) ▾" % n if n > 0 else "Rest ▾"


## Cards per row from the width: 390 px or more each, at most three (six heroes: 3 + 3) unless the screen
## is very wide, rows balanced.
func _layout() -> void:
	if _grid == null:
		return
	var n := 0
	for c in _grid.get_children():
		if (c as Control).visible:
			n += 1
	var w := maxf(_scroll.size.x if _scroll != null and _scroll.size.x > 0.0 else size.x - 48.0, 400.0)
	var most := 3 if w < 2600.0 else 6
	var per := clampi(int(w / 390.0), 1, mini(most, maxi(1, n)))
	var rows := int(ceil(float(n) / per))
	per = int(ceil(float(n) / maxi(1, rows)))
	_grid.columns = maxi(1, per)


## "+ Add a hero": build one, add a party starter, or import a file.
func _adder() -> Control:
	var p := PanelContainer.new()
	var sb := ThemeFactory.box(Color(SheetStyle.VELLUM, 0.45), Color(SheetStyle.BRASS_DIM, 0.8), UiTokens.RADIUS_M + 2, 1, UiTokens.SPACE_4, UiTokens.SPACE_4)
	var hv := ThemeFactory.box(Color(SheetStyle.VELLUM, 0.7), Color(SheetStyle.gold(), 0.8), UiTokens.RADIUS_M + 2, 1, UiTokens.SPACE_4, UiTokens.SPACE_4)
	SheetFx.hover_card(p, sb, hv)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", UiTokens.SPACE_2)
	p.add_child(col)
	var plus := SheetStyle.number_label("+", 40, Color(SheetStyle.gold(), 0.8))
	plus.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(plus)
	var t := SheetStyle.banner("Add a hero", UiTokens.SIZE_SMALL)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(t)
	var hint := SheetStyle.label("A table seats six. Build one, start from the party's starters, or import a file.", UiTokens.SIZE_CAPTION, SheetStyle.faint(), true)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(hint)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	var nb := Button.new()
	nb.text = "New"
	nb.tooltip_text = "Build a new hero, step by step."
	SheetStyle.quiet_button(nb, UiTokens.GOLD)
	nb.pressed.connect(func() -> void: Bus.go(&"builder", {"link": link}))
	row.add_child(nb)
	var st := MenuButton.new()
	st.text = "Starter ▾"
	st.flat = false
	st.focus_mode = Control.FOCUS_ALL
	SheetStyle.quiet_button(st)
	st.tooltip_text = "The party's starter characters: only what's known is filled in."
	var ids: Array[String] = []
	for s: Dictionary in CharacterIO.starters():
		st.get_popup().add_item(String(s["name"]))
		ids.append(String(s["id"]))
	st.get_popup().index_pressed.connect(func(i: int) -> void:
		if i >= 0 and i < ids.size():
			_add_starter(ids[i]))
	row.add_child(st)
	var ib := Button.new()
	ib.text = "Import"
	ib.tooltip_text = "Import a hero: D&D Beyond character data, a 5e PDF sheet, Lantern's template or a Lantern file."
	SheetStyle.quiet_button(ib)
	ib.pressed.connect(_import)
	row.add_child(ib)
	col.add_child(row)
	return p


func _add_starter(starter_id: String) -> void:
	var r := CharacterIO.load_starter(starter_id)
	if not r.ok:
		Bus.toast(r.message, Bus.WARNING)
		return
	var id := Ids.make("chr_")
	var payload := {"record": r.value, "new_id": id, "source": "starter:%s" % starter_id}
	if link.is_dm() and Store.is_open():
		payload["owner"] = ""
	elif link.is_dm():
		payload["owner"] = link.actor
	if link.send(CharacterModule.CREATE, payload).ok:
		Bus.go(&"sheet", {"id": id, "link": link})


## "Import character…": a file (D&D Beyond character data .json, a 5e PDF sheet, Lantern's import template
## or a Lantern character file) or pasted JSON, a preview card, then character.import like any other import.
func _import() -> void:
	var m := Modal.new()
	m.set_title("Import a character")
	m.set_message("From D&D Beyond: open the character, make sure its privacy is Public and copy its share link. Save the character data that link gives (from D&D Beyond's character service) as a .json file, or use Export to PDF on the character sheet. Then choose the file here. Lantern reads the file on this PC and never goes online for it.\nFrom anywhere else (Roll20, paper): fill in Lantern's import template and choose it, or paste it below.")
	var state := {"value": {}}
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	var pick := Button.new()
	pick.text = "Choose a file…"
	pick.tooltip_text = "A .json or .pdf character sheet."
	row.add_child(pick)
	var tmpl := Button.new()
	tmpl.text = "Copy the template"
	tmpl.tooltip_text = "Copies Lantern's import template to the clipboard, to fill in from any sheet."
	SheetStyle.quiet_button(tmpl)
	tmpl.pressed.connect(func() -> void:
		DisplayServer.clipboard_set(CharacterImport.TEMPLATE)
		Bus.toast("The import template is on the clipboard.", Bus.SUCCESS))
	row.add_child(tmpl)
	m.body.add_child(row)
	var te := TextEdit.new()
	te.tooltip_text = "Or paste a character file's text here."
	te.custom_minimum_size = Vector2(480, 110)
	te.placeholder_text = "…or paste JSON here"
	m.body.add_child(te)
	var card := Label.new()
	card.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	card.custom_minimum_size = Vector2(480, 0)
	card.text = "No character chosen yet."
	m.body.add_child(card)
	var show := func(r: Result) -> void:
		state["value"] = r.value if r.ok else {}
		card.text = _import_card(r)
	te.text_changed.connect(func() -> void:
		if not te.text.strip_edges().is_empty():
			show.call(CharacterImport.from_text(te.text)))
	pick.pressed.connect(func() -> void:
		var fd := FileDialog.new()
		fd.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		fd.access = FileDialog.ACCESS_FILESYSTEM
		fd.use_native_dialog = true
		fd.filters = PackedStringArray(["*.json, *.pdf ; Character sheets"])
		fd.file_selected.connect(func(path: String) -> void:
			show.call(CharacterImport.from_bytes(FileAccess.get_file_as_bytes(path), path))
			fd.queue_free())
		fd.canceled.connect(fd.queue_free)
		m.add_child(fd)
		fd.popup_centered_ratio(0.6))
	m.add_button("Cancel", false)
	m.add_button("Import", true, &"PrimaryButton")
	m.closed.connect(func(ok: bool) -> void:
		var v: Dictionary = state["value"]
		if not ok or v.is_empty():
			if ok:
				Bus.toast("Choose a character file first.", Bus.WARNING)
			return
		var id := Ids.make("chr_")
		var r := link.send(CharacterModule.IMPORT, {"data": CharacterImport.export_data(v), "new_id": id})
		if r.ok:
			Bus.toast("Imported %s. Assign them to a player as usual." % CharacterOps.name_of(link.record(id)), Bus.SUCCESS)
		else:
			Bus.toast(r.message, Bus.WARNING))
	m.open()


## The preview card's text for an import result.
static func _import_card(r: Result) -> String:
	if not r.ok:
		return r.message
	var v: Dictionary = r.value
	var p: Dictionary = v.get("preview", {})
	var scores: Array[String] = []
	for ab: String in CharacterData.ABILITIES:
		scores.append("%s %d" % [CharacterData.ABILITY_SHORT[ab], int((p.get("scores", {}) as Dictionary).get(ab, 10))])
	var text := "%s\n%s (level %d)\n%s\nHP %d   AC %d\nFrom %s." % [p.get("name", ""), p.get("class_line", ""), int(p.get("level", 0)),
		"  ".join(scores), int(p.get("hp", 0)), int(p.get("ac", 10)), CharacterImport.FORMAT_LABELS.get(String(v.get("format", "")), "a file")]
	var w: Array = v.get("warnings", [])
	if not w.is_empty():
		text += "\n\nCouldn't bring over:\n• " + "\n• ".join(PackedStringArray(w))
	return text
