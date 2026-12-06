class_name AiTurnPanel
extends VBoxContainer
## The DM's enemy-AI panel in the battle (D2-AI-01, -05, -06): the battle's mode (Auto, Suggest, Manual), the
## mode of the creature whose turn it is (or the one picked in the order), its plan with reasons, and the
## buttons: Run, Run group, Hold (take over), Skip, Other target, Another idea, a profile override and the
## morale save. Under Auto the turn plays one step per beat so the table can follow; Hold stops it before
## its next step. Built only for the DM: players never see any of it.
##
##   var ai := AiTurnPanel.new(link)          # link: the screen's CombatLink (DM)
##   ai.preview_changed.connect(board.show_ai_preview)   # optional: draw the path and the target ring
##   column.add_child(ai)
##   ai.select(id)                            # the DM clicked a row or a token: show that creature's mode

## {"map", "actor", "token", "cells": [[x, y]], "target", "target_token", "label", "status"} or {} (hide it).
signal preview_changed(preview: Dictionary)

const MODE_LABELS := {"auto": "Auto", "suggest": "Suggest", "manual": "Manual"}
const MODE_TIPS := {"auto": "The AI plays this enemy's turns; Hold stops it and hands the turn to you.",
	"suggest": "The AI proposes the turn; you Run it, change it, or Skip and play it yourself.",
	"manual": "No AI: you move, attack and roll everything yourself."}
const STATUS_WORDS := {"idle": "", "manual": "Manual: you play this turn.", "waiting": "Suggestion ready: Run it, change it, or Skip.",
	"running": "The AI is playing this turn…", "held": "Held: this turn is yours to play.", "done": "The AI has played this turn.",
	"asking": "Waiting for the hero's answer: Shield?"}

## The DM's AI per table (store instance id -> {"control", "turns", "director", "driver"}): the battle screen
## rebuilds its panels often, and the docked battle and the full battle screen each make their own link to
## the same table, so every DM panel shares one AI: the modes the DM picked survive, one step counter, one
## Hold, the turn ended once. Only one panel (the "driver", the last one shown) plays the steps on its timer.
static var _shared: Dictionary = {}
## Where the DM's PC keeps the AI modes per fight (AiControl.store), so a restart mid-fight keeps them; "" turns
## it off (tests).
static var modes_path := "user://ai_modes.json"

var link: CombatLink
var control: AiControl
var turns: AiTurnRunner
var director: AiDirector
var picked_id := ""
var timer: Timer
var _dirty := false
var _last_preview := {}
var _key := 0
var _ask_dialog: ConfirmDialog = null


func _init(combat_link: CombatLink, ai_control: AiControl = null) -> void:
	link = combat_link
	_key = combat_link.store.get_instance_id() if combat_link.store != null else 0
	var shared := ai_control == null and combat_link.is_dm() and _key != 0
	if shared and _shared.has(_key):
		var sh: Dictionary = _shared[_key]
		control = sh["control"]
		turns = sh["turns"]
		director = sh["director"]
	else:
		control = ai_control if ai_control != null else AiControl.new()
		# not bound to this panel: the shared director outlives it
		var read := func() -> Dictionary: return combat_link.store.state
		var ender := func() -> Result: return combat_link.check(combat_link.runner.next_turn())
		turns = AiTurnRunner.new(combat_link.runner, read, combat_link.request)
		turns.ask_shield = true  # the DM's screen asks the hero, as on the DM's own attacks
		director = AiDirector.new(control, turns, read, ender)
		if shared:
			_shared[_key] = {"control": control, "turns": turns, "director": director, "driver": 0}
	name = "AiTurnPanel"
	add_theme_constant_override("separation", UiTokens.SPACE_2)
	timer = Timer.new()
	timer.one_shot = true
	timer.timeout.connect(_on_tick)
	add_child(timer)
	if link.is_dm():
		link.changed.connect(_queue_refresh)
	visible = link.is_dm()


func _ready() -> void:
	if _shared.has(_key) and link.is_dm():
		(_shared[_key] as Dictionary)["driver"] = get_instance_id()
	if link.is_dm():
		_register_actions()
	_refresh()


