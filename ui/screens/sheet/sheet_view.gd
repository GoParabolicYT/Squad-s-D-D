class_name SheetView
extends VBoxContainer
## The character sheet (Phases 5.2-5.7, 5.10): a header with the vital numbers and seven tabs (Main, Actions,
## Spells, Inventory, Features, Bio, Notes, from data/sheet_layout.json). Every number is a button that rolls
## and explains itself on hover; every change is a command through the SheetLink, so it is undoable and
## lands in the audit trail.
##
## DM mode (the DM's own view of any player's sheet): every field is editable in place (abilities, max HP
## override, current and temp HP, AC and speed overrides, proficiencies, slots, resources, coins, item
## quantities), each edit a character.dm.edit with its before/after in the history. Players see a LOCKED
## badge, with the DM's reason, on anything the DM has locked.
##
##   var v := SheetView.new()
##   v.setup(link, character_id)          # compact = true: the "my stats & inventory" panel

signal builder_requested(character_id: String)
signal level_up_requested(character_id: String)
signal rest_requested(character_id: String, kind: String)

const COND_COLORS := {"unconscious": UiTokens.DANGER, "poisoned": UiTokens.SUCCESS, "frightened": UiTokens.WARNING}

var link: SheetLink
var id := ""
var compact := false
var dm_mode := false
var current_tab := "main"
var rec: Dictionary = {}
var d: Dictionary = {}

var _header: Control
var _banner: Control
var _tabbar: TabBar
var _scroll: ScrollContainer
var _content: VBoxContainer
var _tab_ids: Array[String] = []
var _pending_refresh := false
var _amount: NumberField
var _dtype: OptionButton


func setup(l: SheetLink, character_id: String, compact_mode: bool = false) -> void:
	link = l
	id = character_id
	compact = compact_mode
	dm_mode = l.is_dm() and not compact_mode
	if not link.changed.is_connected(_on_link_changed):
		link.changed.connect(_on_link_changed)
	if is_inside_tree():
		_build()


func _ready() -> void:
	add_theme_constant_override("separation", UiTokens.SPACE_3)
	if link != null and get_child_count() == 0:
		_build()


func _exit_tree() -> void:
	if link != null and link.changed.is_connected(_on_link_changed):
		link.changed.disconnect(_on_link_changed)


func _on_link_changed(path: String) -> void:
	if StateStore.touches(path, "heroes/characters/" + id) or path.begins_with("heroes/stash") or path.begins_with("heroes/party_notes") or path.begins_with("heroes/policy"):
		if not _pending_refresh:
			_pending_refresh = true
			refresh.call_deferred()


func _build() -> void:
	for c in get_children():
		c.queue_free()
	_header = PanelContainer.new()
	_header.theme_type_variation = &"HudTray"
	add_child(_header)
	_banner = VBoxContainer.new()
	add_child(_banner)
	_tabbar = TabBar.new()
	_tabbar.clip_tabs = false
	_tab_ids.clear()
	var compact_ids: Array = SheetKit.layout().get("compact_tabs", ["main", "inventory"])
	for tv: Variant in SheetKit.layout().get("tabs", []):
		var t: Dictionary = tv
		if compact and not compact_ids.has(t["id"]):
			continue
		_tab_ids.append(String(t["id"]))
		_tabbar.add_tab(String(t["title"]))
		_tabbar.set_tab_tooltip(_tabbar.tab_count - 1, String(t.get("hint", "")))
	_tabbar.tab_changed.connect(func(i: int) -> void: show_tab(_tab_ids[i]))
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


## Reads the character again and redraws (keeps the tab and scroll position; waits while you type).
func refresh() -> void:
	_pending_refresh = false
	if _content == null:
		return
	var focus := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if focus != null and (focus is TextEdit or focus is LineEdit) and is_ancestor_of(focus):
		if not focus.focus_exited.is_connected(_refresh_later):
			focus.focus_exited.connect(_refresh_later, CONNECT_ONE_SHOT)
		return
	rec = link.record(id)
	if rec.is_empty():
		for c in _content.get_children():
			c.queue_free()
		_content.add_child(SheetKit.label("This character isn't at the table any more.", &"Muted"))
		return
	d = RulesAdapter.derive(rec["sheet"])
	_fill_header()
	_fill_banner()
	var keep := _scroll.scroll_vertical
	show_tab(current_tab)
	_restore_scroll.call_deferred(keep)


func _refresh_later() -> void:
	refresh.call_deferred()


func _restore_scroll(v: int) -> void:
	if _scroll != null:
		_scroll.scroll_vertical = v


func show_tab(tab_id: String) -> void:
	if not _tab_ids.has(tab_id):
		tab_id = _tab_ids[0]
	current_tab = tab_id
	if _tabbar.current_tab != _tab_ids.find(tab_id):
		_tabbar.set_current_tab(_tab_ids.find(tab_id))
	for c in _content.get_children():
		_content.remove_child(c)
		c.queue_free()
	match tab_id:
		"main":
			_tab_main()
		"actions":
			_tab_actions()
		"spells":
			_tab_spells()
		"inventory":
			_tab_inventory()
		"features":
			_tab_features()
		"bio":
			_tab_bio()
		"notes":
			_tab_notes()


# ------------------------------------------------------------------------------------------------ helpers

func _sheet() -> Dictionary:
	return rec.get("sheet", {})


func _name() -> String:
	return CharacterOps.name_of(rec)


func _bd(key: String) -> Breakdown:
	return SheetKit.breakdown_of(d.get(key))


func _send(type: StringName, payload: Dictionary) -> Result:
	var p := payload.duplicate()
	p["id"] = id
	return link.send(type, p)


## An edit of raw fields: the DM's goes through character.dm.edit (audited before/after), a player's
## through character.edit (locks and approvals apply).
func _edit(changes: Dictionary, reason: String = "edited on the sheet") -> void:
	if link.is_dm():
		_send(CharacterModule.DM_EDIT, {"changes": changes, "reason": reason})
	else:
		_send(CharacterModule.EDIT, {"changes": changes})


func _lock(group_id: String) -> String:
	if link.is_dm():
		return ""
	return CharacterModule.lock_reason(link.state(), rec, group_id)


func _section(parent: Control, title: String, group_id: String = "", hint: String = "") -> VBoxContainer:
	var col := SheetKit.section(title, hint)
	var why := _lock(group_id) if not group_id.is_empty() else ""
	if not why.is_empty():
		(col.get_child(0) as HBoxContainer).add_child(SheetKit.lock_badge(why))
	parent.add_child(SheetKit.card_of(col))
	return col


func _roll(request: Dictionary) -> void:
	link.act(request)


func _stat(b: Breakdown, kind: String, stat: String, caption: String = "", big: bool = false, mode: String = "normal") -> StatButton:
	var req := RollHook.from_breakdown(kind, b, id, stat, mode) if not kind.is_empty() else {}
	var sb := StatButton.new(b, req, caption, big)
	sb.roll_requested.connect(_roll)
	return sb


func _mode_of(key: String) -> String:
	var m: Variant = (d.get("rolls", {}) as Dictionary).get(key)
	return String((m as Dictionary).get("mode", "normal")) if m is Dictionary else "normal"


func _number(start: int, lo: int, hi: int, on_submit: Callable, width: int = 64, small: bool = false) -> NumberField:
	var f := NumberField.new(start, lo, hi)
	f.field.custom_minimum_size.x = width
	if small:
		f.minus.custom_minimum_size = Vector2(28, 34)
		f.plus.custom_minimum_size = Vector2(28, 34)
	f.submitted.connect(on_submit)
	return f


func _columns(n: int) -> Array[VBoxContainer]:
	var row := SheetKit.hbox(UiTokens.SPACE_3)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_child(row)
	var out: Array[VBoxContainer] = []
	for i in range(n):
		var col := SheetKit.vbox(UiTokens.SPACE_3)
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(col)
		out.append(col)
	return out


# ------------------------------------------------------------------------------------------------ header

