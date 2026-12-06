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
	var hero_char := character_of_token(state, tok)
	if not hero_char.is_empty():
		spec["character"] = hero_char
		return spec
	var mid := guess_monster(String(tok.get("name", "")))
	if not mid.is_empty():
		spec["monster"] = mid
	if bool(tok.get("hidden", false)):
		spec["hidden"] = true  # a hidden token joins hidden: players see it when the DM reveals it
	return spec


## The character a token on the map stands for: its hero seat's character (party tokens carry "hero"), else
## the one its owner plays. "" for anything else.
static func character_of_token(state: Dictionary, tok: Dictionary) -> String:
	var hero := String(tok.get("hero", ""))
	var owner := String(tok.get("owner", ""))
	if hero.is_empty() and owner.is_empty():
		return ""
	for rec: Dictionary in CharacterModule.characters(state):
		if not hero.is_empty() and CharacterModule.hero_seat(rec) == hero:
			return String(rec["id"])
	if not owner.is_empty():
		var mine := CharacterModule.owned_by(state, owner)
		if not mine.is_empty():
			return String(mine[0]["id"])
	return ""


## The token on `map_id` that stands for this character ("" when it has none there).
static func token_for_character(state: Dictionary, map_id: String, character_id: String) -> String:
	if map_id.is_empty() or character_id.is_empty():
		return ""
	var toks := TableData.items(TableData.map_of(state, map_id), "tokens")
	var keys: Array = toks.keys()
	keys.sort()
	for tid: Variant in keys:
		if character_of_token(state, toks[tid]) == character_id:
			return String(tid)
	return ""


## "Goblin 2" -> "goblin", "Young Red Dragon" -> "young_red_dragon"; "" when no monster has that name.
## Notes in brackets and titles after the name count too: "Ghoul (first wave, north)" -> "ghoul",
## "Ghast leader (DM option)" -> "ghast".
static func guess_monster(token_name: String) -> String:
	var clean := RegEx.create_from_string("\\([^)]*\\)").sub(token_name, "", true).strip_edges()
	var re := RegEx.create_from_string("\\s*#?\\d+$")
	clean = re.sub(clean, "").strip_edges().to_lower()
	if clean.is_empty():
		return ""
	var exact := _monster_named(clean)
	if not exact.is_empty():
		return exact
	# "Ghast leader", "Goblin archer 2": the longest leading words that name a monster.
	var words := clean.split(" ", false)
	for n in range(words.size() - 1, 0, -1):
		var shorter := _monster_named(" ".join(words.slice(0, n)))
		if not shorter.is_empty():
			return shorter
	return ""


