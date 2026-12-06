class_name TurnDesk
extends RefCounted
## Turn declarations (MASTER_PLAN Phase 6, "Dice & Declarations"): a player lays out how they approach their
## turn, step by step (move, action, bonus action, a free interaction, something said), and sends it to the
## DM. The DM approves it, approves it with changes, asks for a revision, or declines it, always with an
## optional note; only then does it happen at the table.
##
## Pure rules on the DM's PC, like TableLobby: HostSession feeds it and sends each person their own view.
## A declaration marked "only the DM" never leaves the host except to its author and the DM (view_for), so
## other players' PCs never hold it.
##
## 5e's turn budget (one action, one bonus action, movement, one reaction, one free object interaction) is
## checked as advice: `warnings` explain anything unusual, and the DM decides (Action Surge, haste, rulings).

signal changed
## Whose turn it is changed (the DM's spotlight, or the battle's initiative through CombatDeskLink): fires
## once per real change. The interiors' "turn" camera follows it (NetService → interiors.turn).
signal spotlight_changed(actor: String, combat: bool)
## `to` is an actor id, "dm" (the DM and co-DMs) or "all".
signal notice(to: String, text: String, kind: StringName)
## Phase 6.7: a reaction prompt was settled ("use" or "pass"), by the player, their standing preference, or
## the timer. The battle stream listens and applies it (an opportunity attack, Shield...). `trigger` is
## whatever the caller passed in (e.g. {"attacker", "target"}).
signal reaction_answered(prompt_id: String, actor: String, choice: StringName, trigger: Dictionary)

const KINDS: PackedStringArray = ["move", "action", "bonus", "reaction", "free", "talk", "other"]
const KIND_NAMES := {"move": "Move", "action": "Action", "bonus": "Bonus action", "reaction": "Reaction", "free": "Free interaction", "talk": "Say", "other": "Other"}
const MAX_STEPS := 12
const MAX_TEXT := 300
const MAX_INTENT := 600
const LOG_SIZE := 60

const PENDING := &"pending"
const APPROVED := &"approved"
const CHANGED := &"changed"     # approved with the DM's changes
const REVISE := &"revise"       # sent back: "try again, because…"
const DECLINED := &"declined"
const WITHDRAWN := &"withdrawn"
const DONE := &"done"           # it happened (or the DM resolved the roll)
const ROLL := &"roll"           # "Roll for it": waiting for the player to roll (a sealed DiceHost commitment)
const ROLLED := &"rolled"       # rolled; the DM resolves it
const HELD := &"held"           # "Hold that thought": the DM comes back to it

## Phase 6.5: how the DM rules on a declaration. approve = Just do it, change = Just do it (my way),
## revise = Clarify, decline = Can't.
const RULINGS: PackedStringArray = ["approve", "change", "roll", "contested", "revise", "decline", "hold", "ride", "resolve", "done"]

## Who may declare: "always", "combat" (only the spotlight player during combat) or "off".
var mode := "always"
var in_combat := false
## Whose turn it is ("" = anyone may declare). The DM moves the spotlight.
var spotlight := ""
var clock: Callable = func() -> int: return int(Time.get_unix_time_from_system() * 1000.0)
## Only the DM's PC rolls (core/dice): a commitment goes out with the prompt, the roll happens when the
## player presses Roll, and the receipt reveals the seed so anyone can verify it.
var dice: DiceHost = DiceHost.new()
## (declaration, check label) -> [{"label", "value"}]: the roller's bonuses for a check (their sheet's skill
## or ability). Set by HostSession as a *method* Callable (a lambda capturing the session would make a
## reference cycle). Empty: the DM's flat bonus only.
var modifiers_for: Callable = Callable()

## Phase 6.6: roll calls the DM makes without a declaration ("Everyone, Perception"). Each target gets
## its own sealed commitment; secret calls are rolled at once on the host and never reach the players.
## Phase 6.9: may the DM change a die result? "never", "privately" (only rolls players never see: secret
## calls and the opponent's side of a contest, silently) or "openly" (any roll, and the table is told).
## From the table's "play/fudging" setting; every change is logged for the DM.
var fudging := "never"
var _overrides: Array[Dictionary] = []

## Phase 6.7: open reaction prompts and each player's standing choice per reaction kind
## ("ask" / "never" / "auto").
const REACTION_KINDS := {"opportunity_attack": "Opportunity attacks", "shield": "Shield", "counterspell": "Counterspell",
	"uncanny_dodge": "Uncanny Dodge", "readied": "Readied actions", "other": "Other reactions"}
const REACTION_SECONDS := 20
var _reactions: Dictionary[String, Dictionary] = {}
var _reaction_order: Array[String] = []
var _next_reaction := 1
var _prefs: Dictionary = {}  # actor -> {kind: "ask" | "never" | "auto"}

## Rolls a player makes from their sheet ("free_roll"): rolled on the DM's PC with the table's dice host.
var _free_rolls: Array[Dictionary] = []
var _free_seq := 0

