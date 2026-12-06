class_name CharacterHud
extends PanelContainer
## The compact, always-visible in-play HUD (Phase 5.2): portrait, HP with quick damage and heal, AC, temp HP,
## conditions, concentration, slots and limited uses at a glance, and a row of one-click rolls (initiative,
## Perception, Dex save, first attack). "Sheet" opens the full sheet; "My stats" opens the side panel.
## Sits in a corner of the table view; ~360 px wide.

signal sheet_requested(character_id: String)
signal stats_requested(character_id: String)

var link: SheetLink
var id := ""
var _body: VBoxContainer
var _amount: NumberField
var _dirty := false


func setup(l: SheetLink, character_id: String) -> void:
	link = l
	id = character_id
	if not link.changed.is_connected(_on_changed):
		link.changed.connect(_on_changed)
	if is_inside_tree():
		refresh()


func _ready() -> void:
	theme_type_variation = &"HudTray"
	add_theme_stylebox_override("panel", ThemeFactory.box(Color(UiTokens.SURFACE, 0.97), UiTokens.BORDER_STRONG, UiTokens.RADIUS_M, 1, UiTokens.SPACE_3, UiTokens.SPACE_3))
	custom_minimum_size.x = 380
	_body = SheetKit.vbox(UiTokens.SPACE_2)
	add_child(_body)
	if link != null:
		refresh()


func _exit_tree() -> void:
	if link != null and link.changed.is_connected(_on_changed):
		link.changed.disconnect(_on_changed)


func _on_changed(path: String) -> void:
	if StateStore.touches(path, "heroes/characters/" + id) and not _dirty:
		_dirty = true
		refresh.call_deferred()


