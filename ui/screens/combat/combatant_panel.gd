class_name CombatantPanel
extends VBoxContainer
## One combatant up close (Phase 8): AC, HP, speed, the action economy for its turn, what it must roll now
## (concentration, a death save, a "save ends"), its conditions with how long they last and what they do,
## concentration, and what it can do: a monster's stat block or a PC's weapons. Its attacks start the attack
## flow against the tracker's targets. The DM also edits it here: initiative, reveal, HP shown to players,
## knocked out instead of killed, remove.

signal action_chosen(actor_id: String, action: Dictionary)

var link: CombatLink
var id := ""
var stat_panel: MonsterStatPanel


func _init(combat_link: CombatLink) -> void:
	link = combat_link
	add_theme_constant_override("separation", UiTokens.SPACE_3)


func show_combatant(combatant_id: String) -> void:
	id = combatant_id
	refresh()


func refresh() -> void:
	CombatUi.clear(self)
	stat_panel = null
	var state := link.state()
	var c := CombatState.combatant(state, id)
	if c.is_empty():
		add_child(CombatUi.label("Pick a combatant in the order to see them here.", &"Muted", true))
		return
	var dm := link.is_dm()
	var mine := String(c.get("owner", "")) == String(link.viewer.get("id", "")) and not String(link.viewer.get("id", "")).is_empty()
	var pc := String(c.get("kind", "")) == "pc"
	var is_current := CombatState.current_id(state) == id
	var d := CombatState.derived(state, c) if CombatState.home(state, c) == CombatState.HOME_CHARACTER else {}

	var head := CombatUi.row(UiTokens.SPACE_3)
	add_child(head)
	var title := CombatUi.label(String(c.get("name", "")), &"H2")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	head.add_child(title)
	if is_current:
		head.add_child(CombatUi.chip("their turn" if not mine else "your turn", "", UiTokens.ACCENT))

	# The numbers, each explaining itself.
	var nums := HFlowContainer.new()
	nums.add_theme_constant_override("h_separation", UiTokens.SPACE_5)
	add_child(nums)
	if c.has("ac") or pc or dm:
		var ac_tip := String(c.get("ac_text", "Armor Class"))
		var acv: Variant = d.get("ac")
		if acv is Breakdown:
			ac_tip = (acv as Breakdown).explain()
		nums.add_child(_stat("AC", str(CombatState.ac(state, c, d)), ac_tip + ("\n(hidden from players)" if dm and bool(c.get("ac_hidden", false)) else "")))
	var vis := String(c.get("hp_visible", "dm"))
	if dm or pc or mine or c.has("hp") or vis == "all" or vis == "party":
		var hp := CombatState.hp(state, c, d)
		nums.add_child(_stat("HP", CombatUi.hp_text(c, hp), "Hit points now / maximum (temporary HP in brackets). Temporary HP is lost first."))
	nums.add_child(_stat("Init", str(int(c.get("init", 0))), String(c.get("init_text", "Initiative"))))
	if dm or pc or mine:
		nums.add_child(_stat("Speed", "%d ft." % CombatState.speed(state, c, d), "Walking speed"))

	if bool(c.get("lair", false)):
		add_child(CombatUi.label("The lair acts on initiative 20 (after anyone else on 20): pick one of its lair actions, not the same one two rounds running, then press Next turn.", &"", true))
		if dm:
			_dm_tools(c)
		return
	if dm or mine:
		_economy(c, is_current)
		_prompts(state, c, dm)
	_status(state, c, d, dm or mine)
	if dm:
		_dm_tools(c)
	if dm or mine:
		_actions(state, c, dm)


func _stat(key: String, value: String, tip: String) -> Control:
	var box := CombatUi.column(0)
	box.tooltip_text = tip
	box.mouse_filter = Control.MOUSE_FILTER_PASS
	box.add_child(CombatUi.label(key, &"Caption", false, tip))
	box.add_child(CombatUi.label(value, &"H3", false, tip))
	return box


func _economy(c: Dictionary, is_current: bool) -> void:
	var eco: Dictionary = c.get("economy", {})
	if eco.is_empty() and not is_current:
		return
	var r := HFlowContainer.new()
	r.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	r.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	add_child(r)
	for what: String in ["action", "bonus_action", "reaction", "object_interaction"]:
		var have := int(eco.get(what, 0)) > 0
		var w := what
		var label_text := String({"action": "Action", "bonus_action": "Bonus action", "reaction": "Reaction", "object_interaction": "Object"}[what])
		r.add_child(CombatUi.pip(label_text, have, "%s: %s. Click to mark it %s." % [label_text, "still there" if have else "used", "used" if have else "back"],
			func() -> void: link.request(CombatModule.ECONOMY, {"id": id, "what": w, "value": 0 if have else 1})))
	if eco.has("movement"):
		r.add_child(CombatUi.label("  %d ft. to move" % int(eco["movement"]), &"Muted", false, "Movement left this turn"))
	if int(eco.get("attacks_left", 0)) > 0:
		r.add_child(CombatUi.label("  %d attack%s left in the Attack action" % [int(eco["attacks_left"]), "" if int(eco["attacks_left"]) == 1 else "s"], &"Muted"))


