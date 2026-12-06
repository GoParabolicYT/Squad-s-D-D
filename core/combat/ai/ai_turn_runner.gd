class_name AiTurnRunner
extends RefCounted
## Plays a MonsterBrain plan on the DM's side, one step at a time, through the same doors the DM's clicks
## use: moves and economy changes are sent as they are; attacks and saves are rolled through the dice host
## (CombatRunner) first, so the dice tray shows them, hidden monster rolls stay hidden, and every step is a
## normal, logged, undoable command.
##
##   var ai := AiTurnRunner.new(link.runner, link.store_state_reader, link.request)
##   var plan := MonsterBrain.plan(state, id, seed)
##   ai.run(plan)                    # or run_step(plan, i) for step-by-step and the "AI runs it" timer
##
## On-hit riders: the ones combat knows (CombatRiders: ghoul and ghast paralysis, a wolf's knock-down, a
## specter's drain) are rolled by the attack command itself, or prompted when the DM's "prompt me for on-hit
## saves" rule is on; the runner never rolls those, it only reports combat's rider line or prompt. Only a
## rider combat doesn't know (the data's: a mimic's glue) is applied here. Pounce and Charge get their
## Strength save, and a prone pounce victim draws the bonus bite. A target that dropped mid-multiattack is
## swapped for another one in reach, or the swing is skipped. A hit a hero could turn with Shield waits for
## the DM's answer (run_step's "ask", then answer()), the same question the DM's own attacks ask.

## "auto": roll a rider only when combat didn't already; "always"; "never" (the DM does it).
var rider_mode := "auto"
## Before a hit a hero could turn with Shield lands, run_step stops with {"ask": {...}} so the DM can ask the
## player (AiDirector waits for answer()). Off by default (the hit lands, as for any caller that can't ask);
## the DM's AI panel turns it on.
var ask_shield := false
var runner: CombatRunner
var read: Callable
var send: Callable


func _init(combat_runner: CombatRunner, reader: Callable, sender: Callable) -> void:
	runner = combat_runner
	read = reader
	send = sender


func state() -> Dictionary:
	var s: Variant = read.call()
	return s if s is Dictionary else {}


func _send(type: StringName, payload: Dictionary) -> Result:
	var r: Variant = send.call(type, payload)
	return r if r is Result else Result.fail(&"bad_link", "Lantern couldn't send that.")


## Runs every step that's left from `from`. Value: [step texts]. Stops at the first refusal (its Result).
func run(plan: Dictionary, from: int = 0) -> Result:
	var texts: Array[String] = []
	var i := from
	while i < (plan.get("steps", []) as Array).size():
		var r := run_step(plan, i)
		if not r.ok:
			return r
		if (r.value as Dictionary).has("ask"):
			# nobody to ask here: the hit lands
			r = answer(plan, (r.value as Dictionary)["ask"], false)
			if not r.ok:
				return r
		texts.append(String((r.value as Dictionary).get("text", "")))
		i += 1
	return Result.success(texts)


## Runs step `i` (it may add follow-up steps right after itself). Value: {"text", "hit"?, "skipped"?}.
func run_step(plan: Dictionary, i: int) -> Result:
	var steps: Array = plan.get("steps", [])
	if i < 0 or i >= steps.size():
		return Result.fail(&"no_step", "That plan has no more steps.")
	var st: Dictionary = steps[i]
	var actor := String(plan.get("actor", ""))
	st["done"] = true
	if st.has("standard") and String(st["standard"]) != "hide":
		return _standard(st, actor)
	match String(st.get("kind", "")):
		"note":
			return Result.success({"text": String(st.get("text", ""))})
		"attack":
			return _attack(plan, i, actor)
		"save":
			return _save(st, actor)
		"hide":
			return _hide(st, actor)
		"reveal":
			return _reveal(actor, st)
		_:
			var t := StringName(String(st.get("type", "")))
			if t == &"":
				return Result.success({"text": String(st.get("text", ""))})
			var r := _send(t, st.get("payload", {}))
			if not r.ok and r.code != &"no_change":
				return r
			return Result.success({"text": String(st.get("text", ""))})