## The AI's controls in the DM's action tree (Battle ▸ Enemy AI ...), bound to this panel: the whole battle
## or the enemy whose turn it is, Auto / Suggest / Manual, pause, hold. They replace the "coming" entry.
func _register_actions() -> void:
	# the DM only (the catalog checks "when", not the role), and only during a fight
	var dm_fight := func(c: Dictionary) -> bool: return String(c.get("role", "")) == "dm" and bool(c.get("fight", false))
	var dm := {"roles": "dm", "help": "combat.ai_modes", "when": dm_fight}
	Actions.add("Battle/Enemy AI: Auto, Suggest or Manual", "Shows the Enemy AI panel: the battle's mode, the enemy whose turn it is, its plan and why.",
		_show_me, dm.merged({"keywords": ["ai", "auto", "manual", "suggest", "control monster", "enemy ai"]}))
	Actions.add("Battle/Enemy AI: every enemy on Auto", String(MODE_TIPS["auto"]), _set_mode.bind("all", AiControl.AUTO),
		dm.merged({"keywords": ["ai", "auto", "automatic", "monsters act alone"]}))
	Actions.add("Battle/Enemy AI: every enemy on Suggest", String(MODE_TIPS["suggest"]), _set_mode.bind("all", AiControl.SUGGEST),
		dm.merged({"keywords": ["ai", "suggest", "approve", "assist"]}))
	Actions.add("Battle/Enemy AI: every enemy by hand (Manual)", String(MODE_TIPS["manual"]), _set_mode.bind("all", AiControl.MANUAL),
		dm.merged({"keywords": ["ai", "manual", "off", "by hand", "control monster"]}))
	Actions.add("Battle/Enemy AI: take this enemy by hand", "The enemy whose turn it is goes Manual: you play it until you give it back.",
		_current_to.bind(AiControl.MANUAL), dm.merged({"keywords": ["take over", "manual", "control monster", "this monster"]}))
	Actions.add("Battle/Enemy AI: let the AI play this enemy", "The enemy whose turn it is goes Auto: the AI plays it now and on its next turns.",
		_current_to.bind(AiControl.AUTO), dm.merged({"keywords": ["auto", "ai", "this monster"]}))
	Actions.add("Battle/Enemy AI: hold this turn", "Stops the AI before its next step: the rest of this turn is yours.", _hold,
		dm.merged({"keywords": ["hold", "stop", "take over", "pause"]}))
	Actions.add("Battle/Enemy AI: pause or resume", "Pauses every AI turn where it is, or lets it carry on.", _toggle_pause,
		dm.merged({"keywords": ["pause", "resume", "stop ai"]}))


## "Show me": bring this panel into view (its tab, when docked).
func _show_me() -> void:
	var p: Node = get_parent()
	while p != null:
		if p is TabContainer:
			var tabs := p as TabContainer
			for i in tabs.get_tab_count():
				if tabs.get_tab_control(i).is_ancestor_of(self):
					tabs.current_tab = i
			break
		p = p.get_parent()
	_queue_refresh()


## Sets the mode of the enemy whose turn it is (heroes stay with their players).
func _current_to(mode: String) -> void:
	var cur := CombatState.current(link.store.state)
	if cur.is_empty() or String(cur.get("kind", "")) == "pc":
		return
	_set_mode("c:" + String(cur.get("id", "")), mode)


func _exit_tree() -> void:
	if link != null and link.changed.is_connected(_queue_refresh):
		link.changed.disconnect(_queue_refresh)
	if _shared.has(_key) and int((_shared[_key] as Dictionary).get("driver", 0)) == get_instance_id():
		(_shared[_key] as Dictionary)["driver"] = 0


## Does this panel play the AI's steps? The driver does; when it's gone or hidden, the first one to ask
## takes over. A panel with its own control (not shared) always drives itself.
func _driving() -> bool:
	if not _shared.has(_key) or not link.is_dm():
		return true
	var sh: Dictionary = _shared[_key]
	if (sh["director"] as Object) != director:
		return true
	var d := int(sh.get("driver", 0))
	if d == get_instance_id():
		return true
	var other: Object = instance_from_id(d) if d != 0 else null
	if other == null or not (other is Node) or not (other as Node).is_inside_tree() or not (other as Node).is_visible_in_tree():
		if is_visible_in_tree():
			sh["driver"] = get_instance_id()
			return true
	return false


## Show this creature's mode (the DM clicked its row in the order or its token on the board).
func select(id: String) -> void:
	picked_id = id
	_queue_refresh()


## The battle screen calls this when a turn starts (and it's harmless to call on every change).
func on_turn_started(_id: String = "") -> void:
	_queue_refresh()


