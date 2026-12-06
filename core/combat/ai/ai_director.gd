class_name AiDirector
extends RefCounted
## The monster AI's turn flow on the DM's screen (pure: the AI panel calls sync() when the state changes and
## tick() on a timer; tests call them directly).
##
## Each turn is keyed by (fight, round, turn index, combatant). When an enemy's turn starts it looks at the
## creature's mode (AiControl):
##   manual  -> nothing: the DM plays it (status "manual"). A manual battle never touches this class.
##   suggest -> plans the turn and waits for the DM: run() plays it, change it (other target, profile,
##              another idea), or skip() (the DM plays it by hand).
##   auto    -> plans and plays it one step per tick(); hold() stops before the next step and hands the turn
##              to the DM.
## A hit a hero could turn with Shield stops the turn (status "asking", `question`) until answer(): the same
## question the DM's own attacks ask; the attack then lands against the AC as it is and the turn carries on.
## Switching a creature's mode at any moment (mid-round, mid-turn) calls mode_changed(): the rest of the turn
## is planned again from the state as it is now, so what was already done (movement used, the action spent)
## is never done twice, and the turn is ended at most once, and only if it is still this creature's turn
## (CombatRunner.next_turn also sends who it expects next). Nothing here changes the state except through
## AiTurnRunner's normal commands.

const IDLE := "idle"          # no fight, or between turns
const MANUAL := "manual"      # the DM plays this turn
const WAITING := "waiting"    # a suggestion is on screen
const RUNNING := "running"    # playing steps (auto, or the DM pressed Run)
const HELD := "held"          # the DM took over this turn
const DONE := "done"          # the plan is played; the turn is the DM's to end (or already ended)
const ASKING := "asking"      # a hero may answer first (Shield): the turn waits for answer()

var control: AiControl
var turns: AiTurnRunner
var read: Callable
## func() -> Result: ends the turn (the DM's CombatRunner.next_turn).
var end_turn: Callable

var status := IDLE
var plan: Dictionary = {}
var step := 0
var turn_key := ""
var actor := ""
## What was done this turn, oldest first.
var done_texts: Array[String] = []
var last_error := ""
## What the turn waits on while ASKING: {"kind": "shield", "target", "text", ...} ({} otherwise).
var question: Dictionary = {}
var nudge := 0
var ignore: Array = []
var _replans := 0
var _ended_key := ""


func _init(ai_control: AiControl, runner: AiTurnRunner, reader: Callable, turn_ender: Callable) -> void:
	control = ai_control
	turns = runner
	read = reader
	end_turn = turn_ender


func state() -> Dictionary:
	var s: Variant = read.call()
	return s if s is Dictionary else {}


static func key_of(s: Dictionary) -> String:
	var root := CombatState.root(s)
	if not CombatState.is_active(s):
		return ""
	return "%s|%d|%d|%s" % [root.get("id", ""), CombatState.round_number(s), int(root.get("turn", -1)), CombatState.current_id(s)]


## Call whenever the state changed. Starts a new turn when the turn moved on. Value: the status.
func sync() -> String:
	var s := state()
	var key := key_of(s)
	if key.is_empty():
		_reset(IDLE)
		return status
	if key != turn_key:
		_start(s, key)
	return status


func _reset(to: String) -> void:
	status = to
	plan = {}
	step = 0
	actor = ""
	turn_key = ""
	done_texts.clear()
	last_error = ""
	nudge = 0
	ignore = []
	_replans = 0
	question = {}


func _start(s: Dictionary, key: String) -> void:
	_reset(IDLE)
	turn_key = key
	var cur := CombatState.current(s)
	actor = String(cur.get("id", ""))
	if cur.is_empty():
		return
	var mode := control.mode_for(cur)
	if mode == AiControl.MANUAL:
		status = MANUAL
		return
	_replan(s)
	if mode == AiControl.AUTO and not control.paused:
		status = RUNNING
	elif mode == AiControl.SUGGEST and control.group_approved(String(cur.get("group", "")), CombatState.round_number(s)) and not control.paused:
		status = RUNNING
	else:
		status = WAITING


