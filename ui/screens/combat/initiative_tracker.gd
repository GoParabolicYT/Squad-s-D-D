class_name InitiativeTracker
extends VBoxContainer
## The initiative order (Phase 8): one row per combatant, whose turn it is, HP (or how hurt they look, for
## players), conditions, delaying and readied. A row's name picks it for the panel; its box makes it a target.
## The DM moves rows with ▲ ▼ and edits the initiative number in the panel.

signal selected(id: String)
signal targets_changed(ids: Array)
signal next_pressed
signal add_pressed

var link: CombatLink
var selected_id := ""
var targets: Array = []

var round_label: Label
var list: VBoxContainer
var next_button: Button
var delay_button: Button
var add_button: Button
var _hp_seen := {}  # combatant id -> the HP fraction this viewer last saw (the bars animate from it)


func _init(combat_link: CombatLink) -> void:
	link = combat_link
	add_theme_constant_override("separation", UiTokens.SPACE_2)
	var head := CombatUi.row()
	add_child(head)
	round_label = CombatUi.label("Round 1", &"H3")
	round_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(round_label)
	if link.is_dm():
		add_button = CombatUi.button("+ Add", &"FlatButton", func() -> void: add_pressed.emit(), "Bring more creatures or party members into the fight.")
		head.add_child(add_button)
	list = CombatUi.column(UiTokens.SPACE_1)
	add_child(CombatUi.scroll(list))
	var foot := CombatUi.row()
	add_child(foot)
	delay_button = CombatUi.button("Delay", &"", _delay, "Whoever's turn it is waits, and steps back in later (\"Go now\" on their row).")
	foot.add_child(delay_button)
	next_button = CombatUi.button("Next turn  ▶", &"PrimaryButton", func() -> void: next_pressed.emit(), "Ends this turn: end-of-turn saves and timers, then the next creature's start-of-turn rolls.")
	next_button.name = "NextTurn"
	next_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(next_button)


func refresh() -> void:
	var state := link.state()
	var root := CombatState.root(state)
	round_label.text = "Round %d" % CombatState.round_number(state)
	var cur := CombatState.current_id(state)
	var mine := link.my_turn_id()
	next_button.disabled = not link.is_dm() and mine.is_empty()
	next_button.text = "Next turn  ▶" if link.is_dm() else "End my turn  ▶"
	delay_button.disabled = not link.is_dm() and mine.is_empty()
	CombatUi.clear(list)
	var known := {}
	for c: Dictionary in CombatState.in_order(state):
		known[String(c["id"])] = true
		list.add_child(_row(state, c, String(c["id"]) == cur))
	var kept: Array = []
	for t: Variant in targets:
		if known.has(String(t)):
			kept.append(t)
	if kept.size() != targets.size():
		targets = kept
		targets_changed.emit(targets)
	if not root.is_empty() and (CombatState.in_order(state)).is_empty():
		list.add_child(CombatUi.label("Nobody in the fight yet.", &"Muted"))


