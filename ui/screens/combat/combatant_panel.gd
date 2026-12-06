class_name CombatantPanel
extends VBoxContainer
## One combatant up close (Phase 8): AC, HP, speed, the action economy for its turn, what it must roll now
## (concentration, a death save, a "save ends"), its conditions with how long they last and what they do,
## concentration, and what it can do: a monster's stat block or a PC's weapons. Its attacks start the attack
## flow against the tracker's targets. The DM also edits it here: initiative, reveal, HP shown to players,
## knocked out instead of killed, remove.

signal action_chosen(actor_id: String, action: Dictionary)

## The hit the hero may still add to (set by the battle screen): {actor, target, crit, type, extras}.
var after_hit: Dictionary = {}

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
	if c.get("troop") is Dictionary:
		nums.add_child(_stat("Strength", "%d/%d" % [CombatState.troop_strength(state, c), int((c["troop"] as Dictionary).get("size", 1))],
			"A troop: members still fighting (pooled HP, %d each). One attack per member with its action." % int((c["troop"] as Dictionary).get("hp_each", 1))))
	if dm or pc or mine:
		nums.add_child(_stat("Speed", "%d ft." % CombatState.speed(state, c, d), "Walking speed"))

	if bool(c.get("lair", false)):
		add_child(CombatUi.label("The lair acts on initiative 20 (after anyone else on 20): pick one of its lair actions, not the same one two rounds running, then press Next turn.", &"", true))
		if dm:
			_dm_tools(c)
		return
	if bool(c.get("object", false)):
		var th := int(c.get("threshold", 0))
		add_child(CombatUi.label("An object: it never takes a turn, and poison and psychic damage do nothing to it%s. Tick it in the order and attack it; at 0 HP it breaks%s." % [
			(", nor does a blow under %d damage (its damage threshold)" % th) if th > 0 else "",
			" and its door or prop leaves the map" if c.get("link") is Dictionary else ""], &"", true))
		var shot := CombatObjects.engine_action(c)
		if dm and not shot.is_empty() and not CombatState.is_defeated(state, c):
			var eng: Dictionary = c["engine"]
			var fire := CombatUi.button("Fire: %s (%+d, %s %s)" % [eng["name"], int(eng["bonus"]), eng["damage"], eng["type"]], &"FlatButton",
				func() -> void: action_chosen.emit(id, shot),
				"A crew member's action loads and fires it (range %s). Tick the target in the order first." % String(eng.get("range", "")))
			fire.name = "EngineFire"
			add_child(fire)
		if dm:
			_dm_tools(c)
		return
	if dm or mine:
		_economy(c, is_current)
		_prompts(state, c, dm)
		_chase(state, c)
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
		r.add_child(CombatUi.label("  %d ft. to move" % CombatState.movement_left(link.state(), c), &"Muted", false, "Movement left this turn (its token's moves since the turn began are taken off)"))
	if is_current and CombatState.has_condition(link.state(), c, "prone"):
		var half := floori(CombatState.speed(link.state(), c) / 2.0)
		var up := CombatUi.button("Stand up (%d ft)" % half, &"", func() -> void: link.request(CombatModule.STAND, {"id": id}),
			"Standing up from prone costs half its speed in movement.")
		up.name = "StandUp"
		r.add_child(up)
	if is_current and CombatState.has_condition(link.state(), c, "grappled"):
		var by: Dictionary = c["grappled_by"] if c.get("grappled_by") is Dictionary else {}
		var vs := ("escape DC %d" % int(by["dc"])) if int(by.get("dc", 0)) > 0 else "the grappler's Athletics"
		var esc := CombatUi.button("Escape grapple", &"", _escape,
			"Its action: Athletics or Acrobatics (its better one) against %s.%s" % [vs, "" if not by.is_empty() else " Tick the grappler first."])
		esc.name = "EscapeGrapple"
		r.add_child(esc)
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
			"rider":
				r.add_child(CombatUi.button("Roll the save (DC %d)" % int(p.get("dc", 10)), &"PrimaryButton", func() -> void: link.check(link.runner.rider(prompt_id))))
				r.add_child(CombatUi.button("Saved", &"FlatButton", func() -> void: link.request(CombatModule.RIDER, {"prompt": prompt_id, "result": "success"}), "Rolled at the table: the save succeeded."))
				r.add_child(CombatUi.button("Failed", &"FlatButton", func() -> void: link.request(CombatModule.RIDER, {"prompt": prompt_id, "result": "fail"}), "Rolled at the table: the save failed."))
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


