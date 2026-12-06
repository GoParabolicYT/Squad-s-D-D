class_name SheetPartyCard
extends PanelContainer
## One hero on the party screen, at a glance: portrait, name, class and level, HP bar, AC, passive
## Perception, speed and initiative, conditions and exhaustion, the XP bar, and a "Level up!" ribbon when the
## hero may level. The DM ticks cards to award XP; anyone opens the sheet. Updates in place (bars ease,
## changed numbers pulse), so it stays live while the table plays.

signal open_requested(character_id: String)
signal selected_changed(character_id: String, on: bool)
signal claim_requested(character_id: String)

var id := ""
var ready_to_level := false
var select: CheckBox
var open_button: Button
var claim_button: Button
var _crest: SheetCrest
var _name: Label
var _cls: Label
var _who: Label
var _hp_text: Label
var _hp_bar: SheetHpBar
var _stats: Dictionary = {}
var _chips: HFlowContainer
var _xp: XpBar
var _last: Dictionary = {}
var _mine := false
var _breath: Tween
var _ribbon_font: Font


func _init(character_id: String = "") -> void:
	id = character_id
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ribbon_font = UiTokens.banner_font()
	SheetFx.hover_card(self, SheetStyle.card(UiTokens.SPACE_4), SheetStyle.card_hover(UiTokens.SPACE_4))
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	add_child(col)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", UiTokens.SPACE_3)
	col.add_child(top)
	_crest = SheetCrest.new(64)
	top.add_child(_crest)
	var who := VBoxContainer.new()
	who.add_theme_constant_override("separation", 0)
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name = SheetStyle.number_label("", UiTokens.SIZE_H3)
	_name.clip_text = true
	_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	who.add_child(_name)
	_cls = SheetStyle.label("", UiTokens.SIZE_SMALL, SheetStyle.muted())
	_cls.clip_text = true
	_cls.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	who.add_child(_cls)
	_who = SheetStyle.label("", UiTokens.SIZE_CAPTION, SheetStyle.faint())
	_who.clip_text = true
	_who.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	who.add_child(_who)
	top.add_child(who)
	# HP
	var hp := HBoxContainer.new()
	hp.add_theme_constant_override("separation", UiTokens.SPACE_2)
	var hpc := SheetStyle.banner("HP", 11)
	hp.add_child(hpc)
	_hp_bar = SheetHpBar.new(10.0)
	_hp_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hp_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hp.add_child(_hp_bar)
	_hp_text = SheetStyle.number_label("", UiTokens.SIZE_SMALL)
	_hp_text.custom_minimum_size.x = 76
	_hp_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hp.add_child(_hp_text)
	col.add_child(hp)
	# stats
	var stats := HBoxContainer.new()
	stats.add_theme_constant_override("separation", UiTokens.SPACE_1)
	for spec: Array in [["ac", "AC", "shield"], ["passive", "Passive", "medallion"], ["speed", "Speed", "medallion"], ["initiative", "Init", "medallion"]]:
		var sb := StatButton.new(Breakdown.new(""), {}, String(spec[1]), true, String(spec[0]) == "initiative")
		sb.frame = String(spec[2])
		sb.custom_minimum_size = Vector2(0, 50)
		sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sb.value_label().add_theme_font_size_override("font_size", 22)
		sb.focus_mode = Control.FOCUS_NONE
		stats.add_child(sb)
		_stats[String(spec[0])] = sb
	(_stats["passive"] as StatButton).tooltip_text = "Passive Perception"
	col.add_child(stats)
	_xp = XpBar.new(true)
	_xp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(_xp)
	# conditions on the left, Select and Open sheet on the right
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", UiTokens.SPACE_2)
	_chips = HFlowContainer.new()
	_chips.add_theme_constant_override("h_separation", 4)
	_chips.add_theme_constant_override("v_separation", 4)
	_chips.custom_minimum_size.y = 22
	_chips.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_chips.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	foot.add_child(_chips)
	select = CheckBox.new()
	select.text = ""
	select.tooltip_text = "Select for an XP award, a milestone level or a rest"
	select.visible = false
	select.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	select.add_theme_color_override("font_color", SheetStyle.muted())
	select.toggled.connect(func(on: bool) -> void: selected_changed.emit(id, on))
	select.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	foot.add_child(select)
	claim_button = Button.new()
	claim_button.text = "Play this character"
	claim_button.theme_type_variation = &"PrimaryButton"
	claim_button.visible = false
	claim_button.pressed.connect(func() -> void: claim_requested.emit(id))
	foot.add_child(claim_button)
	open_button = Button.new()
	open_button.text = "Open sheet"
	open_button.custom_minimum_size.y = 30
	open_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	open_button.pressed.connect(func() -> void: open_requested.emit(id))
	SheetStyle.quiet_button(open_button)
	foot.add_child(open_button)
	col.add_child(foot)
	gui_input.connect(_on_input)