var _calls: Dictionary[String, Dictionary] = {}
var _call_order: Array[String] = []
var _next_call := 1

var _decls: Dictionary[String, Dictionary] = {}
var _order: Array[String] = []
var _next := 1


## A player sends (or re-sends) their plan. Replaces their earlier open declaration, if any.
## `d`: {"intent": String, "steps": [{"kind", "text"}], "private": bool, "hero": String (seat id, when acting
## for a hero: one's own, a stand-in's, or any hero for the DM; HostSession checks who may)}
func submit(actor: String, actor_name: String, d: Dictionary) -> Result:
	if mode == "off":
		return Result.fail(&"off", "The DM isn't using turn declarations at this table. Just tell the DM what you do.")
	if mode == "combat" and in_combat and not spotlight.is_empty() and spotlight != actor:
		return Result.fail(&"not_your_turn", "It isn't your turn yet. You can plan ahead and send it when your turn comes.")
	var checked := check(d)
	if not checked.ok:
		return checked
	var clean: Dictionary = checked.value
	var hero := str(d.get("hero", ""))
	for id in _order:
		var old := _decls[id]
		if String(old["actor"]) == actor and String(old.get("hero", "")) == hero and old["status"] in [PENDING, REVISE]:
			old["status"] = WITHDRAWN
	var id := "turn_%d" % _next
	_next += 1
	var decl := {
		"id": id, "actor": actor, "name": actor_name, "character": clean["character"], "intent": clean["intent"],
		"steps": clean["steps"], "private": clean["private"], "warnings": clean["warnings"], "status": PENDING,
		"note": "", "dm_steps": [], "at": int(clock.call()), "in_combat": in_combat, "hero": hero,
	}
	_add(decl)
	notice.emit("dm", "%s declared their turn%s." % [actor_name, " (only you see it)" if clean["private"] else ""], &"info")
	changed.emit()
	return Result.success(id)


## Checks and tidies a plan. Ok: the clean plan with "warnings" (advice about the 5e turn budget).
static func check(d: Dictionary) -> Result:
	var intent := str(d.get("intent", "")).strip_edges()
	if intent.length() > MAX_INTENT:
		return Result.fail(&"too_long", "Keep the overview under %d characters." % MAX_INTENT)
	var raw: Variant = d.get("steps", [])
	if not (raw is Array):
		return Result.fail(&"bad_steps", "The steps couldn't be read.")
	var steps: Array = []
	for item: Variant in raw as Array:
		if not (item is Dictionary):
			continue
		var kind := str((item as Dictionary).get("kind", "other"))
		var text := str((item as Dictionary).get("text", "")).strip_edges()
		if text.is_empty():
			continue
		if not KINDS.has(kind):
			kind = "other"
		if text.length() > MAX_TEXT:
			return Result.fail(&"too_long", "Each step can be at most %d characters." % MAX_TEXT)
		steps.append({"kind": kind, "text": text})
	if steps.size() > MAX_STEPS:
		return Result.fail(&"too_many", "A turn can have at most %d steps. Group some together." % MAX_STEPS)
	if steps.is_empty() and intent.is_empty():
		return Result.fail(&"empty", "Say what you want to do: write an overview or add a step.")
	return Result.success({"intent": intent, "steps": steps, "private": bool(d.get("private", false)),
		"character": str(d.get("character", "")).strip_edges().left(48), "warnings": budget_warnings(steps)})


## Plain-words advice when a plan uses more than a normal 5e turn allows.
static func budget_warnings(steps: Array) -> PackedStringArray:
	var count := {}
	for s: Variant in steps:
		var k := str((s as Dictionary).get("kind", ""))
		count[k] = int(count.get(k, 0)) + 1
	var out := PackedStringArray()
	if int(count.get("action", 0)) > 1:
		out.append("%d actions: a turn normally has one (Action Surge or haste can add another)." % int(count["action"]))
	if int(count.get("bonus", 0)) > 1:
		out.append("%d bonus actions: a turn has one." % int(count["bonus"]))
	if int(count.get("reaction", 0)) > 1:
		out.append("%d reactions: you get one per round." % int(count["reaction"]))
	if int(count.get("free", 0)) > 1:
		out.append("%d free interactions: one is free; another usually takes your action." % int(count["free"]))
	return out