## Its row in a chase (D2-SYS-61), for whoever plays it: how far it has run, the gap to the other side, its free
## Dashes left, and Run / Dash (past the free Dashes, Dash rolls the DC 10 Constitution check).
func _chase(state: Dictionary, c: Dictionary) -> void:
	var row := CombatChase.row(state, id)
	if row.is_empty():
		return
	var card := Screen.card("Chase")
	card.name = "ChaseRow"
	add_child(Screen.panel_of(card))
	var g := CombatChase.gap(state, id)
	var flees := String(row.get("side", "")) == "quarry"
	var line := "%s · %d ft run · %s%s" % ["Fleeing" if flees else "Giving chase", int(row.get("ft", 0)), CombatChase.band(g),
		(" (%d ft)" % g) if g >= 0 else ""]
	if row.has("dashes"):
		var left := maxi(0, CombatChase.free_dashes(state, c) - int(row.get("dashes", 0)))
		line += " · %d free Dash%s left" % [left, "" if left == 1 else "es"]
	card.add_child(CombatUi.label(line, &"", true))
	var r := CombatUi.row()
	card.add_child(r)
	var run := CombatUi.button("Run", &"FlatButton", func() -> void: link.check(link.runner.chase_move(id, false)), "Its speed in feet.")
	run.name = "ChaseRun"
	r.add_child(run)
	var dash := CombatUi.button("Dash", &"FlatButton", func() -> void: link.check(link.runner.chase_move(id, true)),
		"Twice its speed. Past its free Dashes, a DC 10 Constitution check or a level of exhaustion.")
	dash.name = "ChaseDash"
	r.add_child(dash)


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
	if bool(c.get("asleep", false)):
		var wake := CombatUi.button("Wake up", &"", func() -> void: link.request(CombatModule.WAKE, {"ids": [id], "why": "woken"}),
			"A noise, or someone shaking it (an action), wakes it. Damage wakes it by itself.")
		wake.name = "Wake"
		r.add_child(wake)
	var group := String(c.get("group", ""))
	if not CombatState.alarm_targets(link.state(), group).is_empty():
		var alarm := CombatUi.button("Raise the alarm", &"", func() -> void: link.request(CombatModule.WAKE, {"group": group, "reveal": true, "why": "the alarm"}),
			"Everyone in its group (%s) who is hidden joins the fight openly, and every sleeper in it wakes." % group)
		alarm.name = "Alarm"
		r.add_child(alarm)
	# Mounted combat (D7-SYS-09): what it rides, and whether that mount is controlled.
	if not bool(c.get("object", false)) and not bool(c.get("lair", false)) and String(c.get("ridden_by", "")).is_empty():
		var ride := OptionButton.new()
		ride.name = "Rides"
		ride.tooltip_text = "Mounted combat: a controlled mount moves on its rider's turn (Dash, Disengage or Dodge only); an independent one keeps its own turn."
		ride.add_item("On foot")
		ride.set_item_metadata(0, "")
		for o: Dictionary in CombatState.in_order(link.state()):
			if String(o["id"]) != id and not bool(o.get("object", false)) and not bool(o.get("lair", false)) and String(o.get("rides", "")).is_empty():
				ride.add_item("Rides %s" % o["name"])
				ride.set_item_metadata(ride.item_count - 1, String(o["id"]))
				if String(o["id"]) == String(c.get("rides", "")):
					ride.select(ride.item_count - 1)
		ride.item_selected.connect(func(i: int) -> void: link.request(CombatModule.UPDATE, {"id": id, "patch": {"rides": String(ride.get_item_metadata(i))}}))
		r.add_child(ride)
		if not String(c.get("rides", "")).is_empty():
			var ctl := CheckBox.new()
			ctl.name = "ControlledMount"
			ctl.text = "Controlled mount"
			ctl.button_pressed = bool(CombatState.combatant(link.state(), String(c["rides"])).get("controlled", false))
			ctl.toggled.connect(func(on: bool) -> void: link.request(CombatModule.UPDATE, {"id": id, "patch": {"controlled": on}}))
			r.add_child(ctl)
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
		# Sides (D6-SYS-03): a monster or NPC can fight beside the heroes, and change sides mid-fight.
		if not bool(c.get("object", false)) and not bool(c.get("lair", false)):
			var side := CheckBox.new()
			side.name = "AllySide"
			side.text = "On the heroes' side"
			side.button_pressed = bool(c.get("ally", false))
			side.tooltip_text = "An ally, a turncoat, a charmed foe: it counts as the heroes' for Pack Tactics, flanking help and the enemy AI."
			side.toggled.connect(func(on: bool) -> void: link.request(CombatModule.UPDATE, {"id": id, "patch": {"ally": on}}))
			r.add_child(side)
		# A set piece that ends on an objective, not a death (D5-SYS-04): the log tells the DM when it's reached.
		if not bool(c.get("object", false)) and not bool(c.get("lair", false)):
			r.add_child(CombatUi.label("Fight ends at HP", &"Caption"))
			var goal := NumberField.new(int(c.get("objective_hp", 0)), 0, 99999)
			goal.name = "ObjectiveHp"
			goal.tooltip_text = "0: no objective. Otherwise the log tells you when its HP falls this low: it flees, yields, the ritual breaks."
			goal.submitted.connect(func(v: int) -> void: link.request(CombatModule.UPDATE, {"id": id, "patch": {"objective_hp": v}}))
			r.add_child(goal)
			# A boss with phases (D7-SYS-08): it changes when its HP falls this low; then set the next threshold.
			r.add_child(CombatUi.label("Phase %d · next at HP" % maxi(1, int(c.get("phase", 1))), &"Caption"))
			var turn := NumberField.new(int(c.get("phase_hp", 0)), 0, 99999)
			turn.name = "PhaseHp"
			turn.tooltip_text = "0: no next phase. Otherwise the boss changes when its HP falls this low: everyone sees it change, and the log tells you to switch its tactics or stat block."
			turn.submitted.connect(func(v: int) -> void: link.request(CombatModule.UPDATE, {"id": id, "patch": {"phase_hp": v}}))
			r.add_child(turn)
			# Shapechanging (D7-SYS-23): another stat block at its full HP; its own comes back at 0 HP or on Own form.
			var into := LineEdit.new()
			into.name = "ShapeInto"
			into.placeholder_text = "wolf, brown bear…"
			into.custom_minimum_size = Vector2(140, UiTokens.TARGET_MIN)
			into.tooltip_text = "An SRD monster to turn into: its stat block at full HP. At 0 HP it drops back into its own form, and the rest of the blow carries over."
			r.add_child(into)
			var swap := CombatUi.button("Change shape", &"", func() -> void: link.request(CombatModule.SHAPE, {"op": "swap", "id": id, "monster": _monster_id(into.text)}))
			swap.name = "ShapeSwap"
			r.add_child(swap)
			if c.get("shape_from") is Dictionary:
				var own := CombatUi.button("Own form", &"", func() -> void: link.request(CombatModule.SHAPE, {"op": "revert", "id": id}),
					"Back to its own stat block, at the HP it had when it changed.")
				own.name = "ShapeRevert"
				r.add_child(own)
	# A bout (D4-SYS-17, a non-lethal fight): yielding or a ring-out takes it out; its turns pass it by.
	if bool(CombatState.setting(link.state(), "nonlethal")) and not bool(c.get("object", false)) and not bool(c.get("lair", false)):
		if c.has("out"):
			var back := CombatUi.button("Back in the bout", &"", func() -> void: link.request(CombatModule.BOUT, {"op": "back", "id": id}))
			back.name = "BoutBack"
			r.add_child(back)
		else:
			var yl := CombatUi.button("Yields", &"", func() -> void: link.request(CombatModule.BOUT, {"op": "yield", "id": id}),
				"It gives up the bout: out of it, and its turns pass it by.")
			yl.name = "BoutYield"
			r.add_child(yl)
			var ro := CombatUi.button("Ring-out", &"", func() -> void: link.request(CombatModule.BOUT, {"op": "ring_out", "id": id}),
				"Forced out of the ring: out of the bout, and its turns pass it by.")
			ro.name = "BoutRingOut"
			r.add_child(ro)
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
		if ResourceLoader.exists("res://core/combat/ai/ai_hints.gd"):
			var extra: Variant = (load("res://core/combat/ai/ai_hints.gd") as GDScript).call(&"hints", state, c)
			if extra is PackedStringArray:
				tips.append_array(extra)
		if not tips.is_empty():
			var card := Screen.card("Tactics (only you see this)")
			add_child(Screen.panel_of(card))
			for t: String in tips:
				card.add_child(CombatUi.label("• " + t, &"Muted", true))
	if c.get("stat") is Dictionary and not (c["stat"] as Dictionary).is_empty():
		if dm:
			_contests()
			_after_hit()  # a Charge or Pounce to add to the hit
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
		_spells(state, c, dm)  # a caster monster's spells and slots (D2-SYS-13)
		return
	if dm:
		_after_hit()
		_contests()
	var acts := CombatRunner.actions_for(state, c)
	if acts.is_empty():
		return
	# Grouped as on the sheet: attacks, bonus-action attacks (the off-hand), class features.
	var groups := {"weapons": "Attacks", "bonus_actions": "Bonus actions", "features": "Features"}
	for g: String in groups:
		var shown := false
		for a: Dictionary in acts:
			if String(a.get("list", "weapons")) != g and not (g == "weapons" and not groups.has(String(a.get("list", "weapons")))):
				continue
			if not shown:
				add_child(CombatUi.label(String(groups[g]), &"H3"))
				shown = true
			var tip := String(a.get("bonus_text", ""))
			if a.has("feature"):
				tip = String(a.get("summary", ""))
			var b := CombatUi.button("%s   %s" % [a["name"], a.get("summary", "")], &"", func() -> void: action_chosen.emit(id, a),
				tip + ("\n\nTick targets in the order, then press." if dm else "\n\nTell your DM; they roll it with you."))
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.name = "Act_" + String(a.get("key", ""))
			b.disabled = not dm or (a.has("uses_left") and int(a["uses_left"]) <= 0)
			add_child(b)
	_spells(state, c, dm)


