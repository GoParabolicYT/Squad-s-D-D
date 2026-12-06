class_name CombatScreen
extends Screen
## The battle (Phase 8). The DM sets a fight up (party, SRD monsters, map tokens), rolls initiative and runs
## it: the initiative order, the combatant panel with its stat block and attacks, the target box (damage,
## healing, conditions, a save for many), and the combat log with rewind. A player sees the same fight through
## the spoiler firewall (no hidden HP, AC, rolls or combatants), their own turn's pips, and "Your turn!".
##
##   Bus.go(&"combat", {"link": CombatLink.new(store, send, viewer, dice, undo)})
##   (params "play_cue": func(what: String) -> void replaces the Audio autoload, for tests)
##
## Common steps take two clicks: tick a target, press an attack. Next turn is one.

var link: CombatLink
var presenter: CombatPresenter
var body: MarginContainer
var banner: YourTurnBanner
var status_label: Label
var settings_row: HBoxContainer
var end_button: Button
var undo_button: Button

var tracker: InitiativeTracker
var panel: CombatantPanel
var target_box: TargetBox
var log_view: CombatLogView
var setup: CombatSetupView

var selected_id := ""
var _last_current := "(none)"
var _mode := ""
var _adding := false
var _new_fight := false
var _dirty := false


func on_enter() -> void:
	link = params.get("link") as CombatLink
	var column := layout_with_bar("Battle")
	status_label = CombatUi.label("", &"Muted")
	bar_row.add_child(status_label)
	settings_row = CombatUi.row()
	bar_row.add_child(settings_row)
	if link != null and link.can_rewind():
		undo_button = CombatUi.button("Undo", &"FlatButton", _undo, "Undo the last step (Redo stays possible).")
		bar_row.add_child(undo_button)
	end_button = CombatUi.button("End fight", &"DangerButton", _end, "Ends the fight and shows the summary (Undo brings it back).")
	end_button.name = "EndFight"
	bar_row.add_child(end_button)
	body = MarginContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right", "top", "bottom"]:
		body.add_theme_constant_override("margin_" + side, UiTokens.SPACE_4)
	column.add_child(body)
	banner = YourTurnBanner.new()
	add_child(banner)
	if link == null:
		body.add_child(CombatUi.label("This screen needs a table to show a fight.", &"Muted"))
		end_button.visible = false
		return
	presenter = CombatPresenter.new()
	if params.get("play_cue") is Callable:
		presenter.play_cue = params["play_cue"]
	add_child(presenter)
	presenter.bind(link.store, link.viewer)
	presenter.your_turn.connect(_on_your_turn)
	link.changed.connect(_queue_refresh)
	link.refused.connect(_on_refused)
	link.applied.connect(_on_events)
	_refresh()


func on_exit() -> void:
	if link != null:
		if link.changed.is_connected(_queue_refresh):
			link.changed.disconnect(_queue_refresh)
		if link.refused.is_connected(_on_refused):
			link.refused.disconnect(_on_refused)
		if link.applied.is_connected(_on_events):
			link.applied.disconnect(_on_events)


func _exit_tree() -> void:
	on_exit()


func _queue_refresh() -> void:
	if _dirty:
		return
	_dirty = true
	_refresh.call_deferred()


func _on_refused(message: String) -> void:
	if is_inside_tree():
		Bus.toast(message, &"warning")


## The DM hears about opportunity attacks as tokens move: a toast with "Attack" (the attacker's first melee
## attack against the mover, spending its reaction).
var opportunities: Array[Dictionary] = []


func _on_events(events: Array[GameEvent]) -> void:
	if not link.is_dm() or not CombatState.is_active(link.store.state):
		return
	for e: GameEvent in events:
		if e.type != TokenModule.MOVED or e.is_undo() or e.is_redo():
			continue
		for op: Dictionary in CombatReach.for_move_event(link.store.state, e.payload):
			# Phase 6.7 (Phase 1 session): a hero's opportunity attack is offered to whoever controls the hero
			# as a reaction prompt (core/combat/combat_reactions.gd); the DM's toast is for monsters and NPCs.
			if not str(CombatState.combatant(link.store.state, String(op["attacker"])).get("character", "")).is_empty():
				continue
			opportunities.append(op)
			if is_inside_tree():
				Bus.toast(String(op["text"]), &"warning", "Attack", _opportunity.bind(op))


func _opportunity(op: Dictionary) -> void:
	var state := link.store.state
	var a := CombatState.combatant(state, String(op["attacker"]))
	for act: Dictionary in CombatRunner.actions_for(state, a):
		var atk: Dictionary = act.get("attack", {})
		if not atk.is_empty() and String(atk.get("kind", "melee")).begins_with("melee"):
			link.check(link.runner.attack(String(op["attacker"]), String(op["target"]), act, {"spend": "reaction"}))
			return
	_on_refused("%s has no melee attack to make." % a.get("name", "It"))