# ------------------------------------------------------------------------------------------------ steps

## Dodge, Disengage or Dash through combat's own standard action (a turn state: no opportunity attacks after a
## Disengage, disadvantage against a Dodger, the Dash's feet added to its movement).
func _standard(st: Dictionary, actor: String) -> Result:
	var spend := String(st.get("spend", (st.get("payload", {}) as Dictionary).get("spend", "action")))
	var r := runner.standard(actor, String(st["standard"]), {"spend": spend})
	if not r.ok and r.code != &"no_change":
		return r
	return Result.success({"text": String(st.get("text", ""))})


func _reveal(actor: String, st: Dictionary) -> Result:
	var s := state()
	var c := CombatState.combatant(s, actor)
	if bool(c.get("hidden", false)):
		var r := _send(CombatModule.UPDATE, {"id": actor, "patch": {"hidden": false}})
		if not r.ok and r.code != &"no_change":
			return r
	var tok := CombatState.token_of(state(), c)
	if bool(tok.get("hidden", false)):
		var ref := CombatState.token_ref(c)
		_send(TokenModule.UPDATE, {"map": ref["map"], "id": ref["id"], "patch": {"hidden": false}})
	if not RulesAdapter.entry("condition", "hidden").is_empty() and CombatState.has_condition(state(), CombatState.combatant(state(), actor), "hidden"):
		_send(CombatModule.CONDITION_REMOVE, {"target": actor, "condition": "hidden"})
	return Result.success({"text": String(st.get("text", ""))})


## Hide: combat's Hide (its Stealth roll, hidden from players, and the "hidden" turn state), then the roll
## against the best passive Perception among the heroes: when it beats them all the creature drops out of the
## players' sight (the combatant goes hidden and its token with it) until it attacks.
func _hide(st: Dictionary, actor: String) -> Result:
	var spend := String(st.get("spend", "bonus_action"))
	var r := runner.standard(actor, "hide", {"spend": spend})
	if not r.ok:
		return r
	var s := state()
	var c := CombatState.combatant(s, actor)
	var hs: Variant = (c.get("states", {}) as Dictionary).get("hidden", {}) if c.get("states") is Dictionary else {}
	var stealth := int((hs as Dictionary).get("stealth", 0)) if hs is Dictionary else 0
	var best := 0
	var who := ""
	for e: Dictionary in CombatState.in_order(s):
		if String(e.get("kind", "")) != "pc" and not bool(e.get("ally", false)):
			continue
		if CombatState.is_defeated(s, e):
			continue
		var pp := passive_perception(s, e)
		if pp > best:
			best = pp
			who = String(e.get("name", ""))
	if stealth < best:
		return Result.success({"text": "Tries to hide (Stealth %d) but %s spots it (passive Perception %d)." % [stealth, who, best]})
	if not bool(c.get("hidden", false)):
		var u := _send(CombatModule.UPDATE, {"id": actor, "patch": {"hidden": true}})
		if not u.ok and u.code != &"no_change":
			return u
	return Result.success({"text": "Hides (Stealth %d beats passive Perception %d)." % [stealth, best]})


static func passive_perception(s: Dictionary, c: Dictionary) -> int:
	if CombatState.home(s, c) == CombatState.HOME_CHARACTER:
		var d := CombatState.derived(s, c)
		var b: Variant = (d.get("passive", {}) as Dictionary).get("perception")
		if b is Breakdown:
			return (b as Breakdown).total()
	var st: Dictionary = c.get("stat", {})
	var sen: Dictionary = st.get("senses", {}) if st.get("senses") is Dictionary else {}
	if sen.has("passive_perception"):
		return int(sen["passive_perception"])
	return 10 + CombatState.skill_bonus(s, c, "perception").total()