func _prompts(state: Dictionary, c: Dictionary, dm: bool) -> void:
	var ps := CombatState.prompts(state)
	for pid: Variant in ps:
		var p: Dictionary = ps[pid]
		if String(p.get("target", "")) != id:
			continue
		var box := Screen.card()
		add_child(Screen.panel_of(box))
		box.add_child(CombatUi.label(String(p.get("text", "")), &"", true))
		var r := CombatUi.row()
		box.add_child(r)
		var prompt_id := String(pid)
		if not dm:
			r.add_child(CombatUi.label("Your DM rolls this with you.", &"Muted"))
			continue
		match String(p.get("kind", "")):
			"concentration":
				r.add_child(CombatUi.button("Roll Con save (DC %d)" % int(p.get("dc", 10)), &"PrimaryButton", func() -> void: link.check(link.runner.concentration(prompt_id))))
			"death_save":
				r.add_child(CombatUi.button("Roll death save", &"PrimaryButton", func() -> void: link.check(link.runner.death_save(id))))
			"save_ends":
				r.add_child(CombatUi.button("Roll the save (DC %d)" % int(p.get("dc", 10)), &"PrimaryButton", func() -> void: link.check(link.runner.save_ends(prompt_id))))
		r.add_child(CombatUi.button("Dismiss", &"FlatButton", func() -> void: link.request(CombatModule.PROMPT_DISMISS, {"prompt": prompt_id})))


func _status(state: Dictionary, c: Dictionary, d: Dictionary, detail: bool) -> void:
	if CombatState.is_dying(state, c):
		var ds := CombatState.death_saves(state, c)
		var r := CombatUi.row()
		add_child(r)
		r.add_child(CombatUi.label("Dying: %d success%s, %d failure%s" % [int(ds["successes"]), "" if int(ds["successes"]) == 1 else "es", int(ds["failures"]), "" if int(ds["failures"]) == 1 else "s"],
			&"", false, "Three successes: stable. Three failures: dead. A 20 brings them back with 1 HP; a 1 counts twice."))
		if link.is_dm():
			r.add_child(CombatUi.button("Stabilize", &"", func() -> void: link.request(CombatModule.STABILIZE, {"target": id}), "A DC 10 Medicine check or a healer's kit succeeded."))
	var conc := CombatState.concentration(state, c)
	if not conc.is_empty() and (detail or link.is_dm()):
		var r := CombatUi.row()
		add_child(r)
		r.add_child(CombatUi.label("Concentrating on %s" % RulesAdapter.name_of("spell", conc, conc.capitalize()), &"", false, "Damage asks for a Constitution save: DC 10 or half the damage, whichever is higher."))
		if link.is_dm():
			r.add_child(CombatUi.button("End", &"FlatButton", func() -> void: link.request(CombatModule.CONCENTRATION_SET, {"target": id, "spell": ""})))
	var conds := CombatState.conditions(state, c)
	if conds.is_empty():
		return
	var timers: Dictionary = CombatState.root(state).get("timers", {}) if CombatState.root(state).get("timers", {}) is Dictionary else {}
	var name_of := func(cid: String) -> String: return CombatState.name_of(state, cid)
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	add_child(flow)
	for cv: Variant in conds:
		var cid := String((cv as Dictionary).get("id", "")) if cv is Dictionary else String(cv)
		var how := "until removed"
		for t: Variant in timers.values():
			var td: Dictionary = t
			if String(td.get("target", "")) == id and String(td.get("condition", "")) == cid:
				how = CombatRules.describe_duration(td, name_of)
		var r := CombatUi.row(0)
		r.add_child(CombatUi.chip("%s · %s" % [CombatUi.condition_name(cid), how], "", CombatUi.CONDITION_TINT))
		if link.is_dm():
			var cond := cid
			r.add_child(CombatUi.button("✕", &"FlatButton", func() -> void: link.request(CombatModule.CONDITION_REMOVE, {"target": id, "condition": cond}), "Remove %s" % CombatUi.condition_name(cid)))
		flow.add_child(r)
	if detail:
		for line: String in Conditions.reminders(conds, RulesAdapter.library()):
			add_child(CombatUi.label(line, &"Caption", true))