## The DM (or a co-DM) answers. op: "approve", "change" (args.steps = the DM's version), "revise", "decline",
## "done" (it happened). args.note is shown to the player.
func answer(op: String, id: String, args: Dictionary = {}) -> Result:
	if not _decls.has(id):
		return Result.fail(&"gone", "That declaration isn't open any more.")
	var d := _decls[id]
	var note := str(args.get("note", "")).strip_edges().left(MAX_TEXT)
	var open: bool = d["status"] in [PENDING, REVISE, APPROVED, CHANGED, HELD, ROLL, ROLLED]
	if not open:
		return Result.fail(&"closed", "That declaration is already settled.")
	match op:
		"approve":
			d["status"] = APPROVED
			notice.emit(String(d["actor"]), "The DM approved your turn%s" % (": " + note if not note.is_empty() else ". Go ahead!"), &"success")
		"change":
			var c := check({"intent": d["intent"], "steps": args.get("steps", [])})
			if not c.ok:
				return c
			d["dm_steps"] = (c.value as Dictionary)["steps"]
			d["status"] = CHANGED
			notice.emit(String(d["actor"]), "The DM approved your turn with changes%s" % (": " + note if not note.is_empty() else "."), &"success")
		"revise":
			d["status"] = REVISE
			notice.emit(String(d["actor"]), "The DM asks you to rethink your turn%s" % (": " + note if not note.is_empty() else "."), &"warning")
		"decline":
			d["status"] = DECLINED
			notice.emit(String(d["actor"]), "The DM declined your turn%s" % (": " + note if not note.is_empty() else "."), &"warning")
		"done":
			d["status"] = DONE
		"hold":
			d["status"] = HELD
			notice.emit(String(d["actor"]), "The DM is holding your turn for a moment%s" % (": " + note if not note.is_empty() else "."), &"info")
		"roll", "contested":
			var r := _ask_for_roll(d, args, op == "contested")
			if not r.ok:
				return r
		"ride":
			var earlier := _decls.get(str(args.get("from", "")), {}) as Dictionary
			var result: Variant = (earlier.get("roll", {}) as Dictionary).get("result")
			if earlier.is_empty() or result == null:
				return Result.fail(&"nothing_to_ride", "There's no earlier roll to let ride.")
			d["roll"] = (earlier["roll"] as Dictionary).duplicate(true)
			d["roll"]["ridden_from"] = earlier["id"]
			d["status"] = ROLLED
			notice.emit(String(d["actor"]), "Let it ride: your earlier %s roll stands." % str(d["roll"].get("label", "")), &"info")
		"resolve":
			if d["status"] != ROLLED:
				return Result.fail(&"not_rolled", "Nothing has been rolled for that yet.")
			d["status"] = DONE
			d["success"] = bool(args.get("success", true))
			notice.emit(String(d["actor"]), "%s%s" % ["Success!" if d["success"] else "It doesn't work out.", (" " + note) if not note.is_empty() else ""], &"success" if d["success"] else &"warning")
		_:
			return Result.fail(&"unknown", "Lantern doesn't know how to \"%s\" a turn." % op)
	if not note.is_empty():
		d["note"] = note
	if d["status"] in [APPROVED, CHANGED] and not bool(d["private"]):
		notice.emit("all", "%s: %s" % [d["name"], summary(d)], &"info")
	changed.emit()
	return Result.success()


## "Roll for it" / "Contested": the prompt the player sees, sealed by a DiceHost commitment.
## args: {"label": "Stealth", "dice": "1d20", "bonus": 0, "dc": 15, "dc_hidden": true,
##        "advantage": [reasons], "disadvantage": [reasons], "opponent": "Guard's Perception", "opponent_bonus": 3}
func _ask_for_roll(d: Dictionary, args: Dictionary, contested: bool) -> Result:
	var label := str(args.get("label", "")).strip_edges().left(60)
	if label.is_empty():
		return Result.fail(&"no_check", "Say what to roll, e.g. Stealth or a Dexterity save.")
	var c := dice.commit()
	var adv: Array = []
	for reason: Variant in (args.get("advantage", []) as Array if args.get("advantage", []) is Array else []):
		adv.append(str(reason).left(60))
	var dis: Array = []
	for reason: Variant in (args.get("disadvantage", []) as Array if args.get("disadvantage", []) is Array else []):
		dis.append(str(reason).left(60))
	d["roll"] = {
		"label": label, "dice": str(args.get("dice", "1d20")), "bonus": clampi(int(args.get("bonus", 0)), -30, 30),
		"dc": clampi(int(args.get("dc", 0)), 0, 60), "dc_hidden": bool(args.get("dc_hidden", true)),
		"advantage": adv, "disadvantage": dis, "contested": contested,
		"opponent": str(args.get("opponent", "")).left(60), "opponent_bonus": clampi(int(args.get("opponent_bonus", 0)), -30, 30),
		"nonce": int(c["nonce"]), "commitment": String(c["commitment"]),
	}
	d["status"] = ROLL
	notice.emit(String(d["actor"]), "The DM asks for a %s roll%s. Press Roll when you're ready." % [label, " (contested)" if contested else ""], &"info")
	return Result.success()