func _save(st: Dictionary, actor: String) -> Result:
	var targets: Array = []
	var s := state()
	for t: Variant in st.get("targets", []):
		var tc := CombatState.combatant(s, String(t))
		if not tc.is_empty() and not CombatState.is_defeated(s, tc):
			targets.append(String(t))
	if targets.is_empty():
		return Result.success({"text": "Its target is already down.", "skipped": true})
	var plan := runner.plan_save(targets, st.get("spec", {}))
	if not plan.ok:
		return plan
	var sent := runner.send_plan(plan.value)
	if not sent.ok:
		return sent
	return Result.success({"text": String((plan.value as Dictionary).get("preview", st.get("text", "")))})


func _attack(plan: Dictionary, i: int, actor: String) -> Result:
	var st: Dictionary = (plan["steps"] as Array)[i]
	var s := state()
	var tid := String(st.get("target", ""))
	var t := CombatState.combatant(s, tid)
	if t.is_empty() or CombatState.is_defeated(s, t) or CombatState.is_dying(s, t):
		var alt := retarget(s, actor, st)
		if alt.is_empty():
			return Result.success({"text": "%s is down: no one else in reach, so it holds that attack." % t.get("name", "Its target"), "skipped": true})
		tid = alt
		st["target"] = alt
		(st["payload"] as Dictionary)["target"] = alt
	var before := CombatState.log_entries(s).size()
	var prompts_before := CombatState.prompts(s).keys()
	var r := runner.plan_attack(actor, tid, st.get("action", {}), st.get("opts", {}))
	if not r.ok:
		return r
	var pv: Dictionary = r.value
	var q := shield_question(state(), tid, pv) if ask_shield else {}
	if not q.is_empty():
		# the hero may Shield first, as on the DM's own attacks: the turn waits for the answer (answer())
		q.merge({"plan": pv, "step": i, "before": before, "prompts_before": prompts_before}, true)
		return Result.success({"text": String(q["text"]), "ask": q})
	return finish_attack(plan, i, actor, tid, pv, before, prompts_before)


## {"kind": "shield", "target", "text"} when a hero hit by this attack could turn it with Shield (+5 AC, their
## reaction and a slot) and has it ready; {} otherwise (no hit, a critical hit, or Shield wouldn't be enough).
static func shield_question(s: Dictionary, tid: String, pv: Dictionary) -> Dictionary:
	var t := CombatState.combatant(s, tid)
	if t.is_empty() or not bool(pv.get("hit", false)) or not CombatSpells.can_shield(s, t):
		return {}
	var roll: Dictionary = (pv.get("payload", {}) as Dictionary).get("roll", {})
	var ac := CombatState.ac(s, t)
	if not CombatSpells.shield_turns(int(roll.get("total", 0)), ac, bool(pv.get("crit", false))):
		return {}
	return {"kind": "shield", "target": tid, "text": "%s is hit: %d against AC %d. With Shield (a reaction and a 1st-level slot) the AC is %d until the start of their next turn, and this attack misses." % [
		t.get("name", ""), int(roll.get("total", 0)), ac, ac + 5]}


## The answer to a Shield question (`q` from run_step's "ask"): `cast` spends the hero's reaction and lowest slot
## on Shield first, then the attack lands against the AC as it is now. Value: like run_step's.
func answer(plan: Dictionary, q: Dictionary, cast: bool) -> Result:
	var actor := String(plan.get("actor", ""))
	var tid := String(q.get("target", ""))
	var lead := ""
	if cast:
		var s := state()
		var t := CombatState.combatant(s, tid)
		var slot := CombatSpells.shield_slot(s, t)
		if slot > 0:
			var c := runner.cast(tid, "shield", slot, [tid])
			if not c.ok:
				return c
			lead = "%s casts Shield (AC %d). " % [t.get("name", ""), CombatState.ac(state(), CombatState.combatant(state(), tid))]
	var r := finish_attack(plan, int(q.get("step", 0)), actor, tid, q.get("plan", {}), int(q.get("before", 0)), q.get("prompts_before", []))
	if r.ok and not lead.is_empty():
		var v: Dictionary = r.value
		v["text"] = lead + String(v.get("text", ""))
	return r