static func _monster_named(clean: String) -> String:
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
				"mode": (d.get("rolls", {}) as Dictionary).get("initiative", {}) if d.get("rolls") is Dictionary else {},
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
		RulesAdapter.apply_roll_mode(req, info.get("mode"))  # the sheet's advantage or disadvantage (exhaustion, items)
		if bool(spec.get("surprised", false)) and not CombatModule.loses_first_turn():
			req.add_disadvantage("Surprised")  # the 2024 rule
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
	var turn := int(CombatState.root(state).get("turn", -1))
	var first_round := CombatState.round_number(state) <= 1
	var skip := func(id: String) -> bool:
		var c := CombatState.combatant(state, id)
		if c.is_empty() or bool(c.get("delayed", false)) or bool(c.get("object", false)) or c.has("out") or CombatState.carried(state, c) \
				or (CombatState.is_defeated(state, c) and not bool(c.get("regen_down", false))):
			return true
		return first_round and bool(c.get("surprised", false)) and order.find(id) > turn  # as CombatModule._skipper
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
	# Incorporeal Movement: ending its turn inside an object, 1d10 force (D2-SYS-80).
	if not cur.is_empty() and bool(CombatState.setting(state, "auto_traits")) and CombatFeatures.incorporeal(cur) \
			and not CombatFeatures.inside_object(state, cur).is_empty():
		var ir := dice.roll(RollRequest.new(&"custom", "Incorporeal Movement: %s inside an object" % cur.get("name", ""), "1d10"), bool(CombatState.setting(state, "hide_monster_rolls")))
		if ir.ok:
			rolls["inside"] = {String(cur["id"]): (ir.value as RollResult).total}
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
	# Auras it starts its turn in (a troglodyte's Stench): its save, rolled now (D2-SYS-80).
	if bool(CombatState.setting(state, "auto_traits")):
		for aura: Dictionary in CombatFeatures.auras_on(state, nc):
			var ar := _save_roll(state, nc, String(aura["ability"]), int(aura["dc"]), "Save against %s" % aura["name"])
			if ar.ok:
				if not rolls.has("aura"):
					rolls["aura"] = {}
				(rolls["aura"] as Dictionary)[String(aura["source"])] = (ar.value as RollResult).to_dict()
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
				"bonus_parts": _parts_of(atk), "properties": (ad.get("properties", []) as Array).duplicate(),
				"summary": "%s to hit · %s %s" % [CombatRules.mod_text(bonus), ad.get("damage", ""), ad.get("damage_type", "")]})
		# Unarmed strike (proficient: 1 + Str bludgeoning) and an improvised weapon (a chair, a bottle: 1d4 + Str,
		# no proficiency), always there (D2-SYS-81).
		var str_mod := CombatState.ability_mod(state, c, "str", d)
		var prof := (d["proficiency"] as Breakdown).total() if d.get("proficiency") is Breakdown else 2
		var plus := ("+%d" % str_mod) if str_mod > 0 else (("-%d" % -str_mod) if str_mod < 0 else "")
		out.append({"key": "pc_unarmed_strike", "name": "Unarmed strike", "list": "weapons",
			"attack": {"kind": "melee_weapon", "bonus": str_mod + prof, "reach": 5}, "damage": [{"formula": str(maxi(1, 1 + str_mod)), "type": "bludgeoning"}],
			"bonus_parts": [{"label": "Str", "value": str_mod}, {"label": "proficiency", "value": prof}], "properties": [],
			"summary": "%s to hit · %d bludgeoning" % [CombatRules.mod_text(str_mod + prof), maxi(1, 1 + str_mod)]})
		out.append({"key": "pc_improvised", "name": "Improvised weapon", "list": "weapons",
			"attack": {"kind": "melee_weapon", "bonus": str_mod, "reach": 5}, "damage": [{"formula": "1d4" + plus, "type": "bludgeoning"}],
			"bonus_parts": [{"label": "Str", "value": str_mod}], "properties": [],
			"summary": "%s to hit (not proficient) · 1d4%s bludgeoning" % [CombatRules.mod_text(str_mod), plus]})
		# Two-weapon fighting: with a light melee weapon in each hand, a bonus-action attack with the other one,
		# without the ability modifier on its damage unless it's negative (the Two-Weapon Fighting style adds it).
		var light: Array[Dictionary] = []
		for a: Variant in d.get("attacks", []):
			var props: Array = (a as Dictionary).get("properties", [])
			if props.has("light") and not props.has("ammunition"):
				light.append(a)
		if light.size() >= 2:
			var styles: Variant = CharacterData.read(CombatState.character_of(state, c), "sheet/choices/fighting_style", [])
			var twf := styles is Array and (styles as Array).has("two_weapon_fighting")
			for ad: Dictionary in light:
				var dice := String(ad.get("damage_dice", ""))
				var parts: Variant = ad.get("damage_parts")
				var mod := 0
				var whole := 0
				if parts is Breakdown:
					whole = (parts as Breakdown).total()
					for p: Dictionary in (parts as Breakdown).parts:
						if String(p["label"]) in ["Str", "Dex"]:
							mod = int(p["value"])
				var extra := whole - (mod if mod > 0 and not twf else 0)
				var formula := dice if extra == 0 else "%s%s%d" % [dice, "+" if extra > 0 else "-", absi(extra)]
				var atk: Variant = ad.get("attack")
				var bonus := (atk as Breakdown).total() if atk is Breakdown else 0
				out.append({"key": "pc_offhand_" + String(ad.get("name", "weapon")).to_snake_case(), "name": "%s (off-hand)" % ad.get("name", "Weapon"), "bonus_parts": _parts_of(atk),
					"list": "bonus_actions", "spend": "bonus_action", "attack": {"kind": "melee_weapon", "bonus": bonus, "reach": int(ad.get("reach", 5))},
					"damage": [{"formula": formula, "type": String(ad.get("damage_type", ""))}], "crit_on": int(ad.get("crit_on", 20)),
					"bonus_text": (atk as Breakdown).explain() if atk is Breakdown else "", "properties": (ad.get("properties", []) as Array).duplicate(),
					"summary": "bonus action · %s to hit · %s %s%s" % [CombatRules.mod_text(bonus), formula, ad.get("damage_type", ""), "" if twf else " (no ability modifier)"]})
		var loh := CombatFeatures.lay_on_hands(state, c)
		if not loh.is_empty():
			out.append({"key": "pc_lay_on_hands", "name": "Lay on Hands", "list": "features", "feature": "lay_on_hands",
				"summary": "heal from the pool: %d of %d HP left" % [int(loh["left"]), int(loh["max"])]})
		var sw := CombatFeatures.uses_left(state, c, "second_wind")
		if not sw.is_empty():
			out.append({"key": "pc_second_wind", "name": "Second Wind", "list": "features", "feature": "second_wind", "uses_left": int(sw["left"]),
				"summary": "bonus action: regain %s HP (%d of %d left)" % [CombatFeatures.second_wind_formula(state, c), int(sw["left"]), int(sw["max"])]})
		var surge := CombatFeatures.uses_left(state, c, "action_surge")
		if not surge.is_empty():
			out.append({"key": "pc_action_surge", "name": "Action Surge", "list": "features", "feature": "action_surge", "uses_left": int(surge["left"]),
				"summary": "one more action this turn (%d of %d left)" % [int(surge["left"]), int(surge["max"])]})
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


## A Breakdown's parts as plain rows [{label, value}] (an action row's "bonus_parts").
static func _parts_of(b: Variant) -> Array:
	var out: Array = []
	if b is Breakdown:
		for p: Dictionary in (b as Breakdown).parts:
			out.append({"label": String(p.get("label", "")), "value": int(p.get("value", 0))})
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
	# A hero's bonus by its parts ("+ 3 Str + 2 proficiency"), so the log's breakdown reads like the sheet.
	var bparts: Array = action.get("bonus_parts", []) if action.get("bonus_parts") is Array else []
	var bsum := 0
	for p: Variant in bparts:
		bsum += int((p as Dictionary).get("value", 0))
	if not bparts.is_empty() and bsum == int(atk.get("bonus", 0)):
		for p: Variant in bparts:
			if int((p as Dictionary).get("value", 0)) != 0:
				req.add_modifier(String((p as Dictionary).get("label", "")), int((p as Dictionary)["value"]))
	else:
		req.add_modifier("to hit", int(atk.get("bonus", 0)), String(action.get("bonus_text", "Attack bonus")))
	req.crit_range = clampi(int(action.get("crit_on", 20)), 2, 20)
	req.dc = ac
	var stat := "attack.melee" if melee else "attack.ranged"
	var mine := Conditions.roll(CombatState.effects(state, a, ad), stat)
	for s: String in mine["advantage"]:
		req.add_advantage(s)
	for s: String in mine["disadvantage"]:
		req.add_disadvantage(s)
	if bool(a.get("hidden", false)) and not bool(t.get("hidden", false)):
		req.add_advantage("Unseen attacker")  # hidden from the heroes until it strikes
	# Reasons the caller knows and combat doesn't work out itself (the AI's Pack Tactics, long range, a homebrew rule).
	for s: Variant in opts.get("advantage", []):
		req.add_advantage(String(s))
	for s: Variant in opts.get("disadvantage", []):
		req.add_disadvantage(String(s))
	# Pack Tactics on every turn, the DM's too (the AI says it in opts; the "auto_traits" switch turns this off).
	if bool(CombatState.setting(state, "auto_traits")) and not JSON.stringify(opts.get("advantage", [])).contains("Pack Tactics"):
		var pack := CombatFeatures.pack_ally(state, a, t)
		if not pack.is_empty():
			req.add_advantage("Pack Tactics (%s is next to the target)" % pack)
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
		"spend": String(opts.get("spend", action.get("spend", "attack" if String(action.get("list", "actions")) in ["actions", "weapons"] else ""))),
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
		# The hit's rider (a ghoul's paralysis, a wolf's trip): the target's save, rolled now (D2-SYS-04).
		var rider := CombatRiders.for_attack(a, String(action.get("key", "")))
		# The DM's choice: roll riders' saves with the attack, or "prompt me" (a Roll button, or results by hand).
		var how := String(opts.get("rider", "prompt" if bool(CombatState.setting(state, "prompt_riders")) else ""))
		if how in ["skip", "force"]:
			payload["rider"] = how
		if not rider.is_empty() and how != "skip" and how != "prompt" and (how == "force" or CombatRiders.exempt_reason(state, t, rider).is_empty()):
			var sr := _save_roll(state, t, String(rider["ability"]), int(rider["dc"]), "%s save against %s" % [String(CombatRules.ABILITY_NAMES.get(String(rider["ability"]), "")).left(3), rider["name"]])
			if not sr.ok:
				return sr
			var srr: RollResult = sr.value
			payload["rider_roll"] = srr.to_dict()
			rolls.append(srr)
			var failed := srr.total < int(rider["dc"])
			dmg_bits.append("%s save %d: %s" % [String(CombatRules.ABILITY_NAMES.get(String(rider["ability"]), "")).left(3), srr.total,
				("resisted" if not failed else ("drained" if bool(rider.get("drain", false)) else String(rider.get("condition", ""))))])
	var preview := "%s → %s: %s%s" % [name, t.get("name", ""), String(judged["why"]), (", " + " + ".join(dmg_bits)) if not dmg_bits.is_empty() else ""]
	if not res.advantage_note.is_empty():
		preview += " · " + res.advantage_note
	if not String(cover["why"]).is_empty():
		preview += " · " + String(cover["why"])
	return Result.success({"payload": payload, "hit": bool(judged["hit"]), "crit": bool(judged["crit"]), "preview": preview, "rolls": rolls,
		"advantage": res.advantage, "melee": melee, "kind": kind})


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