## The player (or whoever controls the hero) rolls what the DM asked for. Ok: the stored roll.
func player_roll(id: String, client_seed: String = "") -> Result:
	var d := _decls.get(id, {}) as Dictionary
	if d.is_empty() or d["status"] != ROLL:
		return Result.fail(&"no_roll", "The DM hasn't asked you to roll for that.")
	var spec: Dictionary = d["roll"]
	var req := RollRequest.new(&"check", String(spec["label"]), String(spec["dice"]))
	req.actor = String(d["actor"])
	# The DC is NOT given to the dice: a RollResult carries its request (and "vs DC" in its breakdown), and
	# it goes to the player. The host compares the total itself and keeps the verdict for the DM.
	if modifiers_for.is_valid():
		for m: Variant in modifiers_for.call(d, String(spec["label"])):
			req.add_modifier(str((m as Dictionary).get("label", "")), int((m as Dictionary).get("value", 0)))
	if int(spec["bonus"]) != 0:
		req.add_modifier("DM's bonus", int(spec["bonus"]))
	for reason: Variant in spec["advantage"]:
		req.add_advantage(str(reason))
	for reason: Variant in spec["disadvantage"]:
		req.add_disadvantage(str(reason))
	var rolled := dice.roll(req, int(spec["nonce"]), client_seed)
	if not rolled.ok:
		return rolled
	var res: RollResult = rolled.value
	spec["result"] = res.to_dict()
	if int(spec["dc"]) > 0 and not bool(spec["contested"]):
		spec["beats_dc"] = res.total >= int(spec["dc"])
	if bool(spec["contested"]):
		var opp := RollRequest.new(&"check", String(spec["opponent"]) if not String(spec["opponent"]).is_empty() else "Opponent", "1d20")
		if int(spec["opponent_bonus"]) != 0:
			opp.add_modifier("bonus", int(spec["opponent_bonus"]))
		var o := dice.roll_now(opp)
		if o.ok:
			var ores: RollResult = o.value
			spec["opposed"] = ores.to_dict()
			spec["wins"] = res.total >= ores.total  # ties go to the roller here; the DM can resolve otherwise
	d["status"] = ROLLED
	notice.emit("dm", "%s rolled %s: %d." % [d["name"], spec["label"], res.total], &"info")
	changed.emit()
	return Result.success(spec)


# ------------------------------------------------------------------------------------------------ roll calls

## The DM asks for a roll. `targets`: [{"actor", "name", "hero"}] (HostSession expands "everyone").
## spec: {"label", "dice", "dc", "dc_hidden", "secret", "group", "advantage", "disadvantage", "bonus"}.
## Ok: the call id.
func call_for_rolls(targets: Array, spec: Dictionary) -> Result:
	var label := str(spec.get("label", "")).strip_edges().left(60)
	if label.is_empty():
		return Result.fail(&"no_check", "Say what to roll, e.g. Perception or a Dexterity save.")
	if targets.is_empty():
		return Result.fail(&"no_one", "Pick who rolls.")
	var call := {
		"id": "call_%d" % _next_call, "label": label, "dice": str(spec.get("dice", "1d20")),
		"dc": clampi(int(spec.get("dc", 0)), 0, 60), "dc_hidden": bool(spec.get("dc_hidden", true)),
		"secret": bool(spec.get("secret", false)), "group": bool(spec.get("group", false)),
		"bonus": clampi(int(spec.get("bonus", 0)), -30, 30), "advantage": _reasons_of(spec.get("advantage", [])),
		"disadvantage": _reasons_of(spec.get("disadvantage", [])), "status": "open", "at": int(clock.call()), "targets": [],
	}
	_next_call += 1
	for t: Variant in targets:
		var td := t as Dictionary
		var c := dice.commit()
		(call["targets"] as Array).append({"actor": str(td.get("actor", "")), "name": str(td.get("name", "")), "hero": str(td.get("hero", "")),
			"nonce": int(c["nonce"]), "commitment": String(c["commitment"])})
	_calls[call["id"]] = call
	_call_order.append(String(call["id"]))
	while _call_order.size() > LOG_SIZE:
		_calls.erase(_call_order.pop_front())
	if bool(call["secret"]):
		# Behind the screen: rolled now with each character's own modifier; players never hear of it.
		for tv: Variant in call["targets"]:
			_roll_target(call, tv as Dictionary, "")
		_finalize(call)
	else:
		for tv: Variant in call["targets"]:
			notice.emit(str((tv as Dictionary)["actor"]), "The DM asks you for a %s roll. Press Roll when you're ready." % label, &"info")
	changed.emit()
	return Result.success(call["id"])


## A target rolls (or the DM rolls for them: pass their actor). Ok: their result.
func answer_call(call_id: String, actor: String, client_seed: String = "") -> Result:
	var call := _calls.get(call_id, {}) as Dictionary
	if call.is_empty() or call["status"] != "open":
		return Result.fail(&"no_call", "That roll isn't open any more.")
	for tv: Variant in call["targets"]:
		var t := tv as Dictionary
		if str(t["actor"]) != actor:
			continue
		if t.has("result"):
			return Result.fail(&"rolled", "You've already rolled for that.")
		var r := _roll_target(call, t, client_seed)
		if not r.ok:
			return r
		notice.emit("dm", "%s rolled %s: %d." % [t["name"], call["label"], int((t["result"] as Dictionary)["total"])], &"info")
		if _all_rolled(call):
			_finalize(call)
		changed.emit()
		return Result.success(t["result"])
	return Result.fail(&"not_asked", "The DM didn't ask you for that roll.")


