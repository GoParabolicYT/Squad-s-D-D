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
## `to` is an actor id, "dm" (the DM and co-DMs) or "all".
signal notice(to: String, text: String, kind: StringName)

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
	spotlight = actor
	in_combat = combat
	changed.emit()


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
	return {"mode": mode, "in_combat": in_combat, "spotlight": spotlight, "declarations": list}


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