## Sends a planned attack and does what follows a hit (riders, Pounce, Charge). Combat judges the hit against
## the AC when it lands, so a hero's Shield in between turns it into a miss: its log line says how it went.
func finish_attack(plan: Dictionary, i: int, actor: String, tid: String, pv: Dictionary, before: int, prompts_before: Array) -> Result:
	var st: Dictionary = (plan["steps"] as Array)[i]
	var sent := runner.send_plan(pv)
	if not sent.ok:
		return sent
	var hit := bool(pv.get("hit", false))
	var text := String(pv.get("preview", ""))
	var landed := _attack_line(state(), actor, tid)
	var kind := String((landed.get("fx", {}) as Dictionary).get("kind", "")) if landed.get("fx") is Dictionary else ""
	if kind in ["hit", "crit", "miss"] and (kind != "miss") != hit:
		hit = kind != "miss"
		text = String(landed.get("dm", landed.get("text", text)))
	if hit:
		var rider: Dictionary = st.get("rider", {})
		var akey := String((st.get("action", {}) as Dictionary).get("key", ""))
		if bool(rider.get("battle", false)) or not CombatRiders.for_attack(CombatState.combatant(state(), actor), akey).is_empty():
			# combat rolled (or prompted, or waved off) this rider with the attack itself: only report it
			var note := battle_rider_text(state(), tid, before, prompts_before)
			if not note.is_empty():
				text += " · " + note
		elif not rider.is_empty():
			var rr := _rider(actor, tid, rider, before, prompts_before)
			if not rr.ok:
				return rr
			if not String(rr.value).is_empty():
				text += " · " + String(rr.value)
		var special: Dictionary = st.get("pounce", st.get("charge", {}))
		if not special.is_empty():
			var pr := _knock_down(actor, tid, special)
			if pr.ok and not String(pr.value).is_empty():
				text += " · " + String(pr.value)
			if st.has("pounce"):
				_queue_pounce_bite(plan, i, actor, tid, special)
	return Result.success({"text": text, "hit": hit})


## The newest attack line of `actor` at `tid` among the last few log lines ({} when none).
static func _attack_line(s: Dictionary, actor: String, tid: String) -> Dictionary:
	var lines := CombatState.log_entries(s)
	for k in range(lines.size() - 1, maxi(-1, lines.size() - 13), -1):
		var e: Variant = lines[k]
		if e is Dictionary and String((e as Dictionary).get("kind", "")) == "attack" and String((e as Dictionary).get("actor", "")) == actor \
				and String((e as Dictionary).get("target", "")) == tid:
			return e as Dictionary
	return {}


## Another enemy this attack can reach from where the attacker stands, or "".
func retarget(s: Dictionary, actor: String, st: Dictionary) -> String:
	var world := AiWorld.new(s, actor)
	var me := world.unit(actor)
	var a: Dictionary = st.get("action", {})
	var atk: Dictionary = a.get("attack", {}) if a.get("attack") is Dictionary else {}
	var ranged := String(atk.get("kind", "")).contains("ranged")
	var reach := float(atk.get("reach", 5))
	var rng: Dictionary = atk.get("range", {}) if atk.get("range") is Dictionary else {}
	var best := ""
	var best_g := INF
	for e: Dictionary in world.enemies_of(me):
		var g := world.gap_units(me, e)
		if not bool(me.get("on_map", false)):
			g = 5.0
		var ok := g <= reach + 0.01 or (ranged and g <= float(rng.get("long", rng.get("normal", 0))) + 0.01 and world.los(me["pos"], e["pos"]))
		if ok and (g < best_g - 1e-6 or (is_equal_approx(g, best_g) and float(e["frac"]) < float(world.unit(best).get("frac", 1.0)))):
			best_g = g
			best = String(e["id"])
	return best