## The DM ends a call (everyone who hasn't rolled is left out).
func close_call(call_id: String) -> Result:
	var call := _calls.get(call_id, {}) as Dictionary
	if call.is_empty():
		return Result.fail(&"no_call", "That roll isn't open any more.")
	for tv: Variant in call["targets"]:
		var t := tv as Dictionary
		if not t.has("result"):
			dice.cancel(int(t["nonce"]))
	_finalize(call)
	changed.emit()
	return Result.success()


func roll_call(call_id: String) -> Dictionary:
	return _calls.get(call_id, {})


func _roll_target(call: Dictionary, t: Dictionary, client_seed: String) -> Result:
	var req := RollRequest.new(&"check", String(call["label"]), String(call["dice"]))
	req.actor = String(t["actor"])
	if modifiers_for.is_valid():
		for m: Variant in modifiers_for.call({"actor": t["actor"], "hero": t["hero"]}, String(call["label"])):
			req.add_modifier(str((m as Dictionary).get("label", "")), int((m as Dictionary).get("value", 0)))
	if int(call["bonus"]) != 0:
		req.add_modifier("DM's bonus", int(call["bonus"]))
	for reason: Variant in call["advantage"]:
		req.add_advantage(str(reason))
	for reason: Variant in call["disadvantage"]:
		req.add_disadvantage(str(reason))
	var rolled := dice.roll(req, int(t["nonce"]), client_seed)
	if not rolled.ok:
		return rolled
	var res: RollResult = rolled.value
	t["result"] = res.to_dict()
	if int(call["dc"]) > 0:
		t["beats_dc"] = res.total >= int(call["dc"])  # the DC never goes to the dice: see player_roll
	return Result.success()


func _all_rolled(call: Dictionary) -> bool:
	for tv: Variant in call["targets"]:
		if not (tv as Dictionary).has("result"):
			return false
	return true


## Closes the call; with a DC, a group check passes when at least half the group succeeds (PHB p.175).
func _finalize(call: Dictionary) -> void:
	call["status"] = "closed"
	if int(call["dc"]) > 0 and bool(call["group"]):
		var rolled := 0
		var passed := 0
		for tv: Variant in call["targets"]:
			var t := tv as Dictionary
			if t.has("result"):
				rolled += 1
				passed += 1 if bool(t.get("beats_dc", false)) else 0
		call["group_success"] = rolled > 0 and passed * 2 >= rolled


## What `actor` may see of the calls: all of them for the DM; for a player, the open or finished calls they
## were asked for (never secret ones), with only their own row, and no hidden DC or verdicts.
func calls_for(actor: String, is_dm: bool) -> Array:
	var out: Array = []
	for id in _call_order:
		var call := _calls[id]
		if is_dm:
			out.append(call.duplicate(true))
			continue
		if bool(call["secret"]):
			continue
		var dc_hidden := bool(call["dc_hidden"])
		var mine: Array = []
		var others: Array = []
		for tv: Variant in call["targets"]:
			var td: Dictionary = tv
			if str(td["actor"]) == actor:
				var own := td.duplicate(true)
				if dc_hidden:
					own.erase("beats_dc")
				mine.append(own)
			else:
				others.append(_public_target(td, dc_hidden))
		var copy := call.duplicate(true)
		copy["targets"] = mine  # the viewer's own entry ([] when they aren't asked): the planner's Roll button
		copy["others"] = others  # everyone else's name and result, so a group roll is seen by the whole table
		if dc_hidden:
			copy.erase("dc")
			copy.erase("group_success")
		out.append(copy)
	return out


## Another target of a roll call as any player may see it: who, and their result once rolled; with the DC
## hidden, nothing that gives it away (outcome, margin, beats_dc).
static func _public_target(td: Dictionary, dc_hidden: bool) -> Dictionary:
	var out := {"actor": td.get("actor", ""), "name": td.get("name", ""), "hero": td.get("hero", "")}
	if td.get("result") is Dictionary:
		var r := (td["result"] as Dictionary).duplicate(true)
		if dc_hidden:
			for k: String in ["outcome", "margin", "beats_dc"]:
				r.erase(k)
			if r.get("request") is Dictionary:
				(r["request"] as Dictionary).erase("dc")
		out["result"] = r
	if not dc_hidden and td.has("beats_dc"):
		out["beats_dc"] = td["beats_dc"]
	return out


static func _reasons_of(raw: Variant) -> Array:
	var out: Array = []
	for r: Variant in (raw as Array if raw is Array else []):
		if not str(r).strip_edges().is_empty():
			out.append(str(r).strip_edges().left(60))
	return out


# ------------------------------------------------------------------------------------------------ reactions