func _fill_header() -> void:
	for c in _header.get_children():
		c.queue_free()
	var row := SheetKit.hbox(UiTokens.SPACE_4)
	_header.add_child(row)
	row.add_child(SheetKit.portrait(rec, 64 if compact else 76))
	var who := SheetKit.vbox(2)
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var name_l := SheetKit.label(_name(), &"H2")
	name_l.clip_text = true
	name_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	who.add_child(name_l)
	var sum := SheetKit.label(CharacterIO.summary_line(rec), &"Muted")
	sum.clip_text = true
	sum.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	who.add_child(sum)
	var chips := HFlowContainer.new()
	chips.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	chips.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	var status := String(CharacterData.read(rec, "meta/status", "draft"))
	if status != "approved":
		chips.add_child(SheetKit.chip(CharacterData.status_label(status), UiTokens.INFO, String(CharacterData.read(rec, "meta/review_note", ""))))
	if bool(CharacterData.read(rec, "sheet/inspiration", false)):
		chips.add_child(SheetKit.chip("Inspired", UiTokens.GOLD_BRIGHT, "Inspiration: advantage on one roll. Click the star on Main to spend it."))
	var conc: Variant = CharacterData.read(rec, "sheet/spellcasting/concentrating_on")
	if conc != null and not String(conc).is_empty():
		chips.add_child(SheetKit.chip("Concentrating: %s" % RulesAdapter.name_of("spell", String(conc)), UiTokens.INFO))
	for cv: Variant in CharacterData.read(rec, "sheet/conditions", []):
		var c: Dictionary = cv
		var cid := String(c.get("id", ""))
		var text := cid.capitalize() + ((" %d" % int(c["level"])) if c.has("level") else "")
		chips.add_child(SheetKit.chip(text, COND_COLORS.get(cid, UiTokens.WARNING), _condition_text(cid)))
	var pilot := link.pilot_of(rec)
	if pilot == "dm":
		chips.add_child(SheetKit.chip("Piloted by the DM", UiTokens.ACCENT, "Their player is away: the DM plays this hero until they're back, then hands it over."))
	elif not pilot.is_empty():
		chips.add_child(SheetKit.chip("Stand-in: %s" % pilot, UiTokens.PLAYER, "The DM asked another player to play this hero for now."))
	if link.is_dm() and not String(CharacterData.read(rec, "meta/owner", "")).is_empty():
		chips.add_child(SheetKit.chip("Player: %s" % CharacterData.read(rec, "meta/owner", ""), UiTokens.PLAYER))
	who.add_child(chips)
	row.add_child(who)
	# HP block
	var mx := CharacterOps.hp_max(d)
	var cur := CharacterOps.hp_current(rec, d)
	var temp := CharacterOps.hp_temp(rec)
	var hp := SheetKit.vbox(2)
	hp.custom_minimum_size.x = 170 if not compact else 130
	var hp_top := SheetKit.hbox(UiTokens.SPACE_1)
	hp_top.add_child(SheetKit.caption("Hit points"))
	hp.add_child(hp_top)
	var nums := SheetKit.hbox(UiTokens.SPACE_1)
	var cur_l := SheetKit.label(str(cur))
	cur_l.add_theme_font_override("font", UiTokens.heading_font())
	cur_l.add_theme_font_size_override("font_size", UiTokens.SIZE_H2)
	cur_l.add_theme_color_override("font_color", SheetKit.hp_color(cur, mx))
	nums.add_child(cur_l)
	var mx_l := SheetKit.label("/ %d" % mx, &"Muted")
	mx_l.tooltip_text = _bd("hp_max").explain()
	mx_l.mouse_filter = Control.MOUSE_FILTER_STOP
	nums.add_child(mx_l)
	if temp > 0:
		nums.add_child(SheetKit.chip("+%d temp" % temp, UiTokens.INFO, "Temporary hit points go first and don't stack."))
	hp.add_child(nums)
	hp.add_child(SheetKit.bar(float(cur) / maxf(1.0, mx), SheetKit.hp_color(cur, mx), 8))
	row.add_child(hp)
	# tiles
	var tiles := SheetKit.hbox(UiTokens.SPACE_1)
	tiles.add_child(_stat(_bd("ac"), "", "ac", "AC", true))
	(tiles.get_child(0) as StatButton).signed = false
	(tiles.get_child(0) as StatButton).set_breakdown(_bd("ac"))
	tiles.add_child(_stat(_bd("initiative"), "initiative", "initiative", "Init", true, _mode_of("initiative")))
	if not compact:
		var sp := _stat(_bd("speed"), "", "speed", "Speed", true)
		sp.signed = false
		sp.set_breakdown(_bd("speed"))
		tiles.add_child(sp)
		tiles.add_child(_stat(_bd("proficiency"), "", "proficiency", "Prof", true))
	row.add_child(tiles)
	if not compact:
		var acts := SheetKit.vbox(UiTokens.SPACE_1)
		acts.add_child(SheetKit.button("Rest", func() -> void: rest_requested.emit(id, ""), &"", "Short or long rest"))
		var can_level := CharacterData.level_for_xp(int(CharacterData.read(rec, "sheet/xp", 0))) > CharacterData.total_level(_sheet()) or link.is_dm()
		var lv := SheetKit.button("Level up", func() -> void: level_up_requested.emit(id), &"PrimaryButton" if can_level and CharacterData.total_level(_sheet()) > 0 else &"", "See what the next level brings")
		acts.add_child(lv)
		row.add_child(acts)


func _condition_text(cid: String) -> String:
	var e := RulesAdapter.entry("condition", cid)
	return String(e.get("summary", e.get("description", cid.capitalize())))


func _fill_banner() -> void:
	for c in _banner.get_children():
		c.queue_free()
	var todo := CharacterData.todo(rec)
	var pending: Array = CharacterData.read(rec, "meta/pending", [])
	if not todo.is_empty() and not compact:
		var p := PanelContainer.new()
		p.add_theme_stylebox_override("panel", ThemeFactory.box(Color(UiTokens.GOLD, 0.08), Color(UiTokens.GOLD, 0.6), UiTokens.RADIUS_M, 1, UiTokens.SPACE_4, UiTokens.SPACE_2))
		var row := SheetKit.hbox(UiTokens.SPACE_3)
		p.add_child(row)
		row.add_child(SheetKit.label("TO FILL IN", &"Banner"))
		var names: Array[String] = []
		var tips: Array[String] = []
		for t: Dictionary in todo:
			names.append(String(t["label"]))
			if not String(t["hint"]).is_empty():
				tips.append("%s: %s" % [t["label"], t["hint"]])
		var l := SheetKit.label(" · ".join(names), &"Muted")
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.clip_text = true
		l.tooltip_text = "\n".join(tips)
		l.mouse_filter = Control.MOUSE_FILTER_STOP
		row.add_child(l)
		row.add_child(SheetKit.button("Finish in the builder", func() -> void: builder_requested.emit(id), &"PrimaryButton"))
		_banner.add_child(p)
	if not pending.is_empty():
		var col := SheetKit.section("Waiting for the DM", "%d request%s" % [pending.size(), "" if pending.size() == 1 else "s"])
		for pv: Variant in pending:
			var pr: Dictionary = pv
			var row2 := SheetKit.hbox()
			var l2 := SheetKit.label(String(pr.get("what", "")), &"", true)
			l2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row2.add_child(l2)
			if link.is_dm():
				var rid := String(pr.get("id", ""))
				row2.add_child(SheetKit.small_button("Approve", func() -> void: _send(CharacterModule.DECIDE, {"request": rid, "approve": true})))
				row2.add_child(SheetKit.small_button("Decline", func() -> void: _send(CharacterModule.DECIDE, {"request": rid, "approve": false})))
			col.add_child(row2)
		_banner.add_child(SheetKit.card_of(col))


# ------------------------------------------------------------------------------------------------ Main

func _tab_main() -> void:
	if compact:
		var one := _columns(1)
		_abilities(one[0])
		_hp_tools(one[0])
		_conditions(one[0])
		_skills(one[0])
		return
	var cols := _columns(2)
	_abilities(cols[0])
	_hp_tools(cols[0])
	if dm_mode:
		_dm_overrides(cols[0])
	_skills(cols[1])
	_conditions(cols[1])
	_resources(cols[1])


func _abilities(parent: Control) -> void:
	var col := _section(parent, "Abilities", "abilities", "click: check")
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	grid.add_theme_constant_override("v_separation", UiTokens.SPACE_2)
	col.add_child(grid)
	var abilities: Dictionary = d.get("abilities", {})
	var saves: Dictionary = d.get("saves", {})
	var prof_saves: Dictionary = d.get("save_proficient", {})
	for ab: String in CharacterData.ABILITIES:
		var row: Dictionary = abilities.get(ab, {})
		var score := SheetKit.breakdown_of(row.get("score"))
		var mod := int(row.get("mod", 0))
		var box := PanelContainer.new()
		box.add_theme_stylebox_override("panel", ThemeFactory.box(UiTokens.SURFACE_SUNKEN, UiTokens.BORDER, UiTokens.RADIUS_M, 1, UiTokens.SPACE_2, UiTokens.SPACE_1))
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var v := SheetKit.vbox(0)
		box.add_child(v)
		var check := Breakdown.new("%s check" % CharacterData.ABILITY_LABELS[ab]).add(CharacterData.ABILITY_SHORT[ab].capitalize(), mod)
		var mb := _stat(check, "check", "check.%s" % ab, CharacterData.ABILITY_SHORT[ab], true, _mode_of("check.%s" % ab))
		mb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.add_child(mb)
		var bottom := SheetKit.hbox(UiTokens.SPACE_1)
		if dm_mode:
			var base := int(CharacterData.read(rec, "sheet/abilities/" + ab, 10))
			var f := _number(base, 1, 30, func(n: int) -> void: _edit({"sheet/abilities/" + ab: n}, "set base %s" % CharacterData.ABILITY_SHORT[ab]), 34, true)
			f.tooltip_text = "Base score (before race and improvements). %s" % score.explain()
			f.alignment = BoxContainer.ALIGNMENT_CENTER
			v.add_child(f)
			var total := SheetKit.label(str(score.total()), &"Muted")
			total.tooltip_text = score.explain()
			total.mouse_filter = Control.MOUSE_FILTER_STOP
			total.custom_minimum_size.x = 26
			bottom.add_child(total)
		else:
			var sc := SheetKit.label(str(score.total()), &"Muted")
			sc.tooltip_text = score.explain()
			sc.mouse_filter = Control.MOUSE_FILTER_STOP
			sc.custom_minimum_size.x = 26
			bottom.add_child(sc)
		bottom.add_child(SheetKit.spacer())
		var sv := SheetKit.breakdown_of(saves.get(ab))
		var save_b := _stat(sv, "save", "save.%s" % ab, "", false, _mode_of("save.%s" % ab))
		save_b.tooltip_text = sv.explain()
		var sl := SheetKit.label("save" + (" ●" if bool(prof_saves.get(ab, false)) else ""), &"Caption")
		sl.add_theme_color_override("font_color", UiTokens.GOLD if bool(prof_saves.get(ab, false)) else UiTokens.TEXT_FAINT)
		bottom.add_child(sl)
		bottom.add_child(save_b)
		v.add_child(bottom)
		grid.add_child(box)
	if not compact:
		var insp := SheetKit.hbox()
		var on := bool(CharacterData.read(rec, "sheet/inspiration", false))
		var ib := SheetKit.button("★ Inspiration" if on else "☆ Inspiration", func() -> void: _send(CharacterModule.INSPIRATION, {"on": not on}), &"FlatButton",
			"Spend it for advantage on one roll (the DM grants it).")
		if on:
			ib.add_theme_color_override("font_color", UiTokens.GOLD_BRIGHT)
		insp.add_child(ib)
		col.add_child(insp)


