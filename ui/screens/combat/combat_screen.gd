class_name CombatScreen
extends Screen
## The battle (Phase 8). The DM sets a fight up (party, SRD monsters, map tokens), rolls initiative and runs
## it: the initiative order, the combatant panel with its stat block and attacks, the target box (damage,
## healing, conditions, a save for many), and the combat log with rewind. A player sees the same fight through
## the spoiler firewall (no hidden HP, AC, rolls or combatants), their own turn's pips, and "Your turn!".
##
##   Bus.go(&"combat", {"link": CombatLink.new(store, send, viewer, dice, undo)})
##   (params "play_cue": func(what: String) -> void replaces the Audio autoload, for tests)
## On the live table it runs docked beside the board instead (CombatDock, params "docked": true): one column,
## the order above tabs for the turn, the damage box and the log, and the board stays live underneath.
##
## Common steps take two clicks: tick a target, press an attack. Next turn is one.

## The enemy AI's panel (the monster_ai helper's, optional: a battle never needs it). Loaded by path, so the
## battle works when it isn't there.
const AI_PANEL := "res://ui/screens/combat/ai_turn_panel.gd"

## The AI's suggested move ({map, cells, label}), for the board to draw; {} clears it.
signal ai_preview(preview: Dictionary)

var ai_panel: Control = null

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
## Docked beside the board (CombatDock) rather than a full screen.
var docked := false
## The docked frame: the panel, its header's second row (DM tools) and the body's tabs.
var dock_panel: PanelContainer
var dock_tools: HFlowContainer
var tabs: TabContainer
var _last_current := "(none)"
var _mode := ""
var _adding := false
var _new_fight := false
var _dirty := false


func on_enter() -> void:
	link = params.get("link") as CombatLink
	docked = bool(params.get("docked", false))
	var column: VBoxContainer
	var tools_row: Container
	if docked:
		column = _dock_frame()
		tools_row = dock_tools
	else:
		column = layout_with_bar("Battle")
		tools_row = bar_row
	status_label = CombatUi.label("", &"Muted")
	if docked:
		status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		status_label.clip_text = true
		bar_row.add_child(status_label)
		bar_row.move_child(status_label, 1)
	else:
		bar_row.add_child(status_label)
	settings_row = CombatUi.row()
	tools_row.add_child(settings_row)
	if link != null and link.can_rewind():
		undo_button = CombatUi.button("Undo", &"FlatButton", _undo, "Undo the last step (Redo stays possible).")
		tools_row.add_child(undo_button)
	end_button = CombatUi.button("End fight", &"DangerButton", _end, "Ends the fight and shows the summary (Undo brings it back).")
	end_button.name = "EndFight"
	tools_row.add_child(end_button)
	body = MarginContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var margin := UiTokens.SPACE_2 if docked else UiTokens.SPACE_4
	for side: String in ["left", "right", "top", "bottom"]:
		body.add_theme_constant_override("margin_" + side, margin)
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