## Did combat already roll this rider (the battle's own on-hit save)? Looks at what the attack added: a save
## or condition line about the target after the attack line, or a new prompt for the target.
static func rider_already_rolled(s: Dictionary, tid: String, condition: String, log_before: int, prompts_before: Array) -> bool:
	var lines := CombatState.log_entries(s)
	var name := CombatState.name_of(s, tid)
	for i in range(log_before, lines.size()):
		var e: Dictionary = lines[i]
		var kind := String(e.get("kind", ""))
		if kind == "attack":
			continue
		var about := String(e.get("target", "")) == tid or (e.get("targets", []) as Array).has(tid)
		var txt := (String(e.get("dm", "")) + " " + String(e.get("text", ""))).to_lower()
		if kind in ["save", "condition", "rider"] and (about or txt.contains(name.to_lower())):
			return true
		if not condition.is_empty() and txt.contains(condition) and txt.contains(name.to_lower()):
			return true
	for pid: Variant in CombatState.prompts(s):
		if prompts_before.has(pid):
			continue
		var p: Dictionary = CombatState.prompts(s)[pid]
		if String(p.get("target", "")) == tid and not String(p.get("kind", "")) in ["concentration", "death_save"]:
			return true
	return false


## What combat did with the hit's rider (its "rider" / "condition" log lines about `tid` since `log_before`,
## the DM's view), or that a rider prompt now waits for the DM. "" when nothing was logged.
static func battle_rider_text(s: Dictionary, tid: String, log_before: int, prompts_before: Array) -> String:
	var bits: PackedStringArray = []
	var lines := CombatState.log_entries(s)
	for i in range(log_before, lines.size()):
		var e: Dictionary = lines[i]
		if not String(e.get("kind", "")) in ["rider", "condition"] or String(e.get("target", "")) != tid:
			continue
		var dm := String(e.get("dm", ""))
		bits.append(dm if not dm.is_empty() else String(e.get("text", "")))
	var prompts := CombatState.prompts(s)
	for pid: Variant in prompts:
		var p: Dictionary = prompts[pid]
		if not prompts_before.has(pid) and String(p.get("kind", "")) == "rider" and String(p.get("target", "")) == tid:
			bits.append("Rider save waiting for the DM (DC %d)." % int(p.get("dc", 0)))
	return " ".join(bits)


## A rider combat doesn't know (the data's: a mimic's glue): applied here, never one combat already handled.
## With the DM's "prompt me for on-hit saves" rule on, only a note is given (the DM rolls it).
func _rider(actor: String, tid: String, rider: Dictionary, log_before: int, prompts_before: Array) -> Result:
	if rider_mode == "never" or bool(rider.get("battle", false)):
		return Result.success("")
	var s := state()
	var t := CombatState.combatant(s, tid)
	if t.is_empty() or CombatState.is_defeated(s, t):
		return Result.success("")
	if rider_mode == "auto" and rider_already_rolled(s, tid, String(rider.get("condition", "")), log_before, prompts_before):
		return Result.success("")
	if not bool(rider.get("automatic", false)) and rider_mode == "auto" and bool(CombatState.setting(s, "prompt_riders")):
		var sv0: Dictionary = rider.get("save", {})
		return Result.success("DM: DC %d %s save or %s (%s)." % [int(sv0.get("dc", 10)), String(sv0.get("ability", "con")).capitalize(), rider.get("condition", ""), rider.get("label", "on hit")])
	var world := AiWorld.new(s, actor)
	var tu := world.unit(tid)
	if not MonsterBrain.rider_applies(world, tu, rider):
		return Result.success("%s isn't affected (%s)." % [t.get("name", ""), "already %s" % rider.get("condition", "") if world.has_cond(tu, String(rider.get("condition", ""))) else "immune"])
	var label := String(rider.get("label", "On-hit effect"))
	if bool(rider.get("automatic", false)):
		var r := _send(CombatModule.CONDITION_ADD, {"target": tid, "condition": rider["condition"], "source": label, "duration": rider.get("duration", {"kind": "until_removed"})})
		return Result.success("%s is %s." % [t.get("name", ""), rider["condition"]]) if r.ok else r
	var sv: Dictionary = rider.get("save", {})
	var spec := {"source": actor, "label": label, "ability": String(sv.get("ability", "con")), "dc": int(sv.get("dc", 10)), "on_success": "none",
		"damage": [], "conditions": [{"condition": String(rider["condition"]), "duration": rider.get("duration", {"kind": "until_removed"})}], "spend": ""}
	var p := runner.plan_save([tid], spec)
	if not p.ok:
		return p
	var sent := runner.send_plan(p.value)
	if not sent.ok:
		return sent
	return Result.success(String((p.value as Dictionary).get("preview", "")))


