class_name CombatModule
extends RefCounted
## Phase 8, The Battle, as a Lantern module (register(reg) and initial(state), like CounterModule):
## initiative, the turn engine, attacks, saves for many targets, damage and healing, conditions with
## durations, monster uses, death and dying, and the combat log that every step writes.
##
## Dice: handlers never roll. The DM's screen rolls through the dice host first (CombatRunner) and sends the
## results in the command; the handler checks them against the real state and turns them into events. Only
## the DM (or a co-DM) may send rolled results.
##
## HP and conditions are changed in their one home (CombatState): a PC's through CharacterModule's own
## commands (run inside the same transaction by CombatTx), a monster's on its token or its combatant record.
## A whole step (an attack with its damage, death saves and log line) is one transaction, so one undo, or a
## rewind to its log line, takes all of it back.
##
## COMMANDS (DM unless noted; ids are combatant ids)
##   combat.start          {combatants: [spec], name?, settings?}   spec: {name?, monster? (SRD id), character?, token?:
##                         {map, id}, owner?, hidden?, hp?, init, init_text?, tiebreak?, group?, ac?, lair?}
##                         lair: true makes the lair's row (initiative 20, losing ties)
##   combat.end            {}
##   combat.combatant.add  {combatants: [spec]}             mid-fight
##   combat.combatant.remove {id}
##   combat.combatant.update {id, patch: {name, hidden, ac, ac_hidden, hp_visible, init, knock_out, concentration}}
##   combat.order.move     {id, delta: -1 | 1}
##   combat.turn.next      {expect?, rolls?: {recharge: {id: {key: d6}}, saves: {timer: roll}, death_save: {id: roll}}}
##                         (the DM, or the owner of whoever's turn it is)
##   combat.turn.delay     {}                               the current combatant waits (DM or its owner)
##   combat.turn.undelay   {id}                             a delaying combatant steps back in after the current one
##   combat.ready          {id, trigger}                    (DM or owner)
##   combat.economy.set    {id, what, value}                action-economy pips (DM or owner)
##   combat.attack         {attacker, target, action: {name, key?, kind?, magical?}, roll, damage: [roll], multiplier?,
##                         within_5ft?, hidden?, secret?, spend?, cover?: none|half|three_quarters|total}
##                         cover comes from the map's walls unless the DM sets it
##   combat.save           {source?, label, ability, dc, on_success, targets: [id], saves: {id: roll}, damage: [roll],
##                         legendary_resist?: [id], conditions?: [{condition, duration}], hidden?, secret?, key?}
##   combat.damage         {targets, amount, type?, magical?, crit?, label?}    mass damage on a multi-select
##   combat.heal           {targets, amount}
##   combat.temp_hp        {targets, amount}
##   combat.condition.add  {target, condition, level?, source?, duration?: {kind, rounds?, who?, save?: {ability, dc}}}
##   combat.condition.remove {target, condition}
##   combat.concentration.check {prompt, roll}
##   combat.concentration.set   {target, spell}
##   combat.prompt.dismiss {prompt}
##   combat.death_save     {target, roll}
##   combat.stabilize      {target}
##   combat.legendary.use  {id, kind: "action" | "resist", n?}
##   combat.uses.set       {id, key, used}
##   combat.recharge       {id, key, roll}
##   combat.settings.set   {key, value}
##   combat.contest        {attacker, target, kind: grapple | shove_prone | shove_away, roll, defend_roll, defend_skill}
##                         Athletics against the target's Athletics or Acrobatics; replaces one attack
##
## EVENTS
##   combat.state.changed {set: [[path, before, after], ...], what}   paths under state["combat"]; "" = all of it
##   combat.log.added     {entry}
##   combat.log.removed   {id, entry}

const START := &"combat.start"
const END := &"combat.end"
const ADD := &"combat.combatant.add"
const REMOVE := &"combat.combatant.remove"
const UPDATE := &"combat.combatant.update"
const MOVE := &"combat.order.move"
const NEXT := &"combat.turn.next"
const DELAY := &"combat.turn.delay"
const UNDELAY := &"combat.turn.undelay"
const READY := &"combat.ready"
const ECONOMY := &"combat.economy.set"
const ATTACK := &"combat.attack"
const SAVE := &"combat.save"
const DAMAGE := &"combat.damage"
const HEAL := &"combat.heal"
const TEMP_HP := &"combat.temp_hp"
const CONDITION_ADD := &"combat.condition.add"
const CONDITION_REMOVE := &"combat.condition.remove"
const CONCENTRATION_CHECK := &"combat.concentration.check"
const CONCENTRATION_SET := &"combat.concentration.set"
const PROMPT_DISMISS := &"combat.prompt.dismiss"
const DEATH_SAVE := &"combat.death_save"
const STABILIZE := &"combat.stabilize"
const LEGENDARY := &"combat.legendary.use"
const USES := &"combat.uses.set"
const RECHARGE := &"combat.recharge"
const SETTINGS := &"combat.settings.set"
const CONTEST := &"combat.contest"

const CHANGED := &"combat.state.changed"
const LOGGED := &"combat.log.added"
const UNLOGGED := &"combat.log.removed"

const ROOT := CombatState.ROOT
const MAX_COMBATANTS := 60
const MAX_TARGETS := 40
const MAX_NAME := 48
const MAX_LOG := 2000
const HP_VISIBILITY: Array[String] = ["dm", "owner", "party", "all"]
const SETTING_KEYS: Array[String] = ["hide_monster_ac", "hide_monster_rolls", "hide_monster_hp"]
const ECONOMY_KEYS: Array[String] = ["action", "bonus_action", "reaction", "movement", "object_interaction", "attacks_left"]


static func register(reg: ActionRegistry) -> void:
	var w: WeakRef = weakref(reg)  # the handlers reach other modules' handlers through the registry, without a cycle
	var table: Dictionary[StringName, Callable] = {
		START: _h_start, END: _h_end, ADD: _h_add, REMOVE: _h_remove, UPDATE: _h_update, MOVE: _h_move, NEXT: _h_next,
		DELAY: _h_delay, UNDELAY: _h_undelay, READY: _h_ready, ECONOMY: _h_economy, ATTACK: _h_attack, SAVE: _h_save,
		DAMAGE: _h_damage, HEAL: _h_heal, TEMP_HP: _h_temp, CONDITION_ADD: _h_condition_add, CONDITION_REMOVE: _h_condition_remove,
		CONCENTRATION_CHECK: _h_concentration_check, CONCENTRATION_SET: _h_concentration_set, PROMPT_DISMISS: _h_prompt_dismiss,
		DEATH_SAVE: _h_death_save, STABILIZE: _h_stabilize, LEGENDARY: _h_legendary, USES: _h_uses, RECHARGE: _h_recharge,
		SETTINGS: _h_settings, CONTEST: _h_contest,
	}
	for type: StringName in table:
		reg.command(type, table[type].bind(w))
	reg.event(CHANGED, _reduce_changed, _invert_changed, _describe, _guard_changed)
	reg.event(LOGGED, _reduce_logged, _invert_logged, _describe)
	reg.event(UNLOGGED, _reduce_unlogged, _invert_unlogged, _describe)


static func initial(state: Dictionary) -> void:
	state[ROOT] = CombatState.blank()


## Is this one of the battle's events? Their payloads can hold hidden numbers (AC, HP, rolls).
static func is_combat_event(e: GameEvent) -> bool:
	return String(e.type).begins_with("combat.")


## Cover between an attacker and a target: from the walls on the map (CombatCover), unless the DM says
## otherwise ("none", "half", "three_quarters" or "total": cover from creatures, furniture, a low wall...).
static func cover_for(state: Dictionary, a: Dictionary, t: Dictionary, override: Variant = null) -> Dictionary:
	if override is String and CombatCover.LEVELS.has(String(override)):
		var lvl := String(override)
		return {"level": lvl, "bonus": int(CombatCover.LEVELS[lvl]), "blocked": -1, "why": "%s (the DM's call)" % CombatCover.sentence(String(CombatCover.LABELS[lvl]))}
	return CombatCover.between(state, a, t)


## The spoiler firewall's hook (core/net/visibility.gd finds ROOT and project()): state["combat"] as
## `viewer` may see it. Built from allow-lists (CombatView).
static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	return CombatView.project(state, viewer)


## An event as `viewer` may receive it: a public log line passes (stripped to its public fields); a hidden
## line becomes a placeholder ({}); a state change (it can carry hidden HP, AC or rolls in its before/after)
## becomes a placeholder and asks for a fresh projected snapshot (null).
static func project_event(e: Dictionary, viewer: Dictionary, state: Dictionary) -> Variant:
	if CombatView.is_dm(viewer):
		return e
	var type := StringName(str(e.get("type", "")))
	if type != LOGGED and type != UNLOGGED:
		return null
	var payload: Dictionary = e.get("payload", {}) if e.get("payload") is Dictionary else {}
	var visible := {}
	for id: Variant in CombatState.combatants(state):
		if not bool((CombatState.combatant(state, String(id))).get("hidden", false)):
			visible[String(id)] = true
	var line := CombatView.log_line_for(payload.get("entry"), visible)
	if line.is_empty():
		return {}
	var out := e.duplicate()
	var p := {"entry": line}
	if type == UNLOGGED:
		p["id"] = str(payload.get("id", ""))
	out["payload"] = p
	return out


# ------------------------------------------------------------------------------------------------ shared helpers

static func _registry(w: WeakRef) -> ActionRegistry:
	var r: Variant = w.get_ref()
	return r as ActionRegistry


