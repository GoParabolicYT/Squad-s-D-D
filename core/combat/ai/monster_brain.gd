class_name MonsterBrain
extends RefCounted
## Monster and NPC combat AI (D2-AI-01..07): plans one creature's turn as the steps a DM would take, built only
## from the existing commands (table.token.move, combat.attack, combat.save, combat.economy.set,
## combat.combatant.update, combat.condition.*, combat.ready, combat.concentration.set), so every step is
## logged, undoable and goes through the host's checks like a click would.
##
##   var cmds := MonsterBrain.plan_turn(state, goblin_id, seed)     # Array[Command]
##   var plan := MonsterBrain.plan(state, goblin_id, seed)          # the same, with reasons, path and target
##   var group := MonsterBrain.plan_group(state, ghoul_ids, seed)   # one plan each, no two on one square
##
## Attacks and saves need dice: their commands come back as intents ({"needs_roll": true}, no roll) that
## AiTurnRunner rolls through the dice host before sending; the host refuses them unrolled, so an intent can
## never land by mistake. Everything else is ready to send.
##
## How a turn is chosen: the profile (AiProfiles) scores every enemy the creature perceives (nearest, most
## hurt, paralysed, prone, isolated, caster...), every attack it can make (multiattack, a recharge ability, a
## spell, a rider like paralysis, Pack Tactics, cover, range) and every square it can reach this turn (NavGrid:
## walls, doors, other creatures, difficult terrain), and picks the best mix. Morale (flee, fade, surrender, a
## morale save) and boss phases come first. Deterministic: the same state and seed give the same plan.
##
## Pure: no nodes, no clock, never changes the state it reads.

const STAND_UP := "stand_up"
## Advantage and disadvantage reasons only the AI works out (combat adds the ones from conditions, and the
## unseen attacker, itself): an attack step passes these in its opts for CombatRunner.plan_attack.
const SITUATIONAL: Array[String] = ["Pack Tactics", "an enemy is next to it", "long range", "second attack of its Multiattack"]

static var _re_cache: Dictionary = {}
static var _rider_cache: Dictionary = {}

## The commands for `combatant_id`'s turn (see the class comment for rolled steps).
static func plan_turn(state: Dictionary, combatant_id: String, rng_seed: int) -> Array[Command]:
	return commands(plan(state, combatant_id, rng_seed))


## The full plan: {"actor", "name", "profile", "phase", "say", "target", "target_name", "steps": [step],
##   "reasons": [String], "path": [[x, y]], "map", "start_pos", "end_pos", "morale": {...}, "summary"}.
## opts: {"profile": override id, "morale": "fight" (a passed morale save) | "flee" | "surrender" | "fade",
##   "targeted": {id: n} (what earlier members of a group already chose), "ignore": [ids not to target]}.
static func plan(state: Dictionary, combatant_id: String, rng_seed: int, opts: Dictionary = {}) -> Dictionary:
	var world := AiWorld.new(state, combatant_id)
	return plan_in(world, combatant_id, rng_seed, opts)