func _save_roll(state: Dictionary, c: Dictionary, ability: String, dc: int, label: String, vs_magic: bool = false) -> Result:
	var b := CombatState.save_bonus(state, c, ability)
	var req := RollRequest.new(&"save", "%s: %s" % [c.get("name", ""), label], "1d20")
	for p: Dictionary in b.parts:
		req.add_modifier(String(p["label"]), int(p["value"]))
	req.dc = dc
	var mode := Conditions.roll(CombatState.effects(state, c), "save." + ability)
	for s: String in mode["advantage"]:
		req.add_advantage(s)
	if vs_magic:
		var why := CombatFeatures.magic_save_advantage(state, c, ability)
		if not why.is_empty():
			req.add_advantage(why)
	for bonus: Dictionary in Effects.dice_bonuses(CombatState.effects(state, c), PackedStringArray(["save", "save." + ability]), {}):
		req.add_dice_modifier(String(bonus["source"]), String(bonus["formula"]))  # Bless: +1d4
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
		var r := _save_roll(state, c, ab, dc, "%s save" % String(CombatRules.ABILITY_NAMES.get(ab, ab)).left(3), bool(spec.get("magical", spec.has("spell"))))
		if not r.ok:
			return r
		saves[str(idv)] = (r.value as RollResult).to_dict()
		lines.append("%s %d" % [c.get("name", ""), (r.value as RollResult).total])
	var payload := {"targets": targets.duplicate(), "saves": saves, "ability": ab, "dc": dc, "on_success": String(spec.get("on_success", "half")),
		"label": String(spec.get("label", "Saving throw")), "damage": [], "conditions": spec.get("conditions", []), "hidden": bool(spec.get("hidden", false)),
		"legendary_resist": spec.get("legendary_resist", []), "magical": bool(spec.get("magical", spec.has("spell")))}
	if spec.has("spell"):
		payload["spell"] = String(spec["spell"])
	var src := String(spec.get("source", ""))
	if not src.is_empty():
		payload["source"] = src
		var sc := CombatState.combatant(state, src)
		payload["action_id"] = String(spec.get("action_id", spec.get("key", "")))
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


# ------------------------------------------------------------------------------------------------ class features

## What a hero may add to a hit (D2-SYS-12): [{"feature", "label", "level"?, "why"}]. `plan`: plan_attack's value
## (or {"crit", "advantage", "melee", "kind"}); `action`: the attack used.
func extras_after_hit(attacker_id: String, target_id: String, plan: Dictionary, action: Dictionary) -> Array[Dictionary]:
	var state := _state()
	var a := CombatState.combatant(state, attacker_id)
	var t := CombatState.combatant(state, target_id)
	var out: Array[Dictionary] = []
	if a.is_empty() or t.is_empty() or not bool(plan.get("hit", true)):
		return out
	var props: Array = action.get("properties", [])
	var ranged := not bool(plan.get("melee", true))
	var sneak := CombatFeatures.sneak_eligible(state, a, t, {"advantage": int(plan.get("advantage", 0)) > 0, "disadvantage": int(plan.get("advantage", 0)) < 0,
		"finesse_or_ranged": ranged or props.has("finesse") or props.is_empty()})
	if bool(sneak["ok"]):
		out.append({"feature": "sneak_attack", "label": "Sneak Attack +%s" % CombatFeatures.sneak_dice(state, a), "why": String(sneak["why"])})
	if CombatFeatures.class_level(state, a, "paladin") >= 2 and bool(plan.get("melee", true)) and String(plan.get("kind", "melee_weapon")).ends_with("weapon"):
		var undead := CombatFeatures.is_undead_or_fiend(state, t)
		var seen := {}
		for lvl: int in CombatFeatures.free_slot_levels(state, a):
			if seen.has(lvl):
				continue
			seen[lvl] = true
			out.append({"feature": "divine_smite", "level": lvl, "label": "Divine Smite (%s slot): %s radiant%s" % [CombatModule._ordinal(lvl), CombatFeatures.smite_formula(lvl, undead),
				" (incl. +1d8 vs undead)" if undead else ""], "why": ""})
	# A monster's Charge (a boar's tusk) or Pounce (a panther's claw): only after 20 feet straight at the target,
	# which the DM judges, so it's offered, never applied by itself.
	if CombatState.home(state, a) != CombatState.HOME_CHARACTER:
		var ch := CombatFeatures.charge_for(a, String(action.get("name", "")))
		if not ch.is_empty():
			var bits: Array[String] = []
			if not String(ch["damage"]).is_empty():
				bits.append("+" + String(ch["damage"]))
			if int(ch["dc"]) > 0:
				bits.append("DC %d %s save or prone" % [int(ch["dc"]), String(ch["ability"]).capitalize()])
			out.append({"feature": String(ch["kind"]), "attack": String(ch["attack"]), "label": "%s: %s" % [String(ch["kind"]).capitalize(), ", ".join(PackedStringArray(bits))],
				"why": "Only if it moved at least 20 feet straight toward the target this turn."})
	return out