## The docked frame: a tray panel filling this control, with a header (title, status, collapse, close) and
## a row of the DM's tools. Returns the column the body goes in. CombatDock adds the collapse and close.
func _dock_frame() -> VBoxContainer:
	dock_panel = PanelContainer.new()
	dock_panel.name = "Dock"
	dock_panel.theme_type_variation = &"HudTray"
	dock_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dock_panel)
	var column := CombatUi.column(UiTokens.SPACE_1)
	dock_panel.add_child(column)
	bar_row = CombatUi.row(UiTokens.SPACE_2)
	column.add_child(bar_row)
	var title := CombatUi.label("Battle", &"H3")
	bar_row.add_child(title)
	dock_tools = HFlowContainer.new()
	dock_tools.name = "Tools"
	dock_tools.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	dock_tools.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	column.add_child(dock_tools)
	return column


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
		if e.type == TableModule.ITEM_ADDED and String(e.payload.get("coll", "")) == "templates" and not e.is_undo() and not e.is_redo():
			_template_targets(String(e.payload.get("map", "")), e.payload.get("item", {}))
			continue
		if e.type != TokenModule.MOVED or e.is_undo() or e.is_redo():
			continue
		var mover := CombatState.by_token(link.store.state, String(e.payload.get("map", "")), String(e.payload.get("id", "")))
		if CombatState.has_state(mover, "disengaged"):
			continue  # Disengage: no opportunity attacks for its moves this turn (D2-SYS-52)
		for op: Dictionary in CombatReach.for_move_event(link.store.state, e.payload):
			# Phase 6.7 (Phase 1 session): a hero's opportunity attack is offered to whoever controls the hero
			# as a reaction prompt (core/combat/combat_reactions.gd); the DM's toast is for monsters and NPCs.
			if not str(CombatState.combatant(link.store.state, String(op["attacker"])).get("character", "")).is_empty():
				continue
			opportunities.append(op)
			if is_inside_tree():
				Bus.toast(String(op["text"]), &"warning", "Attack", _opportunity.bind(op))


## An area template placed on the board during the fight (D2-SYS-55): the combatants it covers become the
## ticked targets (hidden ones too: only the DM's screen does this), ready for one save or one spell.
func _template_targets(map_id: String, item: Variant) -> void:
	if not (item is Dictionary) or tracker == null:
		return
	var ids := CombatRunner.targets_in_template(link.store.state, map_id, item)
	if ids.is_empty():
		return
	tracker.set_targets(ids)
	_on_targets(ids)
	_queue_refresh()
	var names := PackedStringArray()
	for id: Variant in ids:
		names.append(CombatState.name_of(link.store.state, String(id)))
	if is_inside_tree():
		Bus.toast("In the area: %s. Ticked as targets: press the spell or the save." % ", ".join(names), &"info")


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
	tabs = null
	ai_panel = null
	match mode:
		"setup":
			setup = CombatSetupView.new(link, false, docked)
			setup.started.connect(_queue_refresh)
			body.add_child(CombatUi.scroll(setup) if docked else setup)
		"after":
			body.add_child(_summary())
		_:
			if docked:
				_build_docked_fight(mode)
				return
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
				panel.target_source = _ticked
				panel.roll_source = _check_opts
				mid.add_child(CombatUi.scroll(panel))
			var right := CombatUi.column(UiTokens.SPACE_4)
			right.custom_minimum_size.x = 360
			right.size_flags_vertical = Control.SIZE_EXPAND_FILL
			row.add_child(right)
			if link.is_dm():
				ai_panel = _make_ai_panel()
				if ai_panel != null:
					var aic := Screen.card()
					right.add_child(Screen.panel_of(aic))
					aic.add_child(CombatUi.scroll(ai_panel))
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


## The fight in one column beside the board: the order on top, then tabs (the turn's panel, the DM's damage
## and effects box, the log). Adding combatants swaps the tabs for the setup.
func _build_docked_fight(mode: String) -> void:
	var col := CombatUi.column(UiTokens.SPACE_2)
	col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(col)
	tracker = InitiativeTracker.new(link)
	tracker.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tracker.size_flags_stretch_ratio = 0.75
	tracker.custom_minimum_size.y = 200
	col.add_child(tracker)
	tracker.selected.connect(_select)
	tracker.next_pressed.connect(_next_turn)
	tracker.add_pressed.connect(_start_adding)
	tracker.targets_changed.connect(_on_targets)
	if mode == "adding":
		setup = CombatSetupView.new(link, true, true)
		setup.started.connect(_stop_adding)
		setup.cancelled.connect(_stop_adding)
		var sc := CombatUi.scroll(setup)
		sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
		col.add_child(sc)
		return
	tabs = TabContainer.new()
	tabs.name = "Tabs"
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.custom_minimum_size.y = 240
	col.add_child(tabs)
	panel = CombatantPanel.new(link)
	panel.action_chosen.connect(_on_action)
	panel.target_source = _ticked
	panel.roll_source = _check_opts
	var turn := CombatUi.scroll(panel)
	turn.name = "Turn"
	tabs.add_child(turn)
	if link.is_dm():
		target_box = TargetBox.new(link)
		var tb := CombatUi.scroll(target_box)
		tb.name = "Damage & effects"
		tabs.add_child(tb)
		ai_panel = _make_ai_panel()
		if ai_panel != null:
			var ait := CombatUi.scroll(ai_panel)
			ait.name = "Enemy AI"
			tabs.add_child(ait)
	log_view = CombatLogView.new(link)
	log_view.name = "Log"
	tabs.add_child(log_view)