func _queue_refresh() -> void:
	if _dirty:
		return
	_dirty = true
	_refresh.call_deferred()


func _refresh() -> void:
	_dirty = false
	if link == null or not link.is_dm() or not is_inside_tree():
		return
	# a click in progress keeps its button: rebuild once the mouse is let go
	if is_visible_in_tree() and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and get_global_rect().has_point(get_global_mouse_position()):
		get_tree().create_timer(0.12).timeout.connect(_queue_refresh)
		return
	_restore_modes()
	var status := director.sync()
	_build(status)
	_schedule()
	_maybe_ask()
	var pv := director.preview()
	if pv != _last_preview:
		_last_preview = pv
		preview_changed.emit(pv)


func _schedule() -> void:
	if director.status == AiDirector.RUNNING and not control.paused and timer.is_stopped() and _driving():
		timer.start(maxf(0.05, float(control.step_delay_ms) / 1000.0))


func _on_tick() -> void:
	if not _driving():
		_queue_refresh()
		return
	var r := director.tick()
	if not r.ok:
		link.check(r)
	_queue_refresh()


# ------------------------------------------------------------------------------------------------ the view

func _build(status: String) -> void:
	for c: Node in get_children():
		if c != timer:
			remove_child(c)
			c.queue_free()
	var state := link.store.state
	var head := CombatUi.row(UiTokens.SPACE_2)
	add_child(head)
	head.add_child(CombatUi.label("Enemy AI", &"H3"))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	head.add_child(CombatUi.label("Battle:", &"Muted"))
	var modes: Array = ["auto", "suggest", "manual"]
	var labels: Array = ["Auto", "Suggest", "Manual"]
	var battle := CombatUi.option(modes, labels, maxi(modes.find(control.battle_mode()), 0))
	battle.name = "BattleMode"
	battle.tooltip_text = "How the AI plays every enemy in this battle (each enemy can be switched on its own below)."
	battle.item_selected.connect(func(i: int) -> void: _set_mode("all", String(modes[i])))
	head.add_child(battle)
	var pause := CombatUi.button("Resume AI" if control.paused else "Pause AI", &"FlatButton", _toggle_pause, "Stops every AI turn where it is until you resume.")
	pause.name = "PauseAi"
	head.add_child(pause)
	if not CombatState.is_active(state):
		add_child(CombatUi.label("No fight right now.", &"Muted"))
		return
	var cur := CombatState.current(state)
	if not picked_id.is_empty() and picked_id != String(cur.get("id", "")):
		var pc := CombatState.combatant(state, picked_id)
		if not pc.is_empty():
			add_child(_mode_row(pc, false))
	if cur.is_empty():
		return
	add_child(_mode_row(cur, true))
	if String(cur.get("kind", "")) == "pc":
		add_child(CombatUi.label("%s is a hero: the player plays it." % cur.get("name", ""), &"Muted", true))
		return
	var words := String(STATUS_WORDS.get(status, ""))
	if control.paused and status == AiDirector.RUNNING:
		words = "Paused."
	if not words.is_empty():
		var st := CombatUi.label(words, &"", true)
		st.name = "AiStatus"
		add_child(st)
	if status in [AiDirector.MANUAL, AiDirector.IDLE]:
		return
	_plan_view(cur)