func _skills(parent: Control) -> void:
	var col := _section(parent, "Skills", "proficiencies", "● prof  ◆ expert")
	var skills: Dictionary = d.get("skills", {})
	var levels: Dictionary = d.get("skill_proficiency", {})
	var ids: Array = skills.keys()
	ids.sort()
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	grid.add_theme_constant_override("v_separation", 0)
	col.add_child(grid)
	var mine: Array = CharacterData.read(rec, "sheet/proficiencies/skills", [])
	for sk: Variant in ids:
		var lvl := String(levels.get(sk, "none"))
		var dot := Button.new()
		dot.flat = true
		dot.focus_mode = Control.FOCUS_NONE
		dot.text = {"expertise": "◆", "proficient": "●", "half": "◐"}.get(lvl, "○")
		dot.add_theme_color_override("font_color", UiTokens.GOLD if lvl != "none" else UiTokens.TEXT_FAINT)
		dot.tooltip_text = "%s: %s. Click to %s proficiency." % [String(sk).capitalize(), lvl.replace("none", "not proficient"), "remove" if mine.has(sk) else "add"]
		var skill_id := String(sk)
		dot.pressed.connect(func() -> void:
			var list: Array = (CharacterData.read(rec, "sheet/proficiencies/skills", []) as Array).duplicate()
			if list.has(skill_id):
				list.erase(skill_id)
			else:
				list.append(skill_id)
			_edit({"sheet/proficiencies/skills": list}, "skill proficiency"))
		grid.add_child(dot)
		var ab := String(CharacterRules.SKILL_ABILITY.get(sk, ""))
		var name_l := SheetKit.label("%s" % String(sk).capitalize())
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var abl := SheetKit.label(" " + CharacterData.ABILITY_SHORT.get(ab, "").to_lower(), &"Caption")
		var nb := SheetKit.hbox(0)
		nb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nb.add_child(name_l)
		nb.add_child(abl)
		grid.add_child(nb)
		grid.add_child(_stat(SheetKit.breakdown_of(skills[sk]), "check", "skill.%s" % sk, "", false, _mode_of("check.%s" % ab)))
	var passive: Dictionary = d.get("passive", {})
	var prow := SheetKit.hbox(UiTokens.SPACE_3)
	prow.add_child(SheetKit.caption("Passive"))
	for k: String in ["perception", "investigation", "insight"]:
		var b := SheetKit.breakdown_of(passive.get(k))
		var l := SheetKit.label("%s %d" % [k.capitalize(), b.total()], &"Muted")
		l.tooltip_text = b.explain()
		l.mouse_filter = Control.MOUSE_FILTER_STOP
		prow.add_child(l)
	col.add_child(prow)


func _hp_tools(parent: Control) -> void:
	var col := _section(parent, "Hit points", "hp")
	var mx := CharacterOps.hp_max(d)
	var cur := CharacterOps.hp_current(rec, d)
	var row := SheetKit.hbox()
	_amount = _number(0, 0, 999, func(_n: int) -> void: pass, 56)
	_amount.set_value(5, true)
	row.add_child(_amount)
	_dtype = OptionButton.new()
	_dtype.fit_to_longest_item = false
	_dtype.clip_text = true
	_dtype.custom_minimum_size.x = 110
	_dtype.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dtype.add_item("untyped")
	for t: Variant in SheetKit.layout().get("damage_types", []):
		_dtype.add_item(String(t))
	_dtype.tooltip_text = "Damage type: resistances, immunities and vulnerabilities apply automatically."
	row.add_child(_dtype)
	col.add_child(row)
	var btns := SheetKit.hbox()
	var dmg := SheetKit.button("Damage", _on_damage, &"DangerButton", "Temporary HP go first; resistances halve it.")
	var heal := SheetKit.button("Heal", func() -> void: _send(CharacterModule.HP_HEAL, {"amount": _amount.value}), &"", "Up to the maximum; brings you back from 0.")
	var tmp := SheetKit.button("Temp HP", func() -> void: _send(CharacterModule.HP_TEMP, {"amount": _amount.value}), &"FlatButton", "They don't stack: the higher amount wins.")
	for b: Button in [dmg, heal, tmp]:
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btns.add_child(b)
	col.add_child(btns)
	if dm_mode:
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_child(SheetKit.label("Current HP", &"Muted"))
		grid.add_child(_number(cur, 0, 999, func(n: int) -> void: _edit({"sheet/hp/current": n}, "set current HP")))
		grid.add_child(SheetKit.label("Temporary HP", &"Muted"))
		grid.add_child(_number(CharacterOps.hp_temp(rec), 0, 999, func(n: int) -> void: _edit({"sheet/hp/temp": n}, "set temporary HP")))
		grid.add_child(SheetKit.label("Max HP (override)", &"Muted"))
		var ov: Variant = CharacterData.read(rec, "sheet/overrides/hp_max")
		var mf := _number(int((ov as Dictionary).get("value", mx)) if ov is Dictionary else mx, 1, 999, func(n: int) -> void: _set_override("hp_max", n, "override max HP"))
		mf.tooltip_text = _bd("hp_max").explain()
		grid.add_child(mf)
		col.add_child(grid)
		if ov is Dictionary:
			col.add_child(SheetKit.small_button("Clear the max HP override", func() -> void: _edit({"sheet/overrides/hp_max": null}, "clear max HP override")))
	# death saves
	if cur <= 0 and CharacterData.total_level(_sheet()) > 0:
		var ds: Dictionary = CharacterData.read(rec, "sheet/death_saves", {})
		var drow := SheetKit.hbox()
		drow.add_child(SheetKit.caption("Death saves"))
		drow.add_child(SheetKit.pips(3, int(ds.get("successes", 0)), UiTokens.SUCCESS))
		drow.add_child(SheetKit.pips(3, int(ds.get("failures", 0)), UiTokens.DANGER))
		drow.add_child(SheetKit.button("Roll death save", _roll_death_save, &"PrimaryButton"))
		col.add_child(drow)
	# hit dice
	var dice := CharacterData.hit_dice(_sheet(), RulesAdapter.class_defs(_sheet()))
	if not dice.is_empty():
		var hrow := SheetKit.hbox()
		hrow.add_child(SheetKit.caption("Hit dice"))
		var con := int(((d.get("abilities", {}) as Dictionary).get("con", {}) as Dictionary).get("mod", 0))
		for die: Variant in dice:
			var info: Dictionary = dice[die]
			var left := int(info["total"]) - int(info["spent"])
			var die_n := int(die)
			hrow.add_child(SheetKit.label("d%s  %d/%d" % [die, left, int(info["total"])], &"Muted"))
			var spend := SheetKit.small_button("Spend", func() -> void: _spend_hit_die(die_n, con), "Roll a hit die and heal (on a short rest).")
			spend.disabled = left <= 0
			hrow.add_child(spend)
		col.add_child(hrow)


func _on_damage() -> void:
	var t := "" if _dtype.selected <= 0 else _dtype.get_item_text(_dtype.selected)
	_send(CharacterModule.HP_DAMAGE, {"amount": _amount.value, "type": t})


func _conditions(parent: Control) -> void:
	var col := _section(parent, "Conditions", "conditions")
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	flow.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	var conds: Array = CharacterData.read(rec, "sheet/conditions", [])
	if conds.is_empty():
		flow.add_child(SheetKit.label("None. Add one when something happens to you.", &"Caption"))
	for cv: Variant in conds:
		var c: Dictionary = cv
		var cid := String(c.get("id", ""))
		var b := SheetKit.small_button("%s%s  ×" % [cid.capitalize(), (" %d" % int(c["level"])) if c.has("level") else ""],
			func() -> void: _send(CharacterModule.CONDITION_REMOVE, {"condition": cid}), _condition_text(cid) + "\nClick to remove.")
		b.add_theme_color_override("font_color", COND_COLORS.get(cid, UiTokens.WARNING))
		flow.add_child(b)
	col.add_child(flow)
	var add := OptionButton.new()
	add.add_item("Add a condition…")
	for cid: String in RulesAdapter.condition_ids():
		add.add_item(cid.capitalize())
		add.set_item_metadata(add.item_count - 1, cid)
	add.item_selected.connect(func(i: int) -> void:
		if i > 0:
			_send(CharacterModule.CONDITION_ADD, {"condition": String(add.get_item_metadata(i))}))
	col.add_child(add)
	if bool(d.get("incapacitated", false)):
		col.add_child(SheetKit.label("Incapacitated: no actions or reactions.", &"Caption"))
	for rem: String in d.get("conditions", PackedStringArray()):
		var l := SheetKit.label(rem, &"Caption", true)
		col.add_child(l)