func refresh() -> void:
	_dirty = false
	if _body == null:
		return
	var focus := get_viewport().gui_get_focus_owner()
	var keep_amount := _amount.value if _amount != null and is_instance_valid(_amount) else 5
	for c in _body.get_children():
		c.queue_free()
	var rec := link.record(id)
	if rec.is_empty():
		_body.add_child(SheetKit.label("No character.", &"Muted"))
		return
	var d := RulesAdapter.derive(rec["sheet"])
	var mx := CharacterOps.hp_max(d)
	var cur := CharacterOps.hp_current(rec, d)
	var temp := CharacterOps.hp_temp(rec)
	# top: portrait, name, AC
	var top := SheetKit.hbox(UiTokens.SPACE_2)
	var portrait := SheetKit.portrait(rec, 52)
	top.add_child(portrait)
	var who := SheetKit.vbox(0)
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var nm := SheetKit.label(CharacterOps.name_of(rec), &"H3")
	nm.clip_text = true
	nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	who.add_child(nm)
	var hp_row := SheetKit.hbox(UiTokens.SPACE_1)
	var hl := SheetKit.label("%d / %d" % [cur, mx])
	hl.add_theme_color_override("font_color", SheetKit.hp_color(cur, mx))
	hl.add_theme_font_override("font", UiTokens.heading_font())
	hl.add_theme_font_size_override("font_size", UiTokens.SIZE_LARGE)
	hp_row.add_child(hl)
	if temp > 0:
		hp_row.add_child(SheetKit.chip("+%d temp" % temp, UiTokens.INFO))
	who.add_child(hp_row)
	who.add_child(SheetKit.bar(float(cur) / maxf(1, mx), SheetKit.hp_color(cur, mx), 6))
	top.add_child(who)
	var ac := StatButton.new(SheetKit.breakdown_of(d.get("ac")), {}, "AC", true, false)
	ac.custom_minimum_size = Vector2(58, 58)
	top.add_child(ac)
	_body.add_child(top)
	# quick HP
	var qrow := SheetKit.hbox(UiTokens.SPACE_1)
	_amount = NumberField.new(keep_amount, 1, 999)
	_amount.field.custom_minimum_size.x = 48
	qrow.add_child(_amount)
	var dmg := SheetKit.small_button("Damage", func() -> void: link.send(CharacterModule.HP_DAMAGE, {"id": id, "amount": _amount.value}))
	dmg.theme_type_variation = &"DangerButton"
	qrow.add_child(dmg)
	qrow.add_child(SheetKit.small_button("Heal", func() -> void: link.send(CharacterModule.HP_HEAL, {"id": id, "amount": _amount.value})))
	qrow.add_child(SheetKit.small_button("Temp", func() -> void: link.send(CharacterModule.HP_TEMP, {"id": id, "amount": _amount.value})))
	_body.add_child(qrow)
	# conditions and concentration
	var chips := HFlowContainer.new()
	chips.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	chips.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	var conc: Variant = CharacterData.read(rec, "sheet/spellcasting/concentrating_on")
	if conc != null and not String(conc).is_empty():
		chips.add_child(SheetKit.chip("◉ %s" % RulesAdapter.name_of("spell", String(conc)), UiTokens.INFO, "Concentrating. Damage means a Con save (DC 10 or half the damage)."))
	for cv: Variant in CharacterData.read(rec, "sheet/conditions", []):
		var c: Dictionary = cv
		chips.add_child(SheetKit.chip(String(c.get("id", "")).capitalize() + ((" %d" % int(c["level"])) if c.has("level") else ""), UiTokens.WARNING))
	if bool(CharacterData.read(rec, "sheet/inspiration", false)):
		chips.add_child(SheetKit.chip("★ Inspired", UiTokens.GOLD_BRIGHT))
	if link.pilot_of(rec) == "dm":
		chips.add_child(SheetKit.chip("Piloted by the DM", UiTokens.ACCENT, "Their player is away: the DM plays this hero until they're back."))
	if cur <= 0 and CharacterData.total_level(rec["sheet"]) > 0:
		var ds: Dictionary = CharacterData.read(rec, "sheet/death_saves", {})
		chips.add_child(SheetKit.chip("Death saves ✓%d ✗%d" % [int(ds.get("successes", 0)), int(ds.get("failures", 0))], UiTokens.DANGER))
	if chips.get_child_count() > 0:
		_body.add_child(chips)
	# slots
	var slots: Array = d.get("spell_slots", [])
	var used: Array = CharacterData.read(rec, "sheet/spellcasting/slots_used", [])
	var srow := SheetKit.hbox(UiTokens.SPACE_2)
	for i in range(slots.size()):
		if int(slots[i]) <= 0:
			continue
		var box := SheetKit.hbox(2)
		box.add_child(SheetKit.label(str(i + 1), &"Caption"))
		box.add_child(SheetKit.pips(int(slots[i]), int(slots[i]) - (int(used[i]) if i < used.size() else 0), UiTokens.INFO))
		srow.add_child(box)
	var pact: Dictionary = d.get("pact_slots", {})
	if int(pact.get("slots", 0)) > 0:
		var pu := int(CharacterData.read(rec, "sheet/spellcasting/pact_slots_used", 0))
		srow.add_child(SheetKit.pips(int(pact["slots"]), int(pact["slots"]) - pu, UiTokens.PLAYER))
	if srow.get_child_count() > 0:
		_body.add_child(srow)
	# quick rolls
	var rolls := SheetKit.hbox(UiTokens.SPACE_1)
	var ini := StatButton.new(SheetKit.breakdown_of(d.get("initiative")), RollHook.from_breakdown("initiative", SheetKit.breakdown_of(d.get("initiative")), id, "initiative"), "", false)
	rolls.add_child(_labelled("Init", ini))
	var per := SheetKit.breakdown_of((d.get("skills", {}) as Dictionary).get("perception"))
	rolls.add_child(_labelled("Percep", StatButton.new(per, RollHook.from_breakdown("check", per, id, "skill.perception"), "", false)))
	var dex := SheetKit.breakdown_of((d.get("saves", {}) as Dictionary).get("dex"))
	rolls.add_child(_labelled("Dex save", StatButton.new(dex, RollHook.from_breakdown("save", dex, id, "save.dex"), "", false)))
	var attacks: Array = d.get("attacks", [])
	if not attacks.is_empty():
		var a: Dictionary = attacks[0]
		var ab := SheetKit.breakdown_of(a.get("attack"))
		rolls.add_child(_labelled(String(a.get("name", "Attack")).left(10), StatButton.new(ab, RollHook.from_breakdown("attack", ab, id, "attack"), "", false)))
	for c in rolls.get_children():
		for sb in c.get_children():
			if sb is StatButton:
				(sb as StatButton).roll_requested.connect(func(req: Dictionary) -> void: link.act(req))
	_body.add_child(rolls)
	var nav := SheetKit.hbox(UiTokens.SPACE_1)
	nav.add_child(SheetKit.small_button("My stats", func() -> void: stats_requested.emit(id), "Abilities, skills and inventory in a side panel"))
	nav.add_child(SheetKit.small_button("Sheet", func() -> void: sheet_requested.emit(id), "The full sheet"))
	nav.add_child(SheetKit.spacer())
	nav.add_child(SheetKit.small_button("Undo", link.undo, "Take back your latest change"))
	_body.add_child(nav)
	if focus != null and is_instance_valid(focus) and is_ancestor_of(focus):
		_amount.field.grab_focus.call_deferred()


func _labelled(text: String, b: Control) -> Control:
	var v := SheetKit.vbox(0)
	var l := SheetKit.label(text, &"Caption")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(l)
	v.add_child(b)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return v