func _refresh_fight(state: Dictionary) -> void:
	var cur := CombatState.current_id(state)
	if not after_hit.is_empty() and String(after_hit.get("turn", "")) != CombatFeatures.turn_key(link.store.state):
		after_hit = {}  # the turn moved on
	if panel != null:
		panel.after_hit = after_hit
	if cur != _last_current:
		_last_current = cur
		if ai_panel != null:
			ai_panel.call(&"on_turn_started", cur)
		if link.is_dm() and not cur.is_empty() and player_away(state, cur):
			_away_turn.call_deferred(cur)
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


## D2-SYS-79: is the hero whose turn it is without anyone at the table to play it (its player dropped and no
## stand-in)? From the host's lobby; false offline. `away_check` (tests) answers instead: Callable(c) -> bool.
var away_check: Callable = Callable()
## "Skip their turns while they're away", the DM's answer to the prompt for this fight.
var skip_away := false


func player_away(state: Dictionary, combatant_id: String) -> bool:
	var c := CombatState.combatant(state, combatant_id)
	if String(c.get("kind", "")) != "pc":
		return false
	if away_check.is_valid():
		return bool(away_check.call(c))
	var net := get_node_or_null(^"/root/Net")
	var lobby: Variant = net.get("lobby") if net != null else null
	if not (lobby is TableLobby):
		return false
	var rec := CombatState.character_of(state, c)
	var seat := CharacterModule.hero_seat(rec) if not rec.is_empty() else ""
	if seat.is_empty():
		return false
	var dms := {}
	for p: Dictionary in (lobby as TableLobby).people():
		if TableLobby.is_dm_role(p.get("role", "")):
			dms[String(p.get("actor", ""))] = true
	for actor: String in (lobby as TableLobby).controllers_of(seat):
		if not dms.has(actor) and actor != HostSession.DM_ACTOR:
			return false
	return true


## A hero's turn came up and nobody is there to play it: skip it (now, or every time while they're away), or
## the DM plays it ("piloted by the DM").
func _away_turn(combatant_id: String) -> void:
	if not is_inside_tree() or CombatState.current_id(link.state()) != combatant_id:
		return
	if skip_away:
		link.check(link.request(CombatModule.NEXT, {}))
		return
	var who := CombatState.name_of(link.state(), combatant_id)
	var d := Confirm.ask("%s's player is away" % who, "It's %s's turn, and their player isn't at the table (no stand-in either). Skip the turn, or play it for them?" % who,
		"Skip their turn", false, "I'll play it")
	d.confirmed.connect(func() -> void:
		link.check(link.request(CombatModule.NEXT, {})))
	if d.confirm_button != null and d.confirm_button.get_parent() != null:
		var always := CombatUi.button("Skip while they're away", &"FlatButton", func() -> void:
			skip_away = true
			d.close(true), "Skips their turns this fight while nobody plays them (you can still act for them).")
		always.name = "SkipAway"
		d.confirm_button.get_parent().add_child(always)


## The first combatant this player plays, or "".
func _mine(state: Dictionary) -> String:
	var me := String(link.viewer.get("id", ""))
	for c: Dictionary in CombatState.in_order(state):
		if String(c.get("owner", "")) == me and not me.is_empty():
			return String(c["id"])
	return ""