## Offers `actor` a reaction (Phase 6.7). spec: {"kind", "text" ("The guard leaves your reach: opportunity
## attack?"), "seconds", "hero", "trigger": {...}}. Their standing preference may settle it at once ("auto" →
## use, "never" → pass); otherwise they get a prompt with a timer, and silence means pass. Ok: the prompt id.
func prompt_reaction(actor: String, spec: Dictionary) -> Result:
	var kind := str(spec.get("kind", "other"))
	if not REACTION_KINDS.has(kind):
		kind = "other"
	var id := "react_%d" % _next_reaction
	_next_reaction += 1
	var seconds := clampi(int(spec.get("seconds", REACTION_SECONDS)), 3, 120)
	var p := {"id": id, "actor": actor, "kind": kind, "text": str(spec.get("text", REACTION_KINDS[kind])).left(MAX_TEXT),
		"hero": str(spec.get("hero", "")), "trigger": (spec.get("trigger", {}) as Dictionary).duplicate(true) if spec.get("trigger") is Dictionary else {},
		"deadline_ms": int(clock.call()) + seconds * 1000, "seconds": seconds, "status": "open"}
	_reactions[id] = p
	_reaction_order.append(id)
	while _reaction_order.size() > LOG_SIZE:
		_reactions.erase(_reaction_order.pop_front())
	match reaction_pref(actor, kind):
		"auto":
			_settle(p, &"use", "used automatically (your setting)")
		"never":
			_settle(p, &"pass", "let pass (your setting)")
		_:
			notice.emit(actor, "⚡ " + String(p["text"]), &"warning")
			changed.emit()
	return Result.success(id)


## The battle side's entry point: `ask_reaction(actor, "opportunity_attack", {"attacker": .., "target": ..},
## 20)` → the prompt id (or "" if it couldn't be asked). Listen to `reaction_answered`.
func ask_reaction(actor: String, kind: String, context: Dictionary = {}, timeout_s: int = REACTION_SECONDS) -> String:
	var r := prompt_reaction(actor, {"kind": kind, "text": str(context.get("text", "")) if context.has("text") else REACTION_KINDS.get(kind, "Reaction") + "?",
		"seconds": timeout_s, "hero": str(context.get("hero", "")), "trigger": context})
	return String(r.value) if r.ok else ""


## The DM answers for a player who can't right now (AFK, dropped).
func answer_reaction_for(id: String, choice: StringName) -> Result:
	var p := _reactions.get(id, {}) as Dictionary
	if p.is_empty() or p["status"] != "open":
		return Result.fail(&"gone", "That moment has passed.")
	return answer_reaction(String(p["actor"]), id, choice)


## The player answers. `choice`: &"use" or &"pass".
func answer_reaction(actor: String, id: String, choice: StringName) -> Result:
	var p := _reactions.get(id, {}) as Dictionary
	if p.is_empty() or p["status"] != "open":
		return Result.fail(&"gone", "That moment has passed.")
	if String(p["actor"]) != actor:
		return Result.fail(&"not_yours", "That reaction isn't yours.")
	if not (choice in [&"use", &"pass"]):
		return Result.fail(&"bad_choice", "Choose Use it or Let it pass.")
	_settle(p, choice, "")
	return Result.success()


## Each player's standing choice for a kind of reaction: "ask" (default), "never" or "auto".
func set_reaction_pref(actor: String, kind: String, mode_choice: String) -> Result:
	if not REACTION_KINDS.has(kind) or not (mode_choice in ["ask", "never", "auto"]):
		return Result.fail(&"bad_pref", "That isn't a reaction setting.")
	var mine: Dictionary = _prefs.get(actor, {})
	mine[kind] = mode_choice
	_prefs[actor] = mine
	changed.emit()
	return Result.success()


func reaction_pref(actor: String, kind: String) -> String:
	return str((_prefs.get(actor, {}) as Dictionary).get(kind, "ask"))


## Call every frame or so (HostSession.tick): prompts past their deadline pass.
func tick() -> void:
	var now := int(clock.call())
	for id in _reaction_order:
		var p := _reactions[id]
		if p["status"] == "open" and now >= int(p["deadline_ms"]):
			_settle(p, &"pass", "time ran out")


func _settle(p: Dictionary, choice: StringName, how: String) -> void:
	p["status"] = String(choice)
	p["how"] = how
	if not how.is_empty():
		notice.emit(String(p["actor"]), "%s: %s." % [REACTION_KINDS[p["kind"]], how], &"info")
	notice.emit("dm", "%s %s the reaction (%s)%s." % [p["actor"], "used" if choice == &"use" else "let pass", REACTION_KINDS[p["kind"]], (": " + how) if not how.is_empty() else ""], &"info")
	reaction_answered.emit(String(p["id"]), String(p["actor"]), choice, p["trigger"] as Dictionary)
	changed.emit()


func _reactions_for(actor: String, is_dm: bool) -> Array:
	var out: Array = []
	for id in _reaction_order:
		var p := _reactions[id]
		if is_dm or (String(p["actor"]) == actor and p["status"] == "open"):
			out.append(p.duplicate(true))
	return out


# ------------------------------------------------------------------------------------------------ free rolls