## The hero's spells (D2-SYS-13): one row per spell, with a button per slot level it can be cast at (upcasting
## is the higher buttons) or "Cast" for a cantrip. Tick the targets first; buffs and healing default to the
## caster.
func _spells(state: Dictionary, c: Dictionary, dm: bool) -> void:
	var list := CombatSpells.spells_for(state, c)
	if list.is_empty():
		return
	add_child(CombatUi.label("Spells", &"H3"))
	var cost := {"action": "", "bonus_action": " · bonus action", "reaction": " · reaction"}
	for sp: Dictionary in list:
		var row := HFlowContainer.new()
		row.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
		add_child(row)
		var lvl := int(sp["level"])
		var head := CombatUi.label("%s%s%s" % [sp["name"], " (C)" if bool(sp["concentration"]) else "", cost.get(String(sp["casting"]), "")], &"", false,
			String(sp["summary"]) + ("\n\nConcentration." if bool(sp["concentration"]) else ""))
		head.custom_minimum_size.x = 190
		row.add_child(head)
		if lvl == 0:
			var b := CombatUi.button("Cast", &"FlatButton", _cast.bind(sp, 0), "A cantrip: no slot")
			b.name = "Spell_%s_0" % sp["spell"]
			b.disabled = not dm
			row.add_child(b)
			continue
		var slots: Array = sp["slots"]
		if slots.is_empty():
			row.add_child(CombatUi.label("no slot left", &"Muted"))
			continue
		for sl: Variant in slots:
			var b := CombatUi.button(CombatModule._ordinal(int(sl)), &"FlatButton", _cast.bind(sp, int(sl)),
				"Cast it with a %s-level slot%s" % [CombatModule._ordinal(int(sl)), " (upcast)" if int(sl) > lvl else ""])
			b.name = "Spell_%s_%d" % [sp["spell"], int(sl)]
			b.disabled = not dm
			row.add_child(b)