const SETTING_LABELS := {"hide_monster_ac": "Hide monsters' AC", "hide_monster_rolls": "Hide monsters' rolls", "hide_monster_hp": "Hide monsters' HP",
	"prompt_riders": "Prompt me for on-hit saves (don't roll them with the attack)", "auto_traits": "Apply monster traits by themselves (Relentless)",
	"nonlethal": "Non-lethal fight (a brawl or a bout): 0 HP knocks out",
	"truce": "Truce: the first attack or spell at the other side breaks it"}
const BOUT_RESTORE_ID := 100


func _fill_settings(state: Dictionary) -> void:
	CombatUi.clear(settings_row)
	if not link.is_dm() or not CombatState.is_active(state):
		return
	var menu := MenuButton.new()
	menu.text = "Table rules ▾"
	menu.flat = false
	menu.custom_minimum_size.y = UiTokens.TARGET_MIN
	menu.tooltip_text = "What players don't see (monsters' AC, HP and rolls: each can be shown in its panel), and whether on-hit saves roll with the attack or wait for you."
	var pop := menu.get_popup()
	var keys: Array[String] = ["hide_monster_ac", "hide_monster_rolls", "hide_monster_hp", "prompt_riders", "auto_traits", "nonlethal", "truce"]
	for i in keys.size():
		pop.add_check_item(String(SETTING_LABELS[keys[i]]), i)
		pop.set_item_checked(i, bool(CombatState.setting(state, keys[i])))
	# A bout (D4-SYS-17): everyone back as the bout found them, in one step.
	if bool(CombatState.setting(state, "nonlethal")):
		pop.add_separator()
		pop.add_item("Next bout: restore everyone (HP as the bout began, knock-outs and yields cleared)", BOUT_RESTORE_ID)
	pop.id_pressed.connect(func(i: int) -> void:
		if i == BOUT_RESTORE_ID:
			link.request(CombatModule.BOUT, {"op": "restore"})
		elif i >= 0 and i < keys.size():
			link.request(CombatModule.SETTINGS, {"key": keys[i], "value": not bool(CombatState.setting(link.state(), keys[i]))}))
	menu.name = "TableRules"
	settings_row.add_child(menu)
	# The next attack: advantage or disadvantage and cover by the DM's call (then back to normal).
	var rp := _picker(ROLL_MODES, ROLL_LABELS, roll_mode, "The next attack rolls with advantage or disadvantage by your call (on top of what the rules give). Back to normal after it.",
		func(m: String) -> void: roll_mode = m)
	rp.name = "RollPick"
	settings_row.add_child(rp)
	var cp := _picker(COVER_MODES, COVER_LABELS, cover_mode, "The target's cover for the next attack: from the walls on the map, or your call (a creature, furniture, a low wall). Half cover +2 AC, three-quarters +5, total: it can't be targeted. Back to the map's after it.",
		func(m: String) -> void: cover_mode = m)
	cp.name = "CoverPick"
	settings_row.add_child(cp)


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
		var given := int(CombatState.root(state).get("xp_awarded", 0))
		if given > 0:
			col.add_child(CombatUi.label("Awarded: %d XP each." % given, &"Muted"))
		elif String(CharacterModule.policy(state).get("levelling", "xp")) == "xp" and int(s["xp_each"]) > 0:
			var give := func() -> void:
				link.request(CombatModule.AWARD, {})
				_queue_refresh()
			var award := CombatUi.button("Award %d XP each" % int(s["xp_each"]), &"PrimaryButton", give,
				"Adds it to each hero's XP (their sheets show when they can level up). Undo takes it back.")
			award.name = "AwardXP"
			col.add_child(award)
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

