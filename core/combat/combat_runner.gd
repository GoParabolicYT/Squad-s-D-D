class_name CombatRunner
extends RefCounted
## The DM's side of the battle (Phase 8): it reads the full state, works out what to roll (bonuses,
## advantage and disadvantage with their reasons, critical hits under the ruleset's rule), rolls through the
## dice host, and sends the combat command with the results. The host's handler checks it all again.
##
##   var runner := CombatRunner.new(dice, func() -> Dictionary: return store.state, store_request)
##   runner.start([CombatRunner.character_spec(id)] + CombatRunner.monster_specs("goblin", 3, true))
##   runner.next_turn()
##   runner.attack(goblin_id, pc_id, MonsterStats.find_action(stat, "scimitar"))
##
## plan_*() work out a step without sending it (the Assist automation level shows the preview, and the DM
## confirms with send_plan()).

var dice: CombatDice
var read: Callable   # func() -> Dictionary: the full table state (the DM's copy)
var send: Callable   # func(type: StringName, payload: Dictionary) -> Result


func _init(combat_dice: CombatDice, reader: Callable, sender: Callable) -> void:
	dice = combat_dice
	read = reader
	send = sender


func _state() -> Dictionary:
	var s: Variant = read.call()
	return s if s is Dictionary else {}


func _send(type: StringName, payload: Dictionary) -> Result:
	var r: Variant = send.call(type, payload)
	return r if r is Result else Result.fail(&"bad_link", "Lantern couldn't send that.")


# ------------------------------------------------------------------------------------------------ encounter specs

## `count` copies of an SRD monster: "Goblin 1", "Goblin 2"... `grouped`: they share one initiative roll.
## Numbering continues after any of the same name already in the fight.
static func monster_specs(monster_id: String, count: int, grouped: bool, state: Dictionary = {}, hidden: bool = false) -> Array:
	var e := MonsterStats.entry(monster_id)
	var base := String(e.get("name", monster_id.capitalize()))
	var taken := 0
	for c: Variant in CombatState.combatants(state).values():
		if String((c as Dictionary).get("monster", "")) == monster_id:
			taken += 1
	var out: Array = []
	for i in clampi(count, 1, 30):
		var spec := {"monster": monster_id, "name": base if count == 1 and taken == 0 else "%s %d" % [base, taken + i + 1], "hidden": hidden}
		if grouped and count > 1:
			spec["group"] = "g_%s_%d" % [monster_id, taken]
		out.append(spec)
	return out


## The lair's own row in the order: lair actions on initiative 20, after anyone else on 20.
static func lair_spec(lair_name: String = "Lair actions") -> Dictionary:
	return {"lair": true, "name": lair_name, "init": 20}


static func character_spec(character_id: String, token: Dictionary = {}) -> Dictionary:
	var s := {"character": character_id}
	if not token.is_empty():
		s["token"] = token
	return s


## A combatant from a token on the map: a player's token is their character (when one is theirs), a token
## named like an SRD monster ("Goblin 2") gets that stat block, anything else joins as an NPC.
static func token_spec(state: Dictionary, map_id: String, token_id: String) -> Dictionary:
	var tok := TableData.token(state, map_id, token_id)
	var spec := {"token": {"map": map_id, "id": token_id}, "name": String(tok.get("name", "Token"))}
	var owner := String(tok.get("owner", ""))
	if not owner.is_empty():
		var mine := CharacterModule.owned_by(state, owner)
		if mine.size() >= 1:
			spec["character"] = String(mine[0]["id"])
			return spec
	var mid := guess_monster(String(tok.get("name", "")))
	if not mid.is_empty():
		spec["monster"] = mid
	return spec


## "Goblin 2" -> "goblin", "Young Red Dragon" -> "young_red_dragon"; "" when no monster has that name.
static func guess_monster(token_name: String) -> String:
	var clean := token_name.strip_edges()
	var re := RegEx.create_from_string("\\s*\\d+$")
	clean = re.sub(clean, "").strip_edges().to_lower()
	if clean.is_empty():
		return ""
	var id := clean.replace(" ", "_").replace("-", "_")
	if not MonsterStats.entry(id).is_empty():
		return id
	for m: Dictionary in MonsterStats.catalog():
		if String(m["name"]).to_lower() == clean:
			return String(m["id"])
	return ""