## The plan for what is left of this turn, from the state as it is now.
func _replan(s: Dictionary) -> void:
	var opts := {"profile": control.profile_override(actor), "ignore": ignore.duplicate()}
	var m := control.morale_for(actor, CombatState.round_number(s))
	if not m.is_empty():
		opts["morale"] = m
	plan = MonsterBrain.plan(s, actor, AiControl.seed_for(s, actor, nudge), opts)
	step = 0


func is_my_turn() -> bool:
	var s := state()
	return not turn_key.is_empty() and key_of(s) == turn_key


## The DM changed a mode (any creature, any time). Only the creature whose turn it is cares right now.
func mode_changed() -> String:
	var s := state()
	if key_of(s) != turn_key:
		return sync()
	var cur := CombatState.current(s)
	if cur.is_empty() or status == ASKING:
		return status
	var mode := control.mode_for(cur)
	match mode:
		AiControl.MANUAL:
			if status != DONE:
				status = MANUAL
		AiControl.SUGGEST:
			if status in [MANUAL, RUNNING, HELD, WAITING]:
				_replan(s)
				status = WAITING
		AiControl.AUTO:
			if status in [MANUAL, WAITING, HELD] or status == RUNNING:
				_replan(s)
				status = HELD if control.paused else RUNNING
	return status


## Run (suggest mode): plays the plan step by step from the next tick().
func run() -> void:
	if not is_my_turn():
		sync()
		return
	if status in [WAITING, HELD, MANUAL]:
		_replan(state())
		status = RUNNING


## Run the whole group: this member now, the others of its group this round without asking.
func run_group() -> void:
	var cur := CombatState.current(state())
	control.approve_group(String(cur.get("group", "")), CombatState.round_number(state()))
	run()


## Hold / take over: stop before the next step; the DM plays the rest of this turn.
func hold() -> void:
	if status in [RUNNING, WAITING]:
		status = HELD


## Skip: the DM plays this turn by hand (the creature keeps its mode for its next turn).
func skip() -> void:
	if status != DONE:
		status = MANUAL
		question = {}


## "Other target": plan again without the current target.
func other_target() -> void:
	var t := String(plan.get("target", ""))
	if not t.is_empty() and not ignore.has(t):
		ignore.append(t)
	if is_my_turn():
		_replan(state())


## "Another idea": a different seed for the same turn.
func another_idea() -> void:
	nudge += 1
	if is_my_turn():
		_replan(state())


func set_profile(profile_id: String) -> void:
	control.set_profile(actor, profile_id)
	if is_my_turn():
		_replan(state())


## The morale save the plan asks for (Wis, DC from the plan). A failure re-plans the turn as a flight (or
## surrender, or fade); a success keeps it fighting for the round.
func roll_morale() -> Result:
	var mo: Dictionary = plan.get("morale", {})
	if String(mo.get("state", "")) != "check":
		return Result.fail(&"no_check", "No morale save is needed right now.")
	var s := state()
	var r := turns.roll_morale(actor, int((mo.get("save", {}) as Dictionary).get("dc", 10)))
	if not r.ok:
		return r
	var passed := bool((r.value as Dictionary)["passed"])
	control.set_morale(actor, CombatState.round_number(s), "fight" if passed else String(mo.get("on_fail", "flee")))
	_replan(state())
	return r