## Uses a class feature on a target: Sneak Attack or Divine Smite (rolls the extra damage, doubled dice on a
## critical hit: opts {"crit", "type", "level"}), or Lay on Hands (opts {"amount"}; default: what the target
## is missing, up to the pool).
func feature(kind: String, actor_id: String, target_id: String, opts: Dictionary = {}) -> Result:
	var state := _state()
	var a := CombatState.combatant(state, actor_id)
	var t := CombatState.combatant(state, target_id)
	if a.is_empty() or t.is_empty():
		return Result.fail(&"no_combatant", "Pick who uses it and on whom.")
	var payload := {"actor": actor_id, "target": target_id, "kind": kind}
	match kind:
		"lay_on_hands":
			var pool := CombatFeatures.lay_on_hands(state, a)
			var h := CombatState.hp(state, t)
			var want := int(opts.get("amount", maxi(1, int(h.get("max", 0)) - int(h.get("cur", 0)))))
			payload["amount"] = clampi(want, 1, maxi(1, int(pool.get("left", 0))))
			return _send(CombatModule.FEATURE, payload)
		"second_wind":
			var f := CombatFeatures.second_wind_formula(state, a)
			if f.is_empty():
				return Result.fail(&"no_feature", "%s has no Second Wind (that's a fighter's)." % a.get("name", ""))
			var req := RollRequest.new(&"custom", "%s: Second Wind" % a.get("name", ""), f)
			var r := dice.roll(req, false)
			if not r.ok:
				return r
			payload["target"] = actor_id
			payload["roll"] = (r.value as RollResult).to_dict()
			return _send(CombatModule.FEATURE, payload)
		"action_surge":
			payload["target"] = actor_id
			return _send(CombatModule.FEATURE, payload)
		"sneak_attack", "divine_smite":
			var formula := CombatFeatures.sneak_dice(state, a)
			var dtype := String(opts.get("type", "piercing"))
			if kind == "divine_smite":
				var lvl := int(opts.get("level", 1))
				formula = CombatFeatures.smite_formula(lvl, CombatFeatures.is_undead_or_fiend(state, t))
				dtype = "radiant"
				payload["slot_level"] = lvl
			if formula.is_empty():
				return Result.fail(&"no_feature", "%s doesn't have that feature." % a.get("name", ""))
			var label := "Sneak Attack" if kind == "sneak_attack" else "Divine Smite"
			var dr := _roll_damage([{"formula": formula, "type": dtype}], label, bool(opts.get("crit", false)), false)
			if not dr.ok:
				return dr
			var dicts: Array = (dr.value as Dictionary)["dicts"]
			payload["roll"] = dicts[0]
			payload["type"] = dtype
			return _send(CombatModule.FEATURE, payload)
		"charge", "pounce":
			# opts {"attack": the attack's name, "crit"}: the extra damage (Charge) and the target's save or prone.
			var ch := CombatFeatures.charge_for(a, String(opts.get("attack", "")))
			if ch.is_empty() or String(ch["kind"]) != kind:
				return Result.fail(&"no_feature", "%s has no %s with that attack." % [a.get("name", ""), kind.capitalize()])
			payload["attack"] = String(ch["attack"])
			var hide := CombatState.home(state, a) != CombatState.HOME_CHARACTER and bool(CombatState.setting(state, "hide_monster_rolls"))
			if not String(ch["damage"]).is_empty():
				var dmg := String(ch["damage"])
				var dr := _roll_damage([{"formula": dmg.get_slice(" ", 0), "type": dmg.get_slice(" ", 1)}], kind.capitalize(), bool(opts.get("crit", false)), hide)
				if not dr.ok:
					return dr
				payload["roll"] = ((dr.value as Dictionary)["dicts"] as Array)[0]
				payload["type"] = dmg.get_slice(" ", 1)
			if int(ch["dc"]) > 0:
				var sr := _save_roll(state, t, String(ch["ability"]), int(ch["dc"]), "Save against %s" % kind.capitalize())
				if not sr.ok:
					return sr
				payload["save"] = (sr.value as RollResult).to_dict()
			return _send(CombatModule.FEATURE, payload)
	return Result.fail(&"unknown", "Lantern doesn't know that feature.")


## A fall (D2-SYS-81): 1d6 bludgeoning per 10 feet fallen (at most 20d6), and the creature lands prone.
## Rolled with the table's dice, sent as one step (one Undo).
func fall(target_id: String, feet: int) -> Result:
	var state := _state()
	var t := CombatState.combatant(state, target_id)
	if t.is_empty():
		return Result.fail(&"no_combatant", "Pick who falls.")
	var dice_n := clampi(floori(feet / 10.0), 0, 20)
	if dice_n <= 0:
		return Result.fail(&"too_short", "A fall of less than 10 feet does no damage.")
	var hidden := String(t.get("kind", "")) != "pc" and bool(CombatState.setting(state, "hide_monster_rolls"))
	var req := RollRequest.new(&"damage", "Falling %d ft" % feet, "%dd6" % dice_n)
	req.damage_type = "bludgeoning"
	var r := dice.roll(req, hidden)
	if not r.ok:
		return r
	var res: RollResult = r.value
	return _send(CombatModule.DAMAGE, {"targets": [target_id], "amount": maxi(1, res.total), "type": "bludgeoning",
		"label": "a %d-foot fall" % feet, "prone": true, "roll_text": res.breakdown})