## The hit a hero may still add to ({actor, target, crit, type, extras, turn}); {} when none.
var after_hit: Dictionary = {}
## The DM's call for the next attack (D2-SYS-81): "normal", "advantage" or "disadvantage", and the cover
## ("auto": from the walls on the map, or "none", "half", "three_quarters", "total"). Back to normal after it.
var roll_mode := "normal"
var cover_mode := "auto"
const ROLL_MODES := ["normal", "advantage", "disadvantage"]
const ROLL_LABELS := {"normal": "Normal roll", "advantage": "Advantage", "disadvantage": "Disadvantage"}
const COVER_MODES := ["auto", "none", "half", "three_quarters", "total"]
const COVER_LABELS := {"auto": "Cover: map", "none": "No cover", "half": "Half cover", "three_quarters": "¾ cover", "total": "Total cover"}


## The DM's Roll pick for the next check (an escape from a grapple); used up like an attack's.
func _check_opts() -> Dictionary:
	var opts := {}
	if roll_mode != "normal":
		opts[roll_mode] = ["the DM's call"]
		roll_mode = "normal"
		_queue_refresh()
	return opts


## The next attack's options from the DM's picks: {"advantage"|"disadvantage": ["DM's call"], "cover"}.
func attack_opts() -> Dictionary:
	var opts := {}
	if roll_mode != "normal":
		opts[roll_mode] = ["the DM's call"]
	if cover_mode != "auto":
		opts["cover"] = cover_mode
	return opts


func _picker(options: Array, labels: Dictionary, current: String, tip: String, on_pick: Callable) -> OptionButton:
	var ob := OptionButton.new()
	ob.custom_minimum_size.y = UiTokens.TARGET_MIN
	ob.tooltip_text = tip
	for i in options.size():
		ob.add_item(String(labels[options[i]]), i)
		if String(options[i]) == current:
			ob.select(i)
	ob.item_selected.connect(func(i: int) -> void: on_pick.call(String(options[i])))
	return ob


func _use_feature(actor_id: String, action: Dictionary) -> void:
	var kind := String(action["feature"])
	if kind in ["second_wind", "action_surge"]:
		if link.check(link.runner.feature(kind, actor_id, actor_id)).ok:
			_queue_refresh()
		return
	if kind == "lay_on_hands":
		var targets: Array = tracker.targets.duplicate() if tracker != null else []
		if targets.is_empty():
			targets = [actor_id]  # on themselves
		for t: Variant in targets:
			if not link.check(link.runner.feature(kind, actor_id, String(t))).ok:
				return
		return
	var opts := {"crit": bool(after_hit.get("crit", false)), "type": String(after_hit.get("type", "piercing")), "level": int(action.get("level", 1)),
		"attack": String(after_hit.get("attack", ""))}
	var r := link.check(link.runner.feature(kind, actor_id, String(action.get("target", after_hit.get("target", ""))), opts))
	if r.ok:
		var left: Array = []
		for e: Variant in after_hit.get("extras", []):
			if String((e as Dictionary)["feature"]) != kind:
				left.append(e)
		after_hit["extras"] = left
		if panel != null:
			panel.after_hit = after_hit
		_queue_refresh()


## A spell from the panel (D2-SYS-13): the ticked creatures are its targets (buffs and healing default to the
## caster; the caster may tick themself for Bless). The preview goes up as a toast.
func _cast_spell(actor_id: String, action: Dictionary) -> void:
	var targets: Array = tracker.targets.duplicate() if tracker != null else []
	if not String(action.get("kind", "")) in ["buff", "heal", "utility"]:
		targets.erase(actor_id)
	var r := link.check(link.runner.cast(actor_id, String(action["spell"]), int(action.get("level", 0)), targets))
	if r.ok:
		_queue_refresh()
		if is_inside_tree():
			Bus.toast(String((r.value as Dictionary).get("preview", "")), &"info")