func _resources(parent: Control) -> void:
	var col := _section(parent, "Resources", "resources", "click a pip to use or restore")
	var any := false
	# spell slots
	var slots: Array = d.get("spell_slots", [])
	var used: Array = CharacterData.read(rec, "sheet/spellcasting/slots_used", [])
	for i in range(slots.size()):
		var total := int(slots[i])
		if total <= 0:
			continue
		any = true
		var lvl := i + 1
		var u := int(used[i]) if i < used.size() else 0
		var row := SheetKit.hbox()
		var l := SheetKit.label("Level %d slots" % lvl, &"Muted")
		l.custom_minimum_size.x = 120
		row.add_child(l)
		row.add_child(SheetKit.pips(total, total - u, UiTokens.INFO, func(_i: int, filled: bool) -> void: _use_slot(lvl, false, filled), "Filled: available. Click a filled pip to use a slot, an empty one to get it back."))
		col.add_child(row)
	var pact: Dictionary = d.get("pact_slots", {})
	if int(pact.get("slots", 0)) > 0:
		any = true
		var pu := int(CharacterData.read(rec, "sheet/spellcasting/pact_slots_used", 0))
		var prow := SheetKit.hbox()
		var pl := SheetKit.label("Pact slots (level %d)" % int(pact.get("slot_level", 1)), &"Muted")
		pl.custom_minimum_size.x = 120
		prow.add_child(pl)
		prow.add_child(SheetKit.pips(int(pact["slots"]), int(pact["slots"]) - pu, UiTokens.PLAYER, func(_i: int, filled: bool) -> void: _use_slot(1, true, filled), "Pact slots come back on a short rest."))
		col.add_child(prow)
	any = _uses_rows(col) or any
	if not any:
		col.add_child(SheetKit.label("No limited uses yet. Add a counter for anything you track.", &"Caption", true))
	var name_in := LineEdit.new()
	name_in.placeholder_text = "New counter (e.g. Lucky coin)"
	name_in.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(name_in)
	var add_row := SheetKit.hbox()
	var max_in := _number(3, 1, 99, func(_n: int) -> void: pass, 40)
	add_row.add_child(max_in)
	var rech := OptionButton.new()
	for r: String in ["long_rest", "short_rest", "dawn", "never"]:
		rech.add_item(r.replace("_", " "))
		rech.set_item_metadata(rech.item_count - 1, r)
	add_row.add_child(rech)
	add_row.add_child(SheetKit.small_button("Add", func() -> void:
		_send(CharacterModule.COUNTER_ADD, {"label": name_in.text, "max": max_in.value, "recharge": String(rech.get_item_metadata(rech.selected))})))
	col.add_child(add_row)


## Class resources and custom counters as pips (or a number for big pools like Lay on Hands).
func _uses_rows(col: Control) -> bool:
	var uses := RulesAdapter.feature_uses(_sheet(), d)
	var saved: Dictionary = CharacterData.read(rec, "sheet/resources", {})
	var rows: Array[Dictionary] = []
	for k: Variant in uses:
		var u: Dictionary = uses[k]
		rows.append({"key": String(k), "label": String(u["label"]), "max": int(u["max"]), "used": int((saved.get(k, {}) as Dictionary).get("used", 0)), "recharge": String(u["recharge"])})
	var counters: Dictionary = CharacterData.read(rec, "meta/counters", {})
	for k: Variant in counters:
		var c: Dictionary = counters[k]
		rows.append({"key": "counter:" + String(k), "label": String(c.get("label", k)), "max": int(c.get("max", 1)), "used": int(c.get("used", 0)), "recharge": String(c.get("recharge", "")), "custom": String(k)})
	for r: Dictionary in rows:
		var row := SheetKit.hbox()
		var l := SheetKit.label(String(r["label"]), &"Muted")
		l.custom_minimum_size.x = 120
		l.tooltip_text = "Recharges: %s" % String(r["recharge"]).replace("_", " ")
		l.mouse_filter = Control.MOUSE_FILTER_STOP
		row.add_child(l)
		var key := String(r["key"])
		var mx := int(r["max"])
		var left := mx - int(r["used"])
		if mx <= 8:
			row.add_child(SheetKit.pips(mx, left, UiTokens.GOLD, func(_i: int, filled: bool) -> void: _use_resource(key, 1 if filled else -1), "Click a filled pip to use, an empty one to restore."))
		else:
			row.add_child(SheetKit.label("%d / %d" % [left, mx]))
			col.add_child(row)
			row = SheetKit.hbox()
			var pad := Control.new()
			pad.custom_minimum_size.x = 120
			row.add_child(pad)
			var amt := _number(1, 1, mx, func(_n: int) -> void: pass, 40)
			row.add_child(amt)
			row.add_child(SheetKit.small_button("Use", func() -> void: _send(CharacterModule.RESOURCE_USE, {"key": key, "n": amt.value})))
			row.add_child(SheetKit.small_button("Restore", func() -> void: _send(CharacterModule.RESOURCE_USE, {"key": key, "n": -amt.value})))
		if r.has("custom"):
			row.add_child(SheetKit.spacer())
			var cid := String(r["custom"])
			row.add_child(SheetKit.small_button("×", func() -> void: _send(CharacterModule.COUNTER_REMOVE, {"counter": cid}), "Remove this counter"))
		col.add_child(row)
	return not rows.is_empty()


func _dm_overrides(parent: Control) -> void:
	var col := _section(parent, "DM overrides", "", "your word is final")
	col.add_child(SheetKit.label("Set a number directly. The breakdown then says it's your call; clear it to go back to the rules.", &"Caption", true))
	var grid := GridContainer.new()
	grid.columns = 3
	for pair: Array in [["ac", "Armor class"], ["speed", "Speed"], ["initiative", "Initiative"]]:
		var key := String(pair[0])
		var ov: Variant = CharacterData.read(rec, "sheet/overrides/" + key)
		grid.add_child(SheetKit.label(String(pair[1]), &"Muted"))
		var what := String(pair[1]).to_lower()
		grid.add_child(_number(int((ov as Dictionary).get("value", 0)) if ov is Dictionary else _bd(key).total(), -10, 999, func(n: int) -> void: _set_override(key, n, "override " + what)))
		var clear := SheetKit.small_button("Clear", func() -> void: _edit({"sheet/overrides/" + key: null}, "clear %s override" % String(pair[1]).to_lower()))
		clear.disabled = not (ov is Dictionary)
		grid.add_child(clear)
	col.add_child(grid)
	var xrow := SheetKit.hbox()
	xrow.add_child(SheetKit.label("XP", &"Muted"))
	xrow.add_child(_number(int(CharacterData.read(rec, "sheet/xp", 0)), 0, 999999, func(n: int) -> void: _edit({"sheet/xp": n}, "set XP"), 80))
	col.add_child(xrow)
	for i in range((_sheet().get("classes", []) as Array).size()):
		var cd: Dictionary = (_sheet()["classes"] as Array)[i]
		var crow := SheetKit.hbox()
		crow.add_child(SheetKit.label("%s level" % RulesAdapter.name_of("class", String(cd.get("id", ""))), &"Muted"))
		var idx := i
		crow.add_child(_number(int(cd.get("level", 1)), 1, 20, func(n: int) -> void: _set_class_level(idx, n), 48))
		col.add_child(crow)


# ------------------------------------------------------------------------------------------------ Actions