## The initiative bonus and Dexterity score a spec will have: {"bonus", "dex", "label"}.
static func initiative_bonus(state: Dictionary, spec: Dictionary) -> Dictionary:
	var chr := String(spec.get("character", ""))
	if not chr.is_empty():
		var rec := CharacterModule.record(state, chr)
		if not rec.is_empty():
			var d := RulesAdapter.derive(rec.get("sheet", {}))
			var b: Variant = d.get("initiative")
			return {"bonus": (b as Breakdown).total() if b is Breakdown else 0, "dex": int(CharacterData.read(rec, "sheet/abilities/dex", 10)),
				"label": (b as Breakdown).explain() if b is Breakdown else "Initiative"}
	var mid := String(spec.get("monster", ""))
	if not mid.is_empty():
		var e := MonsterStats.entry(mid)
		var dex := int((e.get("abilities", {}) as Dictionary).get("dex", 10))
		return {"bonus": RulesMath.ability_mod(dex), "dex": dex, "label": "Initiative %s (Dex)" % CombatRules.mod_text(RulesMath.ability_mod(dex))}
	var dx := int(spec.get("dex", 10))
	return {"bonus": RulesMath.ability_mod(dx), "dex": dx, "label": "Initiative"}


## Rolls initiative (and the tie-break roll-off) for every spec. Specs with the same "group" share one roll.
## Value: the specs with "init", "init_text" and "tiebreak" filled in.
func roll_initiative(specs: Array) -> Result:
	var state := _state()
	var by_group := {}
	var out: Array = []
	for s: Variant in specs:
		var spec: Dictionary = (s as Dictionary).duplicate(true)
		var group := String(spec.get("group", ""))
		if spec.has("init") and not spec.has("roll_init"):
			out.append(spec)
			continue
		if not group.is_empty() and by_group.has(group):
			var shared: Dictionary = by_group[group]
			spec["init"] = shared["init"]
			spec["init_text"] = shared["init_text"]
			spec["tiebreak"] = shared["tiebreak"]
			out.append(spec)
			continue
		var info := initiative_bonus(state, spec)
		var req := RollRequest.new(&"initiative", "Initiative: %s" % String(spec.get("name", "")), "1d20")
		req.add_modifier("init", int(info["bonus"]), String(info["label"]))
		var monster := String(spec.get("character", "")).is_empty()
		var r := dice.roll(req, monster and bool(CombatState.setting(state, "hide_monster_rolls")))
		if not r.ok:
			return r
		var res: RollResult = r.value
		var tie_req := RollRequest.new(&"custom", "Initiative roll-off", "1d20")
		var t := dice.roll(tie_req, true)
		if not t.ok:
			return t
		spec["init"] = res.total
		spec["init_text"] = res.breakdown
		spec["tiebreak"] = (t.value as RollResult).total
		spec.erase("roll_init")
		if not group.is_empty():
			by_group[group] = spec
		out.append(spec)
	return Result.success(out)


## Rolls initiative for everyone and starts the fight.
func start(specs: Array, fight_name: String = "", settings: Dictionary = {}) -> Result:
	var rolled := roll_initiative(specs)
	if not rolled.ok:
		return rolled
	var payload := {"combatants": rolled.value}
	if not fight_name.is_empty():
		payload["name"] = fight_name
	if not settings.is_empty():
		payload["settings"] = settings
	return _send(CombatModule.START, payload)


func add(specs: Array) -> Result:
	var rolled := roll_initiative(specs)
	if not rolled.ok:
		return rolled
	return _send(CombatModule.ADD, {"combatants": rolled.value})


# ------------------------------------------------------------------------------------------------ turns

## Ends the current turn and starts the next, with the rolls the engine needs first: "save ends" saves for
## whoever's turn is ending, recharge rolls and a dying PC's death save for whoever's turn begins.
func next_turn() -> Result:
	var plan := plan_next_turn()
	if not plan.ok:
		return plan
	return _send(CombatModule.NEXT, plan.value)