## "Goblin 2 · Auto (this creature)" with the three mode buttons and "Follow battle".
func _mode_row(c: Dictionary, current: bool) -> Control:
	var col := CombatUi.column(UiTokens.SPACE_1)
	var mode := control.mode_for(c)
	var src := control.mode_source(c)
	var where := {"creature": "set for this creature", "group": "set for its group", "kind": "set for its kind", "battle": "the battle's mode"}
	var title := "%s%s · %s (%s)" % ["Now: " if current else "Picked: ", c.get("name", ""), MODE_LABELS.get(mode, mode), where.get(src, "")]
	if String(c.get("kind", "")) == "pc":
		title = "%s%s · played by its player" % ["Now: " if current else "Picked: ", c.get("name", "")]
		col.add_child(CombatUi.label(title, &"", true))
		return col
	if bool(c.get("lair", false)):
		# the lair is never the AI's (AiControl.mode_for): no mode buttons that would do nothing
		title = "%s%s · lair actions: you play them" % ["Now: " if current else "Picked: ", c.get("name", "")]
		col.add_child(CombatUi.label(title, &"", true))
		return col
	col.add_child(CombatUi.label(title, &"", true))
	var row := CombatUi.row(UiTokens.SPACE_1)
	col.add_child(row)
	var id := String(c.get("id", ""))
	for m: String in ["auto", "suggest", "manual"]:
		var b := CombatUi.button(String(MODE_LABELS[m]), &"PrimaryButton" if m == mode else &"FlatButton", _set_mode.bind("c:" + id, m), String(MODE_TIPS[m]))
		b.name = "Mode_%s_%s" % [m, "now" if current else "picked"]
		row.add_child(b)
	if src != "battle":
		var tips := {"creature": "Drop this creature's own mode.", "group": "Drop its group's mode: the whole group follows the battle.",
			"kind": "Drop the mode set for every creature of its kind: they follow the battle."}
		row.add_child(CombatUi.button("Follow battle", &"FlatButton", _clear_mode.bind(c), String(tips.get(src, ""))))
	var g := String(c.get("group", ""))
	if not g.is_empty():
		row.add_child(CombatUi.button("Whole group: %s" % MODE_LABELS.get(mode, mode), &"FlatButton", _set_mode.bind("g:" + g, mode), "Give every creature of its group this mode."))
	return col


func _plan_view(cur: Dictionary) -> void:
	var p := director.plan
	if p.is_empty():
		return
	var summary := CombatUi.label(String(p.get("summary", "")), &"", true)
	summary.name = "AiSummary"
	add_child(summary)
	var reasons: Array = p.get("reasons", [])
	if not reasons.is_empty():
		add_child(CombatUi.label("Why: " + " ".join(PackedStringArray(reasons)), &"Muted", true))
	var steps: Array = p.get("steps", [])
	for i in steps.size():
		var st: Dictionary = steps[i]
		var mark := "✓ " if i < director.step else ("▶ " if i == director.step and director.status == AiDirector.RUNNING else "· ")
		add_child(CombatUi.label(mark + String(st.get("text", "")), &"Caption" if i < director.step else &"", true))
	for t: String in director.done_texts.slice(maxi(0, director.done_texts.size() - 3)):
		if not t.is_empty():
			add_child(CombatUi.label("→ " + t, &"Muted", true))
	if not director.last_error.is_empty():
		add_child(CombatUi.label("Note: " + director.last_error, &"Muted", true))
	var mo: Dictionary = p.get("morale", {})
	var buttons := HFlowContainer.new()
	buttons.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	add_child(buttons)
	var status := director.status
	if status == AiDirector.ASKING:
		var asked := CombatUi.label(String(director.question.get("text", "")), &"", true)
		asked.name = "AiQuestion"
		add_child(asked)
		move_child(asked, buttons.get_index())
		var yes := CombatUi.button("Cast Shield", &"PrimaryButton", _answer.bind(true), "The hero casts Shield (their reaction and a slot): AC +5, and this attack misses.")
		yes.name = "AiCastShield"
		buttons.add_child(yes)
		var no := CombatUi.button("Take the hit", &"FlatButton", _answer.bind(false), "The hit lands; the hero keeps their reaction and slot.")
		no.name = "AiTakeHit"
		buttons.add_child(no)
		return
	if String(mo.get("state", "")) == "check":
		buttons.add_child(CombatUi.button("Roll morale (DC %d Wis)" % int((mo.get("save", {}) as Dictionary).get("dc", 10)), &"FlatButton", _morale, String(mo.get("why", ""))))
	if status in [AiDirector.WAITING, AiDirector.HELD]:
		var run := CombatUi.button("Run", &"PrimaryButton", _run, "Play this plan step by step (undo works on every step).")
		run.name = "AiRun"
		buttons.add_child(run)
		if not String(cur.get("group", "")).is_empty() and AiControl.group_of(link.store.state, cur).size() > 1:
			buttons.add_child(CombatUi.button("Run group", &"FlatButton", _run_group, "Run this one now and the rest of its group this round without asking."))
	if status == AiDirector.RUNNING:
		var hold := CombatUi.button("Hold", &"DangerButton", _hold, "Stop before the next step and take over this turn.")
		hold.name = "AiHold"
		buttons.add_child(hold)
	if status in [AiDirector.WAITING, AiDirector.HELD, AiDirector.RUNNING]:
		buttons.add_child(CombatUi.button("Skip", &"FlatButton", _skip, "Play this turn yourself (it keeps its mode for its next turn)."))
	if status in [AiDirector.WAITING, AiDirector.HELD]:
		buttons.add_child(CombatUi.button("Other target", &"FlatButton", _other_target, "Plan again without this target."))
		buttons.add_child(CombatUi.button("Another idea", &"FlatButton", _another_idea, "Plan the same turn a little differently."))
		var ids := AiProfiles.profile_ids()
		var items: Array = [""]
		var names: Array = ["Profile: %s" % String(p.get("profile", "")).capitalize()]
		for pid: String in ids:
			items.append(pid)
			names.append(String(AiProfiles.base_profile(pid).get("label", pid)))
		var prof := CombatUi.option(items, names, 0)
		prof.tooltip_text = "Play this creature as another profile (brute, pack hunter, kiter...)."
		prof.item_selected.connect(func(i: int) -> void: _set_profile(String(items[i])))
		buttons.add_child(prof)