func _tab_actions() -> void:
	var cols := _columns(2)
	var col := _section(cols[0], "Attacks", "inventory", "%d per Attack action" % int(d.get("attacks_per_action", 1)))
	var attacks: Array = d.get("attacks", [])
	if attacks.is_empty():
		col.add_child(SheetKit.label("Equip a weapon on the Inventory tab to see its attack here.", &"Caption", true))
	for av: Variant in attacks:
		var a: Dictionary = av
		var row := SheetKit.hbox()
		var info := SheetKit.vbox(0)
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info.add_child(SheetKit.label(String(a.get("name", "")), &""))
		var props: Array = a.get("properties", [])
		var rng: Dictionary = a.get("range", {})
		var reach := ("range %s ft" % "/".join(PackedStringArray(rng.values().map(func(x: Variant) -> String: return str(x))))) if not rng.is_empty() else "reach %d ft" % int(a.get("reach", 5))
		info.add_child(SheetKit.label("%s · %s" % [reach, ", ".join(PackedStringArray(props.map(func(x: Variant) -> String: return String(x).replace("_", " "))))], &"Caption"))
		row.add_child(info)
		var mode := String((a.get("mode", {}) as Dictionary).get("mode", "normal"))
		var atk := SheetKit.breakdown_of(a.get("attack"))
		var req := RollHook.from_breakdown("attack", atk, id, "attack.%s" % a.get("item", ""), mode)
		req["crit_on"] = int(a.get("crit_on", 20))
		var sb := StatButton.new(atk, req, "", false)
		sb.roll_requested.connect(_roll)
		sb.custom_minimum_size.x = 60
		row.add_child(sb)
		var dmg_text := "%s %s" % [a.get("damage", ""), a.get("damage_type", "")]
		var dreq := RollHook.damage("%s damage" % a.get("name", ""), String(a.get("damage", "")), String(a.get("damage_type", "")), id, SheetKit.breakdown_of(a.get("damage_parts")).explain())
		var notes := PackedStringArray(a.get("notes", []))
		var db := SheetKit.button(dmg_text, func() -> void: link.roll(dreq), &"FlatButton", "Roll damage. %s" % "\n".join(notes))
		db.custom_minimum_size.x = 150
		row.add_child(db)
		col.add_child(row)
		if not String(a.get("versatile", "")).is_empty():
			col.add_child(SheetKit.label("Two-handed: %s" % a["versatile"], &"Caption"))
	var std := _section(cols[1], "In combat", "", "click to declare or describe")
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	flow.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	for av: Dictionary in RulesAdapter.standard_actions():
		var act_name := String(av.get("name", ""))
		var summary := String(av.get("summary", ""))
		flow.add_child(SheetKit.small_button(act_name, func() -> void: _standard_action(act_name, summary), summary))
	std.add_child(flow)
	var uses := _section(cols[1], "Limited uses", "resources")
	if not _uses_rows(uses):
		uses.add_child(SheetKit.label("No limited-use features at this level.", &"Caption"))


# ------------------------------------------------------------------------------------------------ Spells

func _tab_spells() -> void:
	var casting: Array = d.get("spellcasting", [])
	var sc: Dictionary = CharacterData.read(rec, "sheet/spellcasting", {})
	if casting.is_empty() and (sc.get("known", []) as Array).is_empty() and (sc.get("prepared", []) as Array).is_empty():
		var col := _section(_content, "Spells")
		col.add_child(SheetKit.label("%s doesn't cast spells yet. Spellcasting classes (Bard, Cleric, Druid, Paladin, Ranger, Sorcerer, Warlock, Wizard) fill this tab." % _name(), &"Muted", true))
		return
	var top := SheetKit.hbox(UiTokens.SPACE_3)
	_content.add_child(top)
	for cv: Variant in casting:
		var c: Dictionary = cv
		var card := SheetKit.section("%s spellcasting" % RulesAdapter.name_of("class", String(c["class"])))
		var row := SheetKit.hbox(UiTokens.SPACE_2)
		var dc := StatButton.new(SheetKit.breakdown_of(c.get("dc")), {}, "Save DC", true, false)
		row.add_child(dc)
		row.add_child(_stat(SheetKit.breakdown_of(c.get("attack")), "attack", "spell.attack", "Attack", true))
		row.add_child(SheetKit.label("Ability: %s" % CharacterData.ABILITY_LABELS.get(String(c["ability"]), c["ability"]), &"Muted"))
		card.add_child(row)
		top.add_child(SheetKit.card_of(card))
	var slots_card := _section(top, "Slots", "resources")
	var conc: Variant = sc.get("concentrating_on")
	if conc != null and not String(conc).is_empty():
		var crow := SheetKit.hbox()
		crow.add_child(SheetKit.chip("Concentrating on %s" % RulesAdapter.name_of("spell", String(conc)), UiTokens.INFO))
		crow.add_child(SheetKit.small_button("End", func() -> void: _send(CharacterModule.CONCENTRATION, {"spell": ""})))
		slots_card.add_child(crow)
	var slot_box := SheetKit.vbox(UiTokens.SPACE_1)
	slots_card.add_child(slot_box)
	_resources_slots_only(slot_box)
	# spell list by level
	var ids: Array = []
	for s: Variant in (sc.get("prepared", []) as Array) + (sc.get("known", []) as Array):
		if not ids.has(s):
			ids.append(s)
	var by_level := {}
	for s: Variant in ids:
		var e := RulesAdapter.entry("spell", String(s))
		var lvl := int(e.get("level", 0))
		(by_level.get_or_add(lvl, []) as Array).append(e if not e.is_empty() else {"id": s, "name": String(s), "level": 0})
	var levels: Array = by_level.keys()
	levels.sort()
	var list := _section(_content, "Spells", "spells", "%d prepared" % (sc.get("prepared", []) as Array).size())
	if levels.is_empty():
		list.add_child(SheetKit.label("No spells yet: add them below.", &"Caption"))
	for lv: Variant in levels:
		list.add_child(SheetKit.caption("Cantrips" if int(lv) == 0 else "Level %d" % int(lv)))
		for ev: Variant in by_level[lv]:
			list.add_child(_spell_row(ev as Dictionary, sc))
	_spell_adder(list, sc)


func _resources_slots_only(col: Control) -> void:
	var slots: Array = d.get("spell_slots", [])
	var used: Array = CharacterData.read(rec, "sheet/spellcasting/slots_used", [])
	var any := false
	for i in range(slots.size()):
		var total := int(slots[i])
		if total <= 0:
			continue
		any = true
		var lvl := i + 1
		var u := int(used[i]) if i < used.size() else 0
		var row := SheetKit.hbox()
		row.add_child(SheetKit.label("Level %d" % lvl, &"Muted"))
		row.add_child(SheetKit.pips(total, total - u, UiTokens.INFO, func(_i: int, filled: bool) -> void: _use_slot(lvl, false, filled)))
		col.add_child(row)
	var pact: Dictionary = d.get("pact_slots", {})
	if int(pact.get("slots", 0)) > 0:
		any = true
		var pu := int(CharacterData.read(rec, "sheet/spellcasting/pact_slots_used", 0))
		var row2 := SheetKit.hbox()
		row2.add_child(SheetKit.label("Pact (level %d)" % int(pact.get("slot_level", 1)), &"Muted"))
		row2.add_child(SheetKit.pips(int(pact["slots"]), int(pact["slots"]) - pu, UiTokens.PLAYER, func(_i: int, filled: bool) -> void: _use_slot(1, true, filled)))
		col.add_child(row2)
	if not any:
		col.add_child(SheetKit.label("No spell slots at this level.", &"Caption"))


func _spell_row(e: Dictionary, sc: Dictionary) -> Control:
	var sid := String(e.get("id", ""))
	var lvl := int(e.get("level", 0))
	var row := SheetKit.hbox()
	var prepared := (sc.get("prepared", []) as Array).has(sid)
	if lvl > 0:
		var chk := CheckBox.new()
		chk.button_pressed = prepared
		chk.tooltip_text = "Prepared"
		chk.toggled.connect(func(on: bool) -> void: _send(CharacterModule.SPELL_SET, {"spell": sid, "list": "prepared", "on": on}))
		row.add_child(chk)
	var info := SheetKit.vbox(0)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var name_l := SheetKit.label(String(e.get("name", sid)))
	name_l.tooltip_text = String(e.get("summary", ""))
	name_l.mouse_filter = Control.MOUSE_FILTER_STOP
	info.add_child(name_l)
	var tags: Array[String] = [String(e.get("school", "")).capitalize()]
	var ct: Dictionary = e.get("casting_time", {}) if e.get("casting_time") is Dictionary else {}
	if not ct.is_empty():
		tags.append("%d %s" % [int(ct.get("amount", 1)), String(ct.get("unit", "action")).replace("_", " ")])
	if bool(e.get("concentration", false)):
		tags.append("concentration")
	if bool(e.get("ritual", false)):
		tags.append("ritual")
	info.add_child(SheetKit.label(" · ".join(tags), &"Caption"))
	row.add_child(info)
	var cast := SheetKit.small_button("Cast", func() -> void: _cast(e), "Use a slot%s." % (" and start concentrating" if bool(e.get("concentration", false)) else ""))
	row.add_child(cast)
	row.add_child(SheetKit.small_button("×", func() -> void: _forget_spell(sid), "Remove from your list"))
	return row


func _cast(e: Dictionary) -> void:
	var lvl := int(e.get("level", 0))
	if lvl > 0:
		var slots: Array = d.get("spell_slots", [])
		var used: Array = CharacterData.read(rec, "sheet/spellcasting/slots_used", [])
		var at := -1
		for i in range(lvl - 1, slots.size()):
			if int(slots[i]) - (int(used[i]) if i < used.size() else 0) > 0:
				at = i + 1
				break
		var pact: Dictionary = d.get("pact_slots", {})
		if at < 0 and int(pact.get("slots", 0)) - int(CharacterData.read(rec, "sheet/spellcasting/pact_slots_used", 0)) > 0 and int(pact.get("slot_level", 0)) >= lvl:
			if not _send(CharacterModule.SLOT_USE, {"pact": true}).ok:
				return
		elif at < 0:
			Bus.toast("No slot of level %d or higher left. Rest to get them back." % lvl, Bus.WARNING)
			return
		elif not _send(CharacterModule.SLOT_USE, {"level": at}).ok:
			return
	if bool(e.get("concentration", false)):
		_send(CharacterModule.CONCENTRATION, {"spell": String(e.get("id", ""))})
	var casting: Array = d.get("spellcasting", [])
	if bool(e.get("attack", false)) or String((e.get("attack_type", ""))) != "":
		if not casting.is_empty():
			_roll(RollHook.from_breakdown("attack", SheetKit.breakdown_of((casting[0] as Dictionary).get("attack")), id, "spell.attack"))
	else:
		Bus.toast("%s casts %s." % [_name(), e.get("name", "")], Bus.INFO)