func plan_next_turn() -> Result:
	var state := _state()
	if not CombatState.is_active(state):
		return Result.fail(&"no_combat", "There's no fight going on.")
	var order := CombatState.order(state)
	var skip := func(id: String) -> bool:
		var c := CombatState.combatant(state, id)
		return c.is_empty() or bool(c.get("delayed", false)) or CombatState.is_defeated(state, c)
	var nxt := CombatRules.next_turn(order, int(CombatState.root(state).get("turn", -1)), CombatState.round_number(state), skip)
	if int(nxt["index"]) < 0:
		return Result.fail(&"nobody", "Nobody left in the fight can act. End the fight, or bring someone back.")
	var next_id := String(order[int(nxt["index"])])
	var rolls := {"saves": {}, "recharge": {}, "death_save": {}}
	var cur := CombatState.current(state)
	var timers: Variant = CombatState.root(state).get("timers", {})
	if not cur.is_empty() and timers is Dictionary:
		for tid: Variant in timers:
			var t: Dictionary = (timers as Dictionary)[tid]
			if String(t.get("kind", "")) != "save_ends" or String(t.get("target", "")) != String(cur["id"]):
				continue
			var s: Dictionary = t.get("save", {})
			var r := _save_roll(state, cur, String(s.get("ability", "wis")), int(s.get("dc", 10)), "Save against %s" % t.get("condition", ""))
			if r.ok:
				(rolls["saves"] as Dictionary)[tid] = (r.value as RollResult).to_dict()
	var nc := CombatState.combatant(state, next_id)
	var uses: Dictionary = nc.get("uses", {})
	for k: Variant in uses:
		var u: Dictionary = uses[k]
		if String(u.get("recharge", "")) == "recharge_roll" and ActionModel.remaining(u) <= 0:
			var r := dice.roll(RollRequest.new(&"custom", "Recharge: %s" % u.get("label", k), "1d6"), true)
			if r.ok:
				if not (rolls["recharge"] as Dictionary).has(next_id):
					(rolls["recharge"] as Dictionary)[next_id] = {}
				((rolls["recharge"] as Dictionary)[next_id] as Dictionary)[k] = (r.value as RollResult).total
	if CombatState.is_dying(state, nc):
		var r := dice.roll(RollRequest.new(&"custom", "Death save: %s" % nc.get("name", ""), "1d20"), false)
		if r.ok:
			(rolls["death_save"] as Dictionary)[next_id] = (r.value as RollResult).to_dict()
	return Result.success({"expect": next_id, "rolls": rolls})


# ------------------------------------------------------------------------------------------------ attacks