# ------------------------------------------------------------------------------------------------ spells

## Casts a spell (D2-SYS-13): rolls what it needs and sends combat.cast, the slot, the action, concentration
## and the effect as one step. `level`: the slot (0 or the spell's level for a cantrip). `targets`: combatant
## ids (Scorching Ray's rays and Magic Missile's darts go round them in turn unless opts "split" {id: n}).
## opts: "spend" (another casting cost), "dc" and "attack" (a monster's numbers). Value: {"payload", "preview"}.
func cast(caster_id: String, spell_id: String, level: int, targets: Array, opts: Dictionary = {}) -> Result:
	var state := _state()
	var c := CombatState.combatant(state, caster_id)
	if c.is_empty():
		return Result.fail(&"no_combatant", "Pick who casts.")
	var e := RulesAdapter.entry("spell", spell_id)
	if e.is_empty():
		return Result.fail(&"unknown", "There's no spell \"%s\" in the loaded content." % spell_id)
	var kind := CombatSpells.kind_of(e)
	var base := int(e.get("level", 0))
	var lvl := maxi(level, base)
	var nums := CombatSpells.numbers(state, c)
	if opts.has("dc"):
		nums["dc"] = int(opts["dc"])
	if opts.has("attack"):
		nums["attack"] = int(opts["attack"])
		nums["attack_parts"] = []
	var mod := int(nums.get("mod", 0))
	var char_level := int(CombatState.derived(state, c).get("level", 1)) if CombatState.home(state, c) == CombatState.HOME_CHARACTER else int(opts.get("caster_level", nums.get("caster_level", 1)))
	var who: Array = targets.duplicate()
	if who.is_empty() and kind in ["buff", "heal", "utility"]:
		who = [caster_id]
	if who.is_empty() and kind in ["attack", "save", "darts", "sleep"]:
		return Result.fail(&"no_targets", "Tick who %s targets in the order first." % e.get("name", spell_id))
	var limit := CombatSpells.max_targets(e, lvl)
	if who.size() > limit:
		return Result.fail(&"too_many", "%s takes at most %d creature%s at this level." % [e.get("name", spell_id), limit, "" if limit == 1 else "s"])
	var payload := {"caster": caster_id, "spell": spell_id, "level": lvl if base > 0 else 0, "targets": who,
		"spend": String(opts.get("spend", CombatSpells.casting_of(e)))}
	var lines: Array[String] = []
	var dmg := CombatSpells.damage(e, lvl, char_level, mod)
	var name := String(e.get("name", spell_id))
	match kind:
		"attack":
			var count := int(dmg[0].get("instances", 1)) if not dmg.is_empty() else 1
			var parts: Array = []
			for d: Dictionary in dmg:
				parts.append({"formula": String(d["formula"]), "type": String(d["type"])})
			var aims := _aim(who, count, opts.get("split", {}))
			var attacks: Array = []
			for tid: String in aims:
				var action := {"name": name, "key": spell_id, "attack": {"kind": String(e.get("attack", "ranged_spell")), "bonus": int(nums.get("attack", 0))},
					"bonus_parts": nums.get("attack_parts", []), "damage": parts, "magical": true, "list": ""}
				var plan := plan_attack(caster_id, tid, action, {"spend": ""})
				if not plan.ok:
					return plan
				attacks.append((plan.value as Dictionary)["payload"])
				lines.append(String((plan.value as Dictionary)["preview"]))
			payload["attacks"] = attacks
		"save":
			var s: Dictionary = e.get("save", {})
			var parts: Array = []
			for d: Dictionary in dmg:
				parts.append({"formula": String(d["formula"]), "type": String(d["type"])})
			var plan := plan_save(who, {"label": name, "ability": String(s.get("ability", "dex")), "dc": int(nums.get("dc", 10)),
				"on_success": String(s.get("on_success", "half")), "damage": parts, "spell": spell_id, "source": caster_id, "spend": "", "action_id": spell_id,
				"conditions": CombatSpells.conditions_for(e, int(nums.get("dc", 10)))})
			if not plan.ok:
				return plan
			payload["save"] = (plan.value as Dictionary)["payload"]
			lines.append(String((plan.value as Dictionary)["preview"]))
		"darts":
			var count := int(dmg[0].get("instances", 3)) if not dmg.is_empty() else 3
			var formula := String(dmg[0]["formula"]) if not dmg.is_empty() else "1d4+1"
			var darts := {}
			for tid: String in _aim(who, count, opts.get("split", {})):
				var req := RollRequest.new(&"damage", "%s dart" % name, formula)
				req.damage_type = "force"
				var r := dice.roll(req, false)
				if not r.ok:
					return r
				if not darts.has(tid):
					darts[tid] = []
				(darts[tid] as Array).append((r.value as RollResult).to_dict())
			payload["darts"] = darts
			lines.append("%s: %d darts" % [name, count])
		"heal":
			var f := CombatSpells.healing(e, lvl, mod)
			var heals := {}
			for t: Variant in who:
				var r := dice.roll(RollRequest.new(&"custom", "%s healing" % name, f), false)
				if not r.ok:
					return r
				heals[String(t)] = (r.value as RollResult).to_dict()
				lines.append("%s: %d HP" % [CombatState.name_of(state, String(t)), (r.value as RollResult).total])
			payload["heal"] = heals
		"sleep":
			var r := dice.roll(RollRequest.new(&"custom", "Sleep: hit points", CombatSpells.sleep_pool(lvl)), false)
			if not r.ok:
				return r
			payload["sleep"] = (r.value as RollResult).to_dict()
			lines.append("Sleep: %d HP" % (r.value as RollResult).total)
	var sent := _send(CombatModule.CAST, payload)
	if not sent.ok:
		return sent
	return Result.success({"payload": payload, "preview": "%s casts %s. %s" % [c.get("name", ""), name, " · ".join(lines)]})


## Who each of `count` rays or darts goes to: `split` {id: n} when given, else round the targets in turn.
static func _aim(targets: Array, count: int, split: Variant) -> Array[String]:
	var out: Array[String] = []
	if split is Dictionary and not (split as Dictionary).is_empty():
		for k: Variant in split:
			for i in int((split as Dictionary)[k]):
				if out.size() < count:
					out.append(String(k))
		return out
	for i in count:
		out.append(String(targets[i % targets.size()]))
	return out