## Plays one step when running. Value: {"text"} for a step, {"idle": true} when nothing happened.
func tick() -> Result:
	if status != RUNNING:
		return Result.success({"idle": true})
	var s := state()
	if key_of(s) != turn_key:
		sync()
		return Result.success({"idle": true})
	if control.paused:
		return Result.success({"idle": true})
	if control.mode_for(CombatState.current(s)) == AiControl.MANUAL:
		status = MANUAL
		return Result.success({"idle": true})
	var mo: Dictionary = plan.get("morale", {})
	if step == 0 and String(mo.get("state", "")) == "check" and control.morale_for(actor, CombatState.round_number(s)).is_empty():
		var mr := roll_morale()
		if mr.ok:
			done_texts.append(String((mr.value as Dictionary)["text"]))
			return Result.success({"text": String((mr.value as Dictionary)["text"])})
	var steps: Array = plan.get("steps", [])
	if step >= steps.size():
		return _finish()
	var r := turns.run_step(plan, step)
	step += 1
	if r.ok and (r.value as Dictionary).has("ask"):
		question = (r.value as Dictionary)["ask"]
		status = ASKING
		return Result.success({"text": String(question.get("text", "")), "ask": question})
	if not r.ok:
		last_error = r.message
		_replans += 1
		if _replans <= 2:
			_replan(state())
			return Result.success({"text": "Plan changed: %s" % r.message})
		if control.mode_for(CombatState.current(state())) == AiControl.AUTO:
			# Auto never stalls a turn: a step that keeps failing is left out, the rest is played, the turn ends
			var skipped := "Skipped a step (%s)." % r.message
			done_texts.append(skipped)
			return Result.success({"text": skipped, "skipped": true})
		status = HELD
		return r
	var text := String((r.value as Dictionary).get("text", ""))
	if not text.is_empty():
		done_texts.append(text)
	return r


## The answer to the question the turn waits on (a hero's Shield: true casts it, false takes the hit). The
## attack lands against the AC as it is then, and the turn carries on (Auto and Run keep playing).
func answer(yes: bool) -> Result:
	if status != ASKING or question.is_empty():
		return Result.fail(&"no_question", "Nothing is waiting for an answer.")
	var q := question
	question = {}
	status = RUNNING
	if not is_my_turn():
		sync()
		return Result.success({"idle": true})
	var r := turns.answer(plan, q, yes)
	if not r.ok:
		last_error = r.message
		status = HELD
		return r
	var text := String((r.value as Dictionary).get("text", ""))
	if not text.is_empty():
		done_texts.append(text)
	# switched while it asked: Manual hands the rest to the DM, Suggest shows what is left
	var mode := control.mode_for(CombatState.current(state()))
	if mode == AiControl.MANUAL:
		status = MANUAL
	return r


## Plays every step that's left of this turn at once (tests, and a "Run now"); it stops when the turn ends,
## even when the next creature's turn starts running by itself. Value: what was done this turn.
func run_all() -> Result:
	if status in [WAITING, HELD]:
		status = RUNNING
	var key := turn_key
	var texts: Array[String] = done_texts.duplicate()
	var guard := 0
	while status == RUNNING and turn_key == key and guard < 64:
		var r := tick()
		if not r.ok:
			return r
		if turn_key == key:
			texts = done_texts.duplicate()
		guard += 1
	return Result.success(texts)


func _finish() -> Result:
	status = DONE
	var s := state()
	if not control.auto_end_turn or key_of(s) != turn_key or _ended_key == turn_key:
		return Result.success({"text": "", "done": true})
	_ended_key = turn_key
	var r: Variant = end_turn.call() if end_turn.is_valid() else Result.success(null)
	var res: Result = r if r is Result else Result.success(null)
	if not res.ok:
		status = HELD
		last_error = res.message
		return res
	sync()
	return Result.success({"text": "Ends its turn.", "done": true})


## What the board should draw for the DM: {"map", "actor", "token", "cells": [[x, y]], "target", "target_token",
## "label", "status"} ({} when there's nothing to show).
func preview() -> Dictionary:
	if plan.is_empty() or status in [IDLE, MANUAL]:
		return {}
	var s := state()
	var cells: Array = []
	for i in range(step, (plan.get("steps", []) as Array).size()):
		var st: Dictionary = plan["steps"][i]
		if String(st.get("kind", "")) == "move":
			cells.append_array(st.get("cells", []))
	var me := CombatState.combatant(s, actor)
	var t := CombatState.combatant(s, String(plan.get("target", "")))
	return {"map": String(plan.get("map", "")), "actor": actor, "token": String(CombatState.token_ref(me).get("id", "")), "cells": cells,
		"target": String(plan.get("target", "")), "target_token": String(CombatState.token_ref(t).get("id", "")),
		"label": String(plan.get("summary", "")), "status": status}