func _cast(sp: Dictionary, level: int) -> void:
	action_chosen.emit(id, {"spell": String(sp["spell"]), "level": level, "name": String(sp["name"]), "kind": String(sp["kind"])})


## After a hit: what the hero may add to it (Sneak Attack, Divine Smite with a slot), one click each.
func _after_hit() -> void:
	if after_hit.is_empty() or String(after_hit.get("actor", "")) != id:
		return
	var extras: Array = after_hit.get("extras", [])
	if extras.is_empty():
		return
	var card := Screen.card("Add to the hit on %s" % CombatState.name_of(link.state(), String(after_hit.get("target", ""))))
	add_child(Screen.panel_of(card))
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	card.add_child(flow)
	for e: Variant in extras:
		var ed: Dictionary = e
		var act := {"feature": String(ed["feature"]), "level": int(ed.get("level", 1)), "target": String(after_hit.get("target", ""))}
		var b := CombatUi.button(String(ed["label"]), &"PrimaryButton" if String(ed["feature"]) == "sneak_attack" else &"", func() -> void: action_chosen.emit(id, act),
			(String(ed.get("why", "")) + ("\nCritical hit: the dice are doubled." if bool(after_hit.get("crit", false)) else "")).strip_edges())
		b.name = "Extra_%s_%d" % [ed["feature"], int(ed.get("level", 0))]
		flow.add_child(b)


func _standard(action: String, spend: String) -> void:
	var opts := {"spend": spend}
	if action == "help":
		var picked: Array = []
		var screen := _screen_targets()
		for t: Variant in screen:
			if String(t) != id:
				picked.append(t)
		if picked.is_empty():
			link.check(Result.fail(&"no_target", "Tick the ally to help in the order first."))
			return
		opts["target"] = String(picked[0])
	if action == "hide":
		var pick: Dictionary = roll_source.call() if roll_source.is_valid() else {}
		opts.merge(pick)
	link.check(link.runner.standard(id, action, opts))