## What a combatant can attack with: a monster's actions with an attack or a save, a PC's weapons.
## [{"key", "name", "attack": {kind, bonus, reach?, range?}, "damage": [{formula, type}], "save"?, "crit_on"?,
##   "recharge"?, "uses_left"?, "list", "summary", "bonus_text"?}]
static func actions_for(state: Dictionary, c: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if CombatState.home(state, c) == CombatState.HOME_CHARACTER:
		var d := CombatState.derived(state, c)
		for a: Variant in d.get("attacks", []):
			var ad: Dictionary = a
			var atk: Variant = ad.get("attack")
			var bonus := (atk as Breakdown).total() if atk is Breakdown else 0
			var ranged := (ad.get("properties", []) as Array).has("ammunition")
			var dmg: Array = []
			if not String(ad.get("damage", "")).is_empty():
				dmg.append({"formula": String(ad["damage"]), "type": String(ad.get("damage_type", ""))})
			out.append({"key": "pc_" + String(ad.get("name", "attack")).to_snake_case(), "name": String(ad.get("name", "Attack")), "list": "weapons",
				"attack": {"kind": "ranged_weapon" if ranged else "melee_weapon", "bonus": bonus, "reach": int(ad.get("reach", 5))},
				"damage": dmg, "crit_on": int(ad.get("crit_on", 20)), "bonus_text": (atk as Breakdown).explain() if atk is Breakdown else "",
				"summary": "%s to hit · %s %s" % [CombatRules.mod_text(bonus), ad.get("damage", ""), ad.get("damage_type", "")]})
		return out
	var st: Dictionary = c.get("stat", {})
	var uses: Dictionary = c.get("uses", {})
	for a: Dictionary in MonsterStats.all_actions(st):
		if not a.has("attack") and not a.has("save") and not a.has("damage"):
			continue
		var row := a.duplicate(true)
		row["summary"] = MonsterStats.action_summary(a)
		if uses.has(String(a["key"])):
			row["uses_left"] = ActionModel.remaining(uses[String(a["key"])])
		out.append(row)
	return out


## Works out an attack: rolls to hit and, on a hit, the damage. Value: {"payload", "hit", "crit", "preview",
## "rolls": [RollResult]}. Nothing is sent.
func plan_attack(attacker_id: String, target_id: String, action: Dictionary, opts: Dictionary = {}) -> Result:
	var state := _state()
	var a := CombatState.combatant(state, attacker_id)
	var t := CombatState.combatant(state, target_id)
	if a.is_empty() or t.is_empty():
		return Result.fail(&"no_combatant", "Pick who attacks and who they attack.")
	var atk: Dictionary = action.get("attack", {})
	if atk.is_empty():
		return Result.fail(&"not_an_attack", "%s isn't an attack roll. Use a saving throw instead." % action.get("name", "That"))
	var ad := CombatState.derived(state, a) if CombatState.home(state, a) == CombatState.HOME_CHARACTER else {}
	var td := CombatState.derived(state, t) if CombatState.home(state, t) == CombatState.HOME_CHARACTER else {}
	var kind := String(atk.get("kind", "melee_weapon"))
	var melee := kind.begins_with("melee")
	var within := bool(opts.get("within_5ft", _within_5ft(state, a, t, melee)))
	var ac := CombatState.ac(state, t, td)
	var cover := CombatModule.cover_for(state, a, t, opts.get("cover"))
	if String(cover["level"]) == "total":
		return Result.fail(&"total_cover", "%s has total cover from %s: a wall is in the way. Move, or pick another target." % [t.get("name", ""), a.get("name", "")])
	ac += int(cover["bonus"])
	var name := String(action.get("name", "Attack"))
	var req := RollRequest.new(&"attack", name, "1d20")
	req.add_modifier("to hit", int(atk.get("bonus", 0)), String(action.get("bonus_text", "Attack bonus")))
	req.crit_range = clampi(int(action.get("crit_on", 20)), 2, 20)
	req.dc = ac
	var stat := "attack.melee" if melee else "attack.ranged"
	var mine := Conditions.roll(CombatState.effects(state, a, ad), stat)
	for s: String in mine["advantage"]:
		req.add_advantage(s)
	for s: String in mine["disadvantage"]:
		req.add_disadvantage(s)
	var theirs := Conditions.attacked(CombatState.effects(state, t, td), within)
	for s: String in theirs["advantage"]:
		req.add_advantage("%s target" % s)
	for s: String in theirs["disadvantage"]:
		req.add_disadvantage("%s target" % s)
	for b: Dictionary in Effects.dice_bonuses(CombatState.effects(state, a, ad), PackedStringArray(["attack", stat]), {}):
		req.add_dice_modifier(String(b["source"]), String(b["formula"]))
	var npc := String(a.get("kind", "")) != "pc"
	var hidden := bool(opts.get("hidden", npc and bool(CombatState.setting(state, "hide_monster_rolls"))))
	var r := dice.roll(req, hidden)
	if not r.ok:
		return r
	var res: RollResult = r.value
	var auto_crit := within and not (theirs.get("auto_crit", []) as Array).is_empty()
	var judged := CombatRules.judge_attack(res.total, res.natural, req.crit_range, ac, auto_crit)
	var payload := {"attacker": attacker_id, "target": target_id, "roll": res.to_dict(), "damage": [], "within_5ft": within, "hidden": hidden,
		"action": {"name": name, "key": String(action.get("key", "")), "kind": kind, "magical": bool(action.get("magical", kind.ends_with("spell")))},
		"spend": String(opts.get("spend", "attack" if String(action.get("list", "actions")) in ["actions", "weapons"] else "")),
		"attacks_per_action": int(opts.get("attacks_per_action", ad.get("attacks_per_action", 1)))}
	if opts.get("cover") is String:
		payload["cover"] = String(opts["cover"])
	if String(action.get("list", "")) == "legendary":
		payload["legendary_cost"] = int(action.get("cost", 1))
		payload["spend"] = ""
	if (a.get("uses", {}) as Dictionary).has(String(action.get("key", ""))):
		payload["key"] = String(action["key"])
	var rolls: Array = [res]
	var dmg_bits: Array[String] = []
	if bool(judged["hit"]):
		var dr := _roll_damage(action.get("damage", []), name, bool(judged["crit"]), hidden)
		if not dr.ok:
			return dr
		var dv: Dictionary = dr.value
		payload["damage"] = dv["dicts"]
		payload["multiplier"] = int(dv["multiplier"])
		payload["crit_rolled"] = bool(judged["crit"])
		rolls.append_array(dv["results"])
		for rr: RollResult in dv["results"]:
			dmg_bits.append("%d %s" % [rr.total * int(dv["multiplier"]), rr.request.damage_type])
	var preview := "%s → %s: %s%s" % [name, t.get("name", ""), String(judged["why"]), (", " + " + ".join(dmg_bits)) if not dmg_bits.is_empty() else ""]
	if not res.advantage_note.is_empty():
		preview += " · " + res.advantage_note
	if not String(cover["why"]).is_empty():
		preview += " · " + String(cover["why"])
	return Result.success({"payload": payload, "hit": bool(judged["hit"]), "crit": bool(judged["crit"]), "preview": preview, "rolls": rolls})


func attack(attacker_id: String, target_id: String, action: Dictionary, opts: Dictionary = {}) -> Result:
	var plan := plan_attack(attacker_id, target_id, action, opts)
	if not plan.ok:
		return plan
	var sent := send_plan(plan.value)
	return sent if not sent.ok else plan


## Sends a planned step ({"type"?, "payload"}).
func send_plan(plan: Dictionary) -> Result:
	return _send(StringName(String(plan.get("type", CombatModule.ATTACK))), plan.get("payload", {}))


## Rolls damage parts [{formula, type}] once, applying the ruleset's critical rule.
## Value: {"dicts": [RollResult dicts], "results": [RollResult], "multiplier"}.
func _roll_damage(parts: Variant, label: String, crit: bool, hidden: bool) -> Result:
	var rule := String(RulesAdapter.rule("crit", "double_dice"))
	var dicts: Array = []
	var results: Array = []
	var mult := 1
	if parts is Array:
		for p: Variant in parts:
			var pd: Dictionary = p
			var formula := String(pd.get("formula", "")).strip_edges()
			if formula.is_empty():
				continue
			var req := RollRequest.new(&"damage", "%s damage" % label, formula)
			req.damage_type = String(pd.get("type", "")).to_lower()
			if crit:
				match rule:
					"max_plus_roll":
						var cf := CombatRules.crit_formula(formula, rule)
						if cf.ok:
							req.dice = String((cf.value as Dictionary)["notation"])
					"double_total":
						mult = 2
					_:
						req.critical = true
			var r := dice.roll(req, hidden)
			if not r.ok:
				return Result.fail(r.code, "The damage \"%s\" couldn't be rolled: %s" % [formula, r.message])
			results.append(r.value)
			dicts.append((r.value as RollResult).to_dict())
	return Result.success({"dicts": dicts, "results": results, "multiplier": mult})


static func _within_5ft(state: Dictionary, a: Dictionary, t: Dictionary, melee: bool) -> bool:
	var ta := CombatState.token_of(state, a)
	var tt := CombatState.token_of(state, t)
	var ra := CombatState.token_ref(a)
	var rt := CombatState.token_ref(t)
	if ta.is_empty() or tt.is_empty() or String(ra.get("map", "")) != String(rt.get("map", "")):
		return melee
	var grid: Dictionary = TableData.map_of(state, String(ra.get("map", ""))).get("grid", {})
	return TableGrid.distance_ft(grid, TableData.token_pos(ta), TableData.token_pos(tt)) <= 5.0 + 0.01


# ------------------------------------------------------------------------------------------------ saves

func _save_roll(state: Dictionary, c: Dictionary, ability: String, dc: int, label: String) -> Result:
	var b := CombatState.save_bonus(state, c, ability)
	var req := RollRequest.new(&"save", "%s: %s" % [c.get("name", ""), label], "1d20")
	for p: Dictionary in b.parts:
		req.add_modifier(String(p["label"]), int(p["value"]))
	req.dc = dc
	var mode := Conditions.roll(CombatState.effects(state, c), "save." + ability)
	for s: String in mode["advantage"]:
		req.add_advantage(s)
	for s: String in mode["disadvantage"]:
		req.add_disadvantage(s)
	var hidden := String(c.get("kind", "")) != "pc" and bool(CombatState.setting(state, "hide_monster_rolls"))
	return dice.roll(req, hidden)


## One saving throw for many targets: every target rolls, the damage is rolled once. `spec`: {source?, label,
## ability, dc, on_success ("half" | "none"), damage: [{formula, type}], conditions?: [{condition, duration}],
## hidden?, key?, legendary_resist?: [ids]}. Value: {"type", "payload", "preview"}; nothing is sent.
func plan_save(targets: Array, spec: Dictionary) -> Result:
	var state := _state()
	var ab := String(spec.get("ability", "dex"))
	var dc := int(spec.get("dc", 10))
	if targets.is_empty():
		return Result.fail(&"no_targets", "Pick at least one target.")
	var saves := {}
	var lines: Array[String] = []
	for idv: Variant in targets:
		var c := CombatState.combatant(state, str(idv))
		if c.is_empty():
			continue
		var r := _save_roll(state, c, ab, dc, "%s save" % String(CombatRules.ABILITY_NAMES.get(ab, ab)).left(3))
		if not r.ok:
			return r
		saves[str(idv)] = (r.value as RollResult).to_dict()
		lines.append("%s %d" % [c.get("name", ""), (r.value as RollResult).total])
	var payload := {"targets": targets.duplicate(), "saves": saves, "ability": ab, "dc": dc, "on_success": String(spec.get("on_success", "half")),
		"label": String(spec.get("label", "Saving throw")), "damage": [], "conditions": spec.get("conditions", []), "hidden": bool(spec.get("hidden", false)),
		"legendary_resist": spec.get("legendary_resist", [])}
	var src := String(spec.get("source", ""))
	if not src.is_empty():
		payload["source"] = src
		var sc := CombatState.combatant(state, src)
		if (sc.get("uses", {}) as Dictionary).has(String(spec.get("key", ""))):
			payload["key"] = String(spec["key"])
		payload["spend"] = String(spec.get("spend", "action" if String(spec.get("list", "actions")) == "actions" else ""))
		if String(spec.get("list", "")) == "legendary":
			payload["legendary_cost"] = int(spec.get("cost", 1))
	var dr := _roll_damage(spec.get("damage", []), String(payload["label"]), false, bool(spec.get("hidden", false)))
	if not dr.ok:
		return dr
	payload["damage"] = (dr.value as Dictionary)["dicts"]
	var total := 0
	for rr: RollResult in (dr.value as Dictionary)["results"]:
		total += rr.total
	var preview := "%s: DC %d %s save · %s%s" % [payload["label"], dc, ab.capitalize(), ", ".join(lines), (" · %d damage" % total) if total > 0 else ""]
	return Result.success({"type": CombatModule.SAVE, "payload": payload, "preview": preview})


func save(targets: Array, spec: Dictionary) -> Result:
	var plan := plan_save(targets, spec)
	if not plan.ok:
		return plan
	var sent := send_plan(plan.value)
	return sent if not sent.ok else plan


## The spec for a monster action with a saving throw (Fire Breath), for plan_save.
static func save_spec_for(c: Dictionary, action: Dictionary) -> Dictionary:
	var s: Dictionary = action.get("save", {})
	return {"source": String(c.get("id", "")), "label": "%s's %s" % [c.get("name", ""), action.get("name", "")], "ability": String(s.get("ability", "dex")),
		"dc": int(s.get("dc", 10)), "on_success": String(s.get("on_success", "half")), "damage": action.get("damage", []),
		"key": String(action.get("key", "")), "list": String(action.get("list", "actions")), "cost": int(action.get("cost", 1))}


## Targets from an area template on the map (AreaTemplate.affected): the combatants whose tokens it covers.
static func targets_in_template(state: Dictionary, map_id: String, template: Dictionary) -> Array:
	var out: Array = []
	var map := TableData.map_of(state, map_id)
	if map.is_empty():
		return out
	for tok_id: String in AreaTemplate.affected(map, template):
		var c := CombatState.by_token(state, map_id, tok_id)
		if not c.is_empty():
			out.append(String(c["id"]))
	return out


# ------------------------------------------------------------------------------------------------ prompts

func concentration(prompt_id: String) -> Result:
	var state := _state()
	var p: Dictionary = CombatState.prompts(state).get(prompt_id, {})
	if p.is_empty():
		return Result.fail(&"gone", "That concentration check was already made.")
	var c := CombatState.combatant(state, String(p.get("target", "")))
	var r := _save_roll(state, c, "con", int(p.get("dc", 10)), "Concentration")
	if not r.ok:
		return r
	return _send(CombatModule.CONCENTRATION_CHECK, {"prompt": prompt_id, "roll": (r.value as RollResult).to_dict()})


func death_save(target_id: String) -> Result:
	var state := _state()
	var c := CombatState.combatant(state, target_id)
	if c.is_empty():
		return Result.fail(&"no_combatant", "That character isn't in the fight.")
	var r := dice.roll(RollRequest.new(&"custom", "Death save: %s" % c.get("name", ""), "1d20"), false)
	if not r.ok:
		return r
	return _send(CombatModule.DEATH_SAVE, {"target": target_id, "roll": (r.value as RollResult).to_dict()})


## A "save ends" repeat save from a prompt, when the turn engine had no roll for it: rolls it and removes the
## condition on a success.
func save_ends(prompt_id: String) -> Result:
	var state := _state()
	var p: Dictionary = CombatState.prompts(state).get(prompt_id, {})
	var timers: Dictionary = CombatState.root(state).get("timers", {}) if CombatState.root(state).get("timers", {}) is Dictionary else {}
	var t: Dictionary = timers.get(String(p.get("timer", "")), {})
	if t.is_empty():
		return _send(CombatModule.PROMPT_DISMISS, {"prompt": prompt_id})
	var c := CombatState.combatant(state, String(t.get("target", "")))
	var s: Dictionary = t.get("save", {})
	var r := _save_roll(state, c, String(s.get("ability", "wis")), int(s.get("dc", 10)), "Save against %s" % t.get("condition", ""))
	if not r.ok:
		return r
	var res: RollResult = r.value
	if res.total >= int(s.get("dc", 10)):
		return _send(CombatModule.CONDITION_REMOVE, {"target": c["id"], "condition": t.get("condition", "")})
	return _send(CombatModule.PROMPT_DISMISS, {"prompt": prompt_id})


## Grapple or shove (kind: grapple, shove_prone, shove_away): the attacker's Athletics against the target's
## better of Athletics and Acrobatics, both rolled through the dice host.
func contest(attacker_id: String, target_id: String, kind: String) -> Result:
	var state := _state()
	var a := CombatState.combatant(state, attacker_id)
	var t := CombatState.combatant(state, target_id)
	if a.is_empty() or t.is_empty():
		return Result.fail(&"no_combatant", "Pick who grapples or shoves, and whom.")
	var ath := CombatState.skill_bonus(state, t, "athletics")
	var acr := CombatState.skill_bonus(state, t, "acrobatics")
	var skill := "acrobatics" if acr.total() > ath.total() else "athletics"
	var mine := CombatState.skill_bonus(state, a, "athletics")
	var ra := _check_roll(state, a, mine, "%s: Athletics" % a.get("name", ""))
	if not ra.ok:
		return ra
	var rd := _check_roll(state, t, acr if skill == "acrobatics" else ath, "%s: %s" % [t.get("name", ""), skill.capitalize()])
	if not rd.ok:
		return rd
	return _send(CombatModule.CONTEST, {"attacker": attacker_id, "target": target_id, "kind": kind, "roll": (ra.value as RollResult).to_dict(),
		"defend_roll": (rd.value as RollResult).to_dict(), "defend_skill": skill})


func _check_roll(state: Dictionary, c: Dictionary, b: Breakdown, label: String) -> Result:
	var req := RollRequest.new(&"check", label, "1d20")
	for p: Dictionary in b.parts:
		req.add_modifier(String(p["label"]), int(p["value"]))
	var hidden := String(c.get("kind", "")) != "pc" and bool(CombatState.setting(state, "hide_monster_rolls"))
	return dice.roll(req, hidden)


func recharge(combatant_id: String, key: String) -> Result:
	var r := dice.roll(RollRequest.new(&"custom", "Recharge", "1d6"), true)
	if not r.ok:
		return r
	return _send(CombatModule.RECHARGE, {"id": combatant_id, "key": key, "roll": (r.value as RollResult).to_dict()})