## Before a hit on a hero lands: when Shield (+5 AC, their reaction) would turn it into a miss and they have it
## ready, the DM asks the player. Yes casts Shield, then the attack resolves against the new AC; No lets it
## land. True when the question was asked (the attack waits for the answer).
func _offer_shield(target_id: String, plan: Dictionary) -> bool:
	var state := link.state()
	var t := CombatState.combatant(state, target_id)
	if not link.is_dm() or not bool(plan.get("hit", false)) or t.is_empty() or not CombatSpells.can_shield(state, t):
		return false
	var roll: Dictionary = (plan.get("payload", {}) as Dictionary).get("roll", {})
	var ac := CombatState.ac(state, t)
	if not CombatSpells.shield_turns(int(roll.get("total", 0)), ac, bool(plan.get("crit", false))):
		return false
	var d := Confirm.ask("Shield?", "%s is hit: %d against AC %d. With Shield (a reaction and a 1st-level slot) the AC is %d until the start of their next turn, and this attack misses." % [
		t.get("name", ""), int(roll.get("total", 0)), ac, ac + 5], "Cast Shield", false, "Take the hit")
	d.confirmed.connect(func() -> void:
		if link.check(link.runner.cast(target_id, "shield", CombatSpells.shield_slot(link.state(), t), [target_id])).ok:
			link.check(link.runner.send_plan(plan))
		_queue_refresh())
	d.cancelled.connect(func() -> void:
		link.check(link.runner.send_plan(plan))
		_queue_refresh())
	return true


## A melee hit on a monster that can Parry (+2 or +3 AC, its reaction) and that the bonus would turn: ask the DM.
func _offer_parry(target_id: String, plan: Dictionary) -> bool:
	var state := link.state()
	var t := CombatState.combatant(state, target_id)
	var payload: Dictionary = plan.get("payload", {})
	var melee := String((payload.get("action", {}) as Dictionary).get("kind", "")).begins_with("melee")
	if not link.is_dm() or not bool(plan.get("hit", false)) or t.is_empty() or String(t.get("kind", "")) == "pc":
		return false
	var bonus := CombatFeatures.parry_bonus(t)
	var roll: Dictionary = payload.get("roll", {})
	var ac := CombatState.ac(state, t)
	if not CombatFeatures.parry_turns(int(roll.get("total", 0)), ac, bonus, bool(plan.get("crit", false)), melee):
		return false
	var d := Confirm.ask("Parry?", "%s is hit: %d against AC %d. Parrying (its reaction) adds %d, so this attack misses." % [
		t.get("name", ""), int(roll.get("total", 0)), ac, bonus], "Parry", false, "Take the hit")
	d.confirmed.connect(func() -> void:
		var parried := plan.duplicate(true)
		(parried["payload"] as Dictionary)["parry"] = bonus
		link.check(link.runner.send_plan(parried))
		_queue_refresh())
	d.cancelled.connect(func() -> void:
		link.check(link.runner.send_plan(plan))
		_queue_refresh())
	return true


## Redirect Attack (D2-SYS-80): before an attack on a creature with that reaction is rolled, the DM may have it
## swap places with an ally of its kind within 5 feet, who becomes the target. True when the dialog took over
## this target's attack (it rolls the attack itself, against whichever creature the DM chose).
func _offer_redirect(actor_id: String, target_id: String, action: Dictionary, opts: Dictionary) -> bool:
	var state := link.state()
	var t := CombatState.combatant(state, target_id)
	if not link.is_dm() or t.is_empty():
		return false
	var allies := CombatFeatures.redirect_allies(state, t)
	if allies.is_empty():
		return false
	var ally_id := String(allies[0].get("id", ""))
	var d := Confirm.ask("Redirect Attack?", "%s is targeted. With its reaction it can swap places with %s, who becomes the target." % [
		t.get("name", ""), allies[0].get("name", "")], "Redirect", false, "Take the attack")
	d.confirmed.connect(func() -> void:
		if link.check(link.runner.redirect(target_id, ally_id)).ok:
			_attack_one(actor_id, ally_id, action, opts)
		_queue_refresh())
	d.cancelled.connect(func() -> void:
		_attack_one(actor_id, target_id, action, opts)
		_queue_refresh())
	return true