static func _begin(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> CombatTx:
	var reg := _registry(w)
	return CombatTx.new(reg if reg != null else ActionRegistry.new(), state, cmd, ctx)


static func _dm(ctx: CommandContext, what: String) -> Result:
	if ctx.is_dm():
		return Result.success()
	return Result.fail(&"dm_only", "Only the DM can %s." % what)


static func _active(state: Dictionary) -> Result:
	if CombatState.is_active(state):
		return Result.success()
	return Result.fail(&"no_combat", "There's no fight going on. Start one from the encounter list first.")


## The DM, or the player who owns this combatant.
static func _dm_or_owner(state: Dictionary, ctx: CommandContext, c: Dictionary) -> Result:
	if ctx.is_dm():
		return Result.success()
	if ctx.role == CommandContext.SPECTATOR:
		return Result.fail(&"spectator", "Spectators watch the fight; they can't change it.")
	if not String(c.get("owner", "")).is_empty() and String(c.get("owner", "")) == ctx.actor:
		return Result.success()
	return Result.fail(&"not_yours", "That's %s's to change, or the DM's." % String(c.get("name", "someone else")))


static func _combatant_or_fail(state: Dictionary, id: Variant, role_word: String = "That combatant") -> Result:
	var c := CombatState.combatant(state, str(id) if id != null else "")
	if c.is_empty():
		return Result.fail(&"no_combatant", "%s isn't in the fight any more." % role_word)
	return Result.success(c)


static func _copy(v: Variant) -> Variant:
	if v is Dictionary:
		return (v as Dictionary).duplicate(true)
	if v is Array:
		return (v as Array).duplicate(true)
	return v


static func _same(a: Variant, b: Variant) -> bool:
	return JsonUtil.stringify(a) == JsonUtil.stringify(b)


## Sets one value under state["combat"] ("" = the whole of it), as an undoable event.
static func _put(tx: CombatTx, path: String, value: Variant, what: String = "") -> void:
	var root := CombatState.root(tx.sim)
	var before: Variant = root.duplicate(true) if path.is_empty() else _copy(StateStore.read(root, path, null))
	if _same(before, value):
		return
	tx.add({"type": CHANGED, "payload": {"set": [[path, before, _copy(value)]], "what": what}})


static func _cput(tx: CombatTx, id: String, field: String, value: Variant, what: String = "") -> void:
	_put(tx, "combatants/%s/%s" % [id, field], value, what)


static func _c(tx: CombatTx, id: String) -> Dictionary:
	return CombatState.combatant(tx.sim, id)


static func _name(tx: CombatTx, id: String) -> String:
	return CombatState.name_of(tx.sim, id)


## A log line. `text` is what everyone sees; `dm` (optional) the DM's fuller version with the hidden
## numbers; `secret` hides the whole line from players.
static func _log(tx: CombatTx, kind: String, text: String, dm: String = "", secret: bool = false, extra: Dictionary = {}, front: bool = true) -> void:
	var entry := {"id": tx.new_id("log_"), "kind": kind, "text": text, "round": CombatState.round_number(tx.sim), "secret": secret}
	if not dm.is_empty() and dm != text:
		entry["dm"] = dm
	entry.merge(extra, true)
	var spec := {"type": LOGGED, "payload": {"entry": entry}}
	if front:
		tx.add_front(spec)
	else:
		tx.add(spec)


## A roll from the DM's screen, checked: {"total", "natural", "crit", "fumble", "text", "note", "damage", "critical"}
## or {} when it can't be read.
static func _roll(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var r: Dictionary = raw
	if not (r.get("total") is int or r.get("total") is float):
		return {}
	var dmg := {}
	var rd: Variant = r.get("damage", {})
	if rd is Dictionary:
		for k: Variant in rd:
			var key := str(k).to_lower()
			if key.length() <= 24:
				dmg[key] = int((rd as Dictionary)[k])
	var req: Dictionary = r.get("request", {}) if r.get("request", {}) is Dictionary else {}
	return {"total": int(r["total"]), "natural": int(r.get("natural", 0)), "crit": bool(r.get("crit", false)),
		"fumble": bool(r.get("fumble", false)), "text": str(r.get("breakdown", "")).left(300),
		"note": str(r.get("advantage_note", "")).left(200), "damage": dmg, "critical": bool(req.get("critical", false))}


static func _int(payload: Dictionary, key: String, fallback: int = 0) -> int:
	var v: Variant = payload.get(key)
	if v is int:
		return v
	if v is float and is_finite(float(v)):
		return int(v)
	return fallback


static func _text(v: Variant, limit: int, fallback: String = "") -> String:
	if v == null:
		return fallback
	var s := str(v).strip_edges().left(limit)
	return s if not s.is_empty() else fallback


static func _ids(raw: Variant, limit: int = MAX_TARGETS) -> Array:
	var out: Array = []
	if raw is Array:
		for v: Variant in raw:
			var id := str(v)
			if not out.has(id) and out.size() < limit:
				out.append(id)
	return out


# ------------------------------------------------------------------------------------------------ building combatants

## A clean combatant from a spec (see the header). Value: {"record", "specs": extra event specs (token HP)}.
static func build(state: Dictionary, spec: Dictionary, id: String) -> Result:
	var rec := {"id": id, "kind": "npc", "character": "", "monster": "", "token": {}, "owner": "", "group": _text(spec.get("group"), 32),
		"hidden": bool(spec.get("hidden", false)), "init": _int(spec, "init"), "tiebreak": _int(spec, "tiebreak"),
		"init_text": _text(spec.get("init_text"), 200), "dex": 10, "ac": 10, "ac_text": "", "ac_hidden": false,
		"hp_visible": "dm", "delayed": false, "ready": "", "knock_out": false, "dead": false, "uses": {}, "legendary": {},
		"legendary_resist": {}, "concentration": "", "speed": 30, "stats": {"dealt": 0, "taken": 0, "crits": 0, "downed": 0}}
	var extra: Array = []
	var name := _text(spec.get("name"), MAX_NAME)
	# A token on the map.
	var tref: Variant = spec.get("token")
	var tok := {}
	if tref is Dictionary and not (tref as Dictionary).is_empty():
		var map_id := str((tref as Dictionary).get("map", ""))
		var tok_id := str((tref as Dictionary).get("id", ""))
		tok = TableData.token(state, map_id, tok_id)
		if tok.is_empty():
			return Result.fail(&"no_token", "That token isn't on the map any more.")
		rec["token"] = {"map": map_id, "id": tok_id}
		rec["owner"] = str(tok.get("owner", ""))
		if name.is_empty():
			name = str(tok.get("name", ""))
	# A player character.
	var chr := str(spec.get("character", ""))
	if not chr.is_empty():
		var crec := CharacterModule.record(state, chr)
		if crec.is_empty():
			return Result.fail(&"no_character", "That character isn't at this table.")
		rec["kind"] = "pc"
		rec["character"] = chr
		rec["owner"] = str((crec.get("meta", {}) as Dictionary).get("owner", rec["owner"]))
		rec["dex"] = int(CharacterData.read(crec, "sheet/abilities/dex", 10))
		rec["hp_visible"] = "party"
		var d := RulesAdapter.derive(crec.get("sheet", {}))
		var sp: Variant = d.get("speed")
		rec["speed"] = (sp as Breakdown).total() if sp is Breakdown else 30
		var acb: Variant = d.get("ac")
		rec["ac"] = (acb as Breakdown).total() if acb is Breakdown else 10
		if name.is_empty():
			name = CharacterOps.name_of(crec)
	# A monster's stat block.
	var mid := str(spec.get("monster", ""))
	if not mid.is_empty():
		var e := MonsterStats.entry(mid)
		if e.is_empty():
			return Result.fail(&"no_monster", "There's no monster called '%s' in the loaded content." % mid)
		var st := MonsterStats.snapshot(e)
		rec["kind"] = "monster" if chr.is_empty() else rec["kind"]
		rec["monster"] = mid
		rec["stat"] = st
		rec["ac"] = MonsterStats.ac_value(st)
		rec["ac_text"] = MonsterStats.ac_text(st)
		rec["dex"] = int((st.get("abilities", {}) as Dictionary).get("dex", 10))
		rec["speed"] = MonsterStats.walk_speed(st)
		rec["uses"] = MonsterStats.uses(st)
		rec["legendary"] = MonsterStats.legendary(st)
		rec["legendary_resist"] = MonsterStats.legendary_resistance(st)
		if name.is_empty():
			name = str(st.get("name", mid))
	if spec.has("kind") and CombatState.KINDS.has(str(spec["kind"])) and chr.is_empty():
		rec["kind"] = str(spec["kind"])
	if spec.has("ac") and chr.is_empty():
		rec["ac"] = clampi(_int(spec, "ac", int(rec["ac"])), 0, 50)
	if spec.has("owner") and chr.is_empty():
		rec["owner"] = _text(spec.get("owner"), 64)
	if spec.has("dex"):
		rec["dex"] = clampi(_int(spec, "dex", int(rec["dex"])), 1, 30)
	# Lair actions: their own row on initiative 20, losing every tie.
	if bool(spec.get("lair", false)):
		rec["lair"] = true
		rec["kind"] = "npc"
		rec["dex"] = 1
		rec["tiebreak"] = -1000
		rec["init"] = _int(spec, "init", 20) if spec.has("init") else 20
		rec["init_text"] = "Lair actions happen on initiative 20, after anyone else on 20."
		if name.is_empty():
			name = "Lair actions"
	rec["name"] = name if not name.is_empty() else "Combatant"
	if String(rec["kind"]) != "pc":
		rec["ac_hidden"] = bool(CombatState.setting(state, "hide_monster_ac")) if not spec.has("ac_hidden") else bool(spec["ac_hidden"])
		rec["hp_visible"] = "dm" if bool(CombatState.setting(state, "hide_monster_hp")) else "all"
	var vis := str(spec.get("hp_visible", rec["hp_visible"]))
	rec["hp_visible"] = vis if HP_VISIBILITY.has(vis) else String(rec["hp_visible"])
	rec["economy"] = ActionModel.new_turn(int(rec["speed"]))
	# HP for monsters and NPCs: the token's, else the combatant's own.
	if String(rec["kind"]) != "pc":
		var mx := _int(spec, "hp", MonsterStats.hp_average(rec.get("stat", {})) if rec.has("stat") else 0)
		mx = clampi(mx, 0, 99999)
		if not tok.is_empty():
			var th: Dictionary = tok.get("hp", {}) if tok.get("hp", {}) is Dictionary else {}
			if int(th.get("max", 0)) <= 0 and mx > 0:
				extra.append(TableModule.changed(String((rec["token"] as Dictionary)["map"]), "tokens", tok, {"hp": {"cur": mx, "max": mx, "temp": 0}}))
		elif mx > 0 or rec.has("stat"):
			rec["hp"] = {"cur": maxi(mx, 1), "max": maxi(mx, 1), "temp": 0}
			rec["conditions"] = []
		else:
			rec["hp"] = {"cur": 0, "max": 0, "temp": 0}
			rec["conditions"] = []
	return Result.success({"record": rec, "specs": extra})


static func _build_all(tx: CombatTx, raw: Variant, have: int) -> Result:
	if not (raw is Array) or (raw as Array).is_empty():
		return Result.fail(&"no_combatants", "Pick at least one combatant for the fight.")
	if (raw as Array).size() + have > MAX_COMBATANTS:
		return Result.fail(&"too_many", "A fight can have at most %d combatants." % MAX_COMBATANTS)
	var out: Array = []
	var seen := {}
	for s: Variant in raw:
		if not (s is Dictionary):
			return Result.fail(&"bad_combatant", "One of the combatants couldn't be read.")
		var sd: Dictionary = s
		var dup_key := ""
		if not str(sd.get("character", "")).is_empty():
			dup_key = "c:" + str(sd["character"])
		elif sd.get("token") is Dictionary and not (sd["token"] as Dictionary).is_empty():
			dup_key = "t:%s/%s" % [(sd["token"] as Dictionary).get("map", ""), (sd["token"] as Dictionary).get("id", "")]
		if not dup_key.is_empty():
			var taken := dup_key.begins_with("c:") and not CombatState.by_character(tx.sim, dup_key.substr(2)).is_empty()
			if dup_key.begins_with("t:"):
				var parts := dup_key.substr(2).split("/")
				taken = not CombatState.by_token(tx.sim, parts[0], parts[1] if parts.size() > 1 else "").is_empty()
			if seen.has(dup_key) or taken:
				return Result.fail(&"twice", "%s is already in the fight." % _text(sd.get("name"), MAX_NAME, "That combatant"))
			seen[dup_key] = true
		var b := build(tx.sim, sd, tx.new_id("cb_"))
		if not b.ok:
			return b
		out.append(b.value)
	return Result.success(out)


static func _public_names(tx: CombatTx, ids: Array, with_init: bool) -> Array[String]:
	var out: Array[String] = []
	for id: Variant in ids:
		var c := _c(tx, str(id))
		if c.is_empty() or bool(c.get("hidden", false)):
			continue
		# A monster's initiative number stays with the DM while its rolls are hidden.
		var show := with_init and (String(c.get("kind", "")) == "pc" or not bool(CombatState.setting(tx.sim, "hide_monster_rolls")))
		out.append(("%s %d" % [c["name"], int(c.get("init", 0))]) if show else String(c["name"]))
	return out


static func _all_names(tx: CombatTx, ids: Array) -> Array[String]:
	var out: Array[String] = []
	for id: Variant in ids:
		var c := _c(tx, str(id))
		if not c.is_empty():
			out.append("%s %d%s" % [c["name"], int(c.get("init", 0)), " (hidden)" if bool(c.get("hidden", false)) else ""])
	return out


# ------------------------------------------------------------------------------------------------ start / end

static func _h_start(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "start a fight")
	if not ok.ok:
		return ok
	if CombatState.is_active(state):
		return Result.fail(&"already", "A fight is already going on. Add combatants to it, or end it first.")
	var tx := _begin(state, cmd, ctx, w)
	tx.front_ok = false
	var built := _build_all(tx, cmd.payload.get("combatants"), 0)
	if not built.ok:
		return built
	var root := CombatState.blank()
	root["active"] = true
	root["id"] = tx.new_id("enc_")
	root["name"] = _text(cmd.payload.get("name"), 64, "Battle")
	var settings: Dictionary = root["settings"]
	var raw_settings: Variant = cmd.payload.get("settings", {})
	if raw_settings is Dictionary:
		for k: String in SETTING_KEYS:
			if (raw_settings as Dictionary).has(k):
				settings[k] = bool((raw_settings as Dictionary)[k])
	var extra: Array = []
	for b: Variant in built.value:
		var rec: Dictionary = (b as Dictionary)["record"]
		(root["combatants"] as Dictionary)[String(rec["id"])] = rec
		extra.append_array((b as Dictionary)["specs"])
	root["order"] = CombatRules.sorted_order(root["combatants"])
	root["round"] = 1
	_put(tx, "", root, "Started the fight: %s" % root["name"])
	tx.add_all(extra)
	var first := CombatRules.next_turn(CombatState.order(tx.sim), -1, 1, _skipper(tx))
	_put(tx, "turn", int(first["index"]))
	var order := CombatState.order(tx.sim)
	_log(tx, "start", "Roll for initiative! %s." % ", ".join(_public_names(tx, order, true)),
		"Roll for initiative! %s." % ", ".join(_all_names(tx, order)), false, {}, false)
	if int(first["index"]) >= 0:
		_start_turn(tx, str(order[int(first["index"])]), {})
	return tx.done()


static func _h_end(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "end the fight")
	if not ok.ok:
		return ok
	var on := _active(state)
	if not on.ok:
		return on
	var tx := _begin(state, cmd, ctx, w)
	var rounds := CombatState.round_number(state)
	_log(tx, "end", "The fight is over after %d round%s." % [rounds, "" if rounds == 1 else "s"])
	_put(tx, "active", false)
	_put(tx, "ended", true)
	_put(tx, "turn", -1)
	_put(tx, "prompts", {})
	return tx.done()


# ------------------------------------------------------------------------------------------------ the roster

static func _h_add(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "add combatants")
	if not ok.ok:
		return ok
	var on := _active(state)
	if not on.ok:
		return on
	var tx := _begin(state, cmd, ctx, w)
	var built := _build_all(tx, cmd.payload.get("combatants"), CombatState.combatants(state).size())
	if not built.ok:
		return built
	var keep := CombatState.current_id(state)
	var names: Array = []
	var extra: Array = []
	for b: Variant in built.value:
		var rec: Dictionary = (b as Dictionary)["record"]
		_put(tx, "combatants/%s" % rec["id"], rec)
		extra.append_array((b as Dictionary)["specs"])
		names.append(String(rec["id"]))
	tx.add_all(extra)
	_resort(tx, keep)
	var shown := _public_names(tx, names, true)
	_log(tx, "join", ("%s join%s the fight." % [", ".join(shown), "s" if shown.size() == 1 else ""]) if not shown.is_empty() else "",
		"%s join the fight." % ", ".join(_all_names(tx, names)), shown.is_empty())
	return tx.done()


## Sorts by initiative and keeps the turn with whoever has it now.
static func _resort(tx: CombatTx, keep: String) -> void:
	var order := CombatRules.sorted_order(CombatState.combatants(tx.sim))
	_put(tx, "order", order)
	if not keep.is_empty():
		_put(tx, "turn", order.find(keep))


static func _h_remove(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "remove combatants")
	if not ok.ok:
		return ok
	var on := _active(state)
	if not on.ok:
		return on
	var found := _combatant_or_fail(state, cmd.payload.get("id"))
	if not found.ok:
		return found
	var c: Dictionary = found.value
	var id := String(c["id"])
	var tx := _begin(state, cmd, ctx, w)
	var was_current := CombatState.current_id(state) == id
	var order := CombatState.order(state).duplicate()
	var idx := order.find(id)
	var keep := CombatState.current_id(state)
	_log(tx, "leave", "%s leaves the fight." % c["name"], "", bool(c.get("hidden", false)))
	for tid: Variant in _timers(tx).keys():
		if String((_timers(tx)[tid] as Dictionary).get("target", "")) == id:
			_put(tx, "timers/%s" % tid, null)
	for pid: Variant in CombatState.prompts(tx.sim).keys():
		if String((CombatState.prompts(tx.sim)[pid] as Dictionary).get("target", "")) == id:
			_put(tx, "prompts/%s" % pid, null)
	order.erase(id)
	_put(tx, "order", order)
	_put(tx, "combatants/%s" % id, null)
	if was_current:
		# The turn passes to whoever was next, as if the removed one had ended their turn.
		var nxt := CombatRules.next_turn(order, idx - 1, CombatState.round_number(tx.sim), _skipper(tx))
		_put(tx, "turn", int(nxt["index"]))
		_put(tx, "round", int(nxt["round"]))
		if int(nxt["index"]) >= 0:
			_start_turn(tx, str(order[int(nxt["index"])]), {})
	else:
		_put(tx, "turn", order.find(keep))
	return tx.done()


static func _h_update(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "change combatants")
	if not ok.ok:
		return ok
	var found := _combatant_or_fail(state, cmd.payload.get("id"))
	if not found.ok:
		return found
	var c: Dictionary = found.value
	var id := String(c["id"])
	var patch: Dictionary = cmd.payload.get("patch", {}) if cmd.payload.get("patch", {}) is Dictionary else {}
	if patch.is_empty():
		return Result.fail(&"no_change", "Nothing to change.")
	var tx := _begin(state, cmd, ctx, w)
	var resort := false
	for k: Variant in patch:
		var key := str(k)
		var v: Variant = patch[k]
		match key:
			"name":
				var n := _text(v, MAX_NAME)
				if n.is_empty():
					return Result.fail(&"bad_name", "Give the combatant a name.")
				_cput(tx, id, "name", n)
			"hidden":
				_cput(tx, id, "hidden", bool(v))
				if not bool(v) and bool(c.get("hidden", false)):
					_log(tx, "reveal", "%s joins the fight!" % _c(tx, id)["name"])
			"ac":
				if String(c.get("kind", "")) == "pc":
					return Result.fail(&"pc_ac", "A character's AC comes from their sheet. Change their armour there.")
				_cput(tx, id, "ac", clampi(int(v) if (v is int or v is float) else 10, 0, 50))
			"ac_hidden", "knock_out", "dead":
				_cput(tx, id, key, bool(v))
			"hp_visible":
				if not HP_VISIBILITY.has(str(v)):
					return Result.fail(&"bad_visibility", "HP can be shown to: the DM only, its owner, the party, or everyone.")
				_cput(tx, id, "hp_visible", str(v))
			"init":
				if not (v is int or v is float):
					return Result.fail(&"bad_init", "Initiative has to be a whole number.")
				_cput(tx, id, "init", clampi(int(v), -20, 99))
				resort = true
			"concentration":
				_cput(tx, id, "concentration", _text(v, 64))
			"hp_max":
				if CombatState.home(tx.sim, c) != CombatState.HOME_SELF:
					return Result.fail(&"not_here", "That creature's HP lives on its sheet or token. Change it there.")
				var mx := clampi(int(v) if (v is int or v is float) else 1, 1, 99999)
				var h := CombatState.hp(tx.sim, c)
				_cput(tx, id, "hp", {"cur": mini(int(h["cur"]), mx) if int(h["cur"]) > 0 else 0, "max": mx, "temp": int(h["temp"])})
			_:
				return Result.fail(&"bad_field", "Combatants don't have a \"%s\" you can change here." % key)
	if resort:
		_resort(tx, CombatState.current_id(state))
	if tx.specs.is_empty():
		return Result.fail(&"no_change", "Nothing would change.")
	return tx.done()


static func _h_move(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "change the turn order")
	if not ok.ok:
		return ok
	var found := _combatant_or_fail(state, cmd.payload.get("id"))
	if not found.ok:
		return found
	var id := String((found.value as Dictionary)["id"])
	var order := CombatState.order(state).duplicate()
	var i := order.find(id)
	var j := i + (1 if _int(cmd.payload, "delta", 1) > 0 else -1)
	if j < 0 or j >= order.size():
		return Result.fail(&"no_change", "%s is already at the %s of the order." % [(found.value as Dictionary)["name"], "top" if j < 0 else "bottom"])
	var keep := CombatState.current_id(state)
	var other := String(order[j])
	order[j] = id
	order[i] = other
	var tx := _begin(state, cmd, ctx, w)
	# Keep the numbers telling the truth: the one moved up takes the other's initiative.
	var a := _c(tx, id)
	var b := _c(tx, other)
	if (j < i and int(a.get("init", 0)) < int(b.get("init", 0))) or (j > i and int(a.get("init", 0)) > int(b.get("init", 0))):
		_cput(tx, id, "init", int(b.get("init", 0)))
	_put(tx, "order", order, "Moved %s %s in the turn order" % [a["name"], "up" if j < i else "down"])
	if not keep.is_empty():
		_put(tx, "turn", order.find(keep))
	return tx.done()


# ------------------------------------------------------------------------------------------------ the turn engine

## Who the turn engine passes over: the dead, monsters out of the fight, and anyone delaying.
static func _skipper(tx: CombatTx) -> Callable:
	return func(id: String) -> bool:
		var c := CombatState.combatant(tx.sim, id)
		return c.is_empty() or bool(c.get("delayed", false)) or CombatState.is_defeated(tx.sim, c)


static func _timers(tx: CombatTx) -> Dictionary:
	var t: Variant = CombatState.root(tx.sim).get("timers", {})
	return t if t is Dictionary else {}


static func _h_next(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var on := _active(state)
	if not on.ok:
		return on
	var cur := CombatState.current(state)
	if not cur.is_empty():
		var ok := _dm_or_owner(state, ctx, cur)
		if not ok.ok:
			return Result.fail(&"not_your_turn", "It's %s's turn: only they or the DM can end it." % cur["name"])
	elif not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM can start the next turn.")
	var rolls: Dictionary = cmd.payload.get("rolls", {}) if cmd.payload.get("rolls", {}) is Dictionary else {}
	if not ctx.is_dm():
		rolls = {}  # rolled results come from the DM's dice only
	var tx := _begin(state, cmd, ctx, w)
	var cur_id := String(cur.get("id", ""))
	if not cur_id.is_empty():
		_end_turn(tx, cur_id, rolls)
	var order := CombatState.order(tx.sim)
	var nxt := CombatRules.next_turn(order, int(CombatState.root(tx.sim).get("turn", -1)), CombatState.round_number(tx.sim), _skipper(tx))
	if int(nxt["index"]) < 0:
		return Result.fail(&"nobody", "Nobody left in the fight can act. End the fight, or bring someone back.")
	var next_id := String(order[int(nxt["index"])])
	var expect := str(cmd.payload.get("expect", ""))
	if not expect.is_empty() and expect != next_id:
		return Result.fail(&"changed", "The turn order changed while the dice were rolling. Press Next turn again.")
	_advance_to(tx, int(nxt["index"]), int(nxt["round"]), bool(nxt["wrapped"]), rolls)
	return tx.done()


static func _advance_to(tx: CombatTx, index: int, rnd: int, wrapped: bool, rolls: Dictionary) -> void:
	_put(tx, "turn", index)
	if rnd != CombatState.round_number(tx.sim):
		_put(tx, "round", rnd)
	var next_id := str(CombatState.order(tx.sim)[index])
	var c := _c(tx, next_id)
	var hidden := bool(c.get("hidden", false))
	_log(tx, "turn", ("Round %d. " % rnd if wrapped else "") + ("It's %s's turn." % c["name"] if not hidden else "Someone acts."),
		("Round %d. " % rnd if wrapped else "") + "It's %s's turn." % c["name"])
	_start_turn(tx, next_id, rolls)


## End-of-turn triggers for `id`: "until the end of its turn" conditions end, "save ends" saves are made.
static func _end_turn(tx: CombatTx, id: String, rolls: Dictionary) -> void:
	var tick := CombatRules.tick_end_of_turn(_timers(tx), id)
	for tid: Variant in tick["update"]:
		_put(tx, "timers/%s" % tid, (tick["update"] as Dictionary)[tid])
	for tid: Variant in tick["expire"]:
		_expire_timer(tx, str(tid), "ends")
	var saves: Dictionary = rolls.get("saves", {}) if rolls.get("saves", {}) is Dictionary else {}
	for tid: Variant in tick["saves"]:
		var t: Dictionary = _timers(tx).get(tid, {})
		var r := _roll(saves.get(tid))
		var s: Dictionary = t.get("save", {})
		var who := _name(tx, String(t.get("target", "")))
		var ab := String(CombatRules.ABILITY_NAMES.get(String(s.get("ability", "")), "")).left(3)
		if r.is_empty():
			_prompt(tx, "save_ends", String(t.get("target", "")), int(s.get("dc", 10)), "%s repeats the DC %d %s save against %s." % [who, int(s.get("dc", 10)), ab, String(t.get("condition", ""))], {"timer": tid})
			continue
		var target := _c(tx, String(t.get("target", "")))
		var auto := Conditions.roll(CombatState.effects(tx.sim, target), "save." + String(s.get("ability", "")))
		var success := int(r["total"]) >= int(s.get("dc", 10)) and (auto["auto_fail"] as Array).is_empty()
		var line := "%s rolls a DC %d %s save against being %s: %d, %s." % [who, int(s.get("dc", 10)), ab, t.get("condition", ""), int(r["total"]), "success" if success else "failure"]
		_log(tx, "save", line, line + " (%s)" % r["text"], bool(target.get("hidden", false)))
		if success:
			_expire_timer(tx, str(tid), "is no longer")


## Start-of-turn triggers for `id`: a fresh action economy, legendary actions back, recharge rolls, movement
## reset, "until the start of its turn" conditions end, round counters tick, and a dying PC's death save.
static func _start_turn(tx: CombatTx, id: String, rolls: Dictionary) -> void:
	var c := _c(tx, id)
	if c.is_empty():
		return
	_cput(tx, id, "economy", ActionModel.new_turn(CombatState.speed(tx.sim, c)))
	if not String(c.get("ready", "")).is_empty():
		_cput(tx, id, "ready", "")
	var leg: Dictionary = c.get("legendary", {})
	if not leg.is_empty() and int(leg.get("used", 0)) > 0:
		_cput(tx, id, "legendary/used", 0)
	# Recharge rolls ("Recharge 5-6"), rolled by the DM's dice before the turn began.
	var rech: Dictionary = (rolls.get("recharge", {}) as Dictionary).get(id, {}) if rolls.get("recharge", {}) is Dictionary else {}
	var uses: Dictionary = c.get("uses", {})
	var keys: Array = uses.keys()
	keys.sort()
	for k: Variant in keys:
		var u: Dictionary = uses[k]
		if String(u.get("recharge", "")) != "recharge_roll" or ActionModel.remaining(u) > 0:
			if String(u.get("recharge", "")) in ["turn", "round"]:
				_cput(tx, id, "uses/%s" % k, ActionModel.rest(u, "turn"))
			continue
		if not rech.has(k):
			continue
		var d6 := int(rech[k])
		var after := ActionModel.recharge_roll(u, d6)
		var back := ActionModel.remaining(after) > 0
		_cput(tx, id, "uses/%s" % k, after)
		_log(tx, "recharge", "", "%s rolls %d to recharge %s: %s." % [c["name"], d6, u.get("label", k), "recharged!" if back else "not yet"], true)
	var tick := CombatRules.tick_start_of_turn(_timers(tx), id)
	for tid: Variant in tick["update"]:
		_put(tx, "timers/%s" % tid, (tick["update"] as Dictionary)[tid])
	for tid: Variant in tick["expire"]:
		_expire_timer(tx, str(tid), "ends")
	var ref := CombatState.token_ref(c)
	if not ref.is_empty() and not CombatState.token_of(tx.sim, c).is_empty():
		tx.sub(TokenModule.RESET_MOVES, {"map": ref["map"], "id": ref["id"]})  # "nobody has moved" is fine
	if CombatState.is_dying(tx.sim, c):
		var ds: Dictionary = rolls.get("death_save", {}) if rolls.get("death_save", {}) is Dictionary else {}
		var r := _roll(ds.get(id))
		if r.is_empty():
			_prompt(tx, "death_save", id, 10, "%s is dying: roll a death save." % c["name"])
		else:
			_death_save(tx, id, r)


## Ends a timed condition: removes the condition from its home (unless another timer still holds it).
static func _expire_timer(tx: CombatTx, tid: String, verb: String) -> void:
	var t: Dictionary = _timers(tx).get(tid, {})
	if t.is_empty():
		return
	_put(tx, "timers/%s" % tid, null)
	var target := String(t.get("target", ""))
	var cond := String(t.get("condition", ""))
	for other: Variant in _timers(tx).values():
		if String((other as Dictionary).get("target", "")) == target and String((other as Dictionary).get("condition", "")) == cond:
			return
	var c := _c(tx, target)
	if c.is_empty():
		return
	_remove_condition(tx, target, cond)
	var line := "%s %s %s." % [c["name"], verb, cond] if verb == "is no longer" else "%s's %s ends." % [c["name"], cond]
	_log(tx, "condition", line, "", bool(c.get("hidden", false)))


static func _prompt(tx: CombatTx, kind: String, target: String, dc: int, text: String, extra: Dictionary = {}) -> void:
	var pid := tx.new_id("pr_")
	var p := {"id": pid, "kind": kind, "target": target, "dc": dc, "text": text}
	p.merge(extra, true)
	_put(tx, "prompts/%s" % pid, p)


static func _h_delay(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var on := _active(state)
	if not on.ok:
		return on
	var cur := CombatState.current(state)
	if cur.is_empty():
		return Result.fail(&"nobody", "Nobody's turn has started yet.")
	var ok := _dm_or_owner(state, ctx, cur)
	if not ok.ok:
		return ok
	var tx := _begin(state, cmd, ctx, w)
	var id := String(cur["id"])
	_cput(tx, id, "delayed", true)
	_log(tx, "delay", "%s delays their turn." % cur["name"], "", bool(cur.get("hidden", false)))
	var order := CombatState.order(tx.sim)
	var nxt := CombatRules.next_turn(order, int(CombatState.root(tx.sim).get("turn", -1)), CombatState.round_number(tx.sim), _skipper(tx))
	if int(nxt["index"]) < 0:
		return Result.fail(&"nobody", "There's nobody else to go first: everyone else is out or waiting.")
	_advance_to(tx, int(nxt["index"]), int(nxt["round"]), bool(nxt["wrapped"]), {})
	return tx.done()


static func _h_undelay(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var on := _active(state)
	if not on.ok:
		return on
	var found := _combatant_or_fail(state, cmd.payload.get("id"))
	if not found.ok:
		return found
	var c: Dictionary = found.value
	var ok := _dm_or_owner(state, ctx, c)
	if not ok.ok:
		return ok
	if not bool(c.get("delayed", false)):
		return Result.fail(&"not_delaying", "%s isn't delaying." % c["name"])
	var tx := _begin(state, cmd, ctx, w)
	var id := String(c["id"])
	var cur := CombatState.current(state)
	var order := CombatState.order(state).duplicate()
	order.erase(id)
	var at := order.find(String(cur.get("id", ""))) + 1
	order.insert(at, id)
	_cput(tx, id, "delayed", false)
	_cput(tx, id, "init", int(cur.get("init", c.get("init", 0))))
	_put(tx, "order", order)
	_put(tx, "turn", order.find(String(cur.get("id", ""))))
	_log(tx, "delay", "%s steps back in and acts after %s." % [c["name"], cur.get("name", "the current turn")], "", bool(c.get("hidden", false)))
	return tx.done()


static func _h_ready(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var found := _combatant_or_fail(state, cmd.payload.get("id"))
	if not found.ok:
		return found
	var c: Dictionary = found.value
	var ok := _dm_or_owner(state, ctx, c)
	if not ok.ok:
		return ok
	var trigger := _text(cmd.payload.get("trigger"), 200)
	if trigger.is_empty():
		return Result.fail(&"no_trigger", "Say what the readied action waits for, like \"when the door opens, I shoot\".")
	var tx := _begin(state, cmd, ctx, w)
	var id := String(c["id"])
	_cput(tx, id, "ready", trigger)
	var eco: Dictionary = (c.get("economy", {}) as Dictionary).duplicate()
	if int(eco.get("action", 0)) > 0:
		eco["action"] = int(eco["action"]) - 1
		_cput(tx, id, "economy", eco)
	_log(tx, "ready", "%s readies an action: %s." % [c["name"], trigger], "", bool(c.get("hidden", false)))
	return tx.done()


static func _h_economy(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var found := _combatant_or_fail(state, cmd.payload.get("id"))
	if not found.ok:
		return found
	var c: Dictionary = found.value
	var ok := _dm_or_owner(state, ctx, c)
	if not ok.ok:
		return ok
	var what := str(cmd.payload.get("what", ""))
	if not ECONOMY_KEYS.has(what):
		return Result.fail(&"bad_pip", "A turn has an action, a bonus action, a reaction, movement and a free object interaction.")
	var v := clampi(_int(cmd.payload, "value"), 0, 1000)
	var eco: Dictionary = (c.get("economy", {}) as Dictionary).duplicate()
	if int(eco.get(what, 0)) == v:
		return Result.fail(&"no_change", "Nothing to change.")
	eco[what] = v
	var tx := _begin(state, cmd, ctx, w)
	_cput(tx, String(c["id"]), "economy", eco, "%s's %s: %d" % [c["name"], ActionModel.ECONOMY_LABELS.get(what, what), v])
	return tx.done()


# ------------------------------------------------------------------------------------------------ damage, healing, conditions

## Damage of several types to one combatant, in its home. `parts`: {type: amount} as rolled (before defences).
## Value: {"dealt", "explain", "public", "status", "status_dm", "dropped", "conc_dc"}.
static func _apply_damage(tx: CombatTx, id: String, parts: Dictionary, magical: bool, crit: bool) -> Result:
	var c := _c(tx, id)
	if c.is_empty():
		return Result.fail(&"no_combatant", "That target isn't in the fight any more.")
	var home := CombatState.home(tx.sim, c)
	var d := CombatState.derived(tx.sim, c) if home == CombatState.HOME_CHARACTER else {}
	var defended := CombatRules.defend(parts, CombatState.defenses(tx.sim, c, d), magical)
	var dealt := int(defended["total"])
	var before := CombatState.hp(tx.sim, c, d)
	var out := {"dealt": dealt, "explain": String(defended["explain"]), "status": "", "status_dm": "", "dropped": false, "conc_dc": 0}
	var bits: Array[String] = []
	for row: Variant in defended["parts"]:
		var rd: Dictionary = row
		var t := "%d %s" % [int(rd["dealt"]), String(rd["type"])] if not String(rd["type"]).is_empty() else "%d damage" % int(rd["dealt"])
		if int(rd["dealt"]) < int(rd["raw"]):
			t += " (resisted)" if int(rd["dealt"]) > 0 else " (immune)"
		elif int(rd["dealt"]) > int(rd["raw"]):
			t += " (vulnerable)"
		bits.append(t)
	out["public"] = " and ".join(bits) if not bits.is_empty() else "no damage"
	if home == CombatState.HOME_CHARACTER:
		var ds_before := CombatState.death_saves(tx.sim, c)
		var types: Array = parts.keys()
		types.sort()
		for t: Variant in types:
			var raw := int(parts[t])
			if raw <= 0:
				continue
			var r := tx.sub(CharacterModule.HP_DAMAGE, {"id": c["character"], "amount": raw, "type": str(t), "magical": magical, "crit": crit})
			if not r.ok and r.code != &"no_change":
				return r
		var after := CombatState.hp(tx.sim, c, d)
		var rec := CombatState.character_of(tx.sim, c)
		if bool(CharacterData.read(rec, "sheet/flags/dead", false)):
			out["status"] = "%s dies." % c["name"]
			out["dropped"] = true
		elif int(before["cur"]) > 0 and int(after["cur"]) <= 0:
			out["status"] = "%s falls unconscious." % c["name"]
			out["dropped"] = true
		elif int(before["cur"]) <= 0 and dealt > 0:
			var ds_after := CombatState.death_saves(tx.sim, c)
			var fails := int(ds_after["failures"]) - int(ds_before["failures"])
			if fails > 0:
				out["status"] = "%s suffers %d failed death save%s (%d/3)." % [c["name"], fails, "" if fails == 1 else "s", int(ds_after["failures"])]
		out["status_dm"] = "%s: %d/%d HP%s." % [c["name"], int(after["cur"]), int(after["max"]), (", %d temp" % int(after["temp"])) if int(after["temp"]) > 0 else ""]
		if int(after["cur"]) <= 0:
			_drop_prompts(tx, id, "concentration")
		if dealt > 0 and not CombatState.concentration(tx.sim, c).is_empty() and int(after["cur"]) > 0:
			out["conc_dc"] = CombatRules.concentration_dc(dealt)
	else:
		var res := CombatRules.take_damage(before, dealt)
		var hp_after: Dictionary = res["hp"]
		if home == CombatState.HOME_TOKEN:
			var ref := CombatState.token_ref(c)
			tx.add(TableModule.changed(String(ref["map"]), "tokens", CombatState.token_of(tx.sim, c), {"hp": hp_after}))
		else:
			_cput(tx, id, "hp", hp_after)
		out["status_dm"] = "%s: %d/%d HP." % [c["name"], int(hp_after["cur"]), int(hp_after["max"])]
		if bool(res["dropped"]):
			out["dropped"] = true
			_drop_prompts(tx, id, "concentration")
			if bool(c.get("knock_out", false)):
				_add_condition(tx, id, "unconscious", "0 hit points", 0)
				out["status"] = "%s is knocked out." % c["name"]
			else:
				_cput(tx, id, "dead", true)
				out["status"] = "%s drops." % c["name"]
				if not String(c.get("concentration", "")).is_empty():
					_cput(tx, id, "concentration", "")
		elif dealt > 0 and int(hp_after["cur"]) > 0 and not String(c.get("concentration", "")).is_empty():
			out["conc_dc"] = CombatRules.concentration_dc(dealt)
	_cput(tx, id, "stats/taken", int(((_c(tx, id).get("stats", {}) as Dictionary)).get("taken", 0)) + dealt)
	if int(out["conc_dc"]) > 0:
		var spell := CombatState.concentration(tx.sim, _c(tx, id))
		_prompt(tx, "concentration", id, int(out["conc_dc"]), "%s must make a DC %d Constitution save to keep concentrating on %s." % [c["name"], int(out["conc_dc"]), RulesAdapter.name_of("spell", spell, spell)])
	return Result.success(out)


static func _drop_prompts(tx: CombatTx, id: String, kind: String) -> void:
	for pid: Variant in CombatState.prompts(tx.sim).keys():
		var p: Dictionary = CombatState.prompts(tx.sim)[pid]
		if String(p.get("target", "")) == id and String(p.get("kind", "")) == kind:
			_put(tx, "prompts/%s" % pid, null)


static func _credit(tx: CombatTx, attacker: String, dealt: int, crit: bool, downed: bool) -> void:
	var a := _c(tx, attacker)
	if a.is_empty():
		return
	var st: Dictionary = (a.get("stats", {}) as Dictionary).duplicate()
	st["dealt"] = int(st.get("dealt", 0)) + dealt
	st["crits"] = int(st.get("crits", 0)) + (1 if crit else 0)
	st["downed"] = int(st.get("downed", 0)) + (1 if downed else 0)
	_cput(tx, attacker, "stats", st)


static func _add_condition(tx: CombatTx, id: String, cond: String, source: String, level: int) -> Result:
	var c := _c(tx, id)
	var imm: Array = (c.get("stat", {}) as Dictionary).get("condition_immunities", [])
	if imm.has(cond):
		return Result.fail(&"immune", "%s can't be %s (it's immune)." % [c["name"], cond])
	match CombatState.home(tx.sim, c):
		CombatState.HOME_CHARACTER:
			var r := tx.sub(CharacterModule.CONDITION_ADD, {"id": c["character"], "condition": cond, "level": level, "source": source})
			if not r.ok and r.code != &"no_change":
				return r
		CombatState.HOME_TOKEN:
			var tok := CombatState.token_of(tx.sim, c)
			var list: Array = (tok.get("conditions", []) as Array).duplicate()
			if not list.has(cond):
				list.append(cond)
				tx.add(TableModule.changed(String(CombatState.token_ref(c)["map"]), "tokens", tok, {"conditions": list}))
		_:
			var list: Array = (c.get("conditions", []) as Array).duplicate(true)
			for v: Variant in list:
				if String((v as Dictionary).get("id", "")) == cond:
					return Result.success()
			var entry := {"id": cond}
			if not source.is_empty():
				entry["source"] = source
			if level > 0:
				entry["level"] = level
			list.append(entry)
			_cput(tx, id, "conditions", list)
	return Result.success()


static func _remove_condition(tx: CombatTx, id: String, cond: String) -> Result:
	var c := _c(tx, id)
	match CombatState.home(tx.sim, c):
		CombatState.HOME_CHARACTER:
			var r := tx.sub(CharacterModule.CONDITION_REMOVE, {"id": c["character"], "condition": cond})
			if not r.ok and r.code != &"no_change":
				return r
		CombatState.HOME_TOKEN:
			var tok := CombatState.token_of(tx.sim, c)
			var list: Array = (tok.get("conditions", []) as Array).duplicate()
			if list.has(cond):
				list.erase(cond)
				tx.add(TableModule.changed(String(CombatState.token_ref(c)["map"]), "tokens", tok, {"conditions": list}))
		_:
			var list: Array = []
			for v: Variant in c.get("conditions", []):
				if String((v as Dictionary).get("id", "")) != cond:
					list.append(v)
			_cput(tx, id, "conditions", list)
	return Result.success()


static func _targets(state: Dictionary, raw: Variant) -> Result:
	var ids := _ids(raw)
	if ids.is_empty():
		return Result.fail(&"no_targets", "Pick at least one target.")
	for id: Variant in ids:
		if CombatState.combatant(state, str(id)).is_empty():
			return Result.fail(&"no_combatant", "One of the targets isn't in the fight any more.")
	return Result.success(ids)


static func _h_damage(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "deal damage directly")
	if not ok.ok:
		return ok
	var t := _targets(state, cmd.payload.get("targets", [cmd.payload.get("target")]))
	if not t.ok:
		return t
	var amount := _int(cmd.payload, "amount")
	if amount <= 0 or amount > 9999:
		return Result.fail(&"bad_amount", "Enter how much damage, like 7.")
	var dtype := str(cmd.payload.get("type", "")).to_lower()
	if not dtype.is_empty() and not RollRequest.DAMAGE_TYPES.has(dtype):
		return Result.fail(&"bad_type", "'%s' isn't a damage type." % dtype)
	var tx := _begin(state, cmd, ctx, w)
	var label := _text(cmd.payload.get("label"), 80)
	for id: Variant in t.value:
		var r := _apply_damage(tx, str(id), {dtype: amount}, bool(cmd.payload.get("magical", false)), bool(cmd.payload.get("crit", false)))
		if not r.ok:
			return r
		var o: Dictionary = r.value
		var c := _c(tx, str(id))
		var line := "%s takes %s%s." % [_name(tx, str(id)), o["public"], (" from %s" % label) if not label.is_empty() else ""]
		var tail := (" " + String(o["status"])) if not String(o["status"]).is_empty() else ""
		_log(tx, "damage", line + tail, line + " (%s)%s %s" % [o["explain"], tail, o["status_dm"]], bool(c.get("hidden", false)),
			{"target": str(id), "fx": {"kind": "hit", "target": str(id), "damage_type": dtype, "amount": int(o["dealt"])}})
	return tx.done()


static func _h_heal(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "heal combatants directly")
	if not ok.ok:
		return ok
	var t := _targets(state, cmd.payload.get("targets", [cmd.payload.get("target")]))
	if not t.ok:
		return t
	var amount := _int(cmd.payload, "amount")
	if amount <= 0 or amount > 9999:
		return Result.fail(&"bad_amount", "Enter how much healing, like 7.")
	var tx := _begin(state, cmd, ctx, w)
	for idv: Variant in t.value:
		var id := str(idv)
		var c := _c(tx, id)
		var before := CombatState.hp(tx.sim, c)
		match CombatState.home(tx.sim, c):
			CombatState.HOME_CHARACTER:
				var r := tx.sub(CharacterModule.HP_HEAL, {"id": c["character"], "amount": amount})
				if not r.ok and r.code != &"no_change":
					return r
			CombatState.HOME_TOKEN:
				var ref := CombatState.token_ref(c)
				tx.add(TableModule.changed(String(ref["map"]), "tokens", CombatState.token_of(tx.sim, c), {"hp": CombatRules.heal(before, amount)}))
			_:
				_cput(tx, id, "hp", CombatRules.heal(before, amount))
		if int(before["cur"]) <= 0 and String(c.get("kind", "")) != "pc":
			_cput(tx, id, "dead", false)
			if CombatState.has_condition(tx.sim, _c(tx, id), "unconscious"):
				_remove_condition(tx, id, "unconscious")
		var after := CombatState.hp(tx.sim, _c(tx, id))
		_log(tx, "heal", "%s regains %d HP." % [c["name"], int(after["cur"]) - maxi(int(before["cur"]), 0)],
			"%s regains %d HP (%d/%d)." % [c["name"], int(after["cur"]) - maxi(int(before["cur"]), 0), int(after["cur"]), int(after["max"])],
			bool(c.get("hidden", false)), {"target": id, "fx": {"kind": "heal", "target": id, "amount": amount}})
	return tx.done()


static func _h_temp(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "give temporary hit points directly")
	if not ok.ok:
		return ok
	var t := _targets(state, cmd.payload.get("targets", [cmd.payload.get("target")]))
	if not t.ok:
		return t
	var amount := _int(cmd.payload, "amount")
	if amount < 0 or amount > 9999:
		return Result.fail(&"bad_amount", "Enter how many temporary hit points.")
	var tx := _begin(state, cmd, ctx, w)
	for idv: Variant in t.value:
		var id := str(idv)
		var c := _c(tx, id)
		var h := CombatState.hp(tx.sim, c)
		if amount <= int(h["temp"]):
			continue  # temporary HP don't stack: the higher amount stays
		match CombatState.home(tx.sim, c):
			CombatState.HOME_CHARACTER:
				tx.sub(CharacterModule.HP_TEMP, {"id": c["character"], "amount": amount})
			CombatState.HOME_TOKEN:
				var nh := h.duplicate()
				nh["temp"] = amount
				tx.add(TableModule.changed(String(CombatState.token_ref(c)["map"]), "tokens", CombatState.token_of(tx.sim, c), {"hp": nh}))
			_:
				var nh2 := h.duplicate()
				nh2["temp"] = amount
				_cput(tx, id, "hp", nh2)
		_log(tx, "temp", "%s has %d temporary HP." % [c["name"], amount], "", bool(c.get("hidden", false)))
	if tx.specs.is_empty():
		return Result.fail(&"no_change", "Temporary hit points don't stack: everyone picked already has as many or more.")
	return tx.done()


static func _h_condition_add(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "add conditions in a fight")
	if not ok.ok:
		return ok
	var t := _targets(state, cmd.payload.get("targets", [cmd.payload.get("target")]))
	if not t.ok:
		return t
	var cond := str(cmd.payload.get("condition", "")).to_lower()
	if not Conditions.ALL.has(cond) and RulesAdapter.entry("condition", cond).is_empty():
		return Result.fail(&"unknown", "'%s' isn't a condition. Try poisoned, prone, frightened..." % cond)
	var tx := _begin(state, cmd, ctx, w)
	var source := _text(cmd.payload.get("source"), 80)
	var level := clampi(_int(cmd.payload, "level"), 0, 6)
	var cur_id := CombatState.current_id(state)
	for idv: Variant in t.value:
		var id := str(idv)
		var dur := CombatRules.clean_duration(cmd.payload.get("duration", {}), cur_id if not cur_id.is_empty() else id)
		if not dur.ok:
			return dur
		var r := _add_condition(tx, id, cond, source, level)
		if not r.ok:
			return r
		var c := _c(tx, id)
		var d: Dictionary = dur.value
		var words := ""
		if String(d["kind"]) != "until_removed":
			var tid := tx.new_id("tm_")
			var timer := {"id": tid, "target": id, "condition": cond, "source": source}
			timer.merge(d, true)
			if String(d["kind"]) == "end_of_turn" and String(d.get("who", "")) == cur_id:
				timer["skip"] = 1  # "until the end of its NEXT turn" when it's that creature's turn now
			_put(tx, "timers/%s" % tid, timer)
			words = " " + CombatRules.describe_duration(timer, func(x: String) -> String: return _name(tx, x))
		_log(tx, "condition", "%s is %s%s%s." % [c["name"], cond, (" (%s)" % source) if not source.is_empty() else "", words], "", bool(c.get("hidden", false)), {"target": id, "fx": {"kind": "condition", "target": id, "condition": cond}})
	return tx.done()


static func _h_condition_remove(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "remove conditions in a fight")
	if not ok.ok:
		return ok
	var found := _combatant_or_fail(state, cmd.payload.get("target"))
	if not found.ok:
		return found
	var c: Dictionary = found.value
	var id := String(c["id"])
	var cond := str(cmd.payload.get("condition", "")).to_lower()
	if not CombatState.has_condition(state, c, cond):
		return Result.fail(&"no_change", "%s isn't %s." % [c["name"], cond])
	var tx := _begin(state, cmd, ctx, w)
	for tid: Variant in _timers(tx).keys():
		var tm: Dictionary = _timers(tx)[tid]
		if String(tm.get("target", "")) == id and String(tm.get("condition", "")) == cond:
			_put(tx, "timers/%s" % tid, null)
	for pid: Variant in CombatState.prompts(tx.sim).keys():
		var p: Dictionary = CombatState.prompts(tx.sim)[pid]
		if String(p.get("target", "")) == id and String(p.get("kind", "")) == "save_ends":
			_put(tx, "prompts/%s" % pid, null)
	var r := _remove_condition(tx, id, cond)
	if not r.ok:
		return r
	_log(tx, "condition", "%s is no longer %s." % [c["name"], cond], "", bool(c.get("hidden", false)), {"target": id})
	return tx.done()


# ------------------------------------------------------------------------------------------------ attacks and saves

static func _h_attack(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "resolve attacks (players declare theirs, and the DM rolls them)")
	if not ok.ok:
		return ok
	var on := _active(state)
	if not on.ok:
		return on
	var fa := _combatant_or_fail(state, cmd.payload.get("attacker"), "The attacker")
	if not fa.ok:
		return fa
	var ft := _combatant_or_fail(state, cmd.payload.get("target"), "The target")
	if not ft.ok:
		return ft
	var a: Dictionary = fa.value
	var t: Dictionary = ft.value
	var roll := _roll(cmd.payload.get("roll"))
	if roll.is_empty():
		return Result.fail(&"no_roll", "The attack roll is missing. Roll the attack again.")
	var action: Dictionary = cmd.payload.get("action", {}) if cmd.payload.get("action", {}) is Dictionary else {}
	var weapon := _text(action.get("name"), 64, "an attack")
	var within := bool(cmd.payload.get("within_5ft", false))
	var tx := _begin(state, cmd, ctx, w)
	var td := CombatState.derived(tx.sim, t) if CombatState.home(tx.sim, t) == CombatState.HOME_CHARACTER else {}
	var ac := CombatState.ac(tx.sim, t, td)
	var cover := cover_for(tx.sim, a, t, cmd.payload.get("cover"))
	if String(cover["level"]) == "total":
		return Result.fail(&"total_cover", "%s has total cover from %s: a wall is in the way. Move, or pick another target." % [t["name"], a["name"]])
	ac += int(cover["bonus"])
	var against := Conditions.attacked(CombatState.effects(tx.sim, t, td), within)
	var auto_crit := within and not (against.get("auto_crit", []) as Array).is_empty()
	var crit_from := 20
	if bool(roll["crit"]) and int(roll["natural"]) > 0:
		crit_from = int(roll["natural"])
	var judged := CombatRules.judge_attack(int(roll["total"]), int(roll["natural"]), crit_from, ac, auto_crit)
	var hit := bool(judged["hit"])
	var crit := bool(judged["crit"])
	var parts := {}
	var dmg_texts: Array[String] = []
	if hit:
		var mult := clampi(_int(cmd.payload, "multiplier", 1), 1, 2)
		for dv: Variant in cmd.payload.get("damage", []):
			var dr := _roll(dv)
			if dr.is_empty():
				continue
			if crit and not bool(dr["critical"]) and mult == 1 and not bool(cmd.payload.get("crit_rolled", false)):
				return Result.fail(&"not_crit", "That hit is a critical hit, but the damage wasn't rolled as one. Roll the attack again.")
			dmg_texts.append(String(dr["text"]))
			for k: Variant in dr["damage"]:
				parts[str(k)] = int(parts.get(str(k), 0)) + int((dr["damage"] as Dictionary)[k]) * mult
		if parts.is_empty():
			return Result.fail(&"no_damage", "The attack hits, but the damage roll is missing. Roll the attack again.")
	var hidden_roll := bool(cmd.payload.get("hidden", String(a.get("kind", "")) != "pc" and bool(CombatState.setting(state, "hide_monster_rolls"))))
	var secret := bool(cmd.payload.get("secret", false)) or bool(a.get("hidden", false)) or bool(t.get("hidden", false))
	var ac_hidden := bool(t.get("ac_hidden", false))
	# The words for the log line.
	var verb := "lands a critical hit on" if crit else ("hits" if hit else "misses")
	var head := "%s %s %s with %s" % [a["name"], verb, t["name"], weapon]
	var cover_note := "" if String(cover["level"]) == "none" else " with %s" % CombatCover.LABELS[String(cover["level"])]
	var dm_roll := "%d vs AC %d%s" % [int(roll["total"]), ac, cover_note]
	if int(roll["natural"]) == 20 or int(roll["natural"]) == 1:
		dm_roll += " (natural %d)" % int(roll["natural"])
	var public_roll := ""
	if not hidden_roll:
		public_roll = str(int(roll["total"])) + ("" if ac_hidden else " vs AC %d%s" % [ac, cover_note])
		if int(roll["natural"]) == 20 or int(roll["natural"]) == 1:
			public_roll += " (natural %d)" % int(roll["natural"])
	var reason := String(roll["note"])
	var spent := _spend(tx, a, cmd.payload)
	var text := head
	var dm := head + ": " + dm_roll
	if not reason.is_empty():
		dm += " · " + reason
		if not hidden_roll:
			public_roll += (" · " if not public_roll.is_empty() else "") + reason
	var fx := {"kind": "crit" if crit else ("hit" if hit else "miss"), "target": String(t["id"]), "attacker": String(a["id"])}
	if hit:
		var applied := _apply_damage(tx, String(t["id"]), parts, bool(action.get("magical", false)), crit)
		if not applied.ok:
			return applied
		var o: Dictionary = applied.value
		text += (": %s, %s." % [public_roll, o["public"]]) if not public_roll.is_empty() else ": %s." % o["public"]
		dm += ", %s (%s)." % [o["explain"], "; ".join(dmg_texts)]
		if not String(o["status"]).is_empty():
			text += " " + String(o["status"])
			dm += " " + String(o["status"])
		dm += " " + String(o["status_dm"])
		_credit(tx, String(a["id"]), int(o["dealt"]), crit, bool(o["dropped"]))
		fx["amount"] = int(o["dealt"])
		var types: Array = parts.keys()
		types.sort()
		fx["damage_type"] = str(types[0]) if not types.is_empty() else ""
	else:
		text += (" (%s)." % public_roll) if not public_roll.is_empty() else "."
		dm += "."
	if not spent.is_empty():
		dm += " " + spent
	_log(tx, "attack", text, dm, secret, {"actor": String(a["id"]), "target": String(t["id"]), "fx": fx, "hidden_roll": hidden_roll})
	return tx.done()


## Spends what an attack or ability costs: an action-economy pip ("action", "bonus_action", "reaction",
## "attack" = one attack of the Attack action) and a limited use ("key"). Never refuses: the DM rules.
static func _spend(tx: CombatTx, a: Dictionary, payload: Dictionary) -> String:
	var id := String(a["id"])
	var notes: Array[String] = []
	var what := str(payload.get("spend", ""))
	var eco: Dictionary = (a.get("economy", {}) as Dictionary).duplicate()
	if what == "attack":
		if int(eco.get("attacks_left", 0)) > 0:
			eco["attacks_left"] = int(eco["attacks_left"]) - 1
		elif int(eco.get("action", 0)) > 0:
			eco["action"] = int(eco["action"]) - 1
			eco["attacks_left"] = maxi(0, int(payload.get("attacks_per_action", 1)) - 1)
	elif what in ["action", "bonus_action", "reaction"]:
		if int(eco.get(what, 0)) > 0:
			eco[what] = int(eco[what]) - 1
		else:
			notes.append("(%s already used)" % ActionModel.ECONOMY_LABELS.get(what, what))
	if not _same(eco, a.get("economy", {})):
		_cput(tx, id, "economy", eco)
	var key := str(payload.get("key", ""))
	var uses: Dictionary = a.get("uses", {})
	if not key.is_empty() and uses.has(key):
		var u: Dictionary = uses[key]
		var r := ActionModel.use(u)
		if r.ok:
			_cput(tx, id, "uses/%s" % key, r.value)
		else:
			notes.append("(%s: %s)" % [u.get("label", key), r.message])
	var leg := int(payload.get("legendary_cost", 0)) if (payload.get("legendary_cost", 0) is int or payload.get("legendary_cost", 0) is float) else 0
	if leg > 0 and not (a.get("legendary", {}) as Dictionary).is_empty():
		var l: Dictionary = a["legendary"]
		_cput(tx, id, "legendary/used", mini(int(l.get("max", 0)), int(l.get("used", 0)) + leg))
	return " ".join(notes)


static func _h_save(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "resolve saving throws")
	if not ok.ok:
		return ok
	var on := _active(state)
	if not on.ok:
		return on
	var t := _targets(state, cmd.payload.get("targets", []))
	if not t.ok:
		return t
	var ab := str(cmd.payload.get("ability", ""))
	if not CombatRules.ABILITY_NAMES.has(ab):
		return Result.fail(&"bad_ability", "Pick the saving throw: Str, Dex, Con, Int, Wis or Cha.")
	var dc := _int(cmd.payload, "dc")
	if dc < 1 or dc > 40:
		return Result.fail(&"bad_dc", "Give the save DC, from 1 to 40.")
	var on_success := str(cmd.payload.get("on_success", "half"))
	if not on_success in ["half", "none", "negates", "special"]:
		on_success = "half"
	var saves: Dictionary = cmd.payload.get("saves", {}) if cmd.payload.get("saves", {}) is Dictionary else {}
	var label := _text(cmd.payload.get("label"), 64, "the effect")
	var src := CombatState.combatant(state, str(cmd.payload.get("source", "")))
	var tx := _begin(state, cmd, ctx, w)
	var base := {}
	var dmg_texts: Array[String] = []
	for dv: Variant in cmd.payload.get("damage", []):
		var dr := _roll(dv)
		if dr.is_empty():
			continue
		dmg_texts.append(String(dr["text"]))
		for k: Variant in dr["damage"]:
			base[str(k)] = int(base.get(str(k), 0)) + int((dr["damage"] as Dictionary)[k])
	var lr: Array = _ids(cmd.payload.get("legendary_resist", []))
	var on_fail: Array = cmd.payload.get("conditions", []) if cmd.payload.get("conditions", []) is Array else []
	var ab3 := String(CombatRules.ABILITY_NAMES[ab]).left(3)
	var hidden_roll := bool(cmd.payload.get("hidden", false))
	var secret_all := bool(cmd.payload.get("secret", false)) or bool(src.get("hidden", false))
	var total_dealt := 0
	var downed := 0
	var head := "%s: DC %d %s save%s" % [label, dc, ab3, (" (%s)" % ", ".join(dmg_texts)) if not dmg_texts.is_empty() else ""]
	var results_public: Array[String] = []
	var results_dm: Array[String] = []
	for idv: Variant in t.value:
		var id := str(idv)
		var c := _c(tx, id)
		var r := _roll(saves.get(id))
		if r.is_empty():
			return Result.fail(&"no_roll", "%s's saving throw is missing. Roll the saves again." % c["name"])
		var mode := Conditions.roll(CombatState.effects(tx.sim, c), "save." + ab)
		var success := int(r["total"]) >= dc
		var why := ""
		if not (mode["auto_fail"] as Array).is_empty():
			success = false
			why = " (automatically fails: %s)" % ", ".join(PackedStringArray(mode["auto_fail"]))
		elif not (mode["auto_succeed"] as Array).is_empty():
			success = true
			why = " (automatically succeeds)"
		if not success and lr.has(id):
			var l: Dictionary = c.get("legendary_resist", {})
			if not l.is_empty() and int(l.get("used", 0)) < int(l.get("max", 0)):
				success = true
				why = " (Legendary Resistance)"
				_cput(tx, id, "legendary_resist/used", int(l.get("used", 0)) + 1)
		var line_pub := "%s %s" % [c["name"], "succeeds" if success else "fails"]
		var line_dm := "%s %d%s: %s" % [c["name"], int(r["total"]), why, "success" if success else "failure"]
		if not hidden_roll and not bool(c.get("hidden", false)):
			line_pub = "%s %d%s: %s" % [c["name"], int(r["total"]), why, "success" if success else "failure"]
		if not base.is_empty():
			var parts := {}
			for k: Variant in base:
				parts[k] = CombatRules.save_damage(int(base[k]), success, on_success)
			var applied := _apply_damage(tx, id, parts, bool(cmd.payload.get("magical", true)), false)
			if not applied.ok:
				return applied
			var o: Dictionary = applied.value
			line_pub += ", %s" % o["public"]
			line_dm += ", %s" % o["explain"]
			if not String(o["status"]).is_empty():
				line_pub += ". " + String(o["status"]).trim_suffix(".")
				line_dm += ". " + String(o["status"]).trim_suffix(".")
			line_dm += " [%s]" % String(o["status_dm"]).trim_suffix(".")
			total_dealt += int(o["dealt"])
			downed += 1 if bool(o["dropped"]) else 0
		if not success:
			for cv: Variant in on_fail:
				if not (cv is Dictionary):
					continue
				var cond := str((cv as Dictionary).get("condition", ""))
				if cond.is_empty():
					continue
				var added := _add_condition(tx, id, cond, label, 0)
				if added.ok:
					line_pub += ", %s" % cond
					line_dm += ", %s" % cond
					var dur := CombatRules.clean_duration((cv as Dictionary).get("duration", {}), id)
					if dur.ok and String((dur.value as Dictionary)["kind"]) != "until_removed":
						var tid := tx.new_id("tm_")
						var timer := {"id": tid, "target": id, "condition": cond, "source": label}
						timer.merge(dur.value, true)
						_put(tx, "timers/%s" % tid, timer)
		if not bool(c.get("hidden", false)):
			results_public.append(line_pub)
		results_dm.append(line_dm)
	if not src.is_empty():
		_spend(tx, src, cmd.payload)
		_credit(tx, String(src["id"]), total_dealt, false, downed > 0)
	var text := "%s: DC %d %s save. %s." % [label, dc, ab3, "; ".join(results_public)] if not results_public.is_empty() else ""
	_log(tx, "save", text, "%s. %s." % [head, "; ".join(results_dm)], secret_all or results_public.is_empty(),
		{"actor": String(src.get("id", "")), "targets": t.value, "fx": {"kind": "save", "targets": t.value, "damage_type": str(base.keys()[0]) if not base.is_empty() else ""}})
	return tx.done()


# ------------------------------------------------------------------------------------------------ concentration, death

static func _h_concentration_check(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "resolve concentration checks")
	if not ok.ok:
		return ok
	var p: Dictionary = CombatState.prompts(state).get(str(cmd.payload.get("prompt", "")), {})
	if p.is_empty() or String(p.get("kind", "")) != "concentration":
		return Result.fail(&"gone", "That concentration check was already made.")
	var r := _roll(cmd.payload.get("roll"))
	if r.is_empty():
		return Result.fail(&"no_roll", "The Constitution save is missing. Roll it again.")
	var id := String(p.get("target", ""))
	var found := _combatant_or_fail(state, id)
	if not found.ok:
		return found
	var c: Dictionary = found.value
	var tx := _begin(state, cmd, ctx, w)
	_put(tx, "prompts/%s" % p["id"], null)
	var dc := int(p.get("dc", 10))
	var spell := CombatState.concentration(tx.sim, c)
	var spell_name := RulesAdapter.name_of("spell", spell, spell)
	var success := int(r["total"]) >= dc
	var text := "%s %s concentration on %s (DC %d Con save: %d)." % [c["name"], "keeps" if success else "loses", spell_name, dc, int(r["total"])]
	if not success:
		_end_concentration(tx, c)
	_log(tx, "concentration", text, text.trim_suffix(".") + " · " + String(r["text"]) + ".", bool(c.get("hidden", false)),
		{"target": id, "fx": {"kind": "concentration_kept" if success else "concentration_lost", "target": id}})
	return tx.done()


static func _end_concentration(tx: CombatTx, c: Dictionary) -> void:
	if CombatState.home(tx.sim, c) == CombatState.HOME_CHARACTER:
		tx.sub(CharacterModule.CONCENTRATION, {"id": c["character"], "spell": ""})
	else:
		_cput(tx, String(c["id"]), "concentration", "")


static func _h_concentration_set(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "set concentration in a fight")
	if not ok.ok:
		return ok
	var found := _combatant_or_fail(state, cmd.payload.get("target"))
	if not found.ok:
		return found
	var c: Dictionary = found.value
	var spell := _text(cmd.payload.get("spell"), 64)
	var tx := _begin(state, cmd, ctx, w)
	if CombatState.home(state, c) == CombatState.HOME_CHARACTER:
		var r := tx.sub(CharacterModule.CONCENTRATION, {"id": c["character"], "spell": spell})
		if not r.ok:
			return r
	else:
		if String(c.get("concentration", "")) == spell:
			return Result.fail(&"no_change", "Nothing to change.")
		_cput(tx, String(c["id"]), "concentration", spell)
	var sname := RulesAdapter.name_of("spell", spell, spell)
	_log(tx, "concentration", ("%s concentrates on %s." % [c["name"], sname]) if not spell.is_empty() else "%s stops concentrating." % c["name"], "", bool(c.get("hidden", false)))
	return tx.done()


static func _h_prompt_dismiss(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "dismiss reminders")
	if not ok.ok:
		return ok
	var pid := str(cmd.payload.get("prompt", ""))
	if not CombatState.prompts(state).has(pid):
		return Result.fail(&"gone", "That reminder is already gone.")
	var tx := _begin(state, cmd, ctx, w)
	_put(tx, "prompts/%s" % pid, null, "Dismissed a reminder")
	return tx.done()


static func _h_death_save(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "roll death saves with the table's dice")
	if not ok.ok:
		return ok
	var found := _combatant_or_fail(state, cmd.payload.get("target"))
	if not found.ok:
		return found
	var c: Dictionary = found.value
	if not CombatState.is_dying(state, c):
		return Result.fail(&"not_dying", "%s isn't dying, so there's no death save to make." % c["name"])
	var r := _roll(cmd.payload.get("roll"))
	if r.is_empty() or int(r["natural"]) < 1:
		return Result.fail(&"no_roll", "The death save roll is missing. Roll it again.")
	var tx := _begin(state, cmd, ctx, w)
	var done := _death_save(tx, String(c["id"]), r)
	if not done.ok:
		return done
	return tx.done()


## A death save from a d20 (the character module applies the rules: 10+ succeeds, 20 = up with 1 HP, 1 = two
## failures, three of either ends it). The log quotes its outcome.
static func _death_save(tx: CombatTx, id: String, r: Dictionary) -> Result:
	var c := _c(tx, id)
	_drop_prompts(tx, id, "death_save")
	var before := tx.specs.size()
	var res := tx.sub(CharacterModule.DEATH_SAVE, {"id": c["character"], "roll": int(r["natural"])})
	if not res.ok:
		return res
	var what := "%s makes a death save: %d." % [c["name"], int(r["natural"])]
	for i in range(before, tx.specs.size()):
		var p: Dictionary = (tx.specs[i] as Dictionary).get("payload", {})
		if p.has("what"):
			what = String(p["what"])
	var kind := "death_save"
	var fx := {"kind": "death_save", "target": id, "natural": int(r["natural"])}
	_log(tx, kind, what, what.trim_suffix(".") + " (d20: %d)." % int(r["natural"]), bool(c.get("hidden", false)), {"target": id, "fx": fx})
	return Result.success()


static func _h_stabilize(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "stabilize a creature")
	if not ok.ok:
		return ok
	var found := _combatant_or_fail(state, cmd.payload.get("target"))
	if not found.ok:
		return found
	var c: Dictionary = found.value
	var id := String(c["id"])
	var tx := _begin(state, cmd, ctx, w)
	if CombatState.home(state, c) == CombatState.HOME_CHARACTER:
		if not CombatState.is_dying(state, c):
			return Result.fail(&"not_dying", "%s isn't dying." % c["name"])
		var r := tx.sub(CharacterModule.DM_EDIT, {"id": c["character"], "changes": {"sheet/flags/stable": true, "sheet/death_saves": {"successes": 0, "failures": 0}}, "reason": "Stabilized in combat"})
		if not r.ok:
			return r
		_drop_prompts(tx, id, "death_save")
		_log(tx, "stabilize", "%s is stable: unconscious, but no longer dying." % c["name"], "", bool(c.get("hidden", false)), {"target": id})
	else:
		# A monster at 0 HP the DM wants alive: knocked out rather than dead.
		_cput(tx, id, "knock_out", true)
		if bool(c.get("dead", false)):
			_cput(tx, id, "dead", false)
			_add_condition(tx, id, "unconscious", "0 hit points", 0)
		_log(tx, "stabilize", "%s is knocked out, not killed." % c["name"], "", bool(c.get("hidden", false)), {"target": id})
	return tx.done()


# ------------------------------------------------------------------------------------------------ monster uses

static func _h_legendary(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "use legendary actions")
	if not ok.ok:
		return ok
	var found := _combatant_or_fail(state, cmd.payload.get("id"))
	if not found.ok:
		return found
	var c: Dictionary = found.value
	var kind := str(cmd.payload.get("kind", "action"))
	var field := "legendary" if kind == "action" else "legendary_resist"
	var l: Dictionary = c.get(field, {})
	if l.is_empty():
		return Result.fail(&"none", "%s has no %s." % [c["name"], "legendary actions" if kind == "action" else "Legendary Resistance"])
	var n := _int(cmd.payload, "n", 1)
	var used := int(l.get("used", 0)) + n
	if used > int(l.get("max", 0)):
		return Result.fail(&"no_uses", "%s has no %s left%s." % [c["name"], "legendary actions" if kind == "action" else "Legendary Resistance", " this round" if kind == "action" else " today"])
	if used < 0:
		return Result.fail(&"no_change", "Nothing to give back.")
	var tx := _begin(state, cmd, ctx, w)
	_cput(tx, String(c["id"]), field + "/used", used)
	var what := _text(cmd.payload.get("name"), 64)
	if n > 0:
		var line := ("%s uses a legendary action%s." % [c["name"], (": " + what) if not what.is_empty() else ""]) if kind == "action" else "%s uses Legendary Resistance to succeed." % c["name"]
		_log(tx, "legendary", line, line.trim_suffix(".") + " (%d/%d used)." % [used, int(l.get("max", 0))], bool(c.get("hidden", false)))
	return tx.done()


static func _h_uses(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "change a monster's uses")
	if not ok.ok:
		return ok
	var found := _combatant_or_fail(state, cmd.payload.get("id"))
	if not found.ok:
		return found
	var c: Dictionary = found.value
	var key := str(cmd.payload.get("key", ""))
	var u: Dictionary = (c.get("uses", {}) as Dictionary).get(key, {})
	if u.is_empty():
		return Result.fail(&"no_use", "%s has no limited use called \"%s\"." % [c["name"], key])
	var used := clampi(_int(cmd.payload, "used"), 0, int(u.get("max", 1)))
	if used == int(u.get("used", 0)):
		return Result.fail(&"no_change", "Nothing to change.")
	var after := u.duplicate()
	after["used"] = used
	var tx := _begin(state, cmd, ctx, w)
	_cput(tx, String(c["id"]), "uses/%s" % key, after, "%s: %s %s" % [c["name"], u.get("label", key), "used" if used > 0 else "ready"])
	return tx.done()


static func _h_recharge(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "roll recharges")
	if not ok.ok:
		return ok
	var found := _combatant_or_fail(state, cmd.payload.get("id"))
	if not found.ok:
		return found
	var c: Dictionary = found.value
	var key := str(cmd.payload.get("key", ""))
	var u: Dictionary = (c.get("uses", {}) as Dictionary).get(key, {})
	if u.is_empty() or String(u.get("recharge", "")) != "recharge_roll":
		return Result.fail(&"no_use", "That ability doesn't recharge on a die roll.")
	var r := _roll(cmd.payload.get("roll"))
	var d6 := int(r.get("total", 0))
	if d6 < 1 or d6 > 6:
		return Result.fail(&"no_roll", "The recharge roll is missing. Roll a d6 again.")
	var tx := _begin(state, cmd, ctx, w)
	var after := ActionModel.recharge_roll(u, d6)
	_cput(tx, String(c["id"]), "uses/%s" % key, after)
	_log(tx, "recharge", "", "%s rolls %d to recharge %s: %s." % [c["name"], d6, u.get("label", key), "recharged!" if ActionModel.remaining(after) > 0 else "not yet"], true)
	return tx.done()


static func _h_settings(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "change the fight's settings")
	if not ok.ok:
		return ok
	var key := str(cmd.payload.get("key", ""))
	if not SETTING_KEYS.has(key):
		return Result.fail(&"bad_setting", "There's no battle setting called \"%s\"." % key)
	var tx := _begin(state, cmd, ctx, w)
	if not (CombatState.root(state).get("settings") is Dictionary):
		_put(tx, "settings", CombatState.DEFAULT_SETTINGS.duplicate())
	_put(tx, "settings/%s" % key, bool(cmd.payload.get("value", false)), "Battle setting: %s %s" % [key.replace("_", " "), "on" if bool(cmd.payload.get("value", false)) else "off"])
	if tx.specs.is_empty():
		return Result.fail(&"no_change", "Nothing to change.")
	return tx.done()


# ------------------------------------------------------------------------------------------------ grapple and shove

const SIZES: Array[String] = ["tiny", "small", "medium", "large", "huge", "gargantuan"]
const CONTEST_KINDS := {"grapple": "grapples", "shove_prone": "shoves %s prone", "shove_away": "shoves %s 5 feet away"}


static func _h_contest(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "roll a grapple or a shove")
	if not ok.ok:
		return ok
	var on := _active(state)
	if not on.ok:
		return on
	var fa := _combatant_or_fail(state, cmd.payload.get("attacker"), "The attacker")
	if not fa.ok:
		return fa
	var ft := _combatant_or_fail(state, cmd.payload.get("target"), "The target")
	if not ft.ok:
		return ft
	var a: Dictionary = fa.value
	var t: Dictionary = ft.value
	var kind := str(cmd.payload.get("kind", ""))
	if not CONTEST_KINDS.has(kind):
		return Result.fail(&"bad_kind", "Pick a grapple, or a shove (prone or 5 feet away).")
	if String(a["id"]) == String(t["id"]):
		return Result.fail(&"self", "A creature can't grapple or shove itself.")
	var sa := SIZES.find(CombatState.size_of(state, a))
	var st := SIZES.find(CombatState.size_of(state, t))
	if sa >= 0 and st >= 0 and st > sa + 1:
		return Result.fail(&"too_big", "%s is too big: you can grapple or shove a creature at most one size larger than you." % t["name"])
	var ra := _roll(cmd.payload.get("roll"))
	var rd := _roll(cmd.payload.get("defend_roll"))
	if ra.is_empty() or rd.is_empty():
		return Result.fail(&"no_roll", "Both checks are needed. Roll the contest again.")
	var skill := str(cmd.payload.get("defend_skill", "athletics"))
	if not (skill in ["athletics", "acrobatics"]):
		skill = "athletics"
	var won := int(ra["total"]) > int(rd["total"])  # a tie leaves things as they were
	var tx := _begin(state, cmd, ctx, w)
	var spent := _spend(tx, a, {"spend": "attack", "attacks_per_action": int(cmd.payload.get("attacks_per_action", 1))})
	var verb := String(CONTEST_KINDS[kind])
	var did := ("%s %s" % [a["name"], verb % t["name"]]) if verb.contains("%s") else "%s %s %s" % [a["name"], verb, t["name"]]
	var nums := "Athletics %d vs %s %d" % [int(ra["total"]), skill.capitalize(), int(rd["total"])]
	var text := ""
	if won:
		text = "%s (%s)." % [did, nums]
		match kind:
			"grapple":
				var r := _add_condition(tx, String(t["id"]), "grappled", String(a["name"]), 0)
				if not r.ok:
					return r
			"shove_prone":
				var r := _add_condition(tx, String(t["id"]), "prone", String(a["name"]), 0)
				if not r.ok:
					return r
			"shove_away":
				text += " Move its token 5 feet."
	else:
		var tried := "grapple" if kind == "grapple" else "shove"
		text = "%s tries to %s %s and fails (%s)." % [a["name"], tried, t["name"], nums]
	var secret := bool(a.get("hidden", false)) or bool(t.get("hidden", false))
	_log(tx, "contest", text, text + ((" " + spent) if not spent.is_empty() else ""), secret,
		{"actor": String(a["id"]), "target": String(t["id"]), "fx": {"kind": kind if won else "contest_failed", "target": String(t["id"])}})
	return tx.done()


# ------------------------------------------------------------------------------------------------ events

static func _root_mut(state: Dictionary) -> Dictionary:
	var r: Variant = state.get(ROOT)
	if not (r is Dictionary):
		state[ROOT] = CombatState.blank()
	return state[ROOT]


static func _write(root: Dictionary, path: String, value: Variant) -> void:
	var keys := path.split("/", false)
	var node: Dictionary = root
	for i in range(keys.size() - 1):
		var k := keys[i]
		if not (node.get(k) is Dictionary):
			node[k] = {}
		node = node[k]
	var last := keys[keys.size() - 1]
	if value == null:
		node.erase(last)
	else:
		node[last] = _copy(value)


static func _reduce_changed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	for s: Variant in e.payload.get("set", []):
		var row: Array = s
		var path := str(row[0])
		var after: Variant = row[2]
		if path.is_empty():
			state[ROOT] = (after as Dictionary).duplicate(true) if after is Dictionary else CombatState.blank()
		else:
			_write(_root_mut(state), path, after)
	return PackedStringArray([ROOT])


static func _invert_changed(e: GameEvent) -> Array:
	var rows: Array = []
	var list: Array = e.payload.get("set", [])
	for i in range(list.size() - 1, -1, -1):
		var row: Array = list[i]
		rows.append([row[0], _copy(row[2]), _copy(row[1])])
	return [{"type": CHANGED, "payload": {"set": rows, "what": String(e.payload.get("what", ""))}}]


## Undo and redo replay these later: refuse when the battle has moved on in a way that would clash.
static func _guard_changed(state: Dictionary, e: GameEvent) -> Result:
	var root := CombatState.root(state)
	for s: Variant in e.payload.get("set", []):
		var row: Array = s
		var path := str(row[0])
		var now: Variant = root if path.is_empty() else StateStore.read(root, path, null)
		if not _same(now, row[1]):
			return Result.fail(&"changed", "the fight has changed since then.")
	return Result.success()


static func _reduce_logged(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var root := _root_mut(state)
	var log: Array = root.get_or_add("log", [])
	var entry: Dictionary = (e.payload.get("entry", {}) as Dictionary).duplicate(true)
	if not entry.has("tx"):
		entry["tx"] = e.tx
	log.append(entry)
	while log.size() > MAX_LOG:
		log.pop_front()
	return PackedStringArray([ROOT])


static func _reduce_unlogged(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var root := _root_mut(state)
	var log: Array = root.get("log", [])
	var id := str(e.payload.get("id", ""))
	for i in range(log.size() - 1, -1, -1):
		if String((log[i] as Dictionary).get("id", "")) == id:
			log.remove_at(i)
			break
	return PackedStringArray([ROOT])


static func _invert_logged(e: GameEvent) -> Array:
	var entry: Dictionary = e.payload.get("entry", {})
	return [{"type": UNLOGGED, "payload": {"id": String(entry.get("id", "")), "entry": entry}}]


static func _invert_unlogged(e: GameEvent) -> Array:
	return [{"type": LOGGED, "payload": {"entry": e.payload.get("entry", {})}}]


## The words for history, undo and rewind: always the public text, so nothing hidden leaks into a label.
static func _describe(e: GameEvent) -> String:
	match e.type:
		LOGGED, UNLOGGED:
			var entry: Dictionary = e.payload.get("entry", {})
			if bool(entry.get("secret", false)) or String(entry.get("text", "")).is_empty():
				return "A hidden step in the fight"
			return String(entry.get("text", ""))
	var what := String(e.payload.get("what", ""))
	return what if not what.is_empty() else "Changed the fight"