## A roll from a sheet button (an attack, a save, a skill): `request` is RollRequest.to_dict(). Rolled here,
## on the DM's PC, with the table's dice and the player's seed; everyone sees it in the recent rolls unless
## `hidden` (then only the roller and the DM). Ok: the RollResult as a Dictionary.
func free_roll(actor: String, actor_name: String, request: Dictionary, client_seed: String = "", hidden: bool = false) -> Result:
	var req := RollRequest.from_dict(request)
	var ok := req.validate()
	if not ok.ok:
		return ok
	req.actor = actor
	var c := dice.commit()
	var rolled := dice.roll(req, int(c["nonce"]), client_seed)
	if not rolled.ok:
		return rolled
	var res: RollResult = rolled.value
	var entry := _log_roll(actor, actor_name, req.label, res.to_dict(), hidden)
	return Result.success(entry["result"])


## A roll made elsewhere on the DM's PC (the battle's dice: attacks, damage, saves) joins the table's recent
## rolls, so everyone sees every roll on one screen. `result` is RollResult.to_dict(); `hidden` rolls
## (behind the DM's screen) show players only that something was rolled.
func note_roll(actor: String, actor_name: String, result: Dictionary, hidden: bool) -> void:
	var req: Dictionary = result.get("request", {}) if result.get("request") is Dictionary else {}
	_log_roll(actor, actor_name, String(req.get("label", "a roll")), result.duplicate(true), hidden)


func _log_roll(actor: String, actor_name: String, label: String, result: Dictionary, hidden: bool) -> Dictionary:
	_free_seq += 1
	var entry := {"id": "fr%d" % _free_seq, "actor": actor, "name": actor_name, "label": label, "hidden": hidden, "at": int(clock.call()), "result": result}
	_free_rolls.append(entry)
	while _free_rolls.size() > LOG_SIZE:
		_free_rolls.pop_front()
	if not hidden:
		notice.emit("all", "%s rolled %s: %d." % [actor_name, label, int(result.get("total", 0))], &"info")
	changed.emit()
	return entry


## Every recent roll for one viewer. The DM and the roller see everything; for anyone else a hidden roll is
## only that it happened ({"id", "actor", "name", "hidden": true}): the dice rattle behind the screen.
func _rolls_for(actor: String, is_dm: bool) -> Array:
	var out: Array = []
	for e in _free_rolls:
		if is_dm or not bool(e["hidden"]) or String(e["actor"]) == actor:
			out.append(e.duplicate(true))
		else:
			out.append({"id": e["id"], "actor": e["actor"], "name": e["name"], "hidden": true})
	return out


# ------------------------------------------------------------------------------------------------ overrides

## The DM changes a roll's total (Phase 6.9). `where`: {"declaration": id, "side": "player" | "opponent"} or
## {"call": id, "who": actor}. Refused when the table's rule doesn't allow it for that roll.
func override(where: Dictionary, new_total: int, note: String = "") -> Result:
	if fudging == "never":
		return Result.fail(&"no_fudging", "At this table the dice fall where they fall (Edit setup → At the table → Changing a die result).")
	var res: Dictionary = {}
	var hidden_from_players := false
	var who := ""
	var label := ""
	var holder: Dictionary = {}
	if where.has("call"):
		var call := _calls.get(str(where["call"]), {}) as Dictionary
		if call.is_empty():
			return Result.fail(&"no_call", "That roll isn't there any more.")
		label = String(call["label"])
		hidden_from_players = bool(call["secret"])
		for tv: Variant in call["targets"]:
			var t := tv as Dictionary
			if str(t["actor"]) == str(where.get("who", "")) and t.get("result") is Dictionary:
				res = t["result"]
				holder = t
				who = String(t["name"])
		if res.is_empty():
			return Result.fail(&"not_rolled", "Nothing has been rolled there yet.")
		if int(call["dc"]) > 0:
			holder["beats_dc"] = new_total >= int(call["dc"])
	else:
		var d := _decls.get(str(where.get("declaration", "")), {}) as Dictionary
		if d.is_empty() or not d.has("roll"):
			return Result.fail(&"not_rolled", "Nothing has been rolled there yet.")
		var spec: Dictionary = d["roll"]
		label = String(spec["label"])
		who = String(d["name"])
		if str(where.get("side", "player")) == "opponent":
			res = spec.get("opposed", {}) as Dictionary if spec.get("opposed") is Dictionary else {}
			hidden_from_players = true
			who = String(spec.get("opponent", "the opponent"))
		else:
			res = spec.get("result", {}) as Dictionary if spec.get("result") is Dictionary else {}
		if res.is_empty():
			return Result.fail(&"not_rolled", "Nothing has been rolled there yet.")
	if fudging == "privately" and not hidden_from_players:
		return Result.fail(&"players_see_it", "Players see that roll, so at this table it can't be changed (only your hidden rolls can).")
	var before := int(res.get("total", 0))
	res["total"] = new_total
	res["overridden_from"] = before
	_overrides.append({"at": int(clock.call()), "label": label, "who": who, "from": before, "to": new_total, "note": note.left(MAX_TEXT), "told": fudging == "openly"})
	if fudging == "openly":
		notice.emit("all", "The DM adjusted %s's %s roll: %d → %d.%s" % [who, label, before, new_total, (" " + note) if not note.is_empty() else ""], &"info")
	_recheck(where, new_total)
	changed.emit()
	return Result.success()