func _on_your_turn(combatant_id: String) -> void:
	banner.show_turn(CombatState.name_of(link.state(), combatant_id))


# ------------------------------------------------------------------------------------------------ views

func _refresh() -> void:
	_dirty = false
	if link == null:
		return
	var state := link.state()
	var active := CombatState.is_active(state)
	var dm := link.is_dm()
	var mode := "fight" if active else ("setup" if dm and (_new_fight or not bool(CombatState.root(state).get("ended", false))) else "after")
	if active:
		_new_fight = false
	if active and _adding:
		mode = "adding"
	end_button.visible = dm and active
	_fill_settings(state)
	if mode != _mode:
		_mode = mode
		_build(mode)
	match mode:
		"fight", "adding":
			_refresh_fight(state)
		"after":
			pass
	if active:
		var cur := CombatState.current(state)
		status_label.text = "Round %d · %s" % [CombatState.round_number(state), ("%s's turn" % cur.get("name", "")) if not cur.is_empty() else "between turns"]
	else:
		status_label.text = "No fight right now" if not bool(CombatState.root(state).get("ended", false)) else "The fight is over"


func _build(mode: String) -> void:
	CombatUi.clear(body)
	tracker = null
	panel = null
	target_box = null
	log_view = null
	setup = null
	match mode:
		"setup":
			setup = CombatSetupView.new(link)
			setup.started.connect(_queue_refresh)
			body.add_child(setup)
		"after":
			body.add_child(_summary())
		_:
			var row := CombatUi.row(UiTokens.SPACE_4)
			body.add_child(row)
			var left := Screen.card()
			var lp := Screen.panel_of(left)
			lp.custom_minimum_size.x = 320
			lp.size_flags_vertical = Control.SIZE_EXPAND_FILL
			row.add_child(lp)
			tracker = InitiativeTracker.new(link)
			tracker.size_flags_vertical = Control.SIZE_EXPAND_FILL
			left.add_child(tracker)
			tracker.selected.connect(_select)
			tracker.next_pressed.connect(_next_turn)
			tracker.add_pressed.connect(_start_adding)
			tracker.targets_changed.connect(_on_targets)
			var mid := Screen.card()
			var mp := Screen.panel_of(mid)
			mp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			mp.size_flags_vertical = Control.SIZE_EXPAND_FILL
			row.add_child(mp)
			if mode == "adding":
				setup = CombatSetupView.new(link, true)
				setup.started.connect(_stop_adding)
				setup.cancelled.connect(_stop_adding)
				mid.add_child(setup)
			else:
				panel = CombatantPanel.new(link)
				panel.action_chosen.connect(_on_action)
				mid.add_child(CombatUi.scroll(panel))
			var right := CombatUi.column(UiTokens.SPACE_4)
			right.custom_minimum_size.x = 360
			right.size_flags_vertical = Control.SIZE_EXPAND_FILL
			row.add_child(right)
			if link.is_dm():
				var tb := Screen.card()
				var tbp := Screen.panel_of(tb)
				tbp.size_flags_vertical = Control.SIZE_EXPAND_FILL
				right.add_child(tbp)
				target_box = TargetBox.new(link)
				tb.add_child(CombatUi.scroll(target_box))
			var lg := Screen.card()
			var lgp := Screen.panel_of(lg)
			lgp.size_flags_vertical = Control.SIZE_EXPAND_FILL
			right.add_child(lgp)
			log_view = CombatLogView.new(link)
			lg.add_child(log_view)


func _refresh_fight(state: Dictionary) -> void:
	var cur := CombatState.current_id(state)
	if cur != _last_current:
		_last_current = cur
		var mine := _mine(state)
		selected_id = cur if link.is_dm() or mine.is_empty() else mine
	if CombatState.combatant(state, selected_id).is_empty():
		selected_id = cur
	if tracker != null:
		tracker.selected_id = selected_id
		tracker.refresh()
	if panel != null:
		panel.show_combatant(selected_id)
	if target_box != null:
		target_box.set_targets(tracker.targets if tracker != null else [])
	if log_view != null:
		log_view.refresh()


## The first combatant this player plays, or "".
func _mine(state: Dictionary) -> String:
	var me := String(link.viewer.get("id", ""))
	for c: Dictionary in CombatState.in_order(state):
		if String(c.get("owner", "")) == me and not me.is_empty():
			return String(c["id"])
	return ""


const SETTING_LABELS := {"hide_monster_ac": "Hide monsters' AC", "hide_monster_rolls": "Hide monsters' rolls", "hide_monster_hp": "Hide monsters' HP"}