func _dm_tools(c: Dictionary) -> void:
	var r := HFlowContainer.new()
	r.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	add_child(r)
	var init := NumberField.new(int(c.get("init", 0)), -10, 50)
	init.tooltip_text = "Initiative: type a new number to move them in the order."
	init.submitted.connect(func(v: int) -> void: link.request(CombatModule.UPDATE, {"id": id, "patch": {"init": v}}))
	r.add_child(CombatUi.label("Initiative", &"Caption"))
	r.add_child(init)
	var is_hidden := bool(c.get("hidden", false))
	r.add_child(CombatUi.button("Reveal to players" if is_hidden else "Hide from players", &"", func() -> void: link.request(CombatModule.UPDATE, {"id": id, "patch": {"hidden": not is_hidden}})))
	if String(c.get("kind", "")) != "pc":
		var show_hp := CheckBox.new()
		show_hp.text = "Players see its HP"
		show_hp.button_pressed = String(c.get("hp_visible", "dm")) == "all"
		show_hp.toggled.connect(func(on: bool) -> void: link.request(CombatModule.UPDATE, {"id": id, "patch": {"hp_visible": "all" if on else "dm"}}))
		r.add_child(show_hp)
		var show_ac := CheckBox.new()
		show_ac.text = "Players see its AC"
		show_ac.button_pressed = not bool(c.get("ac_hidden", false))
		show_ac.toggled.connect(func(on: bool) -> void: link.request(CombatModule.UPDATE, {"id": id, "patch": {"ac_hidden": not on}}))
		r.add_child(show_ac)
		var ko := CheckBox.new()
		ko.text = "Knocked out at 0 HP (not killed)"
		ko.button_pressed = bool(c.get("knock_out", false))
		ko.tooltip_text = "A melee attacker can choose to knock a creature out instead of killing it."
		ko.toggled.connect(func(on: bool) -> void: link.request(CombatModule.UPDATE, {"id": id, "patch": {"knock_out": on}}))
		r.add_child(ko)
	r.add_child(CombatUi.button("Remove from fight", &"DangerButton", func() -> void: link.request(CombatModule.REMOVE, {"id": id}), "Takes them out of the order (Undo brings them back)."))


func _actions(state: Dictionary, c: Dictionary, dm: bool) -> void:
	var ready_row := CombatUi.row()
	add_child(ready_row)
	var trigger := LineEdit.new()
	trigger.placeholder_text = "Ready an action: \"when the door opens, I shoot\""
	trigger.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	trigger.custom_minimum_size.y = UiTokens.TARGET_MIN
	ready_row.add_child(trigger)
	ready_row.add_child(CombatUi.button("Ready", &"", _ready_action.bind(trigger), "Uses the action; the reaction fires when the trigger happens."))
	if dm:
		var tips := CombatTactics.hints(state, c)
		if not tips.is_empty():
			var card := Screen.card("Tactics (only you see this)")
			add_child(Screen.panel_of(card))
			for t: String in tips:
				card.add_child(CombatUi.label("• " + t, &"Muted", true))
	if c.get("stat") is Dictionary and not (c["stat"] as Dictionary).is_empty():
		if dm:
			_contests()
		stat_panel = MonsterStatPanel.new()
		add_child(stat_panel)
		stat_panel.show_combatant(c, state)
		stat_panel.action_chosen.connect(func(a: Dictionary) -> void: action_chosen.emit(id, a))
		stat_panel.recharge_pressed.connect(func(key: String) -> void: link.check(link.runner.recharge(id, key)))
		stat_panel.legendary_used.connect(func(n: String, cost: int) -> void: link.request(CombatModule.LEGENDARY, {"id": id, "kind": "action", "n": cost, "name": n}))
		stat_panel.legendary_pressed.connect(func(kind: String) -> void: link.request(CombatModule.LEGENDARY, {"id": id, "kind": kind}))
		var lr := stat_panel.legendary_resist_row(c)
		if lr != null:
			add_child(lr)
		return
	if dm:
		_contests()
	var acts := CombatRunner.actions_for(state, c)
	if acts.is_empty():
		return
	add_child(CombatUi.label("Attacks", &"H3"))
	for a: Dictionary in acts:
		var b := CombatUi.button("%s   %s" % [a["name"], a.get("summary", "")], &"", func() -> void: action_chosen.emit(id, a),
			String(a.get("bonus_text", "")) + ("\n\nTick targets in the order, then press." if dm else "\n\nTell your DM; they roll it with you."))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.name = "Act_" + String(a.get("key", ""))
		b.disabled = not dm
		add_child(b)


func _ready_action(trigger: LineEdit) -> void:
	if link.request(CombatModule.READY, {"id": id, "trigger": trigger.text}).ok:
		trigger.text = ""


## Grapple and shove: Athletics against the target's Athletics or Acrobatics, in place of one attack.
func _contests() -> void:
	var r := HFlowContainer.new()
	r.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	add_child(r)
	for k: String in ["grapple", "shove_prone", "shove_away"]:
		var label_text := String({"grapple": "Grapple", "shove_prone": "Shove prone", "shove_away": "Shove away"}[k])
		var b := CombatUi.button(label_text, &"FlatButton", func() -> void: action_chosen.emit(id, {"contest": k, "name": label_text}),
			"Athletics against the target's Athletics or Acrobatics (their better one). Uses one attack.")
		b.name = "Contest_" + k
		r.add_child(b)