## Pounce or Charge: a DC n Strength save or the target is knocked prone.
func _knock_down(actor: String, tid: String, special: Dictionary) -> Result:
	var s := state()
	var t := CombatState.combatant(s, tid)
	if t.is_empty() or CombatState.is_defeated(s, t) or CombatState.has_condition(s, t, "prone"):
		return Result.success("")
	var spec := {"source": actor, "label": "%s's %s" % [CombatState.name_of(s, actor), "Pounce" if special.has("bonus") else "Charge"], "ability": "str",
		"dc": int(special.get("dc", 13)), "on_success": "none", "damage": [], "conditions": [{"condition": "prone", "duration": {"kind": "until_removed"}}], "spend": ""}
	var p := runner.plan_save([tid], spec)
	if not p.ok:
		return p
	var sent := runner.send_plan(p.value)
	if not sent.ok:
		return sent
	return Result.success(String((p.value as Dictionary).get("preview", "")))


func _queue_pounce_bite(plan: Dictionary, i: int, actor: String, tid: String, pounce: Dictionary) -> void:
	var s := state()
	var t := CombatState.combatant(s, tid)
	var me := CombatState.combatant(s, actor)
	if not CombatState.has_condition(s, t, "prone") or int((me.get("economy", {}) as Dictionary).get("bonus_action", 0)) <= 0:
		return
	var bite := MonsterStats.find_action(AiProfiles.stat_for(me), String(pounce.get("bonus", "bite")))
	if bite.is_empty():
		return
	var step := {"kind": "attack", "type": CombatModule.ATTACK, "rolled": true, "target": tid, "action": bite, "opts": {"spend": "bonus_action"},
		"payload": {"attacker": actor, "target": tid, "action": {"name": bite.get("name", ""), "key": bite.get("key", "")}},
		"text": "Pounce: bonus-action %s at the prone %s." % [String(bite.get("name", "bite")).to_lower(), t.get("name", "")]}
	(plan["steps"] as Array).insert(i + 1, step)


## A morale save for `actor`: a DC `dc` Wisdom save rolled through the dice host (hidden from players).
## Value: {"passed": bool, "total": int, "text"}.
func roll_morale(actor: String, dc: int = 10) -> Result:
	var s := state()
	var c := CombatState.combatant(s, actor)
	if c.is_empty():
		return Result.fail(&"no_combatant", "That creature isn't in the fight.")
	var b := CombatState.save_bonus(s, c, "wis")
	var req := RollRequest.new(&"save", "%s: morale (Wis save)" % c.get("name", ""), "1d20")
	for p: Dictionary in b.parts:
		req.add_modifier(String(p["label"]), int(p["value"]))
	req.dc = dc
	var r := runner.dice.roll(req, true)
	if not r.ok:
		return r
	var res: RollResult = r.value
	var passed := res.total >= dc
	return Result.success({"passed": passed, "total": res.total, "text": "Morale save %d vs DC %d: %s." % [res.total, dc, "holds" if passed else "breaks"]})