func _spell_adder(col: Control, sc: Dictionary) -> void:
	var classes: Array[String] = []
	for cv: Variant in _sheet().get("classes", []):
		classes.append(String((cv as Dictionary).get("id", "")))
	var max_level := 0
	var slots: Array = d.get("spell_slots", [])
	for i in range(slots.size()):
		if int(slots[i]) > 0:
			max_level = i + 1
	max_level = maxi(max_level, int((d.get("pact_slots", {}) as Dictionary).get("slot_level", 0)))
	var pick := OptionButton.new()
	pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pick.add_item("Add a spell from your class list…")
	var have: Array = (sc.get("prepared", []) as Array) + (sc.get("known", []) as Array)
	var spells := RulesAdapter.entries("spell")
	spells.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return [int(a.get("level", 0)), String(a.get("name", ""))] < [int(b.get("level", 0)), String(b.get("name", ""))])
	for e: Dictionary in spells:
		if int(e.get("level", 0)) > max_level or have.has(e["id"]):
			continue
		var fits := false
		for c: String in classes:
			fits = fits or (e.get("classes", []) as Array).has(c)
		if not fits and not link.is_dm():
			continue
		pick.add_item("%s (%s)" % [e.get("name", ""), "cantrip" if int(e.get("level", 0)) == 0 else "level %d" % int(e.get("level", 0))])
		pick.set_item_metadata(pick.item_count - 1, String(e["id"]))
	var row := SheetKit.hbox()
	row.add_child(pick)
	row.add_child(SheetKit.small_button("Prepare", func() -> void: _pick_spell(pick, "prepared")))
	row.add_child(SheetKit.small_button("Learn", func() -> void: _pick_spell(pick, "known"), "Add to spells known (cantrips, known casters, a wizard's spellbook)"))
	col.add_child(row)


# ------------------------------------------------------------------------------------------------ Inventory

func _tab_inventory() -> void:
	var top := _columns(2 if not compact else 1)
	_coins(top[0])
	var right := top[top.size() - 1]
	var carry: Dictionary = d.get("carrying", {})
	var wcol := _section(right, "Carrying", "", "%s lb of %d" % [str(snappedf(float(carry.get("weight", 0)), 0.1)), int(carry.get("capacity", 0))])
	var ratio := float(carry.get("weight", 0)) / maxf(1.0, float(carry.get("capacity", 1)))
	wcol.add_child(SheetKit.bar(ratio, UiTokens.SUCCESS if ratio < 0.67 else (UiTokens.WARNING if ratio <= 1.0 else UiTokens.DANGER), 8))
	wcol.add_child(SheetKit.label(String(carry.get("text", "")), &"Caption", true))
	var attuned := 0
	for iv: Variant in CharacterData.read(rec, "sheet/inventory", []):
		attuned += 1 if bool((iv as Dictionary).get("attuned", false)) else 0
	var max_att := int(CharacterModule.policy(link.state()).get("max_attuned", 3))
	var arow := SheetKit.hbox()
	arow.add_child(SheetKit.caption("Attunement"))
	arow.add_child(SheetKit.pips(max_att, max_att - attuned, UiTokens.PLAYER, Callable(), "Attuned items use these slots (most: %d)." % max_att))
	wcol.add_child(arow)
	_items()
	if not compact:
		_stash()


func _coins(parent: Control) -> void:
	var col := _section(parent, "Coins", "currency", "change is made for you")
	var purse: Dictionary = CharacterData.read(rec, "sheet/currency", {})
	var row := SheetKit.hbox(UiTokens.SPACE_2)
	for denom: Variant in ["pp", "gp", "ep", "sp", "cp"]:
		var dn := String(denom)
		var box := SheetKit.vbox(0)
		var cap := SheetKit.caption(dn)
		box.add_child(cap)
		if dm_mode:
			box.add_child(_number(int(purse.get(dn, 0)), 0, 999999, func(n: int) -> void: _edit({"sheet/currency/" + dn: n}, "set %s" % dn), 56))
		else:
			box.custom_minimum_size.x = 64
			cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			var l := SheetKit.label(str(int(purse.get(dn, 0))), &"H3")
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			box.add_child(l)
		row.add_child(box)
	col.add_child(row)
	var ctrl := SheetKit.hbox()
	var amt := _number(1, 1, 99999, func(_n: int) -> void: pass, 64)
	ctrl.add_child(amt)
	var den := OptionButton.new()
	for dn: String in ["gp", "sp", "cp", "pp", "ep"]:
		den.add_item(dn)
	ctrl.add_child(den)
	ctrl.add_child(SheetKit.small_button("Add", func() -> void: _send(CharacterModule.COINS, {"delta": {den.get_item_text(den.selected): amt.value}})))
	ctrl.add_child(SheetKit.small_button("Spend", func() -> void: _send(CharacterModule.COINS, {"delta": {den.get_item_text(den.selected): -amt.value}}), "Pays with change: a gold piece breaks into silver when needed."))
	ctrl.add_child(SheetKit.small_button("To stash", func() -> void: _send(CharacterModule.STASH_PUT, {"coins": {den.get_item_text(den.selected): amt.value}}), "Put these coins in the party stash"))
	col.add_child(ctrl)


func _items() -> void:
	var inv: Array = CharacterData.read(rec, "sheet/inventory", [])
	var col := _section(_content, "Items", "inventory", "%d entries" % inv.size())
	var containers: Array[Dictionary] = []
	for iv: Variant in inv:
		if CharacterOps.is_container(iv as Dictionary):
			containers.append(iv)
	var groups: Array[Array] = [["Equipped", func(x: Variant) -> bool: return bool((x as Dictionary).get("equipped", false)) and String((x as Dictionary).get("container", "")).is_empty()],
		["Carried", func(x: Variant) -> bool: return not bool((x as Dictionary).get("equipped", false)) and String((x as Dictionary).get("container", "")).is_empty()]]
	for g: Array in groups:
		var pred: Callable = g[1]
		var shown: Array = inv.filter(pred)
		if shown.is_empty():
			continue
		col.add_child(SheetKit.caption(String(g[0])))
		for iv: Variant in shown:
			col.add_child(_item_row(iv as Dictionary, containers, 0))
			if CharacterOps.is_container(iv as Dictionary):
				_contents_of(col, inv, String((iv as Dictionary)["uid"]), containers, 1)
	if inv.is_empty():
		col.add_child(SheetKit.label("Nothing yet. Add items below, or take something from the party stash.", &"Caption"))
	# add an item
	var add := SheetKit.hbox()
	var search := LineEdit.new()
	search.placeholder_text = "Find an item (e.g. rope, potion, longsword)"
	search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add.add_child(search)
	var pick := OptionButton.new()
	pick.custom_minimum_size.x = 220
	pick.fit_to_longest_item = false
	add.add_child(pick)
	var qty := _number(1, 1, 999, func(_n: int) -> void: pass, 40)
	add.add_child(qty)
	var buy := CheckBox.new()
	buy.text = "Pay"
	buy.tooltip_text = "Pay the item's price from your coins (with change)."
	add.add_child(buy)
	var fill := func(q: String) -> void:
		pick.clear()
		var n := 0
		for e: Dictionary in RulesAdapter.entries("item"):
			if n >= 60:
				break
			if q.is_empty() or String(e.get("name", "")).to_lower().contains(q.to_lower()):
				pick.add_item(String(e.get("name", e["id"])))
				pick.set_item_metadata(pick.item_count - 1, String(e["id"]))
				n += 1
	fill.call("")
	search.text_changed.connect(func(t: String) -> void: fill.call(t))
	add.add_child(SheetKit.small_button("Add", func() -> void:
		if pick.item_count == 0:
			return
		var item_id := String(pick.get_item_metadata(pick.selected))
		var payload := {"item": item_id, "qty": qty.value}
		if buy.button_pressed:
			var cost: Dictionary = RulesAdapter.entry("item", item_id).get("cost", {})
			if not cost.is_empty():
				payload["price"] = {String(cost.get("unit", "gp")): int(cost.get("amount", 0)) * qty.value}
		_send(CharacterModule.ITEM_ADD, payload)))
	col.add_child(add)


func _contents_of(col: Control, inv: Array, holder: String, containers: Array[Dictionary], depth: int) -> void:
	for iv: Variant in inv:
		if String((iv as Dictionary).get("container", "")) == holder:
			col.add_child(_item_row(iv as Dictionary, containers, depth))
			if CharacterOps.is_container(iv as Dictionary) and depth < 4:
				_contents_of(col, inv, String((iv as Dictionary)["uid"]), containers, depth + 1)