func overrides() -> Array[Dictionary]:
	return _overrides


func _recheck(where: Dictionary, total: int) -> void:
	if where.has("declaration"):
		var d := _decls.get(str(where["declaration"]), {}) as Dictionary
		var spec: Dictionary = d.get("roll", {})
		if str(where.get("side", "player")) == "player" and int(spec.get("dc", 0)) > 0 and not bool(spec.get("contested", false)):
			spec["beats_dc"] = total >= int(spec["dc"])
		if bool(spec.get("contested", false)) and spec.get("result") is Dictionary and spec.get("opposed") is Dictionary:
			spec["wins"] = int((spec["result"] as Dictionary).get("total", 0)) >= int((spec["opposed"] as Dictionary).get("total", 0))


## The author takes their declaration back.
func withdraw(actor: String, id: String) -> Result:
	if not _decls.has(id) or String(_decls[id]["actor"]) != actor:
		return Result.fail(&"gone", "That declaration isn't yours or isn't open.")
	if not (_decls[id]["status"] in [PENDING, REVISE]):
		return Result.fail(&"closed", "The DM already answered it.")
	_decls[id]["status"] = WITHDRAWN
	changed.emit()
	return Result.success()


## The DM moves the spotlight (whose turn it is), or "" for everyone.
func set_spotlight(actor: String, combat: bool) -> void:
	var moved := actor != spotlight
	spotlight = actor
	in_combat = combat
	changed.emit()
	if moved:
		spotlight_changed.emit(actor, combat)


func declaration(id: String) -> Dictionary:
	return _decls.get(id, {})


func pending() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in _order:
		if _decls[id]["status"] == PENDING:
			out.append(_decls[id])
	return out


## What `actor` may see: everything for the DM; for a player, their own plans and everyone's public ones.
## A hidden DC, the opponent's roll and the success verdict stay with the DM until the DM resolves it.
func view_for(actor: String, is_dm: bool) -> Dictionary:
	var list: Array = []
	for id in _order:
		var d := _decls[id]
		if is_dm or String(d["actor"]) == actor or (not bool(d["private"]) and d["status"] in [APPROVED, CHANGED, DONE]):
			var copy := d.duplicate(true)
			copy["status"] = String(copy["status"])
			if not is_dm and copy.has("roll"):
				var spec: Dictionary = copy["roll"]
				if bool(spec.get("dc_hidden", true)):
					spec.erase("dc")
					if spec.get("result") is Dictionary:
						(spec["result"] as Dictionary).erase("outcome")
						(spec["result"] as Dictionary).erase("margin")
				if bool(spec.get("dc_hidden", true)):
					spec.erase("beats_dc")
				spec.erase("opposed")
				spec.erase("wins")
				spec.erase("opponent_bonus")
			list.append(copy)
	var view := {"mode": mode, "in_combat": in_combat, "spotlight": spotlight, "declarations": list, "calls": calls_for(actor, is_dm), "fudging": fudging if is_dm else "",
		"reactions": _reactions_for(actor, is_dm), "rolls": _rolls_for(actor, is_dm), "reaction_prefs": (_prefs.get(actor, {}) as Dictionary).duplicate(), "now_ms": int(clock.call())}
	if is_dm:
		view["overrides"] = _overrides.duplicate(true)
	elif fudging != "openly":
		_strip_overrides(list)
	return view


## Under "privately" a player never learns a total was changed (only hidden rolls can be, anyway).
static func _strip_overrides(list: Array) -> void:
	for d: Variant in list:
		var spec: Variant = (d as Dictionary).get("roll")
		if spec is Dictionary and (spec as Dictionary).get("result") is Dictionary:
			((spec as Dictionary)["result"] as Dictionary).erase("overridden_from")


## One line for the table feed: "Moves to the door; Action: attack the guard".
static func summary(d: Dictionary) -> String:
	var steps: Array = d.get("dm_steps", []) if not (d.get("dm_steps", []) as Array).is_empty() else d.get("steps", [])
	var parts := PackedStringArray()
	for s: Variant in steps:
		var step := s as Dictionary
		parts.append("%s: %s" % [KIND_NAMES.get(str(step.get("kind", "other")), "Other"), str(step.get("text", ""))])
	var intent := str(d.get("intent", ""))
	if parts.is_empty():
		return intent
	return ("%s. " % intent if not intent.is_empty() else "") + "; ".join(parts)


func _add(d: Dictionary) -> void:
	var id := String(d["id"])
	_decls[id] = d
	_order.append(id)
	while _order.size() > LOG_SIZE:
		_decls.erase(_order.pop_front())