# ------------------------------------------------------------------------------------------------ actions

func _set_mode(scope: String, mode: String) -> void:
	control.set_mode(scope, mode)
	_remember()
	director.mode_changed()
	_queue_refresh()


## "Follow battle": drops the setting the mode comes from (the creature's own, its group's or its kind's), so
## the creature really follows the battle afterwards.
func _clear_mode(c: Dictionary) -> void:
	control.clear_mode("c:" + String(c.get("id", "")))
	if not String(c.get("group", "")).is_empty():
		control.clear_mode("g:" + String(c.get("group", "")))
	var mid := AiProfiles.monster_id_of(c)
	if not mid.is_empty():
		control.clear_mode("m:" + mid)
	_remember()
	director.mode_changed()
	_queue_refresh()


func _toggle_pause() -> void:
	control.paused = not control.paused
	if not control.paused:
		director.mode_changed()
	_queue_refresh()


func _run() -> void:
	director.run()
	_queue_refresh()


func _run_group() -> void:
	director.run_group()
	_queue_refresh()


func _hold() -> void:
	timer.stop()
	director.hold()
	_queue_refresh()


func _skip() -> void:
	timer.stop()
	director.skip()
	_queue_refresh()


func _other_target() -> void:
	director.other_target()
	_queue_refresh()


func _another_idea() -> void:
	director.another_idea()
	_queue_refresh()


func _set_profile(pid: String) -> void:
	if pid.is_empty():
		return
	director.set_profile(pid)
	_remember()
	_queue_refresh()


func _morale() -> void:
	link.check(director.roll_morale())
	_queue_refresh()


## A hero could Shield the hit the AI just rolled: the panel that plays the steps asks, like the DM's own attacks.
func _maybe_ask() -> void:
	if director.status != AiDirector.ASKING or not _driving() or not is_visible_in_tree():
		return
	if _ask_dialog != null and is_instance_valid(_ask_dialog):
		return
	_ask_dialog = Confirm.ask("Shield?", String(director.question.get("text", "")), "Cast Shield", false, "Take the hit")
	_ask_dialog.confirmed.connect(_answer.bind(true))
	_ask_dialog.cancelled.connect(_answer.bind(false))


func _answer(yes: bool) -> void:
	var d := _ask_dialog
	_ask_dialog = null
	if director.status == AiDirector.ASKING:
		link.check(director.answer(yes))
	if d != null and is_instance_valid(d) and d.is_inside_tree():
		d.close(yes)
	_queue_refresh()


## Keeps the modes for this fight on the DM's PC.
func _remember() -> void:
	var s := link.store.state
	if _owns_shared() and CombatState.is_active(s):
		control.store(modes_path, String(CombatState.root(s).get("id", "")))


## A fight the DM's PC kept modes for (a restart mid-fight) gets them back, once per fight.
func _restore_modes() -> void:
	var s := link.store.state
	var fid := String(CombatState.root(s).get("id", "")) if CombatState.is_active(s) else ""
	if fid.is_empty() or not _owns_shared() or String((_shared[_key] as Dictionary).get("fight", "")) == fid:
		return
	(_shared[_key] as Dictionary)["fight"] = fid
	control.restore(modes_path, fid)


## The table's shared AI (the DM's real panels) is what's kept on the PC; a panel given its own control isn't.
func _owns_shared() -> bool:
	return _shared.has(_key) and ((_shared[_key] as Dictionary)["control"] as Object) == control