## A standard action (D2-SYS-52/53): "dodge", "disengage", "dash", "hide" (rolls Stealth), "help" (opts
## {"target": the ally}). opts {"spend": "bonus_action"} for Cunning Action or Nimble Escape.
func standard(combatant_id: String, action: String, opts: Dictionary = {}) -> Result:
	var state := _state()
	var c := CombatState.combatant(state, combatant_id)
	if c.is_empty():
		return Result.fail(&"no_combatant", "Pick who acts.")
	var payload := {"id": combatant_id, "action": action, "spend": String(opts.get("spend", "action"))}
	if opts.has("target"):
		payload["target"] = String(opts["target"])
	if action == "hide":
		var mode := {}  # the DM's Roll pick counts for the Stealth check too (D2-SYS-81)
		for k: String in ["advantage", "disadvantage"]:
			if opts.has(k):
				mode[k] = opts[k]
		var r := _check_roll(state, c, CombatState.skill_bonus(state, c, "stealth"), "%s: Stealth" % c.get("name", ""), "stealth", mode)
		if not r.ok:
			return r
		payload["roll"] = (r.value as RollResult).to_dict()
	return _send(CombatModule.STANDARD, payload)


## Whether this combatant can Disengage, Dash or Hide as a bonus action (Cunning Action, rogue 2+; a stat
## block's Nimble Escape, like a goblin's).
static func bonus_escape(state: Dictionary, c: Dictionary) -> bool:
	if CombatFeatures.class_level(state, c, "rogue") >= 2:
		return true
	var st: Dictionary = c.get("stat", {}) if c.get("stat") is Dictionary else {}
	for tr: Variant in st.get("traits", []):
		if tr is Dictionary and String((tr as Dictionary).get("name", "")).to_lower() in ["nimble escape", "cunning action"]:
			return true
	return false


## An on-hit rider's save from its prompt ("rider"): rolls the target's save and resolves it.
func rider(prompt_id: String) -> Result:
	var state := _state()
	var p: Dictionary = CombatState.prompts(state).get(prompt_id, {})
	if p.is_empty():
		return Result.fail(&"gone", "That save was already made.")
	var c := CombatState.combatant(state, String(p.get("target", "")))
	var a := CombatState.combatant(state, String(p.get("attacker", "")))
	var rd := CombatRiders.for_attack(a, String(p.get("key", "")))
	if c.is_empty() or rd.is_empty():
		return _send(CombatModule.RIDER, {"prompt": prompt_id, "skip": true})
	var r := _save_roll(state, c, String(rd["ability"]), int(rd["dc"]), "Save against %s" % rd["name"])
	if not r.ok:
		return r
	return _send(CombatModule.RIDER, {"prompt": prompt_id, "roll": (r.value as RollResult).to_dict()})


## Grapple or shove (kind: grapple, shove_prone, shove_away): the attacker's Athletics against the target's
## better of Athletics and Acrobatics, both rolled through the dice host. `opts`: the DM's call on the
## attacker's check ({"advantage": [why]} or {"disadvantage": [why]}, as for attacks).
func contest(attacker_id: String, target_id: String, kind: String, opts: Dictionary = {}) -> Result:
	var state := _state()
	var a := CombatState.combatant(state, attacker_id)
	var t := CombatState.combatant(state, target_id)
	if a.is_empty() or t.is_empty():
		return Result.fail(&"no_combatant", "Pick who grapples or shoves, and whom.")
	var ath := CombatState.skill_bonus(state, t, "athletics")
	var acr := CombatState.skill_bonus(state, t, "acrobatics")
	var skill := "acrobatics" if acr.total() > ath.total() else "athletics"
	var mine_skill := "athletics"
	var theirs := acr if skill == "acrobatics" else ath
	if kind == "intimidate":
		mine_skill = "intimidation"
		skill = "insight"
		theirs = CombatState.skill_bonus(state, t, "insight")
	var mine := CombatState.skill_bonus(state, a, mine_skill)
	var ra := _check_roll(state, a, mine, "%s: %s" % [a.get("name", ""), mine_skill.capitalize()], mine_skill, opts)
	if not ra.ok:
		return ra
	var rd := _check_roll(state, t, theirs, "%s: %s" % [t.get("name", ""), skill.capitalize()], skill)
	if not rd.ok:
		return rd
	return _send(CombatModule.CONTEST, {"attacker": attacker_id, "target": target_id, "kind": kind, "roll": (ra.value as RollResult).to_dict(),
		"defend_roll": (rd.value as RollResult).to_dict(), "defend_skill": skill})


## Escaping a grapple (D2-SYS-58), the grappled creature's action: its better of Athletics and Acrobatics
## against the grappler's Athletics, or against the escape DC a monster's grab gave (the fight keeps who holds
## whom in "grappled_by"). `grappler_id` names the grappler when the fight doesn't know it; `opts`: the DM's call
## on the escape check, as for contest().
func escape(escaper_id: String, grappler_id: String = "", opts: Dictionary = {}) -> Result:
	var state := _state()
	var e := CombatState.combatant(state, escaper_id)
	if e.is_empty():
		return Result.fail(&"no_combatant", "Pick who escapes.")
	if not CombatState.has_condition(state, e, "grappled"):
		return Result.fail(&"not_grappled", "%s isn't grappled." % e.get("name", ""))
	var by: Dictionary = e["grappled_by"] if e.get("grappled_by") is Dictionary else {}
	var gid := grappler_id if not grappler_id.is_empty() else String(by.get("id", ""))
	var dc := int(by.get("dc", 0)) if gid == String(by.get("id", "")) else 0
	var g := CombatState.combatant(state, gid)
	if dc <= 0 and g.is_empty():
		return Result.fail(&"no_grappler", "Who holds %s? Tick the grappler, then Escape again." % e.get("name", ""))
	var ath := CombatState.skill_bonus(state, e, "athletics")
	var acr := CombatState.skill_bonus(state, e, "acrobatics")
	var skill := "acrobatics" if acr.total() > ath.total() else "athletics"
	var re := _check_roll(state, e, acr if skill == "acrobatics" else ath, "%s: %s (escape)" % [e.get("name", ""), skill.capitalize()], skill, opts)
	if not re.ok:
		return re
	var p := {"attacker": escaper_id, "target": gid, "kind": "escape", "skill": skill, "roll": (re.value as RollResult).to_dict()}
	if dc > 0:
		p["dc"] = dc
	else:
		var rg := _check_roll(state, g, CombatState.skill_bonus(state, g, "athletics"), "%s: Athletics (holding on)" % g.get("name", ""), "athletics")
		if not rg.ok:
			return rg
		p["defend_roll"] = (rg.value as RollResult).to_dict()
	return _send(CombatModule.CONTEST, p)