## Plans a group (one initiative count) in order: each member moves in the planning copy before the next is
## planned, so they never end on the same square and spread their attacks sensibly.
static func plan_group(state: Dictionary, ids: Array, rng_seed: int, opts: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if ids.is_empty():
		return out
	var world := AiWorld.new(state, String(ids[0]))
	var targeted := {}
	var i := 0
	for idv: Variant in ids:
		var id := String(idv)
		var o := opts.duplicate(true)
		o["targeted"] = targeted.duplicate()
		var p := plan_in(world, id, rng_seed + i * 7919, o)
		if p.get("end_pos") is Vector2 and bool(world.unit(id).get("on_map", false)):
			world.move_unit(id, p["end_pos"])
		var t := String(p.get("target", ""))
		if not t.is_empty():
			targeted[t] = int(targeted.get(t, 0)) + 1
		out.append(p)
		i += 1
	return out


## The plan's steps as Commands (notes and dice-only steps have no command and are left out).
static func commands(p: Dictionary) -> Array[Command]:
	var out: Array[Command] = []
	var n := 0
	for s: Variant in p.get("steps", []):
		var sd: Dictionary = s
		var t := StringName(String(sd.get("type", "")))
		if t == &"":
			continue
		n += 1
		var c := Command.new()
		c.id = "cmd_ai_%s_%d" % [String(p.get("actor", "")).right(10).to_lower(), n]
		c.type = t
		c.actor = "dm"
		c.at_ms = 0
		var payload: Dictionary = (sd.get("payload", {}) as Dictionary).duplicate(true)
		if bool(sd.get("rolled", false)):
			payload["needs_roll"] = true
		c.payload = payload
		out.append(c)
	return out


# ------------------------------------------------------------------------------------------------ the plan

static func plan_in(world: AiWorld, cid: String, rng_seed: int, opts: Dictionary = {}) -> Dictionary:
	var me := world.unit(cid)
	var out := {"actor": cid, "name": String(me.get("name", "")), "profile": "", "phase": 0, "say": "", "target": "", "target_name": "",
		"steps": [], "reasons": [], "path": [], "map": world.map_id, "morale": {"state": "fight"}, "summary": "",
		"start_pos": me.get("pos", Vector2.ZERO), "end_pos": me.get("pos", Vector2.ZERO)}
	if me.is_empty():
		_why(out, "Not in the fight.")
		return _finish(out)
	var c: Dictionary = me["c"]
	var rng := RandomNumberGenerator.new()
	rng.seed = rng_seed ^ cid.hash()
	var prof := AiProfiles.profile_for(c, String(opts.get("profile", "")))
	out["profile"] = String(prof.get("profile", ""))
	prof = _phase(prof, me, out)
	if not world.standing(me):
		_why(out, "%s is out of the fight." % me["name"])
		return _finish(out)
	if bool(me.get("incap", false)) or world.is_helpless(me) and not world.has_cond(me, "restrained"):
		_why(out, "%s can't act (%s)." % [me["name"], ", ".join(me["conds"])])
		return _finish(out)
	var eco: Dictionary = c.get("economy", {}) if c.get("economy") is Dictionary else ActionModel.new_turn(int(me["speed"]))
	var speed := int(me["speed"])
	if Conditions.speed_zero(me["effects"]):
		speed = 0
	var tok: Dictionary = me.get("tok", {})
	var budget := maxf(0.0, float(maxi(speed, int(eco.get("movement", speed)) if speed > 0 else 0)) - float(tok.get("moved_ft", 0.0)))
	var ctx := {"world": world, "me": me, "c": c, "prof": prof, "rng": rng, "out": out, "opts": opts, "eco": eco, "speed": speed,
		"action": int(eco.get("action", 0)) > 0, "attacks_left": int(eco.get("attacks_left", 0)), "bonus": int(eco.get("bonus_action", 0)) > 0,
		"budget": budget, "mid": String(prof.get("monster", ""))}
	# Prone: stand up first (half its speed).
	if world.has_cond(me, "prone") and speed > 0 and budget >= speed / 2.0:
		_add(out, {"kind": STAND_UP, "type": CombatModule.CONDITION_REMOVE, "payload": {"target": cid, "condition": "prone"},
			"text": "Stands up (half its movement)."})
		ctx["budget"] = budget - speed / 2.0
	# Morale and boss phase 3.
	var morale := _morale(world, me, prof, opts)
	out["morale"] = morale
	var state_m := String(morale.get("state", "fight"))
	if state_m in ["flee", "fade", "surrender"]:
		_plan_break(ctx, state_m, String(morale.get("why", "")))
		return _finish(out)
	if state_m == "check":
		_why(out, "Morale: %s. Roll a DC %d Wisdom save; on a failure it %s." % [morale["why"], int((morale["save"] as Dictionary)["dc"]), morale.get("on_fail", "flees")])
	if not bool(ctx["action"]) and int(ctx["attacks_left"]) <= 0 and not bool(ctx["bonus"]) and float(ctx["budget"]) <= 0.0:
		_why(out, "Nothing left this turn.")
		return _finish(out)
	_plan_fight(ctx)
	return _finish(out)


static func _finish(out: Dictionary) -> Dictionary:
	var bits: Array[String] = []
	for s: Variant in out["steps"]:
		var t := String((s as Dictionary).get("text", ""))
		if not t.is_empty():
			bits.append(t)
	var head := String(out.get("name", ""))
	if not String(out.get("target_name", "")).is_empty():
		head += " → " + String(out["target_name"])
	out["summary"] = head + (": " + " ".join(bits) if not bits.is_empty() else ": " + " ".join(PackedStringArray(out["reasons"])))
	return out


static func _why(out: Dictionary, text: String) -> void:
	(out["reasons"] as Array).append(text)


static func _add(out: Dictionary, step: Dictionary) -> void:
	(out["steps"] as Array).append(step)


# ------------------------------------------------------------------------------------------------ phases and morale

## Boss phases: the first phase whose "above" the HP fraction is over. A phase can swap the profile, set a
## leash and turn on fleeing.
static func _phase(prof: Dictionary, me: Dictionary, out: Dictionary) -> Dictionary:
	var phases: Variant = prof.get("phases", [])
	if not (phases is Array) or (phases as Array).is_empty():
		return prof
	var frac := float(me.get("frac", 1.0))
	var i := 0
	for ph: Variant in phases:
		var pd: Dictionary = ph
		if frac > float(pd.get("above", 0.0)) or i == (phases as Array).size() - 1:
			var base := AiProfiles.base_profile(String(pd.get("profile", "brute")))
			var keep := {"monster": prof.get("monster", ""), "profile": prof.get("profile", ""), "leader": true, "exit": prof.get("exit", ""),
				"morale": prof.get("morale", {}), "phases": phases}
			var merged := AiProfiles.merge(base, keep)
			if pd.has("leash_ft"):
				merged["leash_ft"] = pd["leash_ft"]
			if bool(pd.get("flee", false)):
				merged["phase_flee"] = true
				merged["or_parley"] = bool(pd.get("or_parley", false))
			out["phase"] = i + 1
			out["say"] = String(pd.get("say", ""))
			_why(out, String(pd.get("say", "")))
			return merged
		i += 1
	return prof


## {"state": fight | check | flee | fade | surrender, "why", "save"?: {ability, dc}, "on_fail"?}
static func _morale(world: AiWorld, me: Dictionary, prof: Dictionary, opts: Dictionary) -> Dictionary:
	var forced := String(opts.get("morale", ""))
	if forced in ["flee", "fade", "surrender"]:
		return {"state": forced, "why": "its nerve broke (failed morale save)"}
	if bool(prof.get("phase_flee", false)):
		return {"state": "flee", "why": "badly hurt: it makes for its way out%s" % (" or begs to parley" if bool(prof.get("or_parley", false)) else "")}
	var m: Dictionary = prof.get("morale", {}) if prof.get("morale") is Dictionary else {}
	var on_break := String(m.get("on_break", "flee"))
	if bool(m.get("never", false)):
		return {"state": "fight", "why": "never flees"}
	var frac := float(me.get("frac", 1.0))
	if float(m.get("flee_below", 0.0)) > 0.0 and int(me.get("max", 0)) > 0 and frac <= float(m["flee_below"]):
		return {"state": on_break, "why": "badly hurt (%d of %d HP)" % [int(me["cur"]), int(me["max"])]}
	if int(m.get("flee_hp", 0)) > 0 and int(me.get("max", 0)) > 0 and int(me["cur"]) <= int(m["flee_hp"]):
		return {"state": on_break, "why": "down to %d HP" % int(me["cur"])}
	if forced == "fight":
		return {"state": "fight", "why": "passed its morale save"}
	var why := ""
	var mid := String(prof.get("monster", ""))
	if bool(m.get("leader_down", false)):
		var leaders := AiProfiles.leaders_of(mid)
		var words := AiProfiles.words("leader_words")
		for id: String in world.ids:
			var u := world.unit(id)
			if id == String(me["id"]) or world.hostile(me, u) or world.standing(u):
				continue
			var umid := AiProfiles.monster_id_of(u["c"])
			var is_leader := leaders.has(umid)
			if not is_leader and umid == mid:
				var lname := String(u["name"]).to_lower()
				for w: String in words:
					if lname.contains(w):
						is_leader = true
			if is_leader:
				why = "its leader %s has fallen" % u["name"]
				break
	if why.is_empty() and bool(m.get("half_strength", false)):
		var total := 0
		var down := 0
		for id: String in world.ids:
			var u := world.unit(id)
			if world.hostile(me, u):
				continue
			total += 1
			if not world.standing(u):
				down += 1
		if total >= 2 and down * 2 >= total:
			why = "half its side is down (%d of %d)" % [down, total]
	if why.is_empty() and float(m.get("outnumbered", 0.0)) > 0.0:
		var foes := world.enemies_of(me).size()
		var friends := world.allies_of(me).size() + 1
		if foes >= ceili(float(m["outnumbered"]) * friends):
			why = "outnumbered %d to %d" % [foes, friends]
	if why.is_empty():
		return {"state": "fight", "why": ""}
	return {"state": "check", "why": why, "save": {"ability": "wis", "dc": 10}, "on_fail": on_break}


# ------------------------------------------------------------------------------------------------ fleeing, fading, giving up

## Breaking off, it calls for help: hidden allies still in the fight could join (the DM reveals them, or not).
static func _call_for_help(ctx: Dictionary) -> void:
	var world: AiWorld = ctx["world"]
	var me: Dictionary = ctx["me"]
	var names := PackedStringArray()
	var ids: Array = []
	for id: String in world.ids:
		var u := world.unit(id)
		if id == String(me["id"]) or world.hostile(me, u) or not world.standing(u):
			continue
		if bool(u.get("hidden", false)) or bool(u.get("token_hidden", false)):
			names.append(String(u["name"]))
			ids.append(id)
	if names.is_empty():
		return
	_add(ctx["out"], {"kind": "note", "type": "", "text": "Calls for help: %s could join the fight (reveal them if they hear it)." % ", ".join(names),
		"call_help": ids})


static func _plan_break(ctx: Dictionary, how: String, why: String) -> void:
	var world: AiWorld = ctx["world"]
	var me: Dictionary = ctx["me"]
	var out: Dictionary = ctx["out"]
	var prof: Dictionary = ctx["prof"]
	if how == "surrender":
		_why(out, "Morale: %s." % why)
		_call_for_help(ctx)
		_add(out, {"kind": "note", "type": "", "text": "Throws down its weapons and surrenders (DM: accept, or it fights on cornered).", "morale": "surrender"})
		return
	_why(out, "Morale: %s: it %s." % [why, "fades back into cover" if how == "fade" else "flees"])
	_call_for_help(ctx)
	if not world.has_map() or not bool(me.get("on_map", false)) or float(ctx["budget"]) <= 0.0:
		_add(out, {"kind": "note", "type": "", "text": "Tries to get away (no room to move: the DM places it).", "morale": how})
		return
	var enemies := _enemies(ctx)
	var nimble := _has_trait(me, "nimble escape")
	var budget := float(ctx["budget"])
	var action := bool(ctx["action"])
	var bonus := bool(ctx["bonus"])
	var adjacent := false
	for e: Dictionary in enemies:
		if world.gap_units(me, e) <= float(e["reach"]) + 0.01 and bool(e.get("reaction", true)) and not bool(e.get("incap", false)):
			adjacent = true
	var steps_pre: Array[Dictionary] = []
	if adjacent:
		if nimble and bonus:
			steps_pre.append(_std(me, "disengage", "bonus_action", "Nimble Escape: Disengages as a bonus action (no opportunity attacks)."))
			bonus = false
		elif action:
			steps_pre.append(_std(me, "disengage", "action", "Disengages (no opportunity attacks)."))
			action = false
	if action:
		budget += float(ctx["speed"])
		steps_pre.append(_dash(me, int(ctx["speed"]), "Dashes."))
		action = false
	var fl := _flood(ctx, me["pos"], budget)
	var cells: Dictionary = fl["cells"]
	var goal := Vector2(INF, INF)
	var best := -INF
	var exits := world.exits(String(prof.get("exit", "")))
	var hide_ok := how == "fade"
	for cellv: Variant in cells:
		var cell: Vector2 = cellv
		var score := 0.0
		var nearest := INF
		for e: Dictionary in enemies:
			nearest = minf(nearest, world.gap(cell, int(me["fp"]), e["pos"], int(e["fp"])))
		score += minf(nearest, 120.0) / 10.0
		if hide_ok and world.hiding_spot(cell):
			score += 8.0
		if not exits.is_empty():
			var ex := INF
			for x: Dictionary in exits:
				ex = minf(ex, cell.distance_to(x["pos"]))
			score -= ex * 1.5
		else:
			var b := TableGrid.bounds(world.map)
			var edge := minf(minf(cell.x - b.position.x, b.end.x - cell.x), minf(cell.y - b.position.y, b.end.y - cell.y))
			score -= edge * 0.5
		score -= float(cells[cellv]) * 0.01
		if score > best:
			best = score
			goal = cell
	if not is_finite(goal.x):
		_add(out, {"kind": "note", "type": "", "text": "Is cornered: nowhere to run.", "morale": how})
		return
	for s: Dictionary in steps_pre:
		_add(out, s)
	var moved := _move_path(ctx, fl, goal)
	var b2 := TableGrid.bounds(world.map)
	var at_edge := goal.x - b2.position.x < 1.5 or b2.end.x - goal.x < 1.5 or goal.y - b2.position.y < 1.5 or b2.end.y - goal.y < 1.5
	var at_exit := false
	for x: Dictionary in exits:
		if goal.distance_to(x["pos"]) <= 1.5:
			at_exit = true
	if moved and (at_exit or (exits.is_empty() and at_edge)):
		_add(out, {"kind": "note", "type": "", "text": "Reaches the way out: next turn it is gone (DM: remove it from the fight).", "morale": how})
	if how == "fade" and world.hiding_spot(goal):
		if nimble and bonus:
			_add(out, _hide_step(me, "Nimble Escape: Hides as a bonus action."))
		elif action:
			_add(out, _hide_step(me, "Hides in the cover.", "action"))


# ------------------------------------------------------------------------------------------------ fighting

static func _plan_fight(ctx: Dictionary) -> void:
	var world: AiWorld = ctx["world"]
	var me: Dictionary = ctx["me"]
	var out: Dictionary = ctx["out"]
	var prof: Dictionary = ctx["prof"]
	var opts: Dictionary = ctx["opts"]
	var enemies: Array[Dictionary] = []
	for e: Dictionary in _enemies(ctx):
		if not (opts.get("ignore", []) as Array).has(String(e["id"])):
			enemies.append(e)
	if enemies.is_empty():
		_why(out, "%s sees no enemy it can reach or perceive." % me["name"])
		_idle(ctx, null)
		return
	var options := _options(ctx)
	var feats := {}
	for t: Dictionary in enemies:
		feats[String(t["id"])] = _target_score(ctx, t)
	var has_map := world.has_map() and bool(me.get("on_map", false))
	var cells: Dictionary = {}
	var start: Vector2 = me["pos"]
	var budget := float(ctx["budget"])
	if has_map:
		var leash := float(prof.get("leash_ft", INF)) if String(prof.get("move", "")) == "hold" else INF
		var lim := minf(budget, leash) if budget > 0.0 else 0.0
		# One flood for the whole turn, as far as a Dash (or an aggressive bonus dash) could carry it; each use
		# below takes the squares within its own budget (the way to each square is the same).
		var reach := lim
		if budget > 0.0 and not is_finite(leash):
			reach = budget + _dash_ft(ctx)
		ctx["flood"] = _flood(ctx, me["pos"], reach)
		ctx["flood_ft"] = reach
		cells = _within((ctx["flood"] as Dictionary)["cells"], lim)
		var snapped := _snap(world, me)
		if not cells.has(snapped):
			cells[snapped] = 0.0
		start = snapped
	ctx["cells"] = cells
	ctx["start"] = start
	ctx["cell_info"] = {}
	# Nimble Escape will disengage for free (a bonus action): leaving reach costs nothing then.
	ctx["nimble_free"] = bool(ctx["bonus"]) and _has_trait(me, "nimble escape")
	# Pick the best (target, option, square).
	var best := {}
	var best_score := -INF
	if not options.is_empty():
		for t: Dictionary in enemies:
			var ts := float((feats[String(t["id"])] as Dictionary)["score"])
			for o: Dictionary in options:
				var pick := _best_spot(ctx, o, t, has_map)
				if pick.is_empty():
					continue
				var total := ts + float(prof.get("ev_weight", 1.0)) * float(pick["ev"]) / 6.0 + float(pick["cell_score"]) * 0.5 + _style_bonus(prof, pick)
				if total > best_score + 1e-9:
					best_score = total
					best = pick
					best["target"] = t
					best["option"] = o
	# Aggressive (bonus-action dash) or a straight-line charge can open more targets: tried when nothing is in reach.
	if best.is_empty() and has_map and bool(ctx["bonus"]) and bool(prof.get("aggressive", false)) and budget > 0.0:
		ctx["cells"] = _within((ctx["flood"] as Dictionary)["cells"], budget + float(ctx["speed"]))
		ctx["cell_info"] = {}
		for t: Dictionary in enemies:
			var ts := float((feats[String(t["id"])] as Dictionary)["score"])
			for o: Dictionary in options:
				var pick := _best_spot(ctx, o, t, has_map)
				if pick.is_empty():
					continue
				var total := ts + float(pick["ev"]) / 6.0 + float(pick["cell_score"]) * 0.5 + _style_bonus(prof, pick)
				if total > best_score + 1e-9:
					best_score = total
					best = pick
					best["target"] = t
					best["option"] = o
					best["aggressive"] = true
		if best.is_empty():
			ctx["cells"] = cells
			ctx["cell_info"] = {}
	if best.is_empty():
		_approach(ctx, enemies, feats)
		return
	var t: Dictionary = best["target"]
	var o: Dictionary = best["option"]
	out["target"] = String(t["id"])
	out["target_name"] = String(t["name"])
	var why_t := String((feats[String(t["id"])] as Dictionary)["why"])
	_why(out, "Goes for %s%s." % [t["name"], (": " + why_t) if not why_t.is_empty() else ""])
	if bool(best.get("aggressive", false)):
		_add(out, _std(me, "dash", "bonus_action", "Aggressive: a bonus-action dash toward %s." % t["name"], int(ctx["speed"])))
		ctx["bonus"] = false
		ctx["budget"] = budget + float(ctx["speed"])
	var nimble := _has_trait(me, "nimble escape")
	var cell: Vector2 = best.get("cell", start)
	# Leaving an enemy's reach to shoot or skirmish: Nimble Escape first.
	if has_map and cell != start and nimble and bool(ctx["bonus"]) and _oa_count(ctx, start, cell) > 0:
		_add(out, _std(me, "disengage", "bonus_action", "Nimble Escape: Disengages as a bonus action first."))
		ctx["bonus"] = false
		ctx["disengaged"] = true
	if has_map and cell != start:
		if best.has("straight"):
			_move_straight(ctx, cell, float(best["cost"]))
		else:
			_move_path(ctx, ctx["flood"], cell)
	# Out of hiding: the attack itself reveals it (combat does, D2-AI-07), with the unseen attacker's advantage.
	var hidden_attack := bool(me.get("hidden", false)) or bool(me.get("token_hidden", false))
	if hidden_attack:
		_why(out, "Strikes from hiding: advantage, and the attack gives it away.")
	_attack_steps(ctx, o, t, best, hidden_attack)
	if bool(me.get("token_hidden", false)) and not bool(me.get("hidden", false)):
		# only its token was hidden (by hand): combat reveals hidden combatants, so show the token after the attack
		_add(out, {"kind": "reveal", "type": CombatModule.UPDATE, "payload": {"id": me["id"], "patch": {"hidden": false}},
			"text": "Steps out of hiding."})
	ctx["end"] = cell
	_bonus_after(ctx, t, cell)
	_skirmish_retreat(ctx, cell, float(best.get("cost", 0.0)))
	for n: String in (best.get("notes", []) as Array):
		_why(out, n)
	var note := String((prof.get("note", "") if prof.get("note") is String else ""))
	if not note.is_empty():
		_why(out, note)


## The profile's fighting style: "ranged" kiters and skirmishers prefer shooting, "melee" brutes prefer
## closing in ("best" or anything else: no preference).
static func _style_bonus(prof: Dictionary, pick: Dictionary) -> float:
	match String(prof.get("attack", "best")):
		"ranged":
			return 0.0 if bool(pick.get("melee", false)) else 0.6
		"melee":
			return 0.3 if bool(pick.get("melee", false)) else 0.0
	return 0.0


## Nothing to attack: hold, ready, hide or dodge, by profile.
static func _idle(ctx: Dictionary, near: Variant) -> void:
	var me: Dictionary = ctx["me"]
	var out: Dictionary = ctx["out"]
	var prof: Dictionary = ctx["prof"]
	var world: AiWorld = ctx["world"]
	if not bool(ctx["action"]):
		return
	var move := String(prof.get("move", "engage"))
	if bool(me.get("hidden", false)) or bool(me.get("token_hidden", false)):
		_add(out, {"kind": "note", "type": "", "text": "Stays hidden and waits."})
		return
	if move == "hold":
		_add(out, {"kind": "ready", "type": CombatModule.READY, "payload": {"id": me["id"], "trigger": "attacks the first enemy who comes within reach"},
			"text": "Holds its post and readies an attack."})
		return
	if move in ["kite", "skirmish", "ambush"] and world.has_map() and world.hiding_spot(me["pos"]):
		_add(out, _hide_step(me, "Hides.", "action"))
		return
	if move in ["kite", "stay_back"] or String(prof.get("profile", "")) == "cowardly":
		_add(out, _dodge(me))
		return
	_add(out, {"kind": "note", "type": "", "text": "Waits."})


## No attack this turn: move toward the best target (Dash when the profile charges in), or stay in hiding.
static func _approach(ctx: Dictionary, enemies: Array[Dictionary], feats: Dictionary) -> void:
	var world: AiWorld = ctx["world"]
	var me: Dictionary = ctx["me"]
	var out: Dictionary = ctx["out"]
	var prof: Dictionary = ctx["prof"]
	var t: Dictionary = {}
	var best := -INF
	for e: Dictionary in enemies:
		var s := float((feats[String(e["id"])] as Dictionary)["score"])
		if bool(me.get("on_map", false)) and bool(e.get("on_map", false)):
			s -= world.gap_units(me, e) / 30.0
		if s > best:
			best = s
			t = e
	if t.is_empty() or not world.has_map() or not bool(me.get("on_map", false)) or float(ctx["budget"]) <= 0.0:
		if not t.is_empty() and not world.has_map():
			out["target"] = String(t["id"])
			out["target_name"] = String(t["name"])
			_why(out, "No map position: the DM moves it toward %s." % t["name"])
		_idle(ctx, null)
		return
	out["target"] = String(t["id"])
	out["target_name"] = String(t["name"])
	var move := String(prof.get("move", "engage"))
	if move == "hold":
		_why(out, "%s is outside its leash: it holds its post." % t["name"])
		_idle(ctx, t)
		return
	var budget := float(ctx["budget"])
	var dash := bool(ctx["action"]) and bool(prof.get("dash_if_far", false))
	var hidden := bool(me.get("hidden", false)) or bool(me.get("token_hidden", false))
	if hidden and String(prof.get("move", "")) == "ambush" or hidden and bool(prof.get("ambush", false)):
		dash = bool(ctx["action"])
	if dash:
		_add(out, _dash(me, int(ctx["speed"]), "Dashes toward %s." % t["name"]))
		budget += float(ctx["speed"])
		ctx["action"] = false
	var want := float(me["reach"])
	if move in ["kite", "stay_back"]:
		want = float(prof.get("keep_ft", 30))
	var fl: Dictionary = ctx["flood"] if ctx.has("flood") and float(ctx.get("flood_ft", -1.0)) >= budget - 1e-4 else _flood(ctx, me["pos"], budget)
	var cells := _within(fl["cells"], budget)
	var goal := Vector2(INF, INF)
	var gbest := INF
	for cellv: Variant in cells:
		var cell: Vector2 = cellv
		var g := world.gap(cell, int(me["fp"]), t["pos"], int(t["fp"]))
		var s := absf(g - want)
		if hidden:
			# stalk: stay where no enemy can see it, as close as it can
			var seen := false
			for e: Dictionary in enemies:
				if world.los(cell, e["pos"]) and not world.hiding_spot(cell):
					seen = true
					break
			if seen:
				s += 60.0
		s += float(cells[cellv]) * 0.01
		if s < gbest - 1e-9:
			gbest = s
			goal = cell
	if not is_finite(goal.x):
		_idle(ctx, t)
		return
	_why(out, "Closes in on %s%s." % [t["name"], " (still hidden)" if hidden else ""])
	_move_path(ctx, fl, goal)
	if bool(ctx["action"]):
		_idle(ctx, t)


# ------------------------------------------------------------------------------------------------ options

## Everything the creature can do with its action this turn: [{"name", "seq": [action], "list", "kind": melee |
## ranged | either | save, "reach", "normal", "long", "control", "concentration", "spend"}].
static func _options(ctx: Dictionary) -> Array[Dictionary]:
	var me: Dictionary = ctx["me"]
	var c: Dictionary = ctx["c"]
	var world: AiWorld = ctx["world"]
	var out: Array[Dictionary] = []
	var st: Dictionary = me.get("stat", {})
	var uses: Dictionary = c.get("uses", {}) if c.get("uses") is Dictionary else {}
	var acts: Array[Dictionary] = []
	for a: Dictionary in MonsterStats.all_actions(st):
		if String(a["list"]) != "actions":
			continue
		if not a.has("attack") and not a.has("save"):
			continue
		if uses.has(String(a["key"])) and ActionModel.remaining(uses[String(a["key"])]) <= 0:
			continue
		acts.append(a)
	var concentrating := not CombatState.concentration(world.state, c).is_empty()
	for a: Dictionary in AiProfiles.extra_actions(c):
		if String(a.get("list", "actions")) != "actions":
			continue
		if not _extra_ok(world, me, a, concentrating):
			continue
		acts.append(a)
	if not bool(ctx["action"]):
		var left := int(ctx["attacks_left"])
		if left <= 0:
			return out
		for a: Dictionary in acts:
			if a.has("attack") and not bool(a.get("spell", false)):
				var o := _option([a], String(a.get("name", "")))
				o["spend"] = "attack"
				o["repeat"] = left
				out.append(o)
		return out
	var multi := MonsterStats.multiattack(st)
	if not multi.is_empty():
		var seq: Array[Dictionary] = []
		for m: Dictionary in multi:
			for a: Dictionary in acts:
				if String(a.get("name", "")) == String(m["name"]):
					for i in int(m["count"]):
						seq.append(a)
					break
		if seq.size() >= 2:
			var o := _option(seq, "Multiattack")
			o["spend"] = "attack"
			o["multi"] = true
			out.append(o)
	for a: Dictionary in acts:
		var o := _option([a], String(a.get("name", "")))
		o["spend"] = "attack" if a.has("attack") and not bool(a.get("spell", false)) else "action"
		out.append(o)
	return out


static func _extra_ok(world: AiWorld, me: Dictionary, a: Dictionary, concentrating: bool) -> bool:
	if concentrating and not String(a.get("concentration", "")).is_empty():
		return false
	var per := int(a.get("per_fight", 0))
	if per > 0 and world.times_used(String(me["id"]), String(a.get("name", ""))) >= per and not bool(a.get("lasting", false)):
		return false
	return true


static func _option(seq: Array, label: String) -> Dictionary:
	var kind := ""
	var reach := 1000
	var normal := 1000
	var long := 1000
	var control := false
	var conc := ""
	for av: Variant in seq:
		var a: Dictionary = av
		var atk: Dictionary = a.get("attack", {}) if a.get("attack") is Dictionary else {}
		var k := ""
		if atk.is_empty():
			k = "save"
			var rng := int(a.get("range", _range_from_text(String(a.get("text", "")))))
			normal = mini(normal, rng)
			long = mini(long, rng)
		else:
			var ak := String(atk.get("kind", "melee_weapon"))
			if ak.begins_with("melee_or_ranged"):
				k = "either"
			elif ak.begins_with("ranged"):
				k = "ranged"
			else:
				k = "melee"
			if k != "ranged":
				reach = mini(reach, int(atk.get("reach", 5)))
			if k != "melee":
				var r: Dictionary = atk.get("range", {}) if atk.get("range") is Dictionary else {}
				normal = mini(normal, int(r.get("normal", 5)))
				long = mini(long, int(r.get("long", r.get("normal", 5))))
		if bool(a.get("control", false)) or (a.has("conditions") and not (a["conditions"] as Array).is_empty()):
			control = true
		if not String(a.get("concentration", "")).is_empty():
			conc = String(a["concentration"])
		if kind.is_empty():
			kind = k
		elif kind != k:
			kind = "melee" if (kind == "either" and k == "melee") or (kind == "melee" and k == "either") else ("ranged" if (kind == "either" and k == "ranged") or (kind == "ranged" and k == "either") else "mixed")
	return {"name": label, "seq": seq, "kind": kind, "reach": reach if reach < 1000 else 5, "normal": normal if normal < 1000 else 0,
		"long": long if long < 1000 else 0, "control": control, "concentration": conc, "list": String((seq[0] as Dictionary).get("list", "actions"))}


static func _range_from_text(text: String) -> int:
	var m := _re("(\\d+)[- ]?(?:foot|feet|ft)").search(text.to_lower())
	return int(m.get_string(1)) if m != null else 30


# ------------------------------------------------------------------------------------------------ targets

## {"score", "why"}: how much this profile wants `t`, with the reasons that weighed most.
static func _target_score(ctx: Dictionary, t: Dictionary) -> Dictionary:
	var world: AiWorld = ctx["world"]
	var me: Dictionary = ctx["me"]
	var prof: Dictionary = ctx["prof"]
	var rng: RandomNumberGenerator = ctx["rng"]
	var opts: Dictionary = ctx["opts"]
	var w: Dictionary = prof.get("target", {}) if prof.get("target") is Dictionary else {}
	var f := {}
	var on_map := bool(me.get("on_map", false)) and bool(t.get("on_map", false))
	var g := world.gap_units(me, t) if on_map else INF
	f["near"] = (1.0 - clampf((g - float(me["reach"])) / (float(maxi(int(me["speed"]), 5)) * 2.0 + 1.0), 0.0, 1.0)) if on_map else 0.5
	f["wounded"] = 1.0 - float(t.get("frac", 1.0))
	f["low_ac"] = clampf((20.0 - float(t.get("ac", 10))) / 10.0, 0.0, 1.0)
	var engaged := int((opts.get("targeted", {}) as Dictionary).get(String(t["id"]), 0))
	var allies_near := 0
	for a: Dictionary in _allies(ctx):
		if on_map and bool(a.get("on_map", false)) and world.gap_units(a, t) <= 5.01 and not bool(a.get("incap", false)):
			allies_near += 1
	f["focus"] = minf(float(engaged + allies_near), 2.0) / 2.0
	f["sticky"] = 1.0 if String(world.last_target.get(String(me["id"]), "")) == String(t["id"]) else 0.0
	f["helpless"] = 1.0 if world.is_helpless(t) else 0.0
	f["prone"] = 1.0 if world.has_cond(t, "prone") else 0.0
	var alone := true
	for o: Dictionary in world.allies_of(t):
		if on_map and bool(o.get("on_map", false)) and world.gap_units(o, t) <= 10.01:
			alone = false
			break
	f["isolated"] = 1.0 if alone and on_map else 0.0
	f["caster"] = 1.0 if bool(t.get("caster", false)) else 0.0
	var max_dealt := 0
	for e: Dictionary in _enemies(ctx):
		max_dealt = maxi(max_dealt, int(e.get("dealt", 0)))
	f["threat"] = (float(t.get("dealt", 0)) / float(max_dealt) * 0.6 if max_dealt > 0 else 0.0) + (0.4 if bool(t.get("martial", false)) else 0.0) + float(t.get("ac", 10)) / 100.0
	var rank := int(t.get("rank", 2))
	f["smallest"] = 1.0 if rank <= 1 else (0.3 if rank == 2 else 0.0)
	f["loud"] = 1.0 if world.loud_id == String(t["id"]) else 0.0
	f["in_reach"] = 1.0 if g <= float(me["reach"]) + 0.01 else 0.0
	f["rider_ok"] = 0.0
	if not ctx.has("_actions"):
		ctx["_actions"] = MonsterStats.all_actions(me.get("stat", {}))
	for a: Dictionary in (ctx["_actions"] as Array):
		var r := rider_of(String(ctx["mid"]), a)
		if not r.is_empty() and rider_applies(world, t, r):
			f["rider_ok"] = 1.0
			break
	f["near_leader"] = 0.0
	for a: Dictionary in _allies(ctx):
		if _is_leader(ctx, a) and on_map and bool(a.get("on_map", false)):
			f["near_leader"] = maxf(float(f["near_leader"]), 1.0 - clampf(world.gap_units(a, t) / 60.0, 0.0, 1.0))
	var score := 0.0
	var parts: Array = []
	for k: Variant in w:
		var v := float(w[k]) * float(f.get(String(k), 0.0))
		score += v
		if v > 0.25:
			parts.append([v, String(k)])
	parts.sort_custom(func(x: Array, y: Array) -> bool: return float(x[0]) > float(y[0]) or (is_equal_approx(float(x[0]), float(y[0])) and String(x[1]) < String(y[1])))
	var words: Array[String] = []
	for p: Array in parts.slice(0, 3):
		words.append(_feature_word(String(p[1]), t, g))
	score += rng.randf() * 0.15
	return {"score": score, "why": ", ".join(words), "features": f}


static func _feature_word(k: String, t: Dictionary, g: float) -> String:
	match k:
		"near":
			return "closest (%d ft.)" % roundi(g) if is_finite(g) else "closest"
		"wounded":
			return "hurt (%d%% HP)" % roundi(float(t.get("frac", 1.0)) * 100.0)
		"helpless":
			return "helpless (%s)" % ", ".join(t.get("conds", PackedStringArray()))
		"prone":
			return "prone"
		"focus":
			return "the pack is already on it"
		"isolated":
			return "alone"
		"caster":
			return "a spellcaster"
		"threat":
			return "the most dangerous fighter"
		"smallest":
			return "small prey"
		"loud":
			return "it made the most noise"
		"in_reach":
			return "already in reach"
		"sticky":
			return "same target as last turn"
		"low_ac":
			return "lightly armoured"
		"rider_ok":
			return "its claws can affect it"
		"near_leader":
			return "threatens its leader"
	return k


## The on-hit rider of action `a` as the AI values it ({} when a hit does nothing more). Combat's own rider
## (CombatRiders, read from the stat block: what the attack command will really roll, with its exemptions)
## wins, marked "battle": true, so the turn runner never rolls a second save; the data adds its value and
## label. A rider only the data knows (a mimic's glue, a spell's condition) stays the data's.
## {"condition", "save": {ability, dc}, "duration", "value", "label", "battle"?, "exempt"?, "drain"?, "automatic"?}
static func rider_of(mid: String, a: Dictionary) -> Dictionary:
	var ck := "%s|%s|%s" % [mid, String(a.get("key", "")), String(a.get("name", ""))]
	if _rider_cache.has(ck):
		return _rider_cache[ck]
	var out: Dictionary = AiProfiles.rider(mid, String(a.get("key", ""))).duplicate(true)
	var cr: Dictionary = CombatRiders.of(a) if a.get("attack") is Dictionary else {}
	if not cr.is_empty():
		out["battle"] = true
		out["save"] = {"ability": String(cr["ability"]), "dc": int(cr["dc"])}
		out.erase("automatic")
		# combat decides who is spared (its "exempt" words), so the data's own lists step aside
		out.erase("immune_species")
		out.erase("immune_types")
		if cr.has("condition"):
			out["condition"] = String(cr["condition"])
		if cr.has("duration"):
			out["duration"] = (cr["duration"] as Dictionary).duplicate(true)
		if cr.has("exempt"):
			out["exempt"] = (cr["exempt"] as Array).duplicate()
		if bool(cr.get("drain", false)):
			out["drain"] = true
		if not out.has("value"):
			out["value"] = 3.0 if bool(cr.get("drain", false)) else 4.0
		if not out.has("label"):
			out["label"] = "%s: %s" % [String(cr.get("name", "On hit")), "drain" if bool(cr.get("drain", false)) else String(cr.get("condition", ""))]
	_rider_cache[ck] = out
	return out


## Can this on-hit rider affect `t`? (Elves shrug off ghoul paralysis, undead too; nobody gets a condition
## they're immune to or already have.)
static func rider_applies(world: AiWorld, t: Dictionary, r: Dictionary) -> bool:
	var cond := String(r.get("condition", ""))
	var drain := bool(r.get("drain", false))
	if (cond.is_empty() and not drain) or (not cond.is_empty() and world.has_cond(t, cond)):
		return false
	if String(t.get("ctype", "")) in (r.get("immune_types", []) as Array):
		return false
	var st: Dictionary = t.get("stat", {})
	if not cond.is_empty() and (st.get("condition_immunities", []) as Array).has(cond):
		return false
	if not (r.get("exempt", []) as Array).is_empty() and t.get("c") is Dictionary and not CombatRiders.exempt_reason(world.state, t["c"], r).is_empty():
		return false
	return not is_immune_species(t, r.get("immune_species", []))


static func is_immune_species(t: Dictionary, list: Variant) -> bool:
	if not (list is Array) or (list as Array).is_empty():
		return false
	var words := PackedStringArray()
	var sp := String(t.get("species", "")) + " " + String(t.get("subtype", ""))
	for w: String in _re("[^a-z]+").sub(sp.to_lower(), " ", true).split(" ", false):
		words.append(w)
	if words.has("half"):
		return false  # half-elves aren't elves here (the data can list them by name)
	for v: Variant in list:
		var key := String(v).to_lower()
		if words.has(key) or sp.to_lower().replace(" ", "_").replace("-", "_").contains(key) and key.contains("_"):
			return true
	return false


## The best square to use option `o` on `t` from: {"cell", "cost", "ev", "cell_score", "adv", "dis", "notes"}
## or {} when it can't be done this turn. Two passes: every reachable square gets a cheap score (range,
## line of sight, distance from melee, cost, opportunity attacks), then the best few get the full sum (cover,
## advantage, expected damage).
static func _best_spot(ctx: Dictionary, o: Dictionary, t: Dictionary, has_map: bool) -> Dictionary:
	var world: AiWorld = ctx["world"]
	var me: Dictionary = ctx["me"]
	var prof: Dictionary = ctx["prof"]
	if String(o["kind"]) == "mixed":
		return {}
	if _seq_flag(o, "humanoids_only") and String(t.get("ctype", "")) != "humanoid":
		return {}
	if bool(o.get("control", false)):
		var cond := _seq_condition(o)
		if not cond.is_empty() and world.has_cond(t, cond):
			return {}
	if not has_map or not bool(t.get("on_map", false)):
		var ev := _ev(ctx, o, t, Vector2.ZERO, true, false)
		return {"cell": me.get("pos", Vector2.ZERO), "cost": 0.0, "ev": float(ev["ev"]), "cell_score": 0.0, "adv": ev["adv"], "dis": ev["dis"], "notes": ["No map: assumes it can reach %s." % t["name"]]}
	var cells: Dictionary = ctx["cells"]
	var start: Vector2 = ctx["start"]
	var kind := String(o["kind"])
	var move := String(prof.get("move", "engage"))
	var pounce: Dictionary = prof.get("pounce", {}) if prof.get("pounce") is Dictionary else {}
	var charge: Dictionary = prof.get("charge", {}) if prof.get("charge") is Dictionary else {}
	var special: Dictionary = pounce if not pounce.is_empty() else charge
	var keep := float(prof.get("keep_ft", 30))
	var flank_w := float(prof.get("flank", 0.0))
	var centre_w := float(prof.get("pack_centre", 0.0))
	var avoid := float(prof.get("avoid_oa", 0.5))
	var reach := float(o["reach"]) + 0.01
	var long := float(o["long"]) + 0.01
	var tp: Vector2 = t["pos"]
	var tf := int(t["fp"])
	var mf := int(me["fp"])
	var span := (reach if kind == "melee" else maxf(reach, long)) / maxf(world.ft, 0.5) + float(mf + tf) / 2.0 + 1.0
	var cand: Array = []
	for cellv: Variant in cells:
		var cell: Vector2 = cellv
		if absf(cell.x - tp.x) > span or absf(cell.y - tp.y) > span:
			continue
		var g := world.gap(cell, mf, tp, tf)
		var melee := false
		var ok := false
		match kind:
			"melee":
				ok = g <= reach
				melee = true
			"ranged", "save":
				ok = g <= long and _los(ctx, cell, t)
			"either":
				if g <= reach:
					ok = true
					melee = true
				else:
					ok = g <= long and _los(ctx, cell, t)
		if not ok:
			continue
		var cost := float(cells[cellv])
		var info := _cell_info(ctx, cell)
		var cs := -cost * 0.02
		if cell != start:
			cs -= float(info["oa"]) * avoid
		if not melee:
			cs += minf(float(info["nearest"]), keep) / maxf(keep, 5.0)
			if float(info["nearest"]) <= 5.01:
				cs -= 1.5
			if g > float(o["normal"]) + 0.01:
				cs -= 0.5
		else:
			if flank_w > 0.0:
				cs += _flank(ctx, t, cell) * flank_w
			if centre_w > 0.0:
				cs += float(info["allies10"]) * 0.2 * centre_w
			if move == "stay_back":
				cs += minf(float(info["nearest"]), 20.0) / 20.0 * 0.5
		var straight := false
		if not special.is_empty() and melee and cell != start and _straight(start, cell) and world.gap(start, mf, cell, mf) + world.ft >= float(special.get("min_ft", 20)) - 0.01:
			if _seq_has(o, String(special.get("on", ""))) and _straight_clear(ctx, start, cell):
				straight = true
				cs += 1.0
		cand.append([cs, cell, cost, melee, straight])
	if cand.is_empty():
		return {}
	cand.sort_custom(func(x: Array, y: Array) -> bool:
		if not is_equal_approx(float(x[0]), float(y[0])):
			return float(x[0]) > float(y[0])
		var a: Vector2 = x[1]
		var b: Vector2 = y[1]
		return a.y < b.y or (is_equal_approx(a.y, b.y) and a.x < b.x))
	var best := {}
	var best_s := -INF
	for row: Variant in cand.slice(0, 8):
		var r: Array = row
		var cell: Vector2 = r[1]
		var cs := float(r[0])
		var melee := bool(r[3])
		if not melee:
			cs += float(_cell_cover(ctx, cell)) * float(prof.get("cover", 0.3))
		var ev := _ev(ctx, o, t, cell, melee, bool(r[4]))
		var total := float(ev["ev"]) / 6.0 + cs * 0.5
		if total > best_s + 1e-9:
			best_s = total
			best = {"cell": cell, "cost": float(r[2]), "ev": float(ev["ev"]), "cell_score": cs, "adv": ev["adv"], "dis": ev["dis"], "melee": melee, "notes": ev["notes"]}
			if bool(r[4]):
				best["straight"] = true
	return best


static func _los(ctx: Dictionary, cell: Vector2, t: Dictionary) -> bool:
	var world: AiWorld = ctx["world"]
	if world.sight.is_empty():
		return true
	var key := [cell, String(t["id"])]
	var cache: Dictionary = ctx.get("_los", {})
	if not ctx.has("_los"):
		ctx["_los"] = cache
	if not cache.has(key):
		cache[key] = world.los(cell, t["pos"])
	return bool(cache[key])


static func _seq_flag(o: Dictionary, key: String) -> bool:
	for a: Dictionary in (o["seq"] as Array):
		if bool(a.get(key, false)):
			return true
	return false


static func _seq_condition(o: Dictionary) -> String:
	for a: Dictionary in (o["seq"] as Array):
		for cv: Variant in a.get("conditions", []):
			return String((cv as Dictionary).get("condition", ""))
	return ""


static func _seq_has(o: Dictionary, key: String) -> bool:
	for a: Dictionary in (o["seq"] as Array):
		if String(a.get("key", "")) == key or String(a.get("name", "")).to_lower() == key:
			return true
	return false


## Facts about a square, cached for the plan: {"oa", "nearest" (ft to the nearest enemy), "allies10"}.
static func _cell_info(ctx: Dictionary, cell: Vector2) -> Dictionary:
	var cache: Dictionary = ctx["cell_info"]
	if cache.has(cell):
		return cache[cell]
	var world: AiWorld = ctx["world"]
	var me: Dictionary = ctx["me"]
	var start: Vector2 = ctx["start"]
	var nearest := INF
	var mf := int(me["fp"])
	for e: Dictionary in _enemies(ctx):
		if bool(e.get("on_map", false)):
			nearest = minf(nearest, world.gap(cell, mf, e["pos"], int(e["fp"])))
	var allies10 := 0
	for a: Dictionary in _allies(ctx):
		if bool(a.get("on_map", false)) and world.gap(cell, mf, a["pos"], int(a["fp"])) <= 10.01:
			allies10 += 1
	var info := {"oa": 0 if bool(ctx.get("disengaged", false)) or bool(ctx.get("nimble_free", false)) else _oa_count(ctx, start, cell), "nearest": nearest, "allies10": allies10}
	cache[cell] = info
	return info


## How hidden a square is from the enemies (0..1): the share of them with no clear line to it.
static func _cell_cover(ctx: Dictionary, cell: Vector2) -> float:
	var world: AiWorld = ctx["world"]
	if world.sight.is_empty():
		return 0.0
	var n := 0
	var blocked := 0
	for e: Dictionary in _enemies(ctx):
		if not bool(e.get("on_map", false)):
			continue
		n += 1
		if not world.los(e["pos"], cell):
			blocked += 1
	return float(blocked) / float(maxi(n, 1))


## Enemies whose reach a move from `from` to `to` leaves (each may make an opportunity attack), judged at the
## two ends (the chosen path is checked again square by square).
static func _oa_count(ctx: Dictionary, from: Vector2, to: Vector2) -> int:
	var world: AiWorld = ctx["world"]
	var me: Dictionary = ctx["me"]
	var n := 0
	for e: Dictionary in _enemies(ctx):
		if not bool(e.get("on_map", false)) or not bool(e.get("reaction", true)) or bool(e.get("incap", false)):
			continue
		var r := float(e["reach"]) + 0.01
		if world.gap(from, int(me["fp"]), e["pos"], int(e["fp"])) <= r and world.gap(to, int(me["fp"]), e["pos"], int(e["fp"])) > r:
			n += 1
	return n


## 1 when an ally already stands on the far side of the target (flanking), 0.5 when one is next to it.
static func _flank(ctx: Dictionary, t: Dictionary, cell: Vector2) -> float:
	var world: AiWorld = ctx["world"]
	var best := 0.0
	var tp: Vector2 = t["pos"]
	for a: Dictionary in _allies(ctx):
		if not bool(a.get("on_map", false)) or world.gap_units(a, t) > 5.01 or bool(a.get("incap", false)):
			continue
		best = maxf(best, 0.5)
		if (cell - tp).dot((a["pos"] as Vector2) - tp) < 0.0:
			best = 1.0
	return best


static func _straight(a: Vector2, b: Vector2) -> bool:
	var d := b - a
	return absf(d.x) < 0.01 or absf(d.y) < 0.01 or absf(absf(d.x) - absf(d.y)) < 0.01


## A straight run: the squares on the line are free of walls and creatures.
static func _straight_clear(ctx: Dictionary, a: Vector2, b: Vector2) -> bool:
	var world: AiWorld = ctx["world"]
	var me: Dictionary = ctx["me"]
	var wp: Array[Vector2] = [b]
	var planned := TableMovement.plan(world.map, world.nav_token(me), wp)
	if not planned.ok or float((planned.value as Dictionary)["cost_ft"]) > float(ctx["budget"]) + 0.01:
		return false
	for p: Variant in (planned.value as Dictionary)["path"]:
		for id: String in world.ids:
			var u := world.unit(id)
			if id == String(me["id"]) or not bool(u.get("on_map", false)) or not world.standing(u):
				continue
			if world.gap(p, int(me["fp"]), u["pos"], int(u["fp"])) < 4.99:
				return false
	return true


static func _snap(world: AiWorld, me: Dictionary) -> Vector2:
	return TableGrid.snap(world.grid, me["pos"], int(me["fp"]))


# ------------------------------------------------------------------------------------------------ expected damage

## Expected damage of option `o` against `t` from `cell` (with riders and control valued as damage):
## {"ev", "adv": [reasons], "dis": [reasons], "notes": [String]}.
static func _ev(ctx: Dictionary, o: Dictionary, t: Dictionary, cell: Vector2, melee: bool, straight: bool) -> Dictionary:
	var world: AiWorld = ctx["world"]
	var me: Dictionary = ctx["me"]
	var total := 0.0
	var adv_all: Array[String] = []
	var dis_all: Array[String] = []
	var notes: Array[String] = []
	var first := true
	var reps := maxi(int(o.get("repeat", 1)), 1)
	for a: Dictionary in (o["seq"] as Array):
		var one := _ev_one(ctx, a, t, cell, melee, straight and first, first)
		total += float(one["ev"]) * reps
		if first:
			adv_all = one["adv"]
			dis_all = one["dis"]
			notes = one["notes"]
		first = false
	return {"ev": total, "adv": adv_all, "dis": dis_all, "notes": notes}


static func _ev_one(ctx: Dictionary, a: Dictionary, t: Dictionary, cell: Vector2, melee: bool, straight: bool, first: bool) -> Dictionary:
	var world: AiWorld = ctx["world"]
	var me: Dictionary = ctx["me"]
	var prof: Dictionary = ctx["prof"]
	var adv: Array[String] = []
	var dis: Array[String] = []
	var notes: Array[String] = []
	var dmg := _avg(a.get("damage", []))
	var mult := _defense_mult(world, t, a.get("damage", []))
	var atk: Dictionary = a.get("attack", {}) if a.get("attack") is Dictionary else {}
	var on_map := bool(me.get("on_map", false)) and bool(t.get("on_map", false))
	var g := world.gap(cell, int(me["fp"]), t["pos"], int(t["fp"])) if on_map else 5.0
	var within := g <= 5.01
	if atk.is_empty():
		# a saving throw (spell or breath)
		var s: Dictionary = a.get("save", {})
		var p_fail := _p_fail(world, t, String(s.get("ability", "dex")), int(s.get("dc", 10)))
		var on_success := String(s.get("on_success", "half"))
		var ev := float(dmg["all"]) * mult * (p_fail + ((1.0 - p_fail) * 0.5 if on_success == "half" else 0.0))
		var r := rider_of(String(ctx["mid"]), a)
		var cond_value := float(r.get("value", 8.0)) if not (a.get("conditions", []) as Array).is_empty() else 0.0
		if cond_value > 0.0:
			var cr := r if not r.is_empty() else {"condition": _first_condition(a)}
			if rider_applies(world, t, cr):
				ev += cond_value * p_fail
		return {"ev": ev, "adv": adv, "dis": dis, "notes": notes}
	var kind := "attack.melee" if melee else "attack.ranged"
	var mine := Conditions.roll(me["effects"], kind)
	for s: Variant in mine.get("advantage", []):
		adv.append(String(s))
	for s: Variant in mine.get("disadvantage", []):
		dis.append(String(s))
	var theirs := Conditions.attacked(t["effects"], within)
	var auto_crit := within and not (theirs.get("auto_crit", []) as Array).is_empty()
	# Pack Tactics: an ally (not incapacitated) within 5 ft. of the target.
	if _has_trait(me, "pack tactics") and on_map:
		for al: Dictionary in _allies(ctx):
			if bool(al.get("on_map", false)) and not bool(al.get("incap", false)) and world.gap_units(al, t) <= 5.01:
				adv.append("Pack Tactics")
				break
	if bool(me.get("hidden", false)) or bool(me.get("token_hidden", false)):
		adv.append("unseen attacker")
	if not melee and on_map:
		for e: Dictionary in _enemies(ctx):
			if bool(e.get("on_map", false)) and not bool(e.get("incap", false)) and world.gap(cell, int(me["fp"]), e["pos"], int(e["fp"])) <= 5.01:
				dis.append("an enemy is next to it")
				break
		var r2: Dictionary = atk.get("range", {}) if atk.get("range") is Dictionary else {}
		if g > float(r2.get("normal", 1000)) + 0.01:
			dis.append("long range")
	var has_adv := not adv.is_empty() or not (theirs.get("advantage", []) as Array).is_empty()
	var has_dis := not dis.is_empty() or not (theirs.get("disadvantage", []) as Array).is_empty()
	var cover_bonus := 0
	if on_map and not melee:
		cover_bonus = int(world.cover(cell, int(me["fp"]), t["pos"], int(t["fp"]))["bonus"])
	var ac := int(t.get("ac", 10)) + cover_bonus
	var p := _p_hit(int(atk.get("bonus", 0)), ac, has_adv, has_dis)
	var p_crit := 0.05 if not has_adv or has_dis else 0.0975
	var hit_dmg := float(dmg["all"]) + (float(dmg["dice"]) if auto_crit else 0.0)
	# Charge: extra damage on a straight run.
	var charge: Dictionary = prof.get("charge", {}) if prof.get("charge") is Dictionary else {}
	if straight and not charge.is_empty():
		hit_dmg += float(_avg([{"formula": String(charge.get("extra", "2d6"))}])["all"])
		notes.append("Charge: %d ft. in a straight line first (+%s damage, DC %d Str or prone)." % [20, charge.get("extra", "2d6"), int(charge.get("dc", 13))])
	var ev := p * hit_dmg * mult + p_crit * float(dmg["dice"]) * mult * (0.0 if auto_crit else 1.0)
	if auto_crit:
		notes.append("%s is helpless within 5 ft.: any hit is a critical hit." % t["name"])
	# On-hit rider (paralysis, prone, grappled).
	var r := rider_of(String(ctx["mid"]), a)
	if not r.is_empty() and rider_applies(world, t, r):
		var pf := 1.0 if bool(r.get("automatic", false)) else _p_fail(world, t, String((r.get("save", {}) as Dictionary).get("ability", "con")), int((r.get("save", {}) as Dictionary).get("dc", 10)))
		ev += p * pf * float(r.get("value", 4.0))
	elif not r.is_empty() and first:
		var why := "already %s" % r.get("condition", "") if world.has_cond(t, String(r.get("condition", ""))) else "immune"
		notes.append("%s: %s is %s." % [r.get("label", "Rider"), t["name"], why])
	var pounce: Dictionary = prof.get("pounce", {}) if prof.get("pounce") is Dictionary else {}
	if straight and not pounce.is_empty():
		notes.append("Pounce: %d ft. straight at %s, then DC %d Str or prone (and a bonus bite if it falls)." % [int(pounce.get("min_ft", 20)), t["name"], int(pounce.get("dc", 13))])
		ev += p * 0.5 * 4.0
	return {"ev": ev, "adv": adv, "dis": dis, "notes": notes}


static func _first_condition(a: Dictionary) -> String:
	for cv: Variant in a.get("conditions", []):
		return String((cv as Dictionary).get("condition", ""))
	return ""


static func _p_hit(bonus: int, ac: int, adv: bool, dis: bool) -> float:
	var p := clampf((21.0 + float(bonus) - float(ac)) / 20.0, 0.05, 0.95)
	if adv and not dis:
		return 1.0 - (1.0 - p) * (1.0 - p)
	if dis and not adv:
		return p * p
	return p


## The chance `t` fails a save of `ability` against `dc`.
static func _p_fail(world: AiWorld, t: Dictionary, ability: String, dc: int) -> float:
	var cache: Dictionary = t.get("_saves", {})
	if not t.has("_saves"):
		t["_saves"] = cache
	if not cache.has(ability):
		cache[ability] = CombatState.save_bonus(world.state, t["c"], ability, t.get("d", {})).total()
	var mode := Conditions.roll(t["effects"], "save." + ability)
	if not (mode.get("auto_fail", []) as Array).is_empty():
		return 1.0
	var p_ok := clampf((21.0 + float(cache[ability]) - float(dc)) / 20.0, 0.05, 0.95)
	var a := not (mode.get("advantage", []) as Array).is_empty()
	var d := not (mode.get("disadvantage", []) as Array).is_empty()
	if a and not d:
		p_ok = 1.0 - (1.0 - p_ok) * (1.0 - p_ok)
	elif d and not a:
		p_ok = p_ok * p_ok
	return 1.0 - p_ok


## {"all": average damage, "dice": the dice part's average (what a critical hit adds)}.
static func _avg(parts: Variant) -> Dictionary:
	var all := 0.0
	var dice := 0.0
	if not (parts is Array):
		return {"all": 0.0, "dice": 0.0}
	var re := _re("(\\d*)d(\\d+)")
	var flat_re := _re("([+-])\\s*(\\d+)(?!\\s*d)")
	for p: Variant in parts:
		var pd: Dictionary = p
		var f := String(pd.get("formula", ""))
		var dsum := 0.0
		for m: RegExMatch in re.search_all(f):
			var n := int(m.get_string(1)) if not m.get_string(1).is_empty() else 1
			dsum += float(n) * (float(int(m.get_string(2))) + 1.0) / 2.0
		var flat := 0.0
		for m: RegExMatch in flat_re.search_all(f):
			flat += float(int(m.get_string(2))) * (-1.0 if m.get_string(1) == "-" else 1.0)
		var avg := float(pd.get("average", dsum + flat)) if pd.has("average") else dsum + flat
		all += avg
		dice += dsum
	return {"all": all, "dice": dice}


## Resistance, immunity, vulnerability of `t` to the damage types (the first part's type decides).
static func _defense_mult(world: AiWorld, t: Dictionary, parts: Variant) -> float:
	if not (parts is Array) or (parts as Array).is_empty():
		return 1.0
	var dtype := String(((parts as Array)[0] as Dictionary).get("type", "")).to_lower()
	if not t.has("_def"):
		t["_def"] = CombatState.defenses(world.state, t["c"], t.get("d", {}))
	var df: Dictionary = t["_def"]
	var nonmagic := dtype in ["bludgeoning", "piercing", "slashing"]
	for k: Variant in df.get("immune", []):
		if String(k) == dtype or (nonmagic and String(k).begins_with("bps_nonmagical")):
			return 0.0
	var m := 1.0
	for k: Variant in df.get("resist", []):
		if String(k) == dtype or (nonmagic and String(k).begins_with("bps_nonmagical")):
			m = 0.5
	for k: Variant in df.get("vulnerable", []):
		if String(k) == dtype:
			m *= 2.0
	return m


# ------------------------------------------------------------------------------------------------ building steps

static func _attack_steps(ctx: Dictionary, o: Dictionary, t: Dictionary, pick: Dictionary, hidden_attack: bool) -> void:
	var me: Dictionary = ctx["me"]
	var out: Dictionary = ctx["out"]
	var prof: Dictionary = ctx["prof"]
	var seq: Array = (o["seq"] as Array).duplicate()
	var reps := maxi(int(o.get("repeat", 1)), 1)
	var list: Array = []
	for i in reps:
		list.append_array(seq)
	var n := 0
	var mid := String(ctx["mid"])
	for av: Variant in list:
		var a: Dictionary = (av as Dictionary).duplicate(true)
		n += 1
		var adv: Array = []
		var dis: Array = []
		if n == 1:
			adv = (pick.get("adv", []) as Array).duplicate()
			dis = (pick.get("dis", []) as Array).duplicate()
		else:
			for s: Variant in pick.get("adv", []):
				if String(s) != "unseen attacker":
					adv.append(s)
			dis = (pick.get("dis", []) as Array).duplicate()
		if mid == "goblin_boss" and bool(o.get("multi", false)) and n == 2:
			dis.append("second attack of its Multiattack")
		if a.has("attack"):
			var charge: Dictionary = prof.get("charge", {}) if prof.get("charge") is Dictionary else {}
			if n == 1 and pick.has("straight") and not charge.is_empty() and String(a.get("key", "")) == String(charge.get("on", "")):
				(a["damage"] as Array).append({"formula": String(charge.get("extra", "2d6")), "type": String(charge.get("type", "slashing"))})
				a["name"] = "%s (Charge)" % a.get("name", "")
			var spend := String(o.get("spend", "attack"))
			if String(a.get("list", "actions")) == "bonus_actions":
				spend = "bonus_action"
			var opts := {"spend": spend, "attacks_per_action": list.size() if spend == "attack" and int(o.get("repeat", 0)) == 0 else 1}
			var situational := func(x: Variant) -> bool: return SITUATIONAL.has(String(x))
			var adv_x := adv.filter(situational)
			var dis_x := dis.filter(situational)
			if not adv_x.is_empty():
				opts["advantage"] = adv_x
			if not dis_x.is_empty():
				opts["disadvantage"] = dis_x
			var step := {"kind": "attack", "type": CombatModule.ATTACK, "rolled": true, "target": String(t["id"]), "action": a, "opts": opts,
				"payload": {"attacker": me["id"], "target": t["id"], "action": {"name": a.get("name", ""), "key": a.get("key", ""), "kind": (a["attack"] as Dictionary).get("kind", "")}},
				"text": "%s at %s%s." % [a.get("name", "Attack"), t["name"], _mode_words(adv, dis)]}
			var r := rider_of(mid, a)
			if not r.is_empty():
				step["rider"] = r
			if a.has("save") and r.is_empty():
				step["rider_note"] = "On a hit: DC %d %s save (%s)." % [int((a["save"] as Dictionary).get("dc", 10)), String((a["save"] as Dictionary).get("ability", "")).capitalize(), String(a.get("text", "")).get_slice("Hit:", 1).strip_edges().left(90)]
			var pounce: Dictionary = prof.get("pounce", {}) if prof.get("pounce") is Dictionary else {}
			if n == 1 and pick.has("straight"):
				if not pounce.is_empty() and String(a.get("key", "")) == String(pounce.get("on", "")):
					step["pounce"] = pounce
				if not charge.is_empty() and String(a.get("key", "")) == String(charge.get("on", "")):
					step["charge"] = charge
			_add(out, step)
		else:
			var s: Dictionary = a.get("save", {})
			var spec := {"source": me["id"], "label": "%s's %s" % [me["name"], a.get("name", "")], "ability": String(s.get("ability", "dex")), "dc": int(s.get("dc", 10)),
				"on_success": String(s.get("on_success", "half")), "damage": a.get("damage", []), "conditions": a.get("conditions", []),
				"key": String(a.get("key", "")), "list": String(a.get("list", "actions")), "spend": "action" if String(a.get("list", "actions")) == "actions" else "bonus_action"}
			if bool(a.get("spell", false)):
				spec["magical"] = true  # Magic Resistance and the like count against a spell's save
			_add(out, {"kind": "save", "type": CombatModule.SAVE, "rolled": true, "targets": [t["id"]], "spec": spec, "action": a,
				"payload": {"source": me["id"], "label": spec["label"], "ability": spec["ability"], "dc": spec["dc"], "targets": [t["id"]], "conditions": spec["conditions"]},
				"text": "%s on %s (DC %d %s save)." % [a.get("name", ""), t["name"], int(s.get("dc", 10)), String(s.get("ability", "")).capitalize()]})
			if not String(a.get("concentration", "")).is_empty():
				_add(out, {"kind": "concentrate", "type": CombatModule.CONCENTRATION_SET, "payload": {"target": me["id"], "spell": String(a["concentration"])},
					"text": "Concentrates on %s." % a["concentration"]})


static func _mode_words(adv: Array, dis: Array) -> String:
	if not adv.is_empty() and dis.is_empty():
		return " with advantage (%s)" % ", ".join(PackedStringArray(adv))
	if not dis.is_empty() and adv.is_empty():
		return " with disadvantage (%s)" % ", ".join(PackedStringArray(dis))
	return ""


## Bonus actions after the main action: a bonus attack (spiritual weapon), or Nimble Escape's Hide.
static func _bonus_after(ctx: Dictionary, t: Dictionary, cell: Vector2) -> void:
	if not bool(ctx["bonus"]):
		return
	var world: AiWorld = ctx["world"]
	var me: Dictionary = ctx["me"]
	var out: Dictionary = ctx["out"]
	var c: Dictionary = ctx["c"]
	var prof: Dictionary = ctx["prof"]
	var concentrating := not CombatState.concentration(world.state, c).is_empty()
	var bonus_opts: Array[Dictionary] = []
	for a: Dictionary in MonsterStats.all_actions(me.get("stat", {})):
		if String(a["list"]) == "bonus_actions" and a.has("attack"):
			bonus_opts.append(a)
	for a: Dictionary in AiProfiles.extra_actions(c):
		if String(a.get("list", "")) == "bonus_actions" and a.has("attack") and _extra_ok(world, me, a, concentrating):
			bonus_opts.append(a)
	var best: Dictionary = {}
	var best_t: Dictionary = {}
	var best_ev := 0.0
	for a: Dictionary in bonus_opts:
		var o := _option([a], String(a.get("name", "")))
		for e: Dictionary in _enemies(ctx):
			var g := world.gap(cell, int(me["fp"]), e["pos"], int(e["fp"])) if bool(e.get("on_map", false)) and bool(me.get("on_map", false)) else 5.0
			if g > float(o["reach"]) + 0.01 and g > float(o["long"]) + 0.01:
				continue
			var ev := _ev(ctx, o, e, cell, g <= float(o["reach"]) + 0.01, false)
			var bias := 0.5 if String(e["id"]) == String(t.get("id", "")) else 0.0
			if float(ev["ev"]) + bias > best_ev:
				best_ev = float(ev["ev"]) + bias
				best = a
				best_t = e
	if not best.is_empty():
		var o2 := _option([best], String(best.get("name", "")))
		o2["spend"] = "bonus_action"
		_attack_steps(ctx, o2, best_t, {}, false)
		ctx["bonus"] = false
		return
	if _has_trait(me, "nimble escape") and world.has_map() and bool(me.get("on_map", false)):
		var move := String(prof.get("move", ""))
		if move in ["kite", "skirmish", "ambush"] and _can_hide_at(world, me, cell):
			_add(out, _hide_step(me, "Nimble Escape: Hides as a bonus action."))
			ctx["bonus"] = false


static func _can_hide_at(world: AiWorld, me: Dictionary, cell: Vector2) -> bool:
	if world.hiding_spot(cell):
		return true
	for e: Dictionary in world.enemies_of(me):
		if bool(e.get("on_map", false)) and world.los(e["pos"], cell):
			return false
	return true


## Skirmishers hit and run: after a melee attack, Disengage (Nimble Escape) and fall back with what movement
## is left.
static func _skirmish_retreat(ctx: Dictionary, cell: Vector2, spent: float) -> void:
	var prof: Dictionary = ctx["prof"]
	if String(prof.get("move", "")) != "skirmish":
		return
	var world: AiWorld = ctx["world"]
	var me: Dictionary = ctx["me"]
	var out: Dictionary = ctx["out"]
	var left := float(ctx["budget"]) - spent
	if left < 5.0 or not world.has_map() or not bool(me.get("on_map", false)):
		return
	var adjacent := false
	for e: Dictionary in _enemies(ctx):
		if bool(e.get("on_map", false)) and world.gap(cell, int(me["fp"]), e["pos"], int(e["fp"])) <= float(e["reach"]) + 0.01:
			adjacent = true
	if not adjacent:
		return
	var disengage := false
	if _has_trait(me, "nimble escape") and bool(ctx["bonus"]):
		disengage = true
	elif bool(ctx.get("disengaged", false)):
		disengage = true
	if not disengage:
		return
	var fl := _flood(ctx, cell, left)
	var cells: Dictionary = fl["cells"]
	var goal := cell
	var best := -INF
	for cv: Variant in cells:
		var p: Vector2 = cv
		var nearest := INF
		for e: Dictionary in _enemies(ctx):
			if bool(e.get("on_map", false)):
				nearest = minf(nearest, world.gap(p, int(me["fp"]), e["pos"], int(e["fp"])))
		var s := minf(nearest, float(prof.get("keep_ft", 20))) + (10.0 if world.hiding_spot(p) else 0.0) - float(cells[cv]) * 0.05
		if s > best:
			best = s
			goal = p
	if goal == cell:
		return
	if not bool(ctx.get("disengaged", false)):
		_add(out, _std(me, "disengage", "bonus_action", "Nimble Escape: Disengages as a bonus action."))
		ctx["bonus"] = false
	var wps := world.grid_for(me).path(fl, goal)
	if wps.is_empty():
		return
	var back := float(cells.get(goal, 0.0))
	_add(out, _move_step(world, me, wps, back, "Falls back %d ft." % roundi(back)))
	out["end_pos"] = goal


## Moves along flood `fl` to `goal` (a square it can reach), with the opportunity attacks it would provoke.
static func _move_path(ctx: Dictionary, fl: Dictionary, goal: Vector2) -> bool:
	var world: AiWorld = ctx["world"]
	var me: Dictionary = ctx["me"]
	var out: Dictionary = ctx["out"]
	var wps := world.grid_for(me).path(fl, goal)
	if wps.is_empty():
		return false
	var cost := float((fl["cells"] as Dictionary).get(goal, 0.0))
	var oas := _path_oas(ctx, wps)
	var text := "Moves %d ft." % roundi(cost)
	if not oas.is_empty() and not bool(ctx.get("disengaged", false)):
		text += " (provokes an opportunity attack from %s)" % ", ".join(oas)
	_add(out, _move_step(world, me, wps, cost, text))
	out["end_pos"] = goal
	ctx["spent"] = cost
	return true


## The squares of `cells` (centre -> feet) within `lim` feet (all of them when none is farther).
static func _within(cells: Dictionary, lim: float) -> Dictionary:
	var out: Dictionary = {}
	for k: Variant in cells:
		if float(cells[k]) <= lim + 1e-4:
			out[k] = cells[k]
	return out


## How much farther a Dash (its action, when the profile dashes to close in or it stalks from hiding) or an
## aggressive bonus-action dash could carry it this turn (0 when neither).
static func _dash_ft(ctx: Dictionary) -> float:
	var me: Dictionary = ctx["me"]
	var prof: Dictionary = ctx["prof"]
	if bool(ctx["bonus"]) and bool(prof.get("aggressive", false)):
		return float(ctx["speed"])
	if not bool(ctx["action"]):
		return 0.0
	var hidden := bool(me.get("hidden", false)) or bool(me.get("token_hidden", false))
	if bool(prof.get("dash_if_far", false)) or (hidden and (String(prof.get("move", "")) == "ambush" or bool(prof.get("ambush", false)))):
		return float(ctx["speed"])
	return 0.0


## A flood from `start` with `budget` feet for the creature being planned.
static func _flood(ctx: Dictionary, start: Vector2, budget: float) -> Dictionary:
	var world: AiWorld = ctx["world"]
	var me: Dictionary = ctx["me"]
	if not ctx.has("_occ"):
		ctx["_occ"] = world.occupancy(me)
	return world.grid_for(me).flood(start, budget, ctx["_occ"])


## A charge or pounce: one straight run (a single waypoint, so the move is the straight line).
static func _move_straight(ctx: Dictionary, goal: Vector2, cost: float) -> void:
	var world: AiWorld = ctx["world"]
	var me: Dictionary = ctx["me"]
	var out: Dictionary = ctx["out"]
	var wp: Array[Vector2] = [goal]
	var planned := TableMovement.plan(world.map, world.nav_token(me), wp)
	if not planned.ok:
		_move_path(ctx, _flood(ctx, me["pos"], float(ctx["budget"])), goal)
		return
	var pv: Dictionary = planned.value
	_add(out, _move_step(world, me, pv["path"], float(pv["cost_ft"]), "Runs %d ft. in a straight line." % roundi(float(pv["cost_ft"]))))
	out["end_pos"] = goal


static func _path_oas(ctx: Dictionary, wps: Array) -> Array[String]:
	var world: AiWorld = ctx["world"]
	var me: Dictionary = ctx["me"]
	var names: Array[String] = []
	var pts: Array = [me["pos"]]
	pts.append_array(wps)
	for e: Dictionary in _enemies(ctx):
		if not bool(e.get("on_map", false)) or not bool(e.get("reaction", true)) or bool(e.get("incap", false)):
			continue
		var r := float(e["reach"]) + 0.01
		for i in range(pts.size() - 1):
			if world.gap(pts[i], int(me["fp"]), e["pos"], int(e["fp"])) <= r and world.gap(pts[i + 1], int(me["fp"]), e["pos"], int(e["fp"])) > r:
				names.append(String(e["name"]))
				break
	return names


static func _move_step(world: AiWorld, me: Dictionary, wps: Array, cost: float, text: String) -> Dictionary:
	var path: Array = []
	for p: Variant in wps:
		var v: Vector2 = p
		path.append([snappedf(v.x, 0.0001), snappedf(v.y, 0.0001)])
	var ref := CombatState.token_ref(me["c"])
	return {"kind": "move", "type": TokenModule.MOVE, "payload": {"map": String(ref.get("map", world.map_id)), "id": String(ref.get("id", "")), "path": path},
		"cost_ft": cost, "cells": path, "text": text}


## A standard action through combat (combat.standard, a turn state the attack math reads): Dodge, Disengage
## (no opportunity attacks this turn), Dash or Hide, paid with `spend` ("action", or "bonus_action" for Nimble
## Escape and an aggressive dash). `extra_move`: the feet a dash adds, for the plan's own budget.
static func _std(me: Dictionary, action: String, spend: String, text: String, extra_move: int = 0) -> Dictionary:
	var kind := "dash" if action == "dash" else ("dodge" if action == "dodge" else ("hide" if action == "hide" else "economy"))
	var step := {"kind": kind, "standard": action, "spend": spend, "type": CombatModule.STANDARD,
		"payload": {"id": me["id"], "action": action, "spend": spend}, "text": text}
	if extra_move > 0:
		step["extra_move"] = extra_move
	return step


static func _dash(me: Dictionary, speed: int, text: String) -> Dictionary:
	return _std(me, "dash", "action", text, speed)


static func _dodge(me: Dictionary) -> Dictionary:
	return _std(me, "dodge", "action", "Takes the Dodge action (attacks against it have disadvantage until its next turn).")


## Hide (a Stealth roll, so the runner rolls it through the dice host first).
static func _hide_step(me: Dictionary, text: String, spend: String = "bonus_action") -> Dictionary:
	var step := _std(me, "hide", spend, text)
	step["rolled"] = true
	return step


## The enemies `me` perceives, read once per plan.
static func _enemies(ctx: Dictionary) -> Array[Dictionary]:
	if not ctx.has("_enemies"):
		var world: AiWorld = ctx["world"]
		ctx["_enemies"] = world.enemies_of(ctx["me"])
	return ctx["_enemies"]


static func _allies(ctx: Dictionary) -> Array[Dictionary]:
	if not ctx.has("_allies"):
		var world: AiWorld = ctx["world"]
		ctx["_allies"] = world.allies_of(ctx["me"])
	return ctx["_allies"]


static func _is_leader(ctx: Dictionary, u: Dictionary) -> bool:
	if not u.has("_leader"):
		u["_leader"] = bool(AiProfiles.profile_for(u["c"]).get("leader", false))
	return bool(u["_leader"])


## A compiled pattern, kept for the next plan.
static func _re(pattern: String) -> RegEx:
	if not _re_cache.has(pattern):
		_re_cache[pattern] = RegEx.create_from_string(pattern)
	return _re_cache[pattern]


static func _has_trait(me: Dictionary, prefix: String) -> bool:
	for t: Variant in (me.get("stat", {}) as Dictionary).get("traits", []):
		if String((t as Dictionary).get("name", "")).to_lower().begins_with(prefix):
			return true
	return false