## One attack, planned and sent (with the Shield and Parry offers), for the dialogs that come before the roll.
func _attack_one(actor_id: String, target_id: String, action: Dictionary, opts: Dictionary) -> void:
	var planned := link.check(link.runner.plan_attack(actor_id, target_id, action, opts))
	if not planned.ok or _offer_shield(target_id, planned.value) or _offer_parry(target_id, planned.value):
		return
	var r := link.check(link.runner.send_plan(planned.value))
	if r.ok and is_inside_tree():
		Bus.toast(String((planned.value as Dictionary).get("preview", "")), &"info")


func _ticked() -> Array:
	return tracker.targets.duplicate() if tracker != null else []


func _select(id: String) -> void:
	selected_id = id
	if ai_panel != null:
		ai_panel.call(&"select", id)
	_queue_refresh()


## The monster AI helper's panel for the DM, or null (players, or no AI module in this build).
func _make_ai_panel() -> Control:
	if not link.is_dm() or not ResourceLoader.exists(AI_PANEL):
		return null
	var p: Control = (load(AI_PANEL) as GDScript).new(link)
	p.connect(&"preview_changed", func(pv: Dictionary) -> void: ai_preview.emit(pv))
	return p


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


## An action from the panel: an attack against each ticked target, or one save for all of them; a class
## feature after a hit (Sneak Attack, Divine Smite) or Lay on Hands.
func _on_action(actor_id: String, action: Dictionary) -> void:
	if action.has("feature"):
		_use_feature(actor_id, action)
		return
	if action.has("spell"):
		_cast_spell(actor_id, action)
		return
	var targets: Array = tracker.targets.duplicate() if tracker != null else []
	targets.erase(actor_id)
	if targets.is_empty():
		_on_refused("Tick who %s targets in the order first." % CombatState.name_of(link.state(), actor_id))
		return
	if action.has("contest"):
		var mode := attack_opts()  # the DM's Roll pick counts for the grappler's or shover's check too
		roll_mode = "normal"
		for t: Variant in targets:
			if not link.check(link.runner.contest(actor_id, String(t), String(action["contest"]), mode)).ok:
				break
		_queue_refresh()
		return
	if action.has("attack"):
		var previews := PackedStringArray()
		after_hit = {}
		var opts := attack_opts()
		for t: Variant in targets:
			# A goblin boss targeted may swap places with a goblin next to it first (Redirect Attack, its reaction).
			if _offer_redirect(actor_id, String(t), action, opts):
				continue
			# A hit a hero could turn with Shield (+5 AC, a reaction): ask before it lands.
			var planned := link.check(link.runner.plan_attack(actor_id, String(t), action, opts))
			if not planned.ok:
				return
			if _offer_shield(String(t), planned.value) or _offer_parry(String(t), planned.value):
				continue
			if not link.check(link.runner.send_plan(planned.value)).ok:
				return
			var plan: Dictionary = planned.value
			previews.append(String(plan.get("preview", "")))
			if bool(plan.get("hit", false)):
				# What the hero may add to this hit: offered in the panel until used or the turn moves on.
				var extras := link.runner.extras_after_hit(actor_id, String(t), plan, action)
				if not extras.is_empty():
					var dmg: Array = action.get("damage", [])
					after_hit = {"actor": actor_id, "target": String(t), "crit": bool(plan.get("crit", false)), "extras": extras, "attack": String(action.get("name", "")),
						"type": String((dmg[0] as Dictionary).get("type", "piercing")) if not dmg.is_empty() else "piercing",
						"turn": CombatFeatures.turn_key(link.store.state)}
		roll_mode = "normal"  # the DM's call was for this attack
		cover_mode = "auto"
		if panel != null:
			panel.after_hit = after_hit
			_queue_refresh()
		if is_inside_tree() and not previews.is_empty():
			Bus.toast("\n".join(previews), &"info")
		return
	if action.has("save"):
		var c := CombatState.combatant(link.state(), actor_id)
		link.check(link.runner.save(targets, CombatRunner.save_spec_for(c, action)))
		return
	_on_refused("%s has no attack roll or save: use the damage box." % action.get("name", "That"))