## A runner's turn in a chase (D2-SYS-61): its speed, or twice that with a Dash; past its free Dashes the
## DC 10 Constitution check is rolled here (a failure costs a level of exhaustion).
func chase_move(id: String, dash: bool) -> Result:
	var state := _state()
	var c := CombatState.combatant(state, id)
	if c.is_empty():
		return Result.fail(&"no_combatant", "Who runs?")
	var p := {"op": "move", "id": id, "dash": dash}
	if dash and CombatChase.dash_needs_check(state, c):
		var b := Breakdown.new()
		b.add("Constitution", CombatState.ability_mod(state, c, "con"))
		var r := _check_roll(state, c, b, "%s: Constitution (Dash)" % c.get("name", ""))
		if not r.ok:
			return r
		p["roll"] = (r.value as RollResult).to_dict()
	return _send(CombatModule.CHASE, p)


## The end of a runner's turn in a chase: a d20, and on 1-4 a complication (a d8 picks which).
func chase_complication(id: String) -> Result:
	var r := dice.roll(RollRequest.new(&"custom", "Complication", "1d20"), true)
	if not r.ok:
		return r
	var k := dice.roll(RollRequest.new(&"custom", "Which complication", "1d8"), true)
	if not k.ok:
		return k
	return _send(CombatModule.CHASE, {"op": "complication", "id": id, "roll": (r.value as RollResult).to_dict(), "pick": (k.value as RollResult).to_dict()})


## Redirect Attack (a goblin boss, D2-SYS-80), before an attack on `target_id` is rolled: it swaps places with
## `ally_id` (an ally of its kind within 5 feet, CombatFeatures.redirect_allies) as its reaction, and the ally
## becomes the target. Plan the attack against the ally afterwards.
func redirect(target_id: String, ally_id: String) -> Result:
	return _send(CombatModule.FEATURE, {"actor": target_id, "target": ally_id, "kind": "redirect"})


const SKILL_ABILITY := {"athletics": "str", "acrobatics": "dex", "stealth": "dex", "perception": "wis", "intimidation": "cha", "insight": "wis"}


## A check through the dice host; a hero's sheet adds its advantage or disadvantage on that skill (Rage on
## Athletics, exhaustion, armour on Stealth) from the derived rolls["skill.<id>"]. `mode`: reasons the caller
## adds ({"advantage": [why], "disadvantage": [why]}: the DM's call).
func _check_roll(state: Dictionary, c: Dictionary, b: Breakdown, label: String, skill: String = "", mode: Dictionary = {}) -> Result:
	var req := RollRequest.new(&"check", label, "1d20")
	for p: Dictionary in b.parts:
		req.add_modifier(String(p["label"]), int(p["value"]))
	if not skill.is_empty() and CombatState.home(state, c) == CombatState.HOME_CHARACTER:
		var rolls: Variant = CombatState.derived(state, c).get("rolls")
		if rolls is Dictionary:
			RulesAdapter.apply_roll_mode(req, (rolls as Dictionary).get("skill." + skill))
	elif SKILL_ABILITY.has(skill):
		# A monster's conditions on its ability checks (poisoned, frightened: disadvantage; the sheet does this for heroes).
		var own := Conditions.roll(CombatState.effects(state, c), "check." + String(SKILL_ABILITY[skill]))
		RulesAdapter.apply_roll_mode(req, own)
	if not mode.is_empty():
		RulesAdapter.apply_roll_mode(req, mode)
	var hidden := String(c.get("kind", "")) != "pc" and bool(CombatState.setting(state, "hide_monster_rolls"))
	return dice.roll(req, hidden)


func recharge(combatant_id: String, key: String) -> Result:
	var r := dice.roll(RollRequest.new(&"custom", "Recharge", "1d6"), true)
	if not r.ok:
		return r
	return _send(CombatModule.RECHARGE, {"id": combatant_id, "key": key, "roll": (r.value as RollResult).to_dict()})


# ------------------------------------------------------------------------------------------------ surprise

## Who is surprised (D2-SYS-07): every hider rolls Stealth (through the dice tray, hidden for monsters while
## their rolls are hidden); each observer whose passive Perception is below the lowest Stealth doesn't notice
## any of them and is surprised. `hiders`: combatant specs ({"monster"} or {"character"}); `observers`:
## character ids. Value: {"surprised": [character ids], "lowest": int, "text": String}.
func surprise_check(hiders: Array, observers: Array) -> Result:
	var state := _state()
	var lowest := 1 << 30
	var bits: Array[String] = []
	for h: Variant in hiders:
		var spec: Dictionary = h
		var c := {"stat": MonsterStats.entry(String(spec.get("monster", "")))} if not String(spec.get("monster", "")).is_empty() else {}
		if not String(spec.get("character", "")).is_empty():
			c = {"character": String(spec["character"])}
		var b := CombatState.skill_bonus(state, c, "stealth")
		var req := RollRequest.new(&"check", "%s: Stealth" % String(spec.get("name", "Hider")), "1d20")
		for part: Dictionary in b.parts:
			req.add_modifier(String(part["label"]), int(part["value"]))
		var r := dice.roll(req, c.has("stat") and bool(CombatState.setting(state, "hide_monster_rolls")))
		if not r.ok:
			return r
		var total := (r.value as RollResult).total
		lowest = mini(lowest, total)
		bits.append("%s %d" % [spec.get("name", "Hider"), total])
	var out: Array = []
	var seen: Array[String] = []
	for chr: Variant in observers:
		var pp := passive_perception(state, String(chr))
		var who := CharacterOps.name_of(CharacterModule.record(state, String(chr)))
		seen.append("%s %d" % [who, pp])
		if pp < lowest and not hiders.is_empty():
			out.append(String(chr))
	var text := "Stealth: %s. Passive Perception: %s." % [", ".join(bits), ", ".join(seen)]
	return Result.success({"surprised": out, "lowest": lowest if not hiders.is_empty() else 0, "text": text})