func _on_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.double_click and mb.button_index == MOUSE_BUTTON_LEFT:
		open_requested.emit(id)


## Shows a hero. `viewer_is_dm` shows the select box and who plays them; `mine` marks your own hero.
func show_record(rec: Dictionary, link: SheetLink) -> void:
	var d := RulesAdapter.derive(rec["sheet"])
	var sheet: Dictionary = rec["sheet"]
	var dm := link.is_dm()
	var owner := String(CharacterData.read(rec, "meta/owner", ""))
	_mine = not owner.is_empty() and owner == link.actor
	_crest.set_record(rec)
	_name.text = CharacterOps.name_of(rec)
	var lvl := CharacterData.total_level(sheet)
	_cls.text = ("Level %d " % lvl if lvl > 0 else "") + SheetCore.class_line(sheet)
	var who_bits: Array[String] = []
	var sp := SheetCore.species_line(sheet)
	if not sp.is_empty():
		who_bits.append(sp)
	if not owner.is_empty():
		who_bits.append("you" if _mine else "played by %s" % owner)
	elif link.pilot_of(rec) == "dm":
		who_bits.append("piloted by the DM")
	else:
		who_bits.append("free to play")
	_who.text = " · ".join(who_bits)
	var mx := CharacterOps.hp_max(d)
	var cur := CharacterOps.hp_current(rec, d)
	var temp := CharacterOps.hp_temp(rec)
	_hp_bar.set_hp(cur, mx, temp)
	_hp_text.text = "%d / %d%s" % [cur, mx, (" +%d" % temp) if temp > 0 else ""]
	_hp_text.add_theme_color_override("font_color", SheetStyle.hp_color(float(cur) / maxf(1.0, mx)).lightened(0.2))
	_hp_bar.tooltip_text = "%s: %d of %d hit points%s." % [CharacterOps.name_of(rec), cur, mx, (" and %d temporary" % temp) if temp > 0 else ""]
	_pulse_if("hp", "%d/%d/%d" % [cur, mx, temp], _hp_text)
	var pp := SheetKit.breakdown_of((d.get("passive", {}) as Dictionary).get("perception"))
	var vals := {"ac": SheetKit.breakdown_of(d.get("ac")), "passive": pp, "speed": SheetKit.breakdown_of(d.get("speed")), "initiative": SheetKit.breakdown_of(d.get("initiative"))}
	for k: String in vals:
		var sb: StatButton = _stats[k]
		sb.set_breakdown(vals[k] as Breakdown)
		_pulse_if("stat:" + k, sb.value_label().text, sb.value_label())
	# conditions and exhaustion
	for c in _chips.get_children():
		_chips.remove_child(c)
		c.queue_free()
	var exh := SheetCore.exhaustion(rec)
	for cv: Variant in CharacterData.read(rec, "sheet/conditions", []):
		var cid := String((cv as Dictionary).get("id", ""))
		if cid == "exhaustion":
			continue
		var e := RulesAdapter.entry("condition", cid)
		_chips.add_child(_chip(cid.capitalize(), SheetStyle.condition_color(cid), String(e.get("summary", ""))))
	if exh > 0:
		var lines: Array[String] = []
		for e2: Dictionary in SheetCore.exhaustion_levels():
			if int(e2["level"]) <= exh:
				lines.append("%d: %s" % [int(e2["level"]), e2["text"]])
		_chips.add_child(_chip("Exhaustion %d" % exh, SheetStyle.p()["danger"] if exh >= 4 else SheetStyle.p()["warning"], "\n".join(lines)))
	var conc: Variant = CharacterData.read(rec, "sheet/spellcasting/concentrating_on")
	if conc != null and not String(conc).is_empty():
		_chips.add_child(_chip("◉ %s" % RulesAdapter.name_of("spell", String(conc)), SheetStyle.p()["info"], "Concentrating"))
	if bool(CharacterData.read(rec, "sheet/inspiration", false)):
		_chips.add_child(_chip("★ Inspired", SheetStyle.gold_bright(), "Has Inspiration"))
	if cur <= 0 and lvl > 0:
		var ds: Dictionary = CharacterData.read(rec, "sheet/death_saves", {})
		_chips.add_child(_chip("Dying · ✓%d ✗%d" % [int(ds.get("successes", 0)), int(ds.get("failures", 0))], SheetStyle.p()["danger"], "At 0 hit points: death saves."))
	if _chips.get_child_count() == 0:
		_chips.add_child(SheetStyle.label("No conditions", UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	_pulse_if("cond", str(_chips.get_child_count()) + str(exh), _chips)
	# XP
	var prog := SheetCore.progress(link, rec)
	_xp.set_track(prog)
	ready_to_level = bool(prog["ready"])
	if ready_to_level and (_breath == null or not _breath.is_valid()):
		_breath = SheetFx.breathe(_crest)
	elif not ready_to_level and _breath != null and _breath.is_valid():
		_breath.kill()
		_crest.self_modulate = Color.WHITE
	# footer
	select.visible = dm
	claim_button.visible = not dm and owner.is_empty() and Store.is_open()
	open_button.text = "Open sheet"
	open_button.tooltip_text = "The full sheet%s." % ("" if dm or _mine else " (read only: another player's hero)")
	queue_redraw()


func _pulse_if(key: String, value: String, node: CanvasItem) -> void:
	if _last.has(key) and String(_last[key]) != value:
		SheetFx.pulse(node)
	_last[key] = value


func _chip(text_value: String, color: Color, tip: String) -> Control:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", SheetStyle.chip_box(color))
	p.add_child(SheetStyle.label(text_value, UiTokens.SIZE_CAPTION, color.lightened(0.2)))
	p.tooltip_text = tip
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	return p


func _draw() -> void:
	for at: Vector2 in [Vector2(6, 6), Vector2(size.x - 6, 6), Vector2(6, size.y - 6), Vector2(size.x - 6, size.y - 6)]:
		SheetStyle.rivet(self, at, 2.0)
	if _mine:
		draw_rect(Rect2(Vector2(0, 10), Vector2(3, size.y - 20)), Color(SheetStyle.p()["player"], 0.8))
	if ready_to_level:
		# A gold ribbon across the top-right corner: "LEVEL UP!"
		var w := 100.0
		var band := 19.0
		var pts := PackedVector2Array([Vector2(size.x - w, 0), Vector2(size.x - w + band * 1.4, 0), Vector2(size.x, w - band * 1.4), Vector2(size.x, w)])
		var shadow := pts.duplicate()
		for i in range(shadow.size()):
			shadow[i] += Vector2(0, 2)
		draw_colored_polygon(shadow, Color(0, 0, 0, 0.35))
		draw_colored_polygon(pts, SheetStyle.XP_READY if not SheetStyle.high_contrast() else Color.WHITE)
		draw_line(pts[0] + Vector2(3, 0), pts[3] + Vector2(0, -3), Color(0.55, 0.38, 0.12, 0.6), 1.0, true)
		var mid := (pts[0] + pts[1] + pts[2] + pts[3]) * 0.25
		draw_set_transform(mid, PI / 4.0, Vector2.ONE)
		var txt := "LEVEL UP!"
		var fs := 11
		var tw := _ribbon_font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(_ribbon_font, Vector2(-tw * 0.5, fs * 0.35), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color("2a1d0c"))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