func _item_row(inst: Dictionary, containers: Array[Dictionary], depth: int) -> Control:
	var uid := String(inst.get("uid", ""))
	var e := RulesAdapter.entry("item", String(inst.get("item", "")))
	var row := SheetKit.hbox(UiTokens.SPACE_1)
	if depth > 0:
		var pad := Control.new()
		pad.custom_minimum_size.x = 20 * depth
		row.add_child(pad)
		row.add_child(SheetKit.label("└", &"Caption"))
	var qty := int(inst.get("qty", 1))
	var name_l := SheetKit.label(CharacterOps.item_label(inst) + ((" ×%d" % qty) if qty > 1 and not dm_mode else ""))
	name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_l.tooltip_text = String(e.get("summary", ""))
	name_l.mouse_filter = Control.MOUSE_FILTER_STOP
	name_l.clip_text = true
	name_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(name_l)
	if dm_mode:
		row.add_child(_number(qty, 0, 9999, func(n: int) -> void: _send(CharacterModule.ITEM_UPDATE, {"uid": uid, "changes": {"qty": n}}), 44))
	var w := float(e.get("weight", 0))
	var wl := SheetKit.label("%s lb" % str(snappedf(w * qty, 0.1)) if w > 0 else "", &"Caption")
	wl.custom_minimum_size.x = 64
	wl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(wl)
	var kind := String(e.get("kind", ""))
	if kind in ["weapon", "armor"] or bool(inst.get("equipped", false)) or e.has("attunement"):
		var eq := SheetKit.small_button("Unequip" if bool(inst.get("equipped", false)) else "Equip", func() -> void: _item_flag(uid, "equipped", not bool(inst.get("equipped", false))), "Equipped armor and weapons drive AC and attacks.")
		eq.custom_minimum_size.x = 84
		row.add_child(eq)
	else:
		var eq_slot := Control.new()
		eq_slot.custom_minimum_size.x = 84
		row.add_child(eq_slot)
	# attunement: offered for items that ask for it (homebrew magic items) and for anything already attuned;
	# the DM can attune anything (the SRD lists no magic items)
	if bool(e.get("attunement", false)) or bool(inst.get("attuned", false)) or dm_mode:
		var att := SheetKit.small_button("Attuned" if bool(inst.get("attuned", false)) else "Attune", func() -> void: _item_flag(uid, "attuned", not bool(inst.get("attuned", false))), "Attunement: at most three items.")
		att.custom_minimum_size.x = 76
		if bool(inst.get("attuned", false)):
			att.add_theme_color_override("font_color", UiTokens.PLAYER)
		row.add_child(att)
	var menu := MenuButton.new()
	menu.text = "⋯"
	menu.tooltip_text = "Move, stash or remove"
	var pm := menu.get_popup()
	var actions: Array[Callable] = []
	if not String(inst.get("container", "")).is_empty():
		pm.add_item("Take out of the container")
		actions.append(func() -> void: _send(CharacterModule.ITEM_UPDATE, {"uid": uid, "changes": {"container": ""}}))
	for c: Dictionary in containers:
		if String(c["uid"]) != uid and String(c["uid"]) != String(inst.get("container", "")):
			pm.add_item("Put in %s" % CharacterOps.item_label(c))
			var target := String(c["uid"])
			actions.append(func() -> void: _send(CharacterModule.ITEM_UPDATE, {"uid": uid, "changes": {"container": target}}))
	if (e.get("properties", []) as Array).has("versatile"):
		pm.add_item("Hold in one hand" if bool(inst.get("two_handed", false)) else "Hold in two hands")
		actions.append(func() -> void: _send(CharacterModule.ITEM_UPDATE, {"uid": uid, "changes": {"two_handed": not bool(inst.get("two_handed", false))}}))
	pm.add_item("Put in the party stash")
	actions.append(func() -> void: _send(CharacterModule.STASH_PUT, {"uid": uid}))
	if qty > 1:
		pm.add_item("Remove one")
		actions.append(func() -> void: _send(CharacterModule.ITEM_REMOVE, {"uid": uid, "qty": 1}))
	pm.add_item("Remove" if qty <= 1 else "Remove all")
	actions.append(func() -> void: _send(CharacterModule.ITEM_REMOVE, {"uid": uid}))
	pm.id_pressed.connect(func(i: int) -> void:
		if i >= 0 and i < actions.size():
			actions[i].call())
	row.add_child(menu)
	return row


func _stash() -> void:
	var stash: Dictionary = CharacterData.read(link.state(), "heroes/stash", {})
	var items: Array = stash.get("items", [])
	var col := _section(_content, "Party stash", "", "shared by the whole party · %s" % CharacterData.purse_text(stash.get("currency", {})))
	if items.is_empty():
		col.add_child(SheetKit.label("Empty. Use an item's ⋯ menu to put it here for everyone.", &"Caption"))
	for iv: Variant in items:
		var inst: Dictionary = iv
		var uid := String(inst.get("uid", ""))
		var row := SheetKit.hbox()
		var l := SheetKit.label("%s%s" % [CharacterOps.item_label(inst), (" ×%d" % int(inst.get("qty", 1))) if int(inst.get("qty", 1)) > 1 else ""])
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(l)
		row.add_child(SheetKit.small_button("Take one", func() -> void: _send(CharacterModule.STASH_TAKE, {"uid": uid, "qty": 1})))
		row.add_child(SheetKit.small_button("Take all", func() -> void: _send(CharacterModule.STASH_TAKE, {"uid": uid})))
		col.add_child(row)
	var crow := SheetKit.hbox()
	var amt := _number(1, 1, 99999, func(_n: int) -> void: pass, 64)
	crow.add_child(SheetKit.label("Take coins", &"Muted"))
	crow.add_child(amt)
	var den := OptionButton.new()
	for dn: String in ["gp", "sp", "cp", "pp", "ep"]:
		den.add_item(dn)
	crow.add_child(den)
	crow.add_child(SheetKit.small_button("Take", func() -> void: _send(CharacterModule.STASH_TAKE, {"coins": {den.get_item_text(den.selected): amt.value}})))
	col.add_child(crow)


# ------------------------------------------------------------------------------------------------ Features

func _tab_features() -> void:
	var cols := _columns(2)
	var sheet := _sheet()
	var have: PackedStringArray = d.get("features", PackedStringArray())
	var ccol := _section(cols[0], "Class features", "class")
	for cv: Variant in sheet.get("classes", []):
		var cd: Dictionary = cv
		var lvl := int(cd.get("level", 1))
		var sources: Array = [RulesAdapter.entry("class", String(cd.get("id", "")))]
		if cd.has("subclass"):
			sources.append(RulesAdapter.entry("subclass", String(cd["subclass"])))
		for src: Variant in sources:
			var sd: Dictionary = src
			if sd.is_empty():
				continue
			ccol.add_child(SheetKit.caption("%s" % sd.get("name", "")))
			var seen := {}
			for fv: Variant in sd.get("features", []):
				var f: Dictionary = fv
				if int(f.get("level", 99)) > lvl or seen.has(f.get("id")):
					continue
				seen[f.get("id")] = true
				ccol.add_child(_feature(String(f.get("name", "")), String(f.get("summary", "")), "level %d" % int(f.get("level", 1))))
	if (sheet.get("classes", []) as Array).is_empty():
		ccol.add_child(SheetKit.label("Choose a class to see its features.", &"Caption"))
	var rcol := _section(cols[1], "Race traits", "identity")
	var race := RulesAdapter.entry("race", String(sheet.get("species", "")))
	var sub := RulesAdapter.entry("subrace", String(sheet.get("subspecies", "")))
	for src: Dictionary in [race, sub]:
		for tv: Variant in src.get("traits", []):
			var t: Dictionary = tv
			rcol.add_child(_feature(String(t.get("name", "")), String(t.get("summary", "")), String(src.get("name", ""))))
	if race.is_empty():
		rcol.add_child(SheetKit.label(String(CharacterData.read(rec, "meta/hints/species", "Choose a race to see its traits.")), &"Caption", true))
	var bcol := _section(cols[1], "Background", "identity")
	var bg := RulesAdapter.entry("background", String(sheet.get("background", "")))
	if bg.is_empty():
		bcol.add_child(SheetKit.label("No background yet.", &"Caption"))
	else:
		var bf: Dictionary = bg.get("feature", {})
		bcol.add_child(_feature(String(bf.get("name", bg.get("name", ""))), String(bf.get("summary", "")), String(bg.get("name", ""))))
	for fv: Variant in sheet.get("feats", []):
		var fe := RulesAdapter.entry("feat", String(fv))
		bcol.add_child(_feature(String(fe.get("name", fv)), String(fe.get("summary", "")), "feat"))
	var pcol := _section(cols[1], "Proficiencies and languages", "proficiencies")
	var profs: Dictionary = sheet.get("proficiencies", {})
	var first: Dictionary = {}
	if not (sheet.get("classes", []) as Array).is_empty():
		first = (sheet["classes"] as Array)[0]
	var cls := RulesAdapter.entry("class", String(first.get("id", "")))
	var lines := [
		["Armor", (cls.get("armor_proficiencies", []) as Array) + (profs.get("armor", []) as Array)],
		["Weapons", (cls.get("weapon_proficiencies", []) as Array) + (profs.get("weapons", []) as Array)],
		["Tools", (cls.get("tool_proficiencies", []) as Array) + (profs.get("tools", []) as Array)],
		["Languages", (race.get("languages", []) as Array) + (profs.get("languages", []) as Array)],
	]
	for ln: Variant in lines:
		var pair: Array = ln
		var vals: Array = pair[1]
		var uniq: Array[String] = []
		for v: Variant in vals:
			var s := String(v).replace("_", " ")
			if not uniq.has(s):
				uniq.append(s)
		var row := SheetKit.hbox()
		var k := SheetKit.label(String(pair[0]), &"Muted")
		k.custom_minimum_size.x = 90
		row.add_child(k)
		var v2 := SheetKit.label(", ".join(uniq) if not uniq.is_empty() else "—", &"", true)
		v2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(v2)
		pcol.add_child(row)
	if have.is_empty():
		pass