func _row(state: Dictionary, c: Dictionary, is_current: bool) -> Control:
	var id := String(c["id"])
	var panel := PanelContainer.new()
	panel.name = "Row_" + id
	var box := StyleBoxFlat.new()
	box.bg_color = UiTokens.SURFACE_RAISED if is_current else UiTokens.SURFACE_SUNKEN
	box.border_color = UiTokens.ACCENT if is_current else (UiTokens.BORDER_STRONG if id == selected_id else UiTokens.BORDER)
	box.set_border_width_all(2 if (is_current or id == selected_id) else 1)
	box.set_corner_radius_all(UiTokens.RADIUS_M)
	box.content_margin_left = UiTokens.SPACE_2
	box.content_margin_right = UiTokens.SPACE_2
	box.content_margin_top = 2
	box.content_margin_bottom = 2
	panel.add_theme_stylebox_override("panel", box)
	var r := CombatUi.row(UiTokens.SPACE_2)
	panel.add_child(r)
	var target := CheckBox.new()
	target.tooltip_text = "Target %s (for an attack, a save or the damage box)" % c.get("name", "")
	target.button_pressed = targets.has(id)
	target.toggled.connect(func(on: bool) -> void: _toggle_target(id, on))
	r.add_child(target)
	var init := CombatUi.label(str(int(c["init"])) if c.has("init") else "·", &"H3", false, String(c.get("init_text", "Initiative")) if c.has("init") else "Its initiative roll is hidden")
	init.custom_minimum_size.x = 28
	init.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	r.add_child(init)
	var mid := CombatUi.column(0)
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_child(mid)
	var name_text := ("▶ " if is_current else "") + String(c.get("name", ""))
	if bool(c.get("hidden", false)):
		name_text += "  (hidden)"
	var name_button := CombatUi.button(name_text, &"FlatButton", func() -> void: selected.emit(id), "Show %s in the panel" % c.get("name", ""))
	name_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	name_button.custom_minimum_size.y = 32
	name_button.clip_text = true
	name_button.name = "Pick"
	if is_current:
		name_button.add_theme_color_override("font_color", UiTokens.ACCENT)
	mid.add_child(name_button)
	var info := CombatUi.row(UiTokens.SPACE_1)
	mid.add_child(info)
	var vis := String(c.get("hp_visible", "dm"))
	var show_hp := link.is_dm() or c.has("hp") or String(c.get("kind", "")) == "pc" or vis == "all" or vis == "party"
	var hp := CombatState.hp(state, c) if show_hp else {}
	var defeated := bool(c.get("down", false)) or CombatState.is_defeated(state, c)
	if defeated and bool(c.get("object", false)):
		info.add_child(CombatUi.chip("broken", "", UiTokens.DANGER))
	elif defeated:
		info.add_child(CombatUi.chip("dead" if String(c.get("kind", "")) == "pc" or not bool(c.get("knock_out", false)) else "knocked out", "", UiTokens.DANGER))
	elif CombatState.is_dying(state, c):
		var ds := CombatState.death_saves(state, c)
		info.add_child(CombatUi.chip("dying %d✓ %d✗" % [int(ds.get("successes", 0)), int(ds.get("failures", 0))], "Death saves: successes and failures", UiTokens.DANGER))
	elif not hp.is_empty() and int(hp.get("max", 0)) > 0:
		var hl := CombatUi.label(CombatUi.hp_text(c, hp) + " HP", &"Caption", false, "Hit points (temporary HP in brackets)")
		hl.add_theme_color_override("font_color", CombatUi.hp_color(hp))
		info.add_child(hl)
		var bar := HpBar.new()
		bar.show_hp(hp, float(_hp_seen.get(id, -1.0)))
		_hp_seen[id] = bar.target()
		mid.add_child(bar)
	elif c.has("look"):
		info.add_child(CombatUi.label(String((c["look"] as Dictionary).get("size", "")), &"Caption"))
	for st: String in CombatState.states(c):
		info.add_child(CombatUi.chip(String(CombatState.STATE_LABELS.get(st, st)).to_lower(), "", UiTokens.INFO))
	if bool(c.get("object", false)) and not defeated:
		info.add_child(CombatUi.chip("object", "It never takes a turn; at 0 HP it breaks.", UiTokens.INFO))
	if c.get("troop") is Dictionary and not defeated:
		info.add_child(CombatUi.chip("troop %d/%d" % [CombatState.troop_strength(state, c), int((c["troop"] as Dictionary).get("size", 1))],
			"Members still fighting: one attack each", UiTokens.INFO))
	if bool(c.get("ally", false)):
		info.add_child(CombatUi.chip("ally", "On the heroes' side", UiTokens.SUCCESS))
	if not String(c.get("rides", "")).is_empty():
		info.add_child(CombatUi.chip("riding %s" % CombatState.name_of(state, String(c["rides"])), "Mounted", UiTokens.INFO))
	if not String(c.get("ridden_by", "")).is_empty():
		info.add_child(CombatUi.chip("carries %s" % CombatState.name_of(state, String(c["ridden_by"])),
			"Controlled: it moves on its rider's turn (Dash, Disengage or Dodge only)" if bool(c.get("controlled", false)) else "Independent: it keeps its own turn", UiTokens.INFO))
	if not String(c.get("form", "")).is_empty() and not defeated:
		info.add_child(CombatUi.chip("as %s" % String(c["form"]).to_lower(), "Shapechanged: at 0 HP it drops back into its own form", UiTokens.INFO))
	if int(c.get("phase", 1)) > 1 and not defeated:
		info.add_child(CombatUi.chip("phase %d" % int(c["phase"]), "A boss in a later phase: it has changed", UiTokens.WARNING))
	var truce: Variant = CombatState.root(state).get("truce_broken")
	if truce is Dictionary and String((truce as Dictionary).get("id", "")) == String(c.get("id", "")):
		info.add_child(CombatUi.chip("broke the truce", "Struck first while the truce held (round %d)" % int((truce as Dictionary).get("round", 0)), UiTokens.DANGER))
	if c.has("out"):
		info.add_child(CombatUi.chip("yielded" if String(c["out"]) == "yield" else "out of the ring", "Out of this bout: its turns pass it by.", UiTokens.WARNING))
	if bool(c.get("surprised", false)):
		info.add_child(CombatUi.chip("surprised", "Loses its first turn and can't react until that turn has gone by", UiTokens.WARNING))
	if bool(c.get("delayed", false)):
		info.add_child(CombatUi.chip("delaying", "Waiting to act this round"))
	if not String(c.get("ready", "") if c.get("ready") is String else "").is_empty() or c.get("ready") is Dictionary:
		info.add_child(CombatUi.chip("ready", _ready_text(c)))
	var conds := CombatState.conditions(state, c)
	for i in mini(conds.size(), 3):
		var cid := String(conds[i].get("id", conds[i])) if conds[i] is Dictionary else String(conds[i])
		info.add_child(CombatUi.chip(CombatUi.condition_name(cid), "", CombatUi.CONDITION_TINT))
	if conds.size() > 3:
		info.add_child(CombatUi.chip("+%d" % (conds.size() - 3), "More conditions: see the panel"))
	if link.is_dm():
		var moves := CombatUi.column(0)
		r.add_child(moves)
		var up := CombatUi.button("▲", &"FlatButton", func() -> void: link.request(CombatModule.MOVE, {"id": id, "delta": -1}), "Move up the order")
		up.custom_minimum_size = Vector2(32, 22)
		up.add_theme_font_size_override("font_size", UiTokens.SIZE_CAPTION)
		moves.add_child(up)
		var down := CombatUi.button("▼", &"FlatButton", func() -> void: link.request(CombatModule.MOVE, {"id": id, "delta": 1}), "Move down the order")
		down.custom_minimum_size = Vector2(32, 22)
		down.add_theme_font_size_override("font_size", UiTokens.SIZE_CAPTION)
		moves.add_child(down)
	if bool(c.get("delayed", false)) and (link.is_dm() or String(c.get("owner", "")) == String(link.viewer.get("id", ""))):
		r.add_child(CombatUi.button("Go now", &"", func() -> void: link.request(CombatModule.UNDELAY, {"id": id}), "Step back in, right after whoever's acting"))
	return panel


func _ready_text(c: Dictionary) -> String:
	var rd: Variant = c.get("ready")
	if rd is Dictionary:
		return "Readied: %s" % (rd as Dictionary).get("trigger", "")
	return "Readied: %s" % str(rd)


func _toggle_target(id: String, on: bool) -> void:
	if on and not targets.has(id):
		targets.append(id)
	elif not on:
		targets.erase(id)
	targets_changed.emit(targets)


func set_targets(ids: Array) -> void:
	targets = ids.duplicate()
	targets_changed.emit(targets)


func _delay() -> void:
	link.request(CombatModule.DELAY, {})