## Escape grapple: the fight knows who holds it ("grappled_by"); when it doesn't, the ticked target is the grappler.
func _escape() -> void:
	var c := CombatState.combatant(link.state(), id)
	var gid := ""
	if not (c.get("grappled_by") is Dictionary):
		for t: Variant in _screen_targets():
			if String(t) != id:
				gid = String(t)
				break
	var opts: Dictionary = roll_source.call() if roll_source.is_valid() else {}
	link.check(link.runner.escape(id, gid, opts))


func _end_state(st: String) -> void:
	var act := ""
	for k: Variant in CombatModule.STANDARD_ACTIONS:
		if String(CombatModule.STANDARD_ACTIONS[k]) == st:
			act = String(k)
	link.request(CombatModule.STANDARD, {"id": id, "action": act, "off": true})


## The ticked targets of the battle screen this panel sits in (Help's ally).
var target_source: Callable = Callable()
## The DM's Roll pick for a check made from this panel (the battle screen's), {} for a plain roll.
var roll_source: Callable = Callable()


func _screen_targets() -> Array:
	return target_source.call() if target_source.is_valid() else []


func _ready_action(trigger: LineEdit) -> void:
	if link.request(CombatModule.READY, {"id": id, "trigger": trigger.text}).ok:
		trigger.text = ""


## Grapple and shove: Athletics against the target's Athletics or Acrobatics, in place of one attack; Intimidate:
## Intimidation against the target's Insight, as the action (D3-ENC-01). And the
## standard actions as one click each: Dodge, Disengage, Dash, Hide, Help (the ticked ally); bonus-action
## Disengage / Dash / Hide for Cunning Action or Nimble Escape.
func _contests() -> void:
	var std := HFlowContainer.new()
	std.name = "Standard"
	std.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	add_child(std)
	var c := CombatState.combatant(link.state(), id)
	var tips := {"dodge": "Until its next turn, attacks against it have disadvantage and it has advantage on Dex saves.",
		"disengage": "Its moves this turn provoke no opportunity attacks.", "dash": "Extra movement equal to its speed.",
		"hide": "Rolls Stealth: hidden from anyone whose passive Perception is lower (advantage on its next attack).",
		"help": "The ticked ally has advantage on its next attack roll."}
	for k: String in ["dodge", "disengage", "dash", "hide", "help"]:
		var b := CombatUi.button(k.capitalize(), &"FlatButton", _standard.bind(k, "action"), String(tips[k]))
		b.name = "Std_" + k
		std.add_child(b)
	if CombatRunner.bonus_escape(link.state(), c):
		for k: String in ["disengage", "dash", "hide"]:
			var b := CombatUi.button("%s (bonus)" % k.capitalize(), &"FlatButton", _standard.bind(k, "bonus_action"), "As a bonus action (Cunning Action / Nimble Escape). " + String(tips[k]))
			b.name = "Std_bonus_" + k
			std.add_child(b)
	for st: String in CombatState.states(c):
		var off := CombatUi.button("End %s" % String(CombatState.STATE_LABELS.get(st, st)).to_lower(), &"FlatButton", _end_state.bind(st), "The DM ends it early.")
		std.add_child(off)
	var r := HFlowContainer.new()
	r.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	add_child(r)
	for k: String in ["grapple", "shove_prone", "shove_away", "intimidate"]:
		var label_text := String({"grapple": "Grapple", "shove_prone": "Shove prone", "shove_away": "Shove away", "intimidate": "Intimidate"}[k])
		var tip := "Athletics against the target's Athletics or Acrobatics (their better one). Uses one attack."
		if k == "intimidate":
			tip = "Intimidation against the target's Insight, as its action. What the target does then is your call."
		var b := CombatUi.button(label_text, &"FlatButton", func() -> void: action_chosen.emit(id, {"contest": k, "name": label_text}), tip)
		b.name = "Contest_" + k
		r.add_child(b)


## An SRD monster's id from what the DM typed: its id ("brown_bear") or its name ("Brown Bear").
static func _monster_id(text: String) -> String:
	var t := text.strip_edges().to_lower()
	var guess := t.replace(" ", "_").replace("-", "_")
	if not MonsterStats.entry(guess).is_empty():
		return guess
	for e: Dictionary in MonsterStats.catalog():
		if String(e["name"]).to_lower() == t:
			return String(e["id"])
	return guess