func _feature(title: String, summary: String, tag: String) -> Control:
	var box := SheetKit.vbox(0)
	var head := SheetKit.hbox()
	var t := SheetKit.label(title)
	t.add_theme_color_override("font_color", UiTokens.TEXT)
	head.add_child(t)
	head.add_child(SheetKit.spacer())
	head.add_child(SheetKit.label(tag, &"Caption"))
	box.add_child(head)
	var s := SheetKit.label(summary, &"Muted", true)
	s.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	box.add_child(s)
	return box


# ------------------------------------------------------------------------------------------------ Bio and Notes

func _tab_bio() -> void:
	var cols := _columns(2)
	var dcol := _section(cols[0], "Details", "bio")
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	dcol.add_child(grid)
	var name_edit := LineEdit.new()
	name_edit.text = String(CharacterData.read(rec, "sheet/name", ""))
	name_edit.max_length = 60
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_edit.focus_exited.connect(func() -> void:
		if name_edit.text.strip_edges() != String(CharacterData.read(rec, "sheet/name", "")) and not name_edit.text.strip_edges().is_empty():
			_edit({"sheet/name": name_edit.text.strip_edges()}, "rename"))
	grid.add_child(SheetKit.label("Name", &"Muted"))
	grid.add_child(name_edit)
	for fv: Variant in SheetKit.layout().get("detail_fields", []):
		var f: Dictionary = fv
		var path := String(f["path"])
		var le := LineEdit.new()
		le.text = String(CharacterData.read(rec, path, ""))
		le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		le.max_length = 120
		le.focus_exited.connect(func() -> void:
			if le.text != String(CharacterData.read(rec, path, "")):
				_edit({path: le.text}, "details"))
		grid.add_child(SheetKit.label(String(f["label"]), &"Muted"))
		grid.add_child(le)
	var i := 0
	for fv: Variant in SheetKit.layout().get("bio_fields", []):
		var f: Dictionary = fv
		var parent := cols[0] if i < 3 else cols[1]
		i += 1
		var col := _section(parent, String(f["label"]), "bio")
		col.add_child(_text_editor(String(f["path"]), int(f.get("lines", 3))))


func _text_editor(path: String, lines: int, on_save: Callable = Callable()) -> TextEdit:
	var te := TextEdit.new()
	te.text = String(CharacterData.read(rec, path, "") if not path.begins_with("heroes/") else CharacterData.read(link.state(), path, ""))
	te.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	te.custom_minimum_size.y = 28 + lines * 22
	te.placeholder_text = "Write here. It saves when you click away."
	te.focus_exited.connect(func() -> void:
		var old := String(CharacterData.read(rec, path, "") if not path.begins_with("heroes/") else CharacterData.read(link.state(), path, ""))
		if te.text == old:
			return
		if on_save.is_valid():
			on_save.call(te.text)
		else:
			_edit({path: te.text}, "bio"))
	return te


func _tab_notes() -> void:
	var cols := _columns(2)
	var mine := link.is_dm() or String(CharacterData.read(rec, "meta/owner", "")) == link.actor
	if mine and not (link.is_dm() and not bool(CharacterData.read(rec, "meta/notes/share_with_dm", false)) and not String(CharacterData.read(rec, "meta/owner", "")).is_empty()):
		var pcol := _section(cols[0], "Private notes", "notes", "only you" + (" and the DM" if bool(CharacterData.read(rec, "meta/notes/share_with_dm", false)) else ""))
		pcol.add_child(_text_editor("meta/notes/private", 8))
		var share := CheckBox.new()
		share.text = "Let the DM read these"
		share.button_pressed = bool(CharacterData.read(rec, "meta/notes/share_with_dm", false))
		share.toggled.connect(func(on: bool) -> void: _edit({"meta/notes/share_with_dm": on}, "note sharing"))
		pcol.add_child(share)
	elif link.is_dm():
		var pcol2 := _section(cols[0], "Private notes")
		pcol2.add_child(SheetKit.label("The player keeps these private. They can choose to share them with you.", &"Caption", true))
	if link.is_dm():
		var dcol := _section(cols[0], "DM notes on this character", "", "never sent to players")
		dcol.add_child(_text_editor("meta/dm_notes", 5))
	var party := _section(cols[1], "Party notes", "", "everyone at the table can read and edit")
	party.add_child(_text_editor("heroes/party_notes", 8, func(t: String) -> void: link.send(CharacterModule.PARTY_NOTES, {"text": t})))
	var hist := _section(_content, "History", "", "every change, who made it, before → after")
	var head := SheetKit.hbox()
	head.add_child(SheetKit.label("Undo takes back the latest action (the DM can undo anyone's).", &"Caption"))
	head.add_child(SheetKit.spacer())
	head.add_child(SheetKit.small_button("Undo last", link.undo))
	hist.add_child(head)
	var audit: Array = CharacterData.read(rec, "meta/audit", [])
	var shown := 0
	for i in range(audit.size() - 1, -1, -1):
		if shown >= 40:
			break
		shown += 1
		var a: Dictionary = audit[i]
		var row := SheetKit.hbox()
		var who := SheetKit.label("#%d %s" % [int(a.get("seq", 0)), String(a.get("actor", ""))], &"Caption")
		who.custom_minimum_size.x = 110
		row.add_child(who)
		var what := SheetKit.label(String(a.get("what", "")), &"", true)
		what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var tips: Array[String] = []
		for cv: Variant in a.get("changes", []):
			var c: Dictionary = cv
			tips.append("%s: %s" % [c.get("p", ""), ("%+d" % int(c["add"])) if c.has("add") else "%s → %s" % [str(c.get("from")), str(c.get("to"))]])
		what.tooltip_text = "\n".join(tips)
		what.mouse_filter = Control.MOUSE_FILTER_STOP
		row.add_child(what)
		hist.add_child(row)


# ------------------------------------------------------------------------------------------------ small actions

func _set_override(key: String, n: int, reason: String) -> void:
	_edit({"sheet/overrides/" + key: {"value": n, "reason": "DM override", "by": link.actor}}, reason)


func _set_class_level(idx: int, n: int) -> void:
	var classes: Array = (_sheet().get("classes", []) as Array).duplicate(true)
	if idx < classes.size():
		(classes[idx] as Dictionary)["level"] = n
		_edit({"sheet/classes": classes}, "set class level")


func _first_die(r: Dictionary) -> int:
	var kept: Array = r.get("kept", [])
	return int(kept[0]) if not kept.is_empty() else int(r.get("total", 0))


func _roll_death_save() -> void:
	var r := link.roll({"kind": "death_save", "label": "%s: death save" % _name(), "formula": "1d20", "mode": "normal", "character": id, "stat": "death_save"}, true)
	if r.has("total"):
		_send(CharacterModule.DEATH_SAVE, {"roll": _first_die(r)})


func _spend_hit_die(die: int, con: int) -> void:
	var r := link.roll({"kind": "hit_die", "label": "Hit die (d%d %+d Con)" % [die, con], "formula": "1d%d" % die, "mode": "normal", "character": id, "stat": "hit_die"}, true)
	if r.has("total"):
		_send(CharacterModule.HIT_DIE, {"die": die, "roll": _first_die(r)})


func _use_slot(level: int, pact: bool, filled: bool) -> void:
	var p := {"level": level, "n": 1 if filled else -1}
	if pact:
		p["pact"] = true
	_send(CharacterModule.SLOT_USE, p)


func _use_resource(key: String, n: int) -> void:
	_send(CharacterModule.RESOURCE_USE, {"key": key, "n": n})


func _standard_action(act_name: String, summary: String) -> void:
	if link.declarer.is_valid():
		var was := link.mode
		link.mode = "declare"
		link.act({"kind": "custom", "label": act_name, "character": id, "formula": ""}, "%s: %s" % [_name(), act_name])
		link.mode = was
	else:
		Bus.toast("%s: %s" % [act_name, summary], Bus.INFO)


func _forget_spell(sid: String) -> void:
	var sc: Dictionary = CharacterData.read(rec, "sheet/spellcasting", {})
	if (sc.get("prepared", []) as Array).has(sid):
		_send(CharacterModule.SPELL_SET, {"spell": sid, "list": "prepared", "on": false})
	if (sc.get("known", []) as Array).has(sid):
		_send(CharacterModule.SPELL_SET, {"spell": sid, "list": "known", "on": false})


func _pick_spell(pick: OptionButton, list: String) -> void:
	if pick.selected > 0:
		_send(CharacterModule.SPELL_SET, {"spell": String(pick.get_item_metadata(pick.selected)), "list": list, "on": true})


func _item_flag(uid: String, flag: String, on: bool) -> void:
	_send(CharacterModule.ITEM_UPDATE, {"uid": uid, "changes": {flag: on}})