## Sneaking past sentries (D3-SYS-03): every hero in `hiders` (character ids) rolls Stealth once (the sheet's
## disadvantage from armour counts); each sentry (a token on `map_id`) compares them with its passive Perception,
## where each hero stands: dim light or light cover (lightly obscured) takes 5 off, darkness or heavy cover
## (heavily obscured) means it can't see them at all; darkvision lifts darkness to dim and dim to bright within
## its range. A sentry is fooled when at least half the heroes beat it (a group check). Value:
## {"unaware": [sentry token ids], "rows": [{"token", "name", "passive", "beaten", "fooled", "notes"}], "text"}.
func sentry_check(hiders: Array, map_id: String, sentries: Array) -> Result:
	var state := _state()
	var map := TableData.map_of(state, map_id)
	if hiders.is_empty() or sentries.is_empty():
		return Result.fail(&"nobody", "Tick the heroes who sneak and the sentries they sneak past.")
	var lights := VisionQuery.light_sources(map)
	var rolls: Array[Dictionary] = []  # {name, total, at (Vector2 or null), tok}
	var bits: Array[String] = []
	for hv: Variant in hiders:
		var cid := String(hv)
		var c := {"character": cid}
		var nm := CharacterOps.name_of(CharacterModule.record(state, cid))
		var r := _check_roll(state, c, CombatState.skill_bonus(state, c, "stealth"), "%s: Stealth" % nm, "stealth")
		if not r.ok:
			return r
		var total := (r.value as RollResult).total
		var tok := _hero_token(state, map, cid)
		rolls.append({"name": nm, "total": total, "tok": tok})
		bits.append("%s %d" % [nm, total])
	var rows: Array[Dictionary] = []
	var unaware: Array[String] = []
	var lines: Array[String] = []
	for sv: Variant in sentries:
		var stok := TableData.token(state, map_id, String(sv))
		if stok.is_empty():
			continue
		var stat := _sentry_stat(state, map_id, stok)
		var senses: Dictionary = stat.get("senses", {}) if stat.get("senses") is Dictionary else {}
		var passive := int(senses.get("passive_perception", 10))
		var dv := maxf(float(VisionQuery.senses(map, stok)["darkvision"]), VisionQuery.cells(map, float(senses.get("darkvision", 0))))
		var spos := _cell(stok)
		var beaten := 0
		var notes: Array[String] = []
		for hr: Dictionary in rolls:
			var htok: Dictionary = hr["tok"]
			var hpos := _cell(htok) if not htok.is_empty() else spos
			var level := VisionQuery.illumination(map, hpos, lights)
			if dv > 0.0 and spos.distance_to(hpos) <= dv:
				level = mini(level + 1, VisionQuery.LEVEL_BRIGHT)
			var obscure := 2 - level  # bright 0, dim 1 (lightly), dark 2 (heavily)
			if not htok.is_empty():
				obscure = maxi(obscure, int(VisionQuery.obscured(map, htok).get("level", 0)))
			var need := passive - (5 if obscure == 1 else 0)
			if obscure >= 2 or int(hr["total"]) > need:
				beaten += 1
			if obscure >= 2:
				notes.append("%s unseen (dark or heavy cover)" % hr["name"])
			elif obscure == 1:
				notes.append("%s lightly obscured (-5)" % hr["name"])
		var fooled := beaten * 2 >= rolls.size()
		var nm := String(stok.get("name", "Sentry"))
		rows.append({"token": String(sv), "name": nm, "passive": passive, "beaten": beaten, "fooled": fooled, "notes": notes})
		if fooled:
			unaware.append(String(sv))
		lines.append("%s (passive %d%s): %s" % [nm, passive, ("; " + ", ".join(notes)) if not notes.is_empty() else "",
			"doesn't notice them" if fooled else "notices them"])
	var text := "Stealth: %s. %s." % [", ".join(bits), ". ".join(lines)]
	return Result.success({"unaware": unaware, "rows": rows, "text": text})


## The hero's token on this map ({} when it has none there).
static func _hero_token(state: Dictionary, map: Dictionary, character_id: String) -> Dictionary:
	var toks: Variant = map.get("tokens", {})
	if not (toks is Dictionary):
		return {}
	var ids: Array = (toks as Dictionary).keys()
	ids.sort()
	for k: Variant in ids:
		var t: Variant = (toks as Dictionary)[k]
		if t is Dictionary and character_of_token(state, t as Dictionary) == character_id:
			return t
	return {}


## A sentry token's stat block: its combatant's if it's in the fight, else the monster its name suggests.
static func _sentry_stat(state: Dictionary, map_id: String, tok: Dictionary) -> Dictionary:
	var c := CombatState.by_token(state, map_id, String(tok.get("id", "")))
	if c.get("stat") is Dictionary:
		return c["stat"]
	var mid := guess_monster(String(tok.get("name", "")))
	return MonsterStats.entry(mid) if not mid.is_empty() else {}


static func _cell(tok: Dictionary) -> Vector2:
	var at: Variant = tok.get("at", [0, 0])
	if at is Array and (at as Array).size() >= 2:
		return Vector2(float((at as Array)[0]), float((at as Array)[1]))
	return Vector2.ZERO


## A character's passive Perception (10 + Perception, with the sheet's own modifiers).
static func passive_perception(state: Dictionary, character_id: String) -> int:
	var rec := CharacterModule.record(state, character_id)
	if rec.is_empty():
		return 10
	var d := RulesAdapter.derive(rec.get("sheet", {}))
	var p: Variant = d.get("passive")
	if p is Dictionary and (p as Dictionary).get("perception") is Breakdown:
		return ((p as Dictionary)["perception"] as Breakdown).total()
	if p is Breakdown:
		return (p as Breakdown).total()
	var c := {"character": character_id}
	return 10 + CombatState.skill_bonus(state, c, "perception").total()