func _fill_settings(state: Dictionary) -> void:
	CombatUi.clear(settings_row)
	if not link.is_dm() or not CombatState.is_active(state):
		return
	var menu := MenuButton.new()
	menu.text = "Hidden from players ▾"
	menu.flat = false
	menu.custom_minimum_size.y = UiTokens.TARGET_MIN
	menu.tooltip_text = "What players don't see: monsters' AC and HP (each can be shown in its panel) and their rolls (players see the outcome, not the number)."
	var pop := menu.get_popup()
	var keys: Array[String] = ["hide_monster_ac", "hide_monster_rolls", "hide_monster_hp"]
	for i in keys.size():
		pop.add_check_item(String(SETTING_LABELS[keys[i]]), i)
		pop.set_item_checked(i, bool(CombatState.setting(state, keys[i])))
	pop.id_pressed.connect(func(i: int) -> void: link.request(CombatModule.SETTINGS, {"key": keys[i], "value": not bool(CombatState.setting(link.state(), keys[i]))}))
	settings_row.add_child(menu)


func _summary() -> Control:
	var state := link.state()
	var s := CombatView.summary(state)
	var col := Screen.card("The fight is over")
	var outer := CombatUi.column(UiTokens.SPACE_4)
	outer.add_child(Screen.panel_of(col))
	var rounds := int(s["rounds"])
	col.add_child(CombatUi.label("%d round%s." % [rounds, "" if rounds == 1 else "s"], &"H3"))
	if link.is_dm() and int(s["xp"]) > 0:
		col.add_child(CombatUi.label("%d XP from the defeated, %d each for %d in the party." % [int(s["xp"]), int(s["xp_each"]), int(s["party_size"])], &"", true))
	var grid := GridContainer.new()
	grid.columns = 5
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_5)
	col.add_child(grid)
	for h: String in ["", "Damage dealt", "Damage taken", "Critical hits", "Downed"]:
		grid.add_child(CombatUi.label(h, &"Caption"))
	for rw: Dictionary in s["rows"]:
		grid.add_child(CombatUi.label(String(rw["name"]) + ("  (defeated)" if bool(rw["defeated"]) else "")))
		for k: String in ["dealt", "taken", "crits", "downed"]:
			grid.add_child(CombatUi.label(str(int(rw[k]))))
	if link.is_dm():
		var again := CombatUi.button("Set up a new fight", &"PrimaryButton", _set_up_new)
		again.name = "NewFight"
		col.add_child(again)
	var lg := Screen.card()
	outer.add_child(Screen.panel_of(lg))
	log_view = CombatLogView.new(link)
	log_view.custom_minimum_size.y = 260
	lg.add_child(log_view)
	log_view.refresh()
	return CombatUi.scroll(outer)


# ------------------------------------------------------------------------------------------------ actions

func _select(id: String) -> void:
	selected_id = id
	_queue_refresh()


func _on_targets(ids: Array) -> void:
	if target_box != null:
		target_box.set_targets(ids)


func _next_turn() -> void:
	if link.is_dm():
		link.check(link.runner.next_turn())
	else:
		link.request(CombatModule.NEXT, {})


func _set_up_new() -> void:
	_new_fight = true
	_queue_refresh()


func _start_adding() -> void:
	_adding = true
	_queue_refresh()


func _stop_adding() -> void:
	_adding = false
	_queue_refresh()


func _end() -> void:
	if link.request(CombatModule.END, {}).ok and link.can_rewind() and is_inside_tree():
		Bus.toast("The fight is over.", &"info", "Undo", _undo)


func _undo() -> void:
	if link.undo.is_valid():
		var r: Variant = link.undo.call()
		if r is Result and not (r as Result).ok:
			_on_refused((r as Result).message)


## An action from the panel: an attack against each ticked target, or one save for all of them.
func _on_action(actor_id: String, action: Dictionary) -> void:
	var targets: Array = tracker.targets.duplicate() if tracker != null else []
	targets.erase(actor_id)
	if targets.is_empty():
		_on_refused("Tick who %s targets in the order first." % CombatState.name_of(link.state(), actor_id))
		return
	if action.has("contest"):
		for t: Variant in targets:
			if not link.check(link.runner.contest(actor_id, String(t), String(action["contest"]))).ok:
				return
		return
	if action.has("attack"):
		var previews := PackedStringArray()
		for t: Variant in targets:
			var r := link.check(link.runner.attack(actor_id, String(t), action))
			if not r.ok:
				return
			previews.append(String((r.value as Dictionary).get("preview", "")))
		if is_inside_tree() and not previews.is_empty():
			Bus.toast("\n".join(previews), &"info")
		return
	if action.has("save"):
		var c := CombatState.combatant(link.state(), actor_id)
		link.check(link.runner.save(targets, CombatRunner.save_spec_for(c, action)))
		return
	_on_refused("%s has no attack roll or save: use the damage box." % action.get("name", "That"))
