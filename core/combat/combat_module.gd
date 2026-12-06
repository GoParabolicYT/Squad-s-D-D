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
##                         lair: true makes the lair's row (initiative 20, losing ties); troop?: N (a squad of N of the
##                         monster: pooled HP, attacks by strength, D6-SYS-06); object: true, threshold?,
##                         link? {map, coll ("props" | "walls"), id}: a door, prop or wall to break (CombatObjects)
##   combat.end            {}
##   combat.combatant.add  {combatants: [spec]}             mid-fight
##   combat.combatant.remove {id}
##   combat.combatant.update {id, patch: {name, hidden, ac, ac_hidden, hp_visible, init, knock_out, concentration,
##                         objective_hp (a set piece ends when its HP falls to this: D5-SYS-04; 0 = none),
##                         phase_hp (a boss changes when its HP falls to this: D7-SYS-08; 0 = none; "phase" counts up),
##                         ally (a monster or NPC on the heroes' side, D6-SYS-03: sides change mid-fight),
##                         rides (a mount's id, "" to get down: D7-SYS-09), controlled (the mount moves on its rider's turn)}}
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
## An on-hit rider's save rolled after the attack (its prompt): payload {prompt, roll}, {prompt, result: "fail" |
## "success"} (rolled at the table, entered by hand) or {prompt, skip: true}.
const RIDER := &"combat.rider"
## A class feature in the fight (D2-SYS-12): payload {actor, kind: "sneak_attack" | "divine_smite" | "lay_on_hands",
## target, roll? (the extra damage, rolled by the runner), type? (Sneak Attack's damage type), slot_level? (smite),
## amount? (Lay on Hands)}.
const FEATURE := &"combat.feature"
## A standard action as a turn state (D2-SYS-52/53): payload {id, action: "dodge" | "disengage" | "dash" | "hide" |
## "help", target? (Help: the ally), spend? ("action" default, "bonus_action" for Cunning Action / Nimble Escape),
## roll? (Hide: the Stealth check), off?: true (the DM clears the state)}.
const STANDARD := &"combat.standard"
## A spell cast (D2-SYS-13): the slot, the action, concentration, then what it does in the same step (one undo).
## {caster, spell, level (0: a cantrip), spend, targets, attacks?: [attack payloads], save?: save payload,
##  darts?: {id: [roll]}, heal?: {id: roll}, sleep?: roll}
const CAST := &"combat.cast"
## Standing up from prone (D2-SYS-81): {id, force?}: costs half its speed from what's left this turn; a player
## without enough movement is refused, the DM can force it.
const STAND := &"combat.stand_up"
## Sleepers and alarms (D2-SYS-85, D3-SYS-02): {ids: [combatant]} or {group}, reveal?: bool, why?: text. Every
## sleeper named wakes (a combatant that joined with "asleep", or one Sleep put down); with "reveal", every hidden
## one joins openly too (an alarm). Damage wakes a sleeper by itself.
const WAKE := &"combat.wake"
## The fight's XP (D3-SYS-13), once it's over: the defeated monsters' XP split over the heroes who fought, through
## character.xp.award, in one step with the fight's "xp_awarded" mark (one Undo takes both back). {}
const AWARD := &"combat.award_xp"
## Chases (D2-SYS-61, CombatChase): {op: "start", quarry: [ids], pursuers?: [ids] (default: everyone else still
## up), lead?: ft (30)} | {op: "move", id, dash?: bool, roll?: the DC 10 Constitution check once the free Dashes
## are spent} | {op: "shift", id, ft} (a complication's gain or loss) | {op: "complication", id, roll: d20, pick:
## d8} | {op: "drop", id} (caught, or gives up) | {op: "end"}.
const CHASE := &"combat.chase"
## Bouts (D4-SYS-17), in a non-lethal fight: {op: "yield", id} (the DM, or whoever plays it) | {op: "ring_out", id}
## (the DM) take a combatant out of the bout, and the turn engine passes it by; {op: "back", id} brings it back in;
## {op: "restore"} (the DM) puts everyone back as the bout found them ("bout_hp", noted when it went non-lethal):
## hit points, no knock-outs, nobody out, ready for the next bout.
const BOUT := &"combat.bout"
## Clocks (D5-SYS-10, CombatClocks): {op: "add", name, stages (1-12), every? (rounds per stage, 1), effects?:
## [what each stage brings], visible?: bool (players read its lines)} | {op: "push", id, by: -1 (disrupted: back a
## stage) or +1} | {op: "remove", id}. Each new round moves every running clock on.
## Skill challenges (D5-SYS-03) ride on the clocks: {op: "add", kind: "challenge", name, need (successes, 1-12),
## fails (failures it can take, 1-12), visible?} and {op: "mark", id, result: "success" | "failure"}.
const CLOCK := &"combat.clock"
## Shapechanging (D7-SYS-23): {op: "swap", id, monster} gives a monster or NPC another stat block at that form's
## full HP (its own is kept in "shape_from"); {op: "revert", id} puts its own back at the HP it had. At 0 HP in
## another form it drops back into its own, and the rest of the blow carries over. The DM's; heroes' Wild Shape
## lives on their sheets.
const SHAPE := &"combat.shape"
## What a form changes (a combatant's stat-block fields).
const FORM_FIELDS: Array[String] = ["monster", "stat", "ac", "ac_text", "dex", "speed", "uses", "legendary", "legendary_resist"]
const STANDARD_ACTIONS := {"dodge": "dodging", "disengage": "disengaged", "hide": "hidden", "help": "helped", "dash": ""}

const CHANGED := &"combat.state.changed"
const LOGGED := &"combat.log.added"
const UNLOGGED := &"combat.log.removed"

const ROOT := CombatState.ROOT
const MAX_COMBATANTS := 60
const MAX_TARGETS := 40
const MAX_NAME := 48
const MAX_LOG := 2000
const HP_VISIBILITY: Array[String] = ["dm", "owner", "party", "all"]
const SETTING_KEYS: Array[String] = ["hide_monster_ac", "hide_monster_rolls", "hide_monster_hp", "prompt_riders", "surprise_check", "auto_traits", "nonlethal",
	"truce"]
const ECONOMY_KEYS: Array[String] = ["action", "bonus_action", "reaction", "movement", "object_interaction", "attacks_left"]


static func register(reg: ActionRegistry) -> void:
	var w: WeakRef = weakref(reg)  # the handlers reach other modules' handlers through the registry, without a cycle
	var table: Dictionary[StringName, Callable] = {
		START: _h_start, END: _h_end, ADD: _h_add, REMOVE: _h_remove, UPDATE: _h_update, MOVE: _h_move, NEXT: _h_next,
		DELAY: _h_delay, UNDELAY: _h_undelay, READY: _h_ready, ECONOMY: _h_economy, ATTACK: _h_attack, SAVE: _h_save,
		DAMAGE: _h_damage, HEAL: _h_heal, TEMP_HP: _h_temp, CONDITION_ADD: _h_condition_add, CONDITION_REMOVE: _h_condition_remove,
		CONCENTRATION_CHECK: _h_concentration_check, CONCENTRATION_SET: _h_concentration_set, PROMPT_DISMISS: _h_prompt_dismiss,
		DEATH_SAVE: _h_death_save, STABILIZE: _h_stabilize, LEGENDARY: _h_legendary, USES: _h_uses, RECHARGE: _h_recharge,
		SETTINGS: _h_settings, CONTEST: _h_contest, RIDER: _h_rider, FEATURE: _h_feature, STANDARD: _h_standard, CAST: _h_cast,
		STAND: _h_stand, WAKE: _h_wake, AWARD: _h_award, CHASE: _h_chase, BOUT: _h_bout, CLOCK: _h_clock, SHAPE: _h_shape,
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
## becomes the viewer's projection of what it touched (CombatView.project_rows: a small delta, no befores, no
## undo label), so a turn change costs each player a few hundred bytes, not a fresh snapshot. Only replacing the
## whole fight (starting one, or undoing that) asks for a snapshot (null).
static func project_event(e: Dictionary, viewer: Dictionary, state: Dictionary) -> Variant:
	if CombatView.is_dm(viewer):
		return e
	var type := StringName(str(e.get("type", "")))
	if type == CHANGED:
		var payload0: Dictionary = e.get("payload", {}) if e.get("payload") is Dictionary else {}
		var rows: Variant = CombatView.project_rows(state, viewer, payload0.get("set", []) if payload0.get("set") is Array else [])
		if rows == null:
			return null
		var ev := e.duplicate()
		ev["payload"] = {"set": rows, "what": ""}
		return ev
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
	# D2-SYS-79: whoever controls the hero right now (TableLobby.can_control through the host's hooks: its player
	# while here, a stand-in the DM named, the DM). Without a lobby, the owner.
	var says := _control(state, ctx.actor, c)
	if says == CharacterModule.CONTROL_YES:
		return Result.success()
	if says == CharacterModule.CONTROL_NO:
		return Result.fail(&"not_controlling", "You can't act for %s right now: the DM (or a stand-in the DM chose) is playing them." % String(c.get("name", "them")))
	if not String(c.get("owner", "")).is_empty() and String(c.get("owner", "")) == ctx.actor:
		return Result.success()
	return Result.fail(&"not_yours", "That's %s's to change, or the DM's." % String(c.get("name", "someone else")))


## The lobby's verdict on `actor` acting for combatant `c` (CharacterModule.CONTROL_*): a hero with a sheet asks
## the character module's hook, a hero's token the table's; CONTROL_UNKNOWN when neither knows (no lobby).
static func _control(state: Dictionary, actor: String, c: Dictionary) -> int:
	if not String(c.get("character", "")).is_empty() and CharacterModule.control.is_valid():
		var rec := CombatState.character_of(state, c)
		if not rec.is_empty():
			return int(CharacterModule.control.call(actor, rec))
	var tok := CombatState.token_of(state, c)
	if not tok.is_empty() and not TokenModule.hero_of(tok).is_empty() and TablePermissions.control.is_valid():
		var v: Variant = TablePermissions.control.call(actor, TokenModule.hero_of(tok))
		if v is bool:
			return CharacterModule.CONTROL_YES if bool(v) else CharacterModule.CONTROL_NO
	return CharacterModule.CONTROL_UNKNOWN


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


## Damage parts on a log line's fx ({type, amount, tag} rows from _apply_damage's outcome), with what the
## floating numbers read: resisted, immune, vulnerable (bools) and absorbed (temp HP soaked).
static func _fx_parts(fx: Dictionary, o: Dictionary) -> void:
	if int(o.get("absorbed", 0)) > 0:
		fx["absorbed"] = int(o["absorbed"])  # temporary HP soaked by the hit
	var rows: Variant = o.get("parts")
	if not (rows is Array):
		return
	var list: Array = []
	for r: Variant in rows:
		var rd: Dictionary = r
		list.append({"type": String(rd.get("type", "")), "amount": int(rd.get("amount", 0)), "tag": String(rd.get("tag", ""))})
		var tag := String(rd.get("tag", ""))
		if not tag.is_empty():
			fx[tag] = true
	fx["parts"] = list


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
		# A flier's movement budget is its best speed (a specter: walk 0, fly 50); its token stays on the ground.
		var spd: Dictionary = st.get("speed", {}) if st.get("speed") is Dictionary else {}
		rec["speed"] = maxi(MonsterStats.walk_speed(st), int(spd.get("fly", 0)))
		rec["uses"] = MonsterStats.uses(st)
		rec["legendary"] = MonsterStats.legendary(st)
		rec["legendary_resist"] = MonsterStats.legendary_resistance(st)
		if name.is_empty():
			name = str(st.get("name", mid))
	if spec.has("kind") and CombatState.KINDS.has(str(spec["kind"])) and chr.is_empty():
		rec["kind"] = str(spec["kind"])
	if bool(spec.get("ally", false)) and chr.is_empty():
		rec["ally"] = true  # on the heroes' side (D6-SYS-03): Pack Tactics, flanking help and the AI follow it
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
	# An object to break (D3-SYS-05): a door, a crate, a wall. It never takes a turn; at 0 HP it breaks.
	if bool(spec.get("object", false)) and chr.is_empty() and mid.is_empty():
		var lk := CombatObjects.check_link(state, spec.get("link"))
		if not lk.ok:
			return lk
		if _int(spec, "hp") <= 0:
			return Result.fail(&"no_hp", "Give the object its hit points.")
		rec["object"] = true
		rec["kind"] = "npc"
		rec["threshold"] = clampi(_int(spec, "threshold"), 0, 100)
		if not (lk.value as Dictionary).is_empty():
			rec["link"] = lk.value
		var eng := CombatObjects.clean_engine(spec.get("engine"))
		if not eng.is_empty():
			rec["engine"] = eng  # a siege engine (D6-SYS-08): the DM fires it for its crew
		rec["init"] = 0
		rec["init_text"] = "An object: it never takes a turn."
		rec["tiebreak"] = -2000
		rec["dex"] = 1
		rec["speed"] = 0
		if name.is_empty():
			name = "Object"
	rec["name"] = name if not name.is_empty() else "Combatant"
	if bool(spec.get("asleep", false)) and String(rec["kind"]) != "pc":
		rec["asleep"] = true  # joins unconscious (START / ADD add the condition): damage, noise or an alarm wakes it
	if String(rec["kind"]) != "pc":
		rec["ac_hidden"] = bool(CombatState.setting(state, "hide_monster_ac")) if not spec.has("ac_hidden") else bool(spec["ac_hidden"])
		rec["hp_visible"] = "dm" if bool(CombatState.setting(state, "hide_monster_hp")) else "all"
	var vis := str(spec.get("hp_visible", rec["hp_visible"]))
	rec["hp_visible"] = vis if HP_VISIBILITY.has(vis) else String(rec["hp_visible"])
	rec["economy"] = ActionModel.new_turn(int(rec["speed"]))
	# Surprised (2014 rule, the "surprise" toggle): it loses its first turn and can't react until that turn
	# would have ended. Under the 2024 rule it rolled initiative with disadvantage instead (the runner did).
	if bool(spec.get("surprised", false)) and loses_first_turn():
		rec["surprised"] = true
		(rec["economy"] as Dictionary)["reaction"] = 0
	# HP for monsters and NPCs: the token's, else the combatant's own.
	# A troop (D6-SYS-06): N of the monster as one row, their hit points pooled.
	var troop_n := clampi(_int(spec, "troop"), 0, CombatState.MAX_TROOP) if rec.has("stat") and chr.is_empty() else 0
	if troop_n > 1:
		rec["troop"] = {"size": troop_n, "hp_each": maxi(1, MonsterStats.hp_average(rec["stat"]))}
	if String(rec["kind"]) != "pc":
		var one := MonsterStats.hp_average(rec.get("stat", {})) if rec.has("stat") else 0
		var mx := _int(spec, "hp", one * troop_n if troop_n > 1 else one)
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
		# A monster from the compendium with "place": its own token on the map first (D2-SYS-03).
		if sd.get("place") is Dictionary and not (sd.get("token") is Dictionary and not (sd["token"] as Dictionary).is_empty()):
			var placed := _place_token(tx, sd, sd["place"])
			if not placed.ok:
				return placed
			sd = sd.duplicate()
			sd["token"] = placed.value
		var b := build(tx.sim, sd, tx.new_id("cb_"))
		if not b.ok:
			return b
		out.append(b.value)
	return Result.success(out)


## Puts a token on the map for a combatant spec with "place": {map, at: [x, y] (cells), model?, size?}.
## Through the token module's own command, so its checks and undo are the table's. Returns the token ref.
static func _place_token(tx: CombatTx, sd: Dictionary, place: Dictionary) -> Result:
	var map_id := str(place.get("map", ""))
	var stat := MonsterStats.entry(str(sd.get("monster", "")))
	var size := str(place.get("size", str(stat.get("size", "medium")).to_lower()))
	var tok := {"id": tx.new_id("ct_"), "name": _text(sd.get("name"), MAX_NAME, str(stat.get("name", "Monster"))), "at": place.get("at"),
		"model": _text(place.get("model"), 256), "model_key": _text(place.get("model_key"), 64), "size": size, "hidden": bool(sd.get("hidden", false)), "hp_visible": "dm", "color": "c94f3c"}
	var r := tx.sub(TokenModule.CREATE, {"map": map_id, "token": tok})
	if not r.ok:
		return r
	for spec: Variant in r.value:
		var item: Variant = ((spec as Dictionary).get("payload", {}) as Dictionary).get("item")
		if String((spec as Dictionary).get("type", "")) == String(TableModule.ITEM_ADDED) and item is Dictionary:
			return Result.success({"map": map_id, "id": String((item as Dictionary)["id"])})
	return Result.fail(&"no_token", "Lantern couldn't put that token on the map.")


## A combatant hidden or revealed in the order: its token on the map follows (players never see a hidden one).
static func _sync_token_hidden(tx: CombatTx, c: Dictionary, hidden: bool) -> void:
	var ref := CombatState.token_ref(c)
	if ref.is_empty() or String(c.get("kind", "")) == "pc":
		return
	var tok := CombatState.token_of(tx.sim, c)
	if tok.is_empty() or bool(tok.get("hidden", false)) == hidden:
		return
	tx.sub(TokenModule.UPDATE, {"map": ref["map"], "id": ref["id"], "patch": {"hidden": hidden}})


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
	_fall_asleep(tx, built.value)
	if bool(settings.get("nonlethal", false)):
		_put(tx, "bout_hp", _bout_hp(tx))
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


# ------------------------------------------------------------------------------------------------ chases

static func _h_chase(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var on := _active(state)
	if not on.ok:
		return on
	var op := str(cmd.payload.get("op", ""))
	var id := str(cmd.payload.get("id", ""))
	var c := CombatState.combatant(state, id)
	if op == "move":
		if c.is_empty():
			return Result.fail(&"no_combatant", "Who runs?")
		var mine := _dm_or_owner(state, ctx, c)
		if not mine.ok:
			return mine
	else:
		var ok := _dm(ctx, "run the chase")
		if not ok.ok:
			return ok
	var tx := _begin(state, cmd, ctx, w)
	match op:
		"start":
			var quarry := _ids(cmd.payload.get("quarry"))
			if quarry.is_empty():
				return Result.fail(&"no_quarry", "Tick who flees first.")
			var chasers := _ids(cmd.payload.get("pursuers"))
			if chasers.is_empty():
				for v: Variant in CombatState.in_order(state):
					var o: Dictionary = v
					if not quarry.has(String(o["id"])) and not CombatState.is_defeated(state, o) and not bool(o.get("lair", false)):
						chasers.append(String(o["id"]))
			if chasers.is_empty():
				return Result.fail(&"no_pursuers", "Nobody is left to give chase.")
			var lead := clampi(_int(cmd.payload, "lead", 30), 0, 1000)
			var rows := {}
			for q: Variant in quarry:
				rows[str(q)] = {"ft": lead, "dashes": 0, "side": "quarry"}
			for p: Variant in chasers:
				rows[str(p)] = {"ft": 0, "dashes": 0, "side": "pursuer"}
			_put(tx, "chase", {"rows": rows, "lead": lead})
			_log(tx, "chase", "A chase! %s flee%s with a %d ft head start; %s give chase." % [", ".join(_public_names(tx, quarry, false)),
				"s" if quarry.size() == 1 else "", lead, ", ".join(_public_names(tx, chasers, false))])
		"move":
			var r := CombatChase.row(state, id)
			if r.is_empty():
				return Result.fail(&"not_running", "%s isn't in the chase." % c["name"])
			var dash := bool(cmd.payload.get("dash", false))
			var ft := CombatState.speed(state, c) * (2 if dash else 1)
			var note := ""
			if dash:
				var free := CombatChase.free_dashes(state, c)
				if int(r["dashes"]) >= free:
					var roll := _roll(cmd.payload.get("roll"))
					if roll.is_empty():
						return Result.fail(&"no_roll", "Past its free Dashes: roll the DC %d Constitution check." % CombatChase.DASH_DC)
					if int(roll["total"]) < CombatChase.DASH_DC:
						_exhaust(tx, id)
						note = " Constitution %d: one more level of exhaustion." % int(roll["total"])
					else:
						note = " Constitution %d: it keeps going." % int(roll["total"])
				else:
					note = " (free Dash %d of %d)" % [int(r["dashes"]) + 1, free]
				_put(tx, "chase/rows/%s/dashes" % id, int(r["dashes"]) + 1)
			_put(tx, "chase/rows/%s/ft" % id, int(r["ft"]) + ft)
			_log(tx, "chase", "%s %s %d ft.%s" % [c["name"], "dashes" if dash else "runs", ft, note], "", bool(c.get("hidden", false)), {"actor": id})
		"shift":
			var r := CombatChase.row(state, id)
			if r.is_empty():
				return Result.fail(&"not_running", "Pick someone in the chase.")
			var by := clampi(_int(cmd.payload, "ft", 0), -1000, 1000)
			if by == 0:
				return Result.fail(&"no_change", "Enter the feet gained or lost.")
			_put(tx, "chase/rows/%s/ft" % id, maxi(0, int(r["ft"]) + by))
			_log(tx, "chase", "%s %s %d ft." % [c.get("name", "Someone"), "gains" if by > 0 else "loses", absi(by)], "", bool(c.get("hidden", false)), {"actor": id})
		"complication":
			if CombatChase.row(state, id).is_empty():
				return Result.fail(&"not_running", "Pick someone in the chase.")
			var d20 := _roll(cmd.payload.get("roll"))
			var pick := _roll(cmd.payload.get("pick"))
			if d20.is_empty():
				return Result.fail(&"no_roll", "Roll the d20 for a complication.")
			if int(d20["total"]) > CombatChase.COMPLICATION_ON:
				_log(tx, "chase", "%s: no complication (%d)." % [c.get("name", "Someone"), int(d20["total"])], "", bool(c.get("hidden", false)), {"actor": id})
			else:
				var n := CombatChase.COMPLICATIONS.size()
				var k := posmod(int(pick.get("total", 1)) - 1, n)
				_log(tx, "chase", "%s: complication! %s" % [c.get("name", "Someone"), CombatChase.COMPLICATIONS[k]], "", bool(c.get("hidden", false)), {"actor": id})
		"drop":
			if CombatChase.row(state, id).is_empty():
				return Result.fail(&"not_running", "Pick someone in the chase.")
			_put(tx, "chase/rows/%s" % id, null)
			_log(tx, "chase", "%s is out of the chase." % c.get("name", "Someone"), "", bool(c.get("hidden", false)), {"actor": id})
			if CombatChase.chase(tx.sim).get("rows", {}) is Dictionary and (CombatChase.chase(tx.sim)["rows"] as Dictionary).is_empty():
				_put(tx, "chase", null)
		"end":
			if not CombatChase.is_on(state):
				return Result.fail(&"no_chase", "There's no chase on.")
			_put(tx, "chase", null)
			_log(tx, "chase", "The chase is over.")
		_:
			return Result.fail(&"bad_op", "Start, move, shift, complication, drop or end.")
	return tx.done()


## One more level of exhaustion (a Dash past the free ones): a hero's sheet counts it; a monster's own record
## keeps the level on its condition.
static func _exhaust(tx: CombatTx, id: String) -> void:
	var c := _c(tx, id)
	if CombatState.home(tx.sim, c) == CombatState.HOME_CHARACTER or CombatState.home(tx.sim, c) == CombatState.HOME_TOKEN:
		_add_condition(tx, id, "exhaustion", "Chase", 0)
		return
	var list: Array = (c.get("conditions", []) as Array).duplicate(true)
	var found := false
	for v: Variant in list:
		var e: Dictionary = v
		if String(e.get("id", "")) == "exhaustion":
			e["level"] = mini(6, int(e.get("level", 1)) + 1)
			found = true
	if not found:
		list.append({"id": "exhaustion", "source": "Chase", "level": 1})
	_cput(tx, id, "conditions", list)


static func _h_award(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "award XP")
	if not ok.ok:
		return ok
	var root := CombatState.root(state)
	if bool(root.get("active", false)) or not bool(root.get("ended", false)):
		return Result.fail(&"not_over", "End the fight first: its XP comes from the creatures defeated.")
	if int(root.get("xp_awarded", 0)) > 0:
		return Result.fail(&"already", "This fight's XP was already awarded (%d each)." % int(root["xp_awarded"]))
	var sum := CombatView.summary(state)
	var each := int(sum["xp_each"])
	var amounts := {}
	for c: Dictionary in CombatState.in_order(state):
		if String(c.get("kind", "")) == "pc" and not String(c.get("character", "")).is_empty():
			amounts[String(c["character"])] = each
	if each <= 0 or amounts.is_empty():
		return Result.fail(&"no_xp", "Nobody here earned XP: no monster was defeated, or no hero fought.")
	var tx := _begin(state, cmd, ctx, w)
	var r := tx.sub(CharacterModule.XP_AWARD, {"amounts": amounts, "reason": "Battle: %s" % String(root.get("name", "Battle"))})
	if not r.ok:
		return r
	_put(tx, "xp_awarded", each)
	_log(tx, "xp", "The party earns %d XP each (%d XP from the defeated, shared by %d)." % [each, int(sum["xp"]), amounts.size()])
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
	_fall_asleep(tx, built.value)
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


# ------------------------------------------------------------------------------------------------ sleepers and alarms

## Combatants that joined asleep ("asleep" on the spec): unconscious until damage, noise or an alarm wakes them.
static func _fall_asleep(tx: CombatTx, built: Variant) -> void:
	for b: Variant in built:
		var rec: Dictionary = (b as Dictionary)["record"]
		if bool(rec.get("asleep", false)):
			_add_condition(tx, String(rec["id"]), "unconscious", "Asleep", 0)


## A sleeper wakes: no longer unconscious (unless it's at 0 HP) and its Sleep timer goes, with a log line
## "<name> wakes up (<why>)." The name, or "" when it wasn't asleep.
static func _wake(tx: CombatTx, id: String, why: String) -> String:
	var c := _c(tx, id)
	if c.is_empty() or not bool(c.get("asleep", false)):
		return ""
	_cput(tx, id, "asleep", null)
	var d := CombatState.derived(tx.sim, c) if CombatState.home(tx.sim, c) == CombatState.HOME_CHARACTER else {}
	if CombatState.has_condition(tx.sim, c, "unconscious") and int(CombatState.hp(tx.sim, c, d).get("cur", 0)) > 0:
		_remove_condition(tx, id, "unconscious")
		for k: Variant in _timers(tx).keys():
			var tm: Dictionary = _timers(tx)[k]
			if String(tm.get("target", "")) == id and String(tm.get("condition", "")) == "unconscious":
				_put(tx, "timers/%s" % k, null)
	_log(tx, "condition", "%s wakes up%s." % [c["name"], (" (%s)" % why) if not why.is_empty() else ""], "", bool(c.get("hidden", false)),
		{"target": id, "fx": {"kind": "condition_end", "target": id, "condition": "unconscious"}})
	return String(c["name"])


static func _h_wake(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "wake sleepers or raise an alarm")
	if not ok.ok:
		return ok
	var on := _active(state)
	if not on.ok:
		return on
	var group := _text(cmd.payload.get("group"), 32)
	var ids: Array = []
	if not group.is_empty():
		ids = CombatState.alarm_targets(state, group)
	else:
		ids = _ids(cmd.payload.get("ids"))
	var why := _text(cmd.payload.get("why"), 60)
	var reveal := bool(cmd.payload.get("reveal", false))
	var tx := _begin(state, cmd, ctx, w)
	var because := (" (%s)" % why) if not why.is_empty() else ""
	for v: Variant in ids:
		var c := _c(tx, str(v))
		if c.is_empty():
			continue
		var cid := String(c["id"])
		if reveal and bool(c.get("hidden", false)):
			_cput(tx, cid, "hidden", false)
			_sync_token_hidden(tx, c, false)
			_log(tx, "reveal", "%s joins the fight%s!" % [c["name"], because], "", false, {"target": cid, "fx": {"kind": "reveal", "target": cid}})
		_wake(tx, cid, why)
	if tx.specs.is_empty():
		return Result.fail(&"no_change", "Nobody there is asleep%s." % (" or hidden" if reveal else ""))
	return tx.done()


## What deleting a token from the table sends (the DM's "Remove from the map" and the Delete key): during a
## fight a monster's or NPC's token takes its combatant with it in one action, so one Undo brings both back
## (combat.combatant.remove with remove_token). A hero's token, or any token outside a fight, is just deleted
## (the hero stays in the fight). Value: {"type": StringName, "payload": Dictionary}.
static func token_delete(state: Dictionary, map_id: String, token_id: String) -> Dictionary:
	if CombatState.is_active(state):
		var c := CombatState.by_token(state, map_id, token_id)
		if not c.is_empty() and String(c.get("kind", "")) != "pc":
			return {"type": REMOVE, "payload": {"id": String(c["id"]), "remove_token": true}}
	return {"type": TokenModule.DELETE, "payload": {"map": map_id, "id": token_id}}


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
	# A rider or a mount that leaves takes the pairing with it (D7-SYS-09).
	var rider := String(c.get("ridden_by", ""))
	if not rider.is_empty() and not _c(tx, rider).is_empty():
		_cput(tx, rider, "rides", null)
	var mount := String(c.get("rides", ""))
	if not mount.is_empty() and not _c(tx, mount).is_empty():
		_cput(tx, mount, "ridden_by", null)
		_cput(tx, mount, "controlled", null)
	_put(tx, "combatants/%s" % id, null)
	# "Remove with its token" (a monster's token goes too; a hero's never does).
	if bool(cmd.payload.get("remove_token", false)) and String(c.get("kind", "")) != "pc":
		var ref := CombatState.token_ref(c)
		if not ref.is_empty() and not CombatState.token_of(tx.sim, c).is_empty():
			var gone := tx.sub(TokenModule.DELETE, {"map": ref["map"], "id": ref["id"]})
			if not gone.ok:
				return gone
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
				_sync_token_hidden(tx, c, bool(v))
				if not bool(v) and bool(c.get("hidden", false)):
					_log(tx, "reveal", "%s joins the fight!" % _c(tx, id)["name"], "", false, {"target": id, "fx": {"kind": "reveal", "target": id}})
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
			"ally":
				if String(c.get("kind", "")) == "pc":
					return Result.fail(&"pc_side", "A hero is always on the heroes' side (a charmed one is the DM's call).")
				if bool(v) != bool(c.get("ally", false)):
					_cput(tx, id, "ally", true if bool(v) else null)
					_log(tx, "side", "%s now fights %s." % [c["name"], "beside the heroes" if bool(v) else "against the heroes"], "",
						bool(c.get("hidden", false)), {"target": id})
			"objective_hp":
				if String(c.get("kind", "")) == "pc":
					return Result.fail(&"pc_objective", "An objective is for a monster or an NPC: the fight ends when it's beaten back.")
				var o := clampi(int(v) if (v is int or v is float) else 0, 0, 99999)
				_cput(tx, id, "objective_hp", o if o > 0 else null)
			"phase_hp":
				if String(c.get("kind", "")) == "pc":
					return Result.fail(&"pc_phase", "Phases are for a monster or an NPC: a boss that changes as it's beaten down.")
				var ph := clampi(int(v) if (v is int or v is float) else 0, 0, 99999)
				_cput(tx, id, "phase_hp", ph if ph > 0 else null)
			"hp_max":
				if CombatState.home(tx.sim, c) != CombatState.HOME_SELF:
					return Result.fail(&"not_here", "That creature's HP lives on its sheet or token. Change it there.")
				var mx := clampi(int(v) if (v is int or v is float) else 1, 1, 99999)
				var h := CombatState.hp(tx.sim, c)
				_cput(tx, id, "hp", {"cur": mini(int(h["cur"]), mx) if int(h["cur"]) > 0 else 0, "max": mx, "temp": int(h["temp"])})
			"rides":
				var rode := _ride(tx, c, str(v) if v is String else "", bool(patch.get("controlled", true)))
				if not rode.ok:
					return rode
			"controlled":
				if not patch.has("rides") and not String(c.get("rides", "")).is_empty():
					_cput(tx, String(c["rides"]), "controlled", bool(v))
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

## Who the turn engine passes over: the dead, monsters out of the fight, anyone delaying, and objects.
static func _skipper(tx: CombatTx) -> Callable:
	var turn := int(CombatState.root(tx.sim).get("turn", -1))
	var first_round := CombatState.round_number(tx.sim) <= 1
	var order := CombatState.order(tx.sim)
	return func(id: String) -> bool:
		var c := CombatState.combatant(tx.sim, id)
		if c.is_empty() or bool(c.get("delayed", false)) or bool(c.get("object", false)) or c.has("out") or CombatState.carried(tx.sim, c) \
				or (CombatState.is_defeated(tx.sim, c) and not bool(c.get("regen_down", false))):  # a troll down at 0 HP still gets its turn
			return true
		# A surprised creature's first turn (later in round 1 than whoever acts now) passes it by.
		return first_round and bool(c.get("surprised", false)) and order.find(id) > turn


## The ruleset's surprise rule: true for the 2014 "loses its first turn" (the default).
static func loses_first_turn() -> bool:
	return String(RulesAdapter.rule("surprise", "lose_first_turn")) == "lose_first_turn"


## At the start of `id`'s turn: its Dodge and Disengage end, and the Help it gave runs out.
static func _end_states(tx: CombatTx, id: String) -> void:
	for oid: Variant in CombatState.order(tx.sim):
		var o := _c(tx, str(oid))
		var raw: Variant = o.get("states", {})
		if not (raw is Dictionary):
			continue
		for st: Variant in (raw as Dictionary).keys():
			var info: Variant = (raw as Dictionary)[st]
			var by := String((info as Dictionary).get("by", "")) if info is Dictionary else ""
			if (str(oid) == id and String(st) in ["dodging", "disengaged"]) or (String(st) == "helped" and by == id):
				_cput(tx, str(oid), "states/%s" % st, null)


## Surprise wears off once a creature's first turn has gone by: everyone surprised before `id` in round 1
## (everyone, from round 2) gets their reaction back.
static func _end_surprise(tx: CombatTx, id: String) -> void:
	var order := CombatState.order(tx.sim)
	var at := order.find(id)
	var later := CombatState.round_number(tx.sim) > 1
	for oid: Variant in order:
		var c := _c(tx, str(oid))
		if not bool(c.get("surprised", false)):
			continue
		if not later and order.find(oid) >= at:
			continue
		_cput(tx, str(oid), "surprised", false)
		_cput(tx, str(oid), "economy/reaction", 1)
		_log(tx, "surprise", "%s was surprised and loses its first turn." % c["name"], "", bool(c.get("hidden", false)), {"target": str(oid)})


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
		_legendary_reminders(tx, cur_id)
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
		_tick_clocks(tx)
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
	# Incorporeal Movement (a specter, a ghost): ending its turn inside an object costs 1d10 force (D2-SYS-80).
	var inside: Dictionary = rolls.get("inside", {}) if rolls.get("inside", {}) is Dictionary else {}
	var c := _c(tx, id)
	var what := CombatFeatures.inside_object(tx.sim, c) if inside.has(id) and not c.is_empty() else ""
	if not what.is_empty() and int(inside[id]) > 0 and not CombatState.is_defeated(tx.sim, c):
		var res := _apply_damage(tx, id, {"force": int(inside[id])}, true, false)
		if res.ok:
			var o: Dictionary = res.value
			var line := "%s ends its turn inside the %s: %s (Incorporeal Movement).%s" % [c["name"], what.to_lower(), o["public"],
				(" " + String(o["status"])) if not String(o["status"]).is_empty() else ""]
			_log(tx, "damage", line, line + " " + String(o.get("status_dm", "")), bool(c.get("hidden", false)), {"target": id})


## At the end of each other creature's turn a legendary creature may take a legendary action (D7-SYS-07): a line
## in the DM's log while it has some left this round and can act.
static func _legendary_reminders(tx: CombatTx, ended: String) -> void:
	for v: Variant in CombatState.in_order(tx.sim):
		var c: Dictionary = v
		var leg: Dictionary = c.get("legendary", {}) if c.get("legendary") is Dictionary else {}
		var mx := int(leg.get("max", 0))
		var left := mx - int(leg.get("used", 0))
		if mx <= 0 or left <= 0 or String(c["id"]) == ended or CombatState.is_defeated(tx.sim, c):
			continue
		var stuck := false
		for cond: String in ["incapacitated", "paralyzed", "petrified", "stunned", "unconscious"]:
			stuck = stuck or CombatState.has_condition(tx.sim, c, cond)
		if not stuck:
			_log(tx, "legendary_open", "", "%s can take a legendary action now (%d of %d left this round)." % [c["name"], left, mx], true,
				{"target": String(c["id"])})


## Start-of-turn triggers for `id`: a fresh action economy, legendary actions back, recharge rolls, movement
## reset, "until the start of its turn" conditions end, round counters tick, and a dying PC's death save.
static func _start_turn(tx: CombatTx, id: String, rolls: Dictionary) -> void:
	var c := _c(tx, id)
	if c.is_empty():
		return
	_end_surprise(tx, id)
	_end_states(tx, id)
	_end_spell_effects(tx, id, "turn_effects")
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
	_regenerate(tx, id)
	_auras(tx, id, rolls)
	if CombatState.is_dying(tx.sim, c):
		var ds: Dictionary = rolls.get("death_save", {}) if rolls.get("death_save", {}) is Dictionary else {}
		var r := _roll(ds.get(id))
		if r.is_empty():
			_prompt(tx, "death_save", id, 10, "%s is dying: roll a death save." % c["name"])
		else:
			_death_save(tx, id, r)


## Regeneration at the start of its turn (D5-SYS-90): its hit points back, unless damage that stops it (a
## troll's acid or fire) came since its last turn; a troll down at 0 HP that can't regenerate dies now. Behind
## the DM's "auto_traits" switch.
static func _regenerate(tx: CombatTx, id: String) -> void:
	var c := _c(tx, id)
	if c.is_empty() or bool(c.get("dead", false)) or not bool(CombatState.setting(tx.sim, "auto_traits")):
		return
	var regen := CombatFeatures.regeneration(c)
	if regen.is_empty():
		return
	var off := String(c.get("regen_off", ""))
	var down := bool(c.get("regen_down", false))
	var hidden := bool(c.get("hidden", false))
	if not off.is_empty():
		_cput(tx, id, "regen_off", null)
		if down:
			_cput(tx, id, "regen_down", null)
			_cput(tx, id, "dead", true)
			_log(tx, "trait", "%s starts its turn at 0 hit points and can't regenerate (it took %s damage): it dies." % [c["name"], off], "", hidden, {"target": id})
		else:
			_log(tx, "trait", "%s's Regeneration doesn't work this turn (it took %s damage)." % [c["name"], off], "", hidden, {"target": id})
		return
	var hp := CombatState.hp(tx.sim, c)
	var cur := int(hp.get("cur", 0))
	if bool(regen.get("needs_hp", false)) and cur < 1:
		return
	var to := mini(int(hp.get("max", 0)), cur + int(regen["amount"]))
	if to <= cur:
		return
	var nh := hp.duplicate()
	nh["cur"] = to
	if CombatState.home(tx.sim, c) == CombatState.HOME_TOKEN:
		tx.add(TableModule.changed(String(CombatState.token_ref(c)["map"]), "tokens", CombatState.token_of(tx.sim, c), {"hp": nh}))
	else:
		_cput(tx, id, "hp", nh)
	if down:
		_cput(tx, id, "regen_down", null)
		_remove_condition(tx, id, "unconscious")
	_log(tx, "trait", "%s regenerates %d hit points%s." % [c["name"], to - cur, " and gets back up" if down else ""], "", hidden, {"target": id})


## Auras `id` starts its turn in (D2-SYS-80: a troglodyte's Stench): the saves the runner rolled; a failure
## brings the condition until the start of its next turn, a success makes it immune to that creature's aura for
## the fight. With no roll (the "auto_traits" switch is off) nothing happens: the DM runs it by hand.
static func _auras(tx: CombatTx, id: String, rolls: Dictionary) -> void:
	var got: Dictionary = rolls.get("aura", {}) if rolls.get("aura") is Dictionary else {}
	if got.is_empty():
		return
	var c := _c(tx, id)
	for aura: Dictionary in CombatFeatures.auras_on(tx.sim, c):
		var src := String(aura["source"])
		var r := _roll(got.get(src))
		if r.is_empty():
			continue
		var o := _c(tx, src)
		var dc := int(aura["dc"])
		var ab3 := String(CombatRules.ABILITY_NAMES.get(String(aura["ability"]), "")).left(3)
		var secret := bool(c.get("hidden", false)) or bool(o.get("hidden", false))
		if int(r["total"]) >= dc:
			var imm: Array = (_c(tx, id).get("aura_immune", []) as Array).duplicate() if _c(tx, id).get("aura_immune") is Array else []
			imm.append(src)
			_cput(tx, id, "aura_immune", imm)
			_log(tx, "save", "%s resists %s's %s (DC %d %s save: %d)." % [c["name"], o["name"], aura["name"], dc, ab3, int(r["total"])], "", secret, {"target": id})
			continue
		var cond := String(aura["condition"])
		var added := _add_condition(tx, id, cond, String(aura["name"]), 0)
		if not added.ok:
			continue
		var tid := tx.new_id("tm_")
		_put(tx, "timers/%s" % tid, {"id": tid, "target": id, "condition": cond, "source": String(aura["name"]), "kind": "start_of_turn", "who": id})
		_log(tx, "condition", "%s starts its turn in %s's %s: DC %d %s save %d, %s until the start of its next turn." % [c["name"], o["name"], aura["name"], dc, ab3, int(r["total"]), cond],
			"", secret, {"target": id, "fx": {"kind": "condition", "target": id, "condition": cond}})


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
	var shown: Array = []  # [{type, amount, raw, tag}]: the log's damage chips and the floating numbers
	for row: Variant in defended["parts"]:
		var rd: Dictionary = row
		var t := "%d %s" % [int(rd["dealt"]), String(rd["type"])] if not String(rd["type"]).is_empty() else "%d damage" % int(rd["dealt"])
		var tag := ""
		if int(rd["dealt"]) < int(rd["raw"]):
			tag = "resisted" if int(rd["dealt"]) > 0 else "immune"
		elif int(rd["dealt"]) > int(rd["raw"]):
			tag = "vulnerable"
		if not tag.is_empty():
			t += " (%s)" % tag
		bits.append(t)
		shown.append({"type": String(rd["type"]), "amount": int(rd["dealt"]), "raw": int(rd["raw"]), "tag": tag})
	out["public"] = " and ".join(bits) if not bits.is_empty() else "no damage"
	out["parts"] = shown
	var nonlethal := bool(CombatState.setting(tx.sim, "nonlethal"))
	if home == CombatState.HOME_CHARACTER:
		var ds_before := CombatState.death_saves(tx.sim, c)
		var types: Array = parts.keys()
		types.sort()
		var conc_was := CombatState.concentration(tx.sim, c)
		# A non-lethal fight: only enough of the blow to reach 0 HP lands (no death saves, no massive damage).
		var cap := _nonlethal_caps(defended["parts"], int(before["cur"]) + int(before.get("temp", 0))) if nonlethal else {}
		var sent := 0  # one hit, one death-save failure at 0 HP: later parts of the same hit say so
		for t: Variant in types:
			var raw := int(parts[t])
			if nonlethal:
				raw = mini(raw, int(cap.get(str(t), raw)))
			if raw <= 0:
				continue
			var r := tx.sub(CharacterModule.HP_DAMAGE, {"id": c["character"], "amount": raw, "type": str(t), "magical": magical, "crit": crit, "same_hit": sent > 0})
			if not r.ok and r.code != &"no_change":
				return r
			sent += 1
		var after := CombatState.hp(tx.sim, c, d)
		var rec := CombatState.character_of(tx.sim, c)
		if bool(CharacterData.read(rec, "sheet/flags/dead", false)):
			out["status"] = "%s dies." % c["name"]
			out["dropped"] = true
		elif int(before["cur"]) > 0 and int(after["cur"]) <= 0:
			out["status"] = "%s falls unconscious." % c["name"]
			out["dropped"] = true
			if nonlethal:
				var st := tx.sub(CharacterModule.DM_EDIT, {"id": c["character"], "changes": {"sheet/flags/stable": true,
					"sheet/death_saves": {"successes": 0, "failures": 0}}, "reason": "Knocked out in a non-lethal fight"})
				if not st.ok and st.code != &"no_change":
					return st
				out["status"] = "%s is knocked out." % c["name"]
		elif int(before["cur"]) <= 0 and dealt > 0:
			var ds_after := CombatState.death_saves(tx.sim, c)
			var fails := int(ds_after["failures"]) - int(ds_before["failures"])
			if fails > 0:
				out["status"] = "%s suffers %d failed death save%s (%d/3)." % [c["name"], fails, "" if fails == 1 else "s", int(ds_after["failures"])]
		out["status_dm"] = "%s: %d/%d HP%s." % [c["name"], int(after["cur"]), int(after["max"]), (", %d temp" % int(after["temp"])) if int(after["temp"]) > 0 else ""]
		out["absorbed"] = maxi(0, int(before.get("temp", 0)) - int(after.get("temp", 0)))
		if int(after["cur"]) <= 0:
			_drop_prompts(tx, id, "concentration")
			_break_concentration(tx, id, "0 hit points", conc_was)  # unconscious: incapacitated, so concentration ends
		if dealt > 0 and not CombatState.concentration(tx.sim, c).is_empty() and int(after["cur"]) > 0:
			out["conc_dc"] = CombatRules.concentration_dc(dealt)
	else:
		# An object's damage threshold: a single blow under it does nothing (D3-SYS-05).
		var th := int(c.get("threshold", 0)) if bool(c.get("object", false)) else 0
		if th > 0 and dealt > 0 and dealt < th:
			out["status"] = "%s holds: %d damage is under its damage threshold of %d." % [c["name"], dealt, th]
			out["public"] = "no damage (under its damage threshold)"
			out["parts"] = []
			out["dealt"] = 0
			dealt = 0
		var res := CombatRules.take_damage(before, dealt)
		var hp_after: Dictionary = res["hp"]
		# Relentless (a boar): a blow of up to N damage that would drop it leaves it at 1 HP instead, once (the
		# trait recharges on a rest, after the fight). The DM's "auto_traits" switch turns this off.
		var rel := CombatFeatures.relentless_max(c) if bool(res["dropped"]) else 0
		if rel > 0 and dealt <= rel and not bool(c.get("relentless_used", false)) and bool(CombatState.setting(tx.sim, "auto_traits")):
			hp_after = hp_after.duplicate()
			hp_after["cur"] = 1
			res["dropped"] = false
			_cput(tx, id, "relentless_used", true)
			out["status"] = "%s is Relentless: it stays up with 1 hit point." % c["name"]
		# Another form (D7-SYS-23) gives out at 0 HP: back to its own, at the HP it had, less what's left of the blow.
		if bool(res["dropped"]) and c.get("shape_from") is Dictionary:
			var own: Dictionary = (c["shape_from"] as Dictionary).get("hp", {})
			var excess := maxi(0, dealt - int(before["cur"]) - int(before.get("temp", 0)))
			hp_after = {"cur": maxi(0, int(own.get("cur", 1)) - excess), "max": int(own.get("max", 1)), "temp": int(own.get("temp", 0))}
			res["dropped"] = int(hp_after["cur"]) <= 0
			_restore_form(tx, c)
			_log(tx, "shape", "%s drops back into its own form%s." % [c["name"], (" (%d damage carries over)" % excess) if excess > 0 else ""], "",
				bool(c.get("hidden", false)), {"target": id})
		if home == CombatState.HOME_TOKEN:
			var ref := CombatState.token_ref(c)
			tx.add(TableModule.changed(String(ref["map"]), "tokens", CombatState.token_of(tx.sim, c), {"hp": hp_after}))
		else:
			_cput(tx, id, "hp", hp_after)
		out["status_dm"] = "%s: %d/%d HP." % [c["name"], int(hp_after["cur"]), int(hp_after["max"])]
		# A troop loses members as its pooled HP falls; at half strength the DM may call for a morale check.
		if c.get("troop") is Dictionary and dealt > 0:
			var size := int((c["troop"] as Dictionary).get("size", 1))
			var each := maxi(1, int((c["troop"] as Dictionary).get("hp_each", 1)))
			var was := CombatState.troop_count(int(before["cur"]), each, size)
			var now := CombatState.troop_count(int(hp_after["cur"]), each, size)
			if now < was and now > 0:
				_log(tx, "troop", "%s lose%s %d: %d of %d still fighting." % [c["name"], "" if String(c["name"]).ends_with("s") else "s", was - now, now, size], "",
					bool(c.get("hidden", false)), {"target": id})
			if was * 2 > size and now * 2 <= size and now > 0:
				_log(tx, "morale", "", "%s %s at half strength (%d of %d): a morale check? (Say a DC 10 Wisdom save, or they fall back.)" % [c["name"],
					"are" if String(c["name"]).ends_with("s") else "is", now, size], true, {"target": id})
		# A set piece's objective (D5-SYS-04): the fight ends when it falls to this many HP (the DM's call how).
		var goal := int(c.get("objective_hp", 0))
		if goal > 0 and int(before["cur"]) > goal and int(hp_after["cur"]) <= goal:
			_log(tx, "objective", "", "Objective reached: %s is down to %d HP (the fight ends at %d or less). End the fight when you're ready." % [c["name"], int(hp_after["cur"]), goal], true, {"target": id})
		# A boss with phases (D7-SYS-08): falling to the DM's threshold moves it on a phase; the DM sets the next one.
		var turn_at := int(c.get("phase_hp", 0))
		if turn_at > 0 and int(before["cur"]) > turn_at and int(hp_after["cur"]) <= turn_at:
			var next_phase := maxi(1, int(c.get("phase", 1))) + 1
			_cput(tx, id, "phase", next_phase)
			_cput(tx, id, "phase_hp", null)
			_log(tx, "phase", "%s changes!" % c["name"], "", bool(c.get("hidden", false)), {"target": id})
			_log(tx, "objective", "", "Phase %d: %s is down to %d HP (the change came at %d). Switch its tactics or stat block now, and set the next phase's HP on its panel." % [
				next_phase, c["name"], int(hp_after["cur"]), turn_at], true, {"target": id})
		# Regeneration (a troll): acid or fire switches it off for its next turn (D5-SYS-90).
		var regen := CombatFeatures.regeneration(c) if bool(CombatState.setting(tx.sim, "auto_traits")) else {}
		for row: Variant in (defended["parts"] if not regen.is_empty() and dealt > 0 else []):
			var rt := String((row as Dictionary).get("type", ""))
			if int((row as Dictionary).get("dealt", 0)) > 0 and (regen["stopped_by"] as Array).has(rt):
				_cput(tx, id, "regen_off", rt)
				break
		out["absorbed"] = maxi(0, int(before.get("temp", 0)) - int(hp_after.get("temp", 0)))
		if bool(res["dropped"]):
			out["dropped"] = true
			_drop_prompts(tx, id, "concentration")
			if bool(c.get("object", false)):
				_cput(tx, id, "dead", true)
				var gone := CombatObjects.break_specs(tx.sim, c)
				tx.add_all(gone)
				out["status"] = ("%s breaks: the way is open." if not gone.is_empty() else "%s breaks.") % c["name"]
			elif bool(c.get("knock_out", false)) or nonlethal:
				_add_condition(tx, id, "unconscious", "0 hit points", 0)  # ends its concentration too
				out["status"] = "%s is knocked out." % c["name"]
			elif bool(regen.get("dies_only_at_turn", false)):
				_add_condition(tx, id, "unconscious", "0 hit points", 0)
				_cput(tx, id, "regen_down", true)
				out["status"] = "%s drops, but it can still regenerate: %s damage before its turn finishes it." % [c["name"], " or ".join(PackedStringArray(regen["stopped_by"] as Array))]
			else:
				_cput(tx, id, "dead", true)
				out["status"] = "%s drops." % c["name"]
				if not String(c.get("concentration", "")).is_empty():
					_cput(tx, id, "concentration", "")
		elif dealt > 0 and int(hp_after["cur"]) > 0 and not String(c.get("concentration", "")).is_empty():
			out["conc_dc"] = CombatRules.concentration_dc(dealt)
	_cput(tx, id, "stats/taken", int(((_c(tx, id).get("stats", {}) as Dictionary)).get("taken", 0)) + dealt)
	# A sleeper hit wakes up (one that dropped to 0 stays down: _wake keeps it unconscious).
	if dealt > 0 and bool(c.get("asleep", false)) and not bool(out["dropped"]):
		_wake(tx, id, "taking damage")
	if int(out["conc_dc"]) > 0:
		var spell := CombatState.concentration(tx.sim, _c(tx, id))
		_prompt(tx, "concentration", id, int(out["conc_dc"]), "%s must make a DC %d Constitution save to keep concentrating on %s." % [c["name"], int(out["conc_dc"]), RulesAdapter.name_of("spell", spell, spell)])
	return Result.success(out)


## How much of each damage type (raw, before defenses) may land in a non-lethal fight: enough to bring `room`
## (HP + temporary HP) to 0 and no more. Rows: CombatRules.defend's parts ({type, raw, dealt}).
static func _nonlethal_caps(rows: Variant, room: int) -> Dictionary:
	var cap := {}
	for rv: Variant in (rows if rows is Array else []):
		var rd: Dictionary = rv
		var t := String(rd.get("type", ""))
		var dl := int(rd.get("dealt", 0))
		var rw := int(rd.get("raw", 0))
		if dl <= 0:
			cap[t] = rw  # immune: it lands as nothing anyway
		elif room <= 0:
			cap[t] = 0
		elif dl <= room:
			room -= dl
			cap[t] = rw
		else:
			cap[t] = ceili(float(room) * rw / dl)
			room = 0
	return cap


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


## Conditions that incapacitate, and so end concentration (SRD: "if you are incapacitated or killed").
const INCAPACITATING: Array[String] = ["incapacitated", "paralyzed", "petrified", "stunned", "unconscious"]


## Ends a creature's concentration for a reason that isn't a failed save (incapacitated, 0 HP), with a line.
## `was`: the spell it concentrated on before this step (the character module may already have ended it).
static func _break_concentration(tx: CombatTx, id: String, why: String, was: String = "") -> void:
	var c := _c(tx, id)
	if c.is_empty():
		return
	var spell := CombatState.concentration(tx.sim, c)
	if spell.is_empty():
		spell = was
	if spell.is_empty():
		return
	_end_concentration(tx, c)
	_drop_prompts(tx, id, "concentration")
	_log(tx, "concentration", "%s loses concentration on %s (%s)." % [c["name"], RulesAdapter.name_of("spell", spell, spell), why], "",
		bool(c.get("hidden", false)), {"target": id, "fx": {"kind": "concentration_lost", "target": id}})


static func _add_condition(tx: CombatTx, id: String, cond: String, source: String, level: int) -> Result:
	var c := _c(tx, id)
	var imm: Array = (c.get("stat", {}) as Dictionary).get("condition_immunities", [])
	if imm.has(cond):
		return Result.fail(&"immune", "%s can't be %s (it's immune)." % [c["name"], cond])
	if INCAPACITATING.has(cond):
		_break_concentration(tx, id, cond)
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
		var fx := {"kind": "hit", "target": str(id), "damage_type": dtype, "amount": int(o["dealt"])}
		_fx_parts(fx, o)
		var detail: Array[String] = []
		if String(o["explain"]).contains("→"):
			detail.append("Defences: %s" % o["explain"])
		var dm_detail := detail.duplicate()
		dm_detail.append(String(o["status_dm"]))
		if not String(cmd.payload.get("roll_text", "")).is_empty():
			detail.push_front("Damage: %s" % _text(cmd.payload.get("roll_text"), 200))
			dm_detail.push_front(detail[0])
		_log(tx, "damage", line + tail, line + " (%s)%s %s" % [o["explain"], tail, o["status_dm"]], bool(c.get("hidden", false)),
			{"target": str(id), "fx": fx, "detail": detail, "dm_detail": dm_detail})
		# A fall (D2-SYS-81) ends prone, unless the creature is already down.
		if bool(cmd.payload.get("prone", false)) and not bool(o["dropped"]) and not CombatState.is_defeated(tx.sim, _c(tx, str(id))):
			var pr := _add_condition(tx, str(id), "prone", label, 0)
			if pr.ok:
				_log(tx, "condition", "%s lands prone." % _name(tx, str(id)), "", bool(c.get("hidden", false)),
					{"target": str(id), "fx": {"kind": "condition", "target": str(id), "condition": "prone"}})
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
	_truce_check(tx, a, [String(t["id"])])
	var td := CombatState.derived(tx.sim, t) if CombatState.home(tx.sim, t) == CombatState.HOME_CHARACTER else {}
	var ac := CombatState.ac(tx.sim, t, td)
	var cover := cover_for(tx.sim, a, t, cmd.payload.get("cover"))
	if String(cover["level"]) == "total":
		return Result.fail(&"total_cover", "%s has total cover from %s: a wall is in the way. Move, or pick another target." % [t["name"], a["name"]])
	ac += int(cover["bonus"])
	# Parry (D2-SYS-80): the DM had the target add its bonus against this melee attack, as its reaction.
	var parried := 0
	if _int(cmd.payload, "parry", 0) > 0 and String((cmd.payload.get("action", {}) as Dictionary).get("kind", "melee")).begins_with("melee"):
		parried = CombatFeatures.parry_bonus(t)
		if parried > 0:
			ac += parried
			_cput(tx, String(t["id"]), "economy/reaction", 0)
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
	var dmg_lines: Array[String] = []  # "Damage: 2d8 (4, 4) + 3 = 11 slashing", for the breakdown
	var mult := 1
	if hit:
		mult = clampi(_int(cmd.payload, "multiplier", 1), 1, 2)
		for dv: Variant in cmd.payload.get("damage", []):
			var dr := _roll(dv)
			if dr.is_empty():
				continue
			if crit and not bool(dr["critical"]) and mult == 1 and not bool(cmd.payload.get("crit_rolled", false)):
				return Result.fail(&"not_crit", "That hit is a critical hit, but the damage wasn't rolled as one. Roll the attack again.")
			dmg_texts.append(String(dr["text"]))
			var kinds: Array[String] = []
			for k: Variant in dr["damage"]:
				parts[str(k)] = int(parts.get(str(k), 0)) + int((dr["damage"] as Dictionary)[k]) * mult
				if not str(k).is_empty():
					kinds.append(str(k))
			dmg_lines.append("Damage: %s%s" % [dr["text"], (" " + ", ".join(kinds)) if not kinds.is_empty() else ""])
		if parts.is_empty():
			return Result.fail(&"no_damage", "The attack hits, but the damage roll is missing. Roll the attack again.")
	var hidden_roll := bool(cmd.payload.get("hidden", String(a.get("kind", "")) != "pc" and bool(CombatState.setting(state, "hide_monster_rolls"))))
	var revealing := bool(a.get("hidden", false)) and not bool(cmd.payload.get("stay_hidden", false))
	var secret := bool(cmd.payload.get("secret", false)) or (bool(a.get("hidden", false)) and not revealing) or bool(t.get("hidden", false))
	var ac_hidden := bool(t.get("ac_hidden", false))
	# The words for the log line.
	var verb := "lands a critical hit on" if crit else ("hits" if hit else "misses")
	var head := "%s %s %s with %s" % [a["name"], verb, t["name"], weapon]
	var cover_note := "" if String(cover["level"]) == "none" else " with %s" % CombatCover.LABELS[String(cover["level"])]
	if parried > 0:
		cover_note += " (Parry +%d)" % parried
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
	var fx := {"kind": "crit" if crit else ("hit" if hit else "miss"), "target": String(t["id"]), "attacker": String(a["id"]),
		"action_id": _text(cmd.payload.get("action_id", action.get("key", "")), 64), "crit": crit}
	# The breakdown behind the line (the log's hover and ▸): the players' copy follows the same hiding rules as
	# the text (no numbers for hidden monster rolls, no AC the DM keeps hidden); the DM's has everything.
	var outcome := "critical hit" if crit else ("hit" if hit else "miss")
	var detail: Array[String] = []
	var dm_detail: Array[String] = ["To hit: %s vs AC %d%s: %s" % [roll["text"], ac, cover_note, outcome]]
	if not hidden_roll:
		detail.append("To hit: %s%s: %s" % [roll["text"], "" if ac_hidden else " vs AC %d%s" % [ac, cover_note], outcome])
	if not reason.is_empty():
		dm_detail.append(reason)
		if not hidden_roll:
			detail.append(reason)
	if crit:
		var why_crit := "natural %d" % int(roll["natural"]) if int(roll["natural"]) >= crit_from else "hit from within 5 feet"
		var crit_line := "Critical hit (%s): %s." % [why_crit, "the damage total is doubled" if mult == 2 else "the damage dice are doubled"]
		dm_detail.append(crit_line)
		detail.append(crit_line)
	dm_detail.append_array(dmg_lines)
	if not hidden_roll:
		detail.append_array(dmg_lines)
	if hit:
		var applied := _apply_damage(tx, String(t["id"]), parts, bool(action.get("magical", false)), crit)
		if not applied.ok:
			return applied
		var o: Dictionary = applied.value
		if String(o["explain"]).contains("→"):
			dm_detail.append("Defences: %s" % o["explain"])
			if not hidden_roll:
				detail.append("Defences: %s" % o["explain"])
		dm_detail.append(String(o["status_dm"]))
		_fx_parts(fx, o)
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
	if revealing:
		_cput(tx, String(a["id"]), "hidden", false)
		_sync_token_hidden(tx, a, false)
		_log(tx, "reveal", "%s attacks from hiding!" % a["name"], "", bool(t.get("hidden", false)), {"target": String(a["id"]), "fx": {"kind": "reveal", "target": String(a["id"])}})
	_log(tx, "attack", text, dm, secret, {"actor": String(a["id"]), "target": String(t["id"]), "fx": fx, "hidden_roll": hidden_roll,
		"detail": detail, "dm_detail": dm_detail})
	if hit:
		_rider(tx, a, String(t["id"]), String(action.get("key", "")), cmd.payload.get("rider_roll"), int(fx.get("amount", 0)), secret, str(cmd.payload.get("rider", "")))
	# Attacking uses up Help and gives the attacker away: its hiding ends, and a creature hidden from the players
	# (an ambusher in the grass) is revealed with its token (D2-AI-07).
	var aid := String(a["id"])
	for st: String in ["helped", "hidden"]:
		if CombatState.has_state(_c(tx, aid), st):
			_cput(tx, aid, "states/%s" % st, null)
	return tx.done()


## What a hit does beyond its damage (D2-SYS-04): the save the attacker's stat block forces (a ghoul's claws:
## DC 10 Con or paralyzed). `raw_roll`: the save, rolled by the DM's dice with the attack; without it the DM gets
## a prompt to roll it. `how`: "" (the rules), "skip" (the DM waves it off) or "force" (ignore an exemption).
static func _rider(tx: CombatTx, a: Dictionary, tid: String, key: String, raw_roll: Variant, dealt: int, secret: bool, how: String) -> void:
	var rider := CombatRiders.for_attack(a, key)
	if rider.is_empty():
		_grab(tx, a, tid, key, secret, how)
		return
	var t := _c(tx, tid)
	if t.is_empty() or (CombatState.home(tx.sim, t) != CombatState.HOME_CHARACTER and CombatState.is_defeated(tx.sim, t)):
		return
	var what := _rider_words(rider)
	if how == "skip":
		_log(tx, "rider", "", "The DM waves off %s's %s (%s)." % [a["name"], rider["name"], what], true)
		return
	var why := CombatRiders.exempt_reason(tx.sim, t, rider)
	if not why.is_empty() and how != "force":
		var line := "%s is %s: %s's %s can't leave it %s." % [t["name"], why, a["name"], rider["name"], what]
		_log(tx, "rider", line, "", secret, {"target": tid})
		return
	var r := _roll(raw_roll)
	var ab3 := String(CombatRules.ABILITY_NAMES.get(String(rider["ability"]), "")).left(3)
	if r.is_empty():
		_prompt(tx, "rider", tid, int(rider["dc"]), "%s must make a DC %d %s save against %s's %s, or be %s." % [t["name"], int(rider["dc"]), ab3, a["name"], rider["name"], what],
			{"attacker": String(a["id"]), "key": key, "amount": dealt})
		return
	_resolve_rider(tx, a, t, rider, r, dealt, secret)


## A hit that grapples with no save (D2-SYS-80: a crocodile's bite): the target is grappled, escape DC n.
static func _grab(tx: CombatTx, a: Dictionary, tid: String, key: String, secret: bool, how: String) -> void:
	var st: Variant = a.get("stat")
	if not (st is Dictionary) or key.is_empty() or how == "skip" or not bool(CombatState.setting(tx.sim, "auto_traits")):
		return
	var grab := CombatRiders.grab_of(MonsterStats.find_action(st as Dictionary, key))
	var t := _c(tx, tid)
	if grab.is_empty() or t.is_empty() or CombatState.is_defeated(tx.sim, t) or CombatState.has_condition(tx.sim, t, "grappled"):
		return
	var added := _add_condition(tx, tid, "grappled", String(grab["name"]), 0)
	if not added.ok:
		_log(tx, "rider", added.message, "", secret, {"target": tid})
		return
	_cput(tx, tid, "grappled_by", {"id": String(a["id"]), "name": String(a["name"]), "dc": int(grab["escape_dc"])})
	_log(tx, "condition", "%s is grappled by %s's %s (escape DC %d)." % [t["name"], a["name"], grab["name"], int(grab["escape_dc"])], "", secret,
		{"target": tid, "actor": String(a["id"]), "fx": {"kind": "condition", "target": tid, "condition": "grappled"}})


static func _rider_words(rider: Dictionary) -> String:
	return "drained (its HP maximum drops)" if bool(rider.get("drain", false)) else String(rider.get("condition", ""))


## The rider's save is in: on a failure the condition (with its duration) or the HP-maximum drain.
static func _resolve_rider(tx: CombatTx, a: Dictionary, t: Dictionary, rider: Dictionary, r: Dictionary, dealt: int, secret: bool) -> void:
	var tid := String(t["id"])
	var dc := int(rider["dc"])
	var ab := String(rider["ability"])
	var ab3 := String(CombatRules.ABILITY_NAMES.get(ab, "")).left(3)
	var auto := Conditions.roll(CombatState.effects(tx.sim, t), "save." + ab)
	var manual := bool(r.get("manual", false))
	var success := int(r["total"]) >= dc and (manual or (auto["auto_fail"] as Array).is_empty())
	var hide_num := manual or (String(t.get("kind", "")) != "pc" and bool(CombatState.setting(tx.sim, "hide_monster_rolls")))
	var nums := ("DC %d %s save: %d" % [dc, ab3, int(r["total"])]) if not manual else "DC %d %s save" % [dc, ab3]
	var pub_nums := ("DC %d %s save" % [dc, ab3]) if hide_num else nums
	if not manual and not (auto["auto_fail"] as Array).is_empty():
		nums += ", fails automatically (%s)" % ", ".join(PackedStringArray(auto["auto_fail"]))
	if success:
		var ok_line := "%s shrugs off %s's %s (%s)." % [t["name"], a["name"], rider["name"], pub_nums]
		_log(tx, "rider", ok_line, "%s shrugs off %s's %s (%s · %s)." % [t["name"], a["name"], rider["name"], nums, r["text"]], secret, {"target": tid})
		return
	if bool(rider.get("drain", false)):
		_drain(tx, a, t, dealt, rider, pub_nums, nums, secret)
		return
	var cond := String(rider["condition"])
	var added := _add_condition(tx, tid, cond, String(rider["name"]), 0)
	if not added.ok:
		_log(tx, "rider", added.message, "", secret, {"target": tid})
		return
	var words := ""
	var d: Dictionary = rider.get("duration", {"kind": "until_removed"})
	if String(d.get("kind", "until_removed")) != "until_removed":
		var who := tid if String(d.get("kind", "")) == "end_of_turn" else String(a["id"])
		var dur := CombatRules.clean_duration(d, who)
		if dur.ok:
			var tmid := tx.new_id("tm_")
			var timer := {"id": tmid, "target": tid, "condition": cond, "source": String(rider["name"])}
			timer.merge(dur.value, true)
			_put(tx, "timers/%s" % tmid, timer)
			words = " " + CombatRules.describe_duration(timer, func(x: String) -> String: return _name(tx, x))
	var line := "%s fails the %s and is %s%s!" % [t["name"], pub_nums, cond, words]
	_log(tx, "condition", line, "%s fails the %s (%s) and is %s%s (%s's %s)." % [t["name"], nums, r["text"], cond, words, a["name"], rider["name"]], secret,
		{"target": tid, "actor": String(a["id"]), "fx": {"kind": "condition", "target": tid, "condition": cond}})


## Life Drain: the target's HP maximum drops by the damage taken (until a long rest); a maximum of 0 kills.
static func _drain(tx: CombatTx, a: Dictionary, t: Dictionary, dealt: int, rider: Dictionary, pub_nums: String, nums: String, secret: bool) -> void:
	var tid := String(t["id"])
	if dealt <= 0:
		return
	var before := CombatState.hp(tx.sim, t)
	match CombatState.home(tx.sim, t):
		CombatState.HOME_CHARACTER:
			var rec := CombatState.character_of(tx.sim, t)
			var red := int(CharacterData.read(rec, "sheet/hp/max_reduction", 0))
			var r := tx.sub(CharacterModule.DM_EDIT, {"id": t["character"], "changes": {"sheet/hp/max_reduction": red + dealt}, "reason": "%s's %s" % [a["name"], rider["name"]]})
			if not r.ok:
				_log(tx, "rider", "", "Couldn't lower %s's HP maximum: %s" % [t["name"], r.message], true)
				return
			var after := CombatState.hp(tx.sim, _c(tx, tid))
			if int(after["cur"]) > int(after["max"]):
				tx.sub(CharacterModule.HP_SET, {"id": t["character"], "current": int(after["max"])})
		CombatState.HOME_TOKEN:
			var tok := CombatState.token_of(tx.sim, t)
			var h: Dictionary = (tok.get("hp", {}) as Dictionary).duplicate()
			h["max"] = maxi(0, int(h.get("max", 0)) - dealt)
			h["cur"] = mini(int(h.get("cur", 0)), int(h["max"]))
			tx.add(TableModule.changed(String(CombatState.token_ref(t)["map"]), "tokens", tok, {"hp": h}))
		_:
			var h: Dictionary = (t.get("hp", {}) as Dictionary).duplicate()
			h["max"] = maxi(0, int(h.get("max", 0)) - dealt)
			h["cur"] = mini(int(h.get("cur", 0)), int(h["max"]))
			_cput(tx, tid, "hp", h)
	var now := CombatState.hp(tx.sim, _c(tx, tid))
	var line := "%s fails the %s: %s's %s drains %d from its HP maximum (%d → %d)." % [t["name"], pub_nums, a["name"], rider["name"], dealt, int(before["max"]), int(now["max"])]
	if int(now["max"]) <= 0:
		line += " %s dies." % t["name"]
		if CombatState.home(tx.sim, t) == CombatState.HOME_CHARACTER:
			tx.sub(CharacterModule.DM_EDIT, {"id": t["character"], "changes": {"sheet/flags/dead": true}, "reason": "HP maximum drained to 0"})
		else:
			_cput(tx, tid, "dead", true)
	_log(tx, "rider", line, line.replace(pub_nums, nums), secret, {"target": tid, "actor": String(a["id"]), "fx": {"kind": "condition", "target": tid, "condition": "drained"}})


static func _h_feature(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "use class features (players tell the DM, who rolls them with the table's dice)")
	if not ok.ok:
		return ok
	var on := _active(state)
	if not on.ok:
		return on
	var fa := _combatant_or_fail(state, cmd.payload.get("actor"), "Who uses it")
	if not fa.ok:
		return fa
	var ft := _combatant_or_fail(state, cmd.payload.get("target"), "The target")
	if not ft.ok:
		return ft
	var a: Dictionary = fa.value
	var t: Dictionary = ft.value
	var kind := str(cmd.payload.get("kind", ""))
	var secret := bool(a.get("hidden", false)) or bool(t.get("hidden", false))
	match kind:
		"sneak_attack", "divine_smite":
			var r := _roll(cmd.payload.get("roll"))
			if r.is_empty():
				return Result.fail(&"no_roll", "The extra damage roll is missing. Roll it again.")
			var tx := _begin(state, cmd, ctx, w)
			var dtype := "radiant"
			var label := "Divine Smite"
			if kind == "sneak_attack":
				if CombatFeatures.sneak_dice(state, a).is_empty():
					return Result.fail(&"no_feature", "%s has no Sneak Attack (that's a rogue's)." % a["name"])
				if String(a.get("sneak_turn", "")) == CombatFeatures.turn_key(state):
					return Result.fail(&"once_per_turn", "Sneak Attack works once per turn, and %s already used it." % a["name"])
				_cput(tx, String(a["id"]), "sneak_turn", CombatFeatures.turn_key(state))
				dtype = _text(cmd.payload.get("type"), 24, "piercing").to_lower()
				label = "Sneak Attack"
			else:
				if CombatFeatures.class_level(state, a, "paladin") < 2:
					return Result.fail(&"no_feature", "%s can't smite yet (Divine Smite comes at paladin level 2)." % a["name"])
				var lvl := clampi(_int(cmd.payload, "slot_level", 1), 1, 9)
				var slot := tx.sub(CharacterModule.SLOT_USE, {"id": a["character"], "level": lvl})
				if not slot.ok:
					return slot
				label = "Divine Smite (%s slot)" % _ordinal(lvl)
			var parts: Dictionary = r["damage"] if not (r["damage"] as Dictionary).is_empty() else {dtype: int(r["total"])}
			var applied := _apply_damage(tx, String(t["id"]), parts, kind == "divine_smite", false)
			if not applied.ok:
				return applied
			var o: Dictionary = applied.value
			_credit(tx, String(a["id"]), int(o["dealt"]), false, bool(o["dropped"]))
			var line := "%s's %s: %s to %s." % [a["name"], label, o["public"], t["name"]]
			if not String(o["status"]).is_empty():
				line += " " + String(o["status"])
			var detail: Array[String] = ["%s: %s %s%s" % [label, r["text"], dtype, " (critical hit: dice doubled)" if bool(r["critical"]) else ""]]
			if String(o["explain"]).contains("→"):
				detail.append("Defences: %s" % o["explain"])
			var dm_detail := detail.duplicate()
			dm_detail.append(String(o["status_dm"]))
			var fx := {"kind": "hit", "target": String(t["id"]), "attacker": String(a["id"]), "damage_type": dtype, "amount": int(o["dealt"]), "action_id": kind,
				"crit": bool(r["critical"])}
			_fx_parts(fx, o)
			_log(tx, "feature", line, "%s's %s: %s (%s) to %s. %s %s" % [a["name"], label, o["explain"], r["text"], t["name"], o["status"], o["status_dm"]], secret,
				{"actor": String(a["id"]), "target": String(t["id"]), "fx": fx, "detail": detail, "dm_detail": dm_detail})
			return tx.done()
		"charge", "pounce":
			# A boar's Charge or a panther's Pounce after a hit (the DM judged the 20-foot run): the extra damage
			# rolled by the runner, then the target's save against being knocked prone.
			var ch := CombatFeatures.charge_for(a, _text(cmd.payload.get("attack"), 64))
			if ch.is_empty() or String(ch["kind"]) != kind:
				return Result.fail(&"no_feature", "%s has no %s with that attack." % [a["name"], kind.capitalize()])
			var tx := _begin(state, cmd, ctx, w)
			var label := kind.capitalize()
			var bits: Array[String] = []
			var detail: Array[String] = []
			var dm_extra: Array[String] = []
			var fx := {"kind": "hit", "target": String(t["id"]), "attacker": String(a["id"]), "action_id": kind}
			var down := false
			var r := _roll(cmd.payload.get("roll"))
			if not r.is_empty():
				var dtype := _text(cmd.payload.get("type"), 24, "slashing").to_lower()
				var parts: Dictionary = r["damage"] if not (r["damage"] as Dictionary).is_empty() else {dtype: int(r["total"])}
				var applied := _apply_damage(tx, String(t["id"]), parts, false, false)
				if not applied.ok:
					return applied
				var o: Dictionary = applied.value
				_credit(tx, String(a["id"]), int(o["dealt"]), false, bool(o["dropped"]))
				down = bool(o["dropped"])
				bits.append("%s to %s" % [o["public"], t["name"]])
				if not String(o["status"]).is_empty():
					bits.append(String(o["status"]).trim_suffix("."))
				detail.append("%s: %s %s%s" % [label, r["text"], dtype, " (critical hit: dice doubled)" if bool(r["critical"]) else ""])
				dm_extra.append(String(o["status_dm"]))
				fx["amount"] = int(o["dealt"])
				fx["damage_type"] = dtype
				fx["crit"] = bool(r["critical"])
				_fx_parts(fx, o)
			var sv := _roll(cmd.payload.get("save"))
			if int(ch["dc"]) > 0 and not sv.is_empty() and not down:
				var dc := int(ch["dc"])
				var saved := int(sv["total"]) >= dc
				detail.append("%s save: %s vs DC %d: %s" % [String(ch["ability"]).capitalize(), sv["text"], dc, "success" if saved else "failure"])
				if saved:
					bits.append("%s keeps its footing" % t["name"])
				else:
					var pr := _add_condition(tx, String(t["id"]), "prone", label, 0)
					bits.append(("%s is knocked prone" % t["name"]) if pr.ok else pr.message.trim_suffix("."))
					if pr.ok and kind == "pounce":
						bits.append("%s can bite it as a bonus action" % a["name"])
			if bits.is_empty():
				return Result.fail(&"no_roll", "The %s rolls are missing. Roll it again." % label)
			var line := "%s's %s: %s." % [a["name"], label, "; ".join(PackedStringArray(bits))]
			var dm_detail := detail.duplicate()
			dm_detail.append_array(dm_extra)
			_log(tx, "feature", line, "%s %s" % [line, " ".join(PackedStringArray(dm_extra))], secret,
				{"actor": String(a["id"]), "target": String(t["id"]), "fx": fx, "detail": detail, "dm_detail": dm_detail})
			return tx.done()
		"lay_on_hands":
			var pool := CombatFeatures.lay_on_hands(state, a)
			if pool.is_empty():
				return Result.fail(&"no_feature", "%s has no Lay on Hands pool (that's a paladin's)." % a["name"])
			var kinds := CombatRiders.kinds_of(state, t)
			if kinds.has("undead") or kinds.has("construct"):
				return Result.fail(&"no_effect", "Lay on Hands has no effect on undead or constructs.")
			var n := _int(cmd.payload, "amount")
			if n < 1 or n > int(pool["left"]):
				return Result.fail(&"bad_amount", "Lay on Hands has %d HP left in its pool: heal 1 to %d." % [int(pool["left"]), int(pool["left"])])
			var tx := _begin(state, cmd, ctx, w)
			var spent := tx.sub(CharacterModule.RESOURCE_USE, {"id": a["character"], "key": "lay_on_hands", "n": n})
			if not spent.ok:
				return spent
			var healed := tx.sub(HEAL, {"targets": [String(t["id"])], "amount": n})
			if not healed.ok:
				return healed
			var note := _spend(tx, _c(tx, String(a["id"])), {"spend": "action"})
			_log(tx, "feature", "%s lays hands on %s: %d HP (%d left in the pool)." % [a["name"], t["name"], n, int(pool["left"]) - n],
				"%s lays hands on %s: %d HP (%d left in the pool). %s" % [a["name"], t["name"], n, int(pool["left"]) - n, note], secret,
				{"actor": String(a["id"]), "target": String(t["id"])})
			return tx.done()
		"second_wind":
			if CombatFeatures.second_wind_formula(state, a).is_empty():
				return Result.fail(&"no_feature", "%s has no Second Wind (that's a fighter's)." % a["name"])
			var r := _roll(cmd.payload.get("roll"))
			if r.is_empty():
				return Result.fail(&"no_roll", "The Second Wind roll is missing. Roll it again.")
			var tx := _begin(state, cmd, ctx, w)
			var spent := tx.sub(CharacterModule.RESOURCE_USE, {"id": a["character"], "key": "second_wind", "n": 1})
			if not spent.ok:
				return spent
			var healed := tx.sub(HEAL, {"targets": [String(a["id"])], "amount": maxi(1, int(r["total"]))})
			if not healed.ok:
				return healed
			var note := _spend(tx, _c(tx, String(a["id"])), {"spend": "bonus_action"})
			_log(tx, "feature", "%s catches a Second Wind: %d HP." % [a["name"], int(r["total"])],
				"%s catches a Second Wind: %s. %s" % [a["name"], r["text"], note], secret,
				{"actor": String(a["id"]), "target": String(a["id"]), "detail": String(r["text"])})
			return tx.done()
		"action_surge":
			if CombatFeatures.class_level(state, a, "fighter") < 2:
				return Result.fail(&"no_feature", "%s has no Action Surge (fighter level 2)." % a["name"])
			if String(a.get("surge_turn", "")) == CombatFeatures.turn_key(state):
				return Result.fail(&"once_per_turn", "Action Surge works once per turn.")
			var tx := _begin(state, cmd, ctx, w)
			var spent := tx.sub(CharacterModule.RESOURCE_USE, {"id": a["character"], "key": "action_surge", "n": 1})
			if not spent.ok:
				return spent
			var eco: Dictionary = (a.get("economy", {}) as Dictionary)
			_cput(tx, String(a["id"]), "economy/action", int(eco.get("action", 0)) + 1)
			_cput(tx, String(a["id"]), "surge_turn", CombatFeatures.turn_key(state))
			_log(tx, "feature", "%s uses Action Surge: one more action this turn." % a["name"], "", secret,
				{"actor": String(a["id"]), "fx": {"kind": "buff", "target": String(a["id"]), "action_id": kind}})
			return tx.done()
		"redirect":
			# Redirect Attack (D2-SYS-80): the targeted creature (actor) swaps places with an ally of its kind within
			# 5 feet (target), as its reaction; the attack then goes to the ally.
			var picks := CombatFeatures.redirect_allies(state, a)
			var fits := false
			for o: Dictionary in picks:
				fits = fits or String(o["id"]) == String(t["id"])
			if not fits:
				return Result.fail(&"no_redirect", "%s can't redirect to %s: it needs its reaction and an ally of its kind within 5 feet." % [a["name"], t["name"]])
			var tx := _begin(state, cmd, ctx, w)
			_cput(tx, String(a["id"]), "economy/reaction", 0)
			var ta := CombatState.token_of(state, a)
			var tt := CombatState.token_of(state, t)
			var ra := CombatState.token_ref(a)
			var rt := CombatState.token_ref(t)
			var map_id := String(ra.get("map", ""))
			if not map_id.is_empty() and map_id == String(rt.get("map", "")) and ta.has("at") and tt.has("at"):
				for spec: Dictionary in [TableModule.changed(map_id, "tokens", ta, {"at": _copy(tt["at"])}),
						TableModule.changed(map_id, "tokens", tt, {"at": _copy(ta["at"])})]:
					if not spec.is_empty():
						tx.add(spec)
			_log(tx, "feature", "%s uses Redirect Attack: %s swaps places with it and becomes the target." % [a["name"], t["name"]], "", secret,
				{"actor": String(a["id"]), "target": String(t["id"]), "fx": {"kind": "buff", "target": String(t["id"]), "action_id": kind}})
			return tx.done()
	return Result.fail(&"unknown", "Lantern doesn't know the feature \"%s\"." % kind)


# ------------------------------------------------------------------------------------------------ spells

static func _h_cast(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "cast spells in a fight (players tell the DM, who rolls them with the table's dice)")
	if not ok.ok:
		return ok
	var on := _active(state)
	if not on.ok:
		return on
	var fc := _combatant_or_fail(state, cmd.payload.get("caster"), "The caster")
	if not fc.ok:
		return fc
	var c: Dictionary = fc.value
	var cid := String(c["id"])
	var spell := _text(cmd.payload.get("spell"), 64)
	var e := RulesAdapter.entry("spell", spell)
	if e.is_empty():
		return Result.fail(&"unknown", "There's no spell \"%s\" in the loaded content." % spell)
	var base := int(e.get("level", 0))
	var lvl := _int(cmd.payload, "level", base)
	if base > 0 and (lvl < base or lvl > 9):
		return Result.fail(&"bad_level", "%s needs a slot of level %d or higher." % [e.get("name", spell), base])
	var targets: Array = _ids(cmd.payload.get("targets", []))
	var name := String(e.get("name", spell))
	var secret := bool(c.get("hidden", false))
	var tx := _begin(state, cmd, ctx, w)
	_truce_check(tx, c, targets)
	var pc := CombatState.home(state, c) == CombatState.HOME_CHARACTER
	if base > 0 and pc:
		var slot := tx.sub(CharacterModule.SLOT_USE, {"id": c["character"], "level": lvl})
		if not slot.ok:
			return slot
	elif base > 0 and not CombatSpells.monster_casting(c).is_empty():
		# A caster monster's slots (D2-SYS-13): counted on its row for this fight.
		if not CombatSpells.monster_free_slots(c).has(lvl):
			return Result.fail(&"no_slot", "%s has no %s-level slot left." % [c["name"], _ordinal(lvl)])
		var used: Dictionary = (c["slots_used"] as Dictionary).duplicate() if c.get("slots_used") is Dictionary else {}
		used[str(lvl)] = int(used.get(str(lvl), 0)) + 1
		_cput(tx, cid, "slots_used", used)
	var note := _spend(tx, _c(tx, cid), {"spend": str(cmd.payload.get("spend", CombatSpells.casting_of(e)))})
	if bool(e.get("concentration", false)):
		if not CombatState.concentration(tx.sim, _c(tx, cid)).is_empty():
			_break_concentration(tx, cid, "casting %s" % name)
		if pc:
			var r := tx.sub(CharacterModule.CONCENTRATION, {"id": c["character"], "spell": spell})
			if not r.ok and r.code != &"no_change":
				return r
		else:
			_cput(tx, cid, "concentration", spell)
	var names: Array[String] = []
	for t: Variant in targets:
		var tc := _c(tx, String(t))
		if not tc.is_empty() and not bool(tc.get("hidden", false)):
			names.append(String(tc["name"]))
	var at_level := " at %s level" % _ordinal(lvl) if base > 0 and lvl > base else ""
	var line := "%s casts %s%s%s." % [c["name"], name, at_level, (" on " + ", ".join(names)) if not names.is_empty() and targets.size() <= 4 else ""]
	var detail: Array[String] = []
	if base > 0:
		detail.append("%s slot spent%s." % [_ordinal(lvl).capitalize(), (" (%s)" % note) if not note.is_empty() else ""])
	if bool(e.get("concentration", false)):
		detail.append("Concentration: it lasts while %s keeps concentrating." % c["name"])
	_log(tx, "spell", line, "", secret, {"actor": cid, "targets": targets, "detail": detail,
		"fx": {"kind": "spell", "spell": spell, "attacker": cid, "targets": targets, "action_id": spell}})
	# What it does, through the battle's own commands (each logs its line with its breakdown).
	for av: Variant in cmd.payload.get("attacks", []):
		if not (av is Dictionary):
			continue
		var ap: Dictionary = (av as Dictionary).duplicate(true)
		ap["spend"] = ""
		var act: Dictionary = ap.get("action", {}) if ap.get("action") is Dictionary else {}
		act["magical"] = true
		ap["action"] = act
		ap["action_id"] = spell
		var r := tx.sub(ATTACK, ap)
		if not r.ok:
			return r
	if cmd.payload.get("save") is Dictionary:
		var sp: Dictionary = (cmd.payload["save"] as Dictionary).duplicate(true)
		sp["spend"] = ""
		sp["magical"] = true
		sp["action_id"] = spell
		var r := tx.sub(SAVE, sp)
		if not r.ok:
			return r
		# Hold Person's paralysis (and the like) lasts while the caster concentrates: remember who got what.
		var conds: Array = sp.get("conditions", []) if sp.get("conditions") is Array else []
		if bool(e.get("concentration", false)) and not conds.is_empty():
			var rows: Array = []
			for tid: Variant in sp.get("targets", targets):
				var tc := _c(tx, String(tid))
				for cv: Variant in conds:
					var cond := String((cv as Dictionary).get("condition", "")) if cv is Dictionary else ""
					if not tc.is_empty() and not cond.is_empty() and CombatState.has_condition(tx.sim, tc, cond):
						rows.append([String(tid), cond])
			if not rows.is_empty():
				_cput(tx, cid, "conc_conditions", rows)
	if cmd.payload.get("darts") is Dictionary:
		var darts: Dictionary = cmd.payload["darts"]
		for tid: Variant in darts:
			var total := 0
			var texts: Array[String] = []
			for dv: Variant in darts[tid]:
				var dr := _roll(dv)
				if not dr.is_empty():
					total += int(dr["total"])
					texts.append(str(int(dr["total"])))
			if total <= 0:
				continue
			var r := tx.sub(DAMAGE, {"targets": [String(tid)], "amount": total, "type": "force", "magical": true,
				"label": "%s (%d dart%s: %s)" % [name, texts.size(), "" if texts.size() == 1 else "s", " + ".join(texts)]})
			if not r.ok:
				return r
	if cmd.payload.get("heal") is Dictionary:
		var heals: Dictionary = cmd.payload["heal"]
		for tid: Variant in heals:
			var t := _c(tx, String(tid))
			var kinds := CombatRiders.kinds_of(tx.sim, t)
			if kinds.has("undead") or kinds.has("construct"):
				_log(tx, "spell", "%s has no effect on %s (undead and constructs)." % [name, t.get("name", "")], "", secret, {"target": String(tid)})
				continue
			var hr := _roll(heals[tid])
			if hr.is_empty():
				return Result.fail(&"no_roll", "The healing roll is missing. Cast it again.")
			var r := tx.sub(HEAL, {"targets": [String(tid)], "amount": maxi(1, int(hr["total"]))})
			if not r.ok and r.code != &"no_change":
				return r
	if cmd.payload.get("sleep") is Dictionary:
		var sr := _roll(cmd.payload["sleep"])
		if sr.is_empty():
			return Result.fail(&"no_roll", "Sleep's hit point roll is missing. Cast it again.")
		_sleep(tx, targets, int(sr["total"]), String(sr["text"]), secret)
	if CombatSpells.kind_of(e) == "buff":
		var r := _spell_effects(tx, cid, spell, e, targets)
		if not r.ok:
			return r
	return tx.done()


## Sleep: the pool's hit points put creatures to sleep, lowest current HP first; undead, elves and creatures
## that can't be charmed aren't affected. Unconscious for a minute (10 rounds) or until woken.
static func _sleep(tx: CombatTx, targets: Array, pool: int, text: String, secret: bool) -> void:
	var rows: Array[Dictionary] = []
	for t: Variant in targets:
		var c := _c(tx, String(t))
		if c.is_empty() or CombatState.is_defeated(tx.sim, c) or CombatState.has_condition(tx.sim, c, "unconscious"):
			continue
		var kinds := CombatRiders.kinds_of(tx.sim, c)
		var imm: Array = (c.get("stat", {}) as Dictionary).get("condition_immunities", [])
		if kinds.has("undead") or kinds.has("elf") or imm.has("charmed"):
			continue
		rows.append({"id": String(t), "hp": int(CombatState.hp(tx.sim, c).get("cur", 0)), "name": String(c["name"]), "hidden": bool(c.get("hidden", false))})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["hp"]) < int(b["hp"]))
	var left := pool
	var slept: Array[String] = []
	var slept_dm: Array[String] = []
	for r: Dictionary in rows:
		if int(r["hp"]) > left:
			break
		left -= int(r["hp"])
		if not _add_condition(tx, String(r["id"]), "unconscious", "Sleep", 0).ok:
			continue
		_cput(tx, String(r["id"]), "asleep", true)  # damage, or someone shaking it, wakes it
		var tid := tx.new_id("tm_")
		_put(tx, "timers/%s" % tid, {"id": tid, "target": String(r["id"]), "condition": "unconscious", "source": "Sleep", "kind": "rounds", "rounds": 10,
			"who": String(r["id"])})
		slept_dm.append("%s (%d HP)" % [r["name"], int(r["hp"])])
		if not bool(r["hidden"]):
			slept.append(String(r["name"]))
	var pub := "Sleep: %s." % ((", ".join(slept) + (" falls asleep" if slept.size() == 1 else " fall asleep")) if not slept.is_empty() else "nobody falls asleep")
	var dm := "Sleep (%s, %d HP): %s; %d HP left over." % [text, pool, ", ".join(slept_dm) if not slept_dm.is_empty() else "nobody", left]
	var detail: Array[String] = ["Hit point pool: %s" % text, "Lowest current HP first; undead, elves and the uncharmable aren't affected."]
	_log(tx, "spell", pub, dm, secret, {"targets": targets, "detail": detail, "fx": {"kind": "condition", "condition": "unconscious", "targets": targets}})


## A spell's effects on its targets while it lasts (Bless, Mage Armor, Shield): on a hero's sheet, or on the
## combatant. Remembered on the caster so they end with its concentration, or at the start of its next turn.
static func _spell_effects(tx: CombatTx, caster_id: String, spell: String, e: Dictionary, targets: Array) -> Result:
	var dur: Dictionary = e.get("duration", {}) if e.get("duration") is Dictionary else {}
	var who: Array = targets if not targets.is_empty() else [caster_id]
	if String((e.get("range", {}) as Dictionary).get("kind", "")) == "self":
		who = [caster_id]
	var rows: Array = []
	for t: Variant in who:
		var tc := _c(tx, String(t))
		if tc.is_empty():
			continue
		if CombatState.home(tx.sim, tc) == CombatState.HOME_CHARACTER:
			var r := tx.sub(CharacterModule.EFFECT_ADD, {"id": tc["character"], "spell": spell,
				"duration": {"unit": String(dur.get("unit", "minute")), "amount": int(dur.get("amount", 1))}})
			if not r.ok and r.code != &"no_change":
				return r
		else:
			var list: Array = []
			for x: Variant in tc.get("effects", []):
				if String((x as Dictionary).get("id", "")) != spell:
					list.append(x)
			for x: Variant in e.get("effects", []):
				var d: Dictionary = (x as Dictionary).duplicate(true)
				d["id"] = spell
				d["source"] = String(e.get("name", spell))
				list.append(d)
			_cput(tx, String(tc["id"]), "effects", list)
		rows.append([String(t), spell])
	var field := ""
	if bool(e.get("concentration", false)):
		field = "conc_effects"
	elif spell == "shield":
		field = "turn_effects"
	if not field.is_empty():
		var have: Array = (_c(tx, caster_id).get(field, []) as Array).duplicate(true)
		have.append_array(rows)
		_cput(tx, caster_id, field, have)
	return Result.success()


static func _h_standard(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "take actions for combatants (players tell the DM)")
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
	var act := str(cmd.payload.get("action", ""))
	if not STANDARD_ACTIONS.has(act):
		return Result.fail(&"unknown", "Pick Dodge, Disengage, Dash, Hide or Help.")
	var st := String(STANDARD_ACTIONS[act])
	var tx := _begin(state, cmd, ctx, w)
	if bool(cmd.payload.get("off", false)):
		if st.is_empty() or not CombatState.has_state(c, st):
			return Result.fail(&"no_change", "%s isn't %s." % [c["name"], st])
		_cput(tx, id, "states/%s" % st, null)
		_log(tx, "state", "%s is no longer %s." % [c["name"], CombatState.STATE_LABELS[st].to_lower()], "", bool(c.get("hidden", false)), {"target": id})
		return tx.done()
	var spend := str(cmd.payload.get("spend", "action"))
	var note := _spend(tx, c, {"spend": spend if spend in ["action", "bonus_action"] else "action"})
	var how := " (bonus action)" if spend == "bonus_action" else ""
	var who := id
	var line := ""
	var dm_line := ""
	match act:
		"dodge":
			line = "%s takes the Dodge action: attacks against it have disadvantage until its next turn." % c["name"]
		"disengage":
			line = "%s disengages%s: its moves this turn provoke no opportunity attacks." % [c["name"], how]
		"dash":
			var eco: Dictionary = (_c(tx, id).get("economy", {}) as Dictionary)
			_cput(tx, id, "economy/movement", int(eco.get("movement", 0)) + CombatState.speed(tx.sim, c))
			line = "%s dashes%s: %d more feet of movement." % [c["name"], how, CombatState.speed(tx.sim, c)]
		"hide":
			var r := _roll(cmd.payload.get("roll"))
			line = "%s tries to hide%s." % [c["name"], how]
			dm_line = line.trim_suffix(".") + ((": Stealth %d (%s). Hidden from anyone whose passive Perception is lower." % [int(r["total"]), r["text"]]) if not r.is_empty() else ".")
			if not r.is_empty():
				_cput(tx, id, "states/hidden", {"stealth": int(r["total"])})
		"help":
			var ft := _combatant_or_fail(state, cmd.payload.get("target"), "The ally")
			if not ft.ok:
				return ft
			who = String((ft.value as Dictionary)["id"])
			line = "%s helps %s: advantage on its next attack roll." % [c["name"], (ft.value as Dictionary)["name"]]
			_cput(tx, who, "states/helped", {"by": id})
	if act in ["dodge", "disengage"]:
		_cput(tx, id, "states/%s" % st, {"by": id})
	if act == "hide" and cmd.payload.get("roll") == null:
		_cput(tx, id, "states/hidden", {"by": id})
	_log(tx, "state", line, (dm_line if not dm_line.is_empty() else line) + ((" " + note) if not note.is_empty() else ""), bool(c.get("hidden", false)), {"actor": id, "target": who})
	return tx.done()


static func _h_stand(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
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
	if not CombatState.has_condition(state, c, "prone"):
		return Result.fail(&"no_change", "%s isn't prone." % c["name"])
	var speed := CombatState.speed(state, c)
	var cost := floori(speed / 2.0)
	var left := CombatState.movement_left(state, c)
	var forced := ctx.is_dm() and bool(cmd.payload.get("force", false))
	if speed <= 0 and not forced:
		return Result.fail(&"no_speed", "%s has no speed to stand up with." % c["name"])
	if left < cost and not forced:
		return Result.fail(&"no_movement", "Standing up costs %d ft (half its speed), and %s has %d ft left this turn." % [cost, c["name"], left])
	var id := String(c["id"])
	var tx := _begin(state, cmd, ctx, w)
	var removed := _remove_condition(tx, id, "prone")
	if not removed.ok:
		return removed
	var eco: Dictionary = (_c(tx, id).get("economy", {}) as Dictionary)
	_cput(tx, id, "economy/movement", maxi(0, int(eco.get("movement", 0)) - cost))
	_log(tx, "condition", "%s stands up (%d ft of movement)." % [c["name"], cost], "", bool(c.get("hidden", false)),
		{"target": id, "fx": {"kind": "condition", "condition": "prone", "target": id}})
	return tx.done()


static func _ordinal(n: int) -> String:
	return "%d%s" % [n, {1: "st", 2: "nd", 3: "rd"}.get(n, "th")]


static func _h_rider(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "resolve saving throws")
	if not ok.ok:
		return ok
	var p: Dictionary = CombatState.prompts(state).get(str(cmd.payload.get("prompt", "")), {})
	if p.is_empty() or String(p.get("kind", "")) != "rider":
		return Result.fail(&"gone", "That save was already made.")
	var a := CombatState.combatant(state, String(p.get("attacker", "")))
	var t := CombatState.combatant(state, String(p.get("target", "")))
	var rider := CombatRiders.for_attack(a, String(p.get("key", "")))
	var tx := _begin(state, cmd, ctx, w)
	_put(tx, "prompts/%s" % p["id"], null)
	if a.is_empty() or t.is_empty() or rider.is_empty() or bool(cmd.payload.get("skip", false)):
		_log(tx, "rider", "", "The DM waves off the save against %s." % _rider_words(rider), true)
		return tx.done()
	var r := _roll(cmd.payload.get("roll"))
	var by_hand := str(cmd.payload.get("result", ""))
	if by_hand in ["fail", "success"]:
		r = {"total": int(rider["dc"]) if by_hand == "success" else -100, "natural": 0, "text": "entered by hand", "manual": true}
	if r.is_empty():
		return Result.fail(&"no_roll", "The saving throw is missing. Roll it again, or enter the result.")
	_resolve_rider(tx, a, t, rider, r, int(p.get("amount", 0)), bool(a.get("hidden", false)) or bool(t.get("hidden", false)))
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
			var apa := int(payload.get("attacks_per_action", 1))
			if a.get("troop") is Dictionary:
				apa = maxi(apa, CombatState.troop_strength(tx.sim, a))  # a troop attacks once per member still standing
			eco["attacks_left"] = maxi(0, apa - 1)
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
	var detail: Array[String] = []
	var dm_detail: Array[String] = []
	var amounts := {}
	for dv: Variant in cmd.payload.get("damage", []):
		var dr := _roll(dv)
		if dr.is_empty():
			continue
		dmg_texts.append(String(dr["text"]))
		var kinds: Array[String] = []
		for k: Variant in dr["damage"]:
			base[str(k)] = int(base.get(str(k), 0)) + int((dr["damage"] as Dictionary)[k])
			if not str(k).is_empty():
				kinds.append(str(k))
		var dl := "Damage: %s%s" % [dr["text"], (" " + ", ".join(kinds)) if not kinds.is_empty() else ""]
		dm_detail.append(dl)
		if not bool(cmd.payload.get("hidden", false)):
			detail.append(dl)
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
		var row_dm := "%s: %s vs DC %d%s: %s" % [c["name"], r["text"], dc, why, "success" if success else "failure"]
		var row_pub := "" if hidden_roll or bool(c.get("hidden", false)) else row_dm
		if not hidden_roll and not bool(c.get("hidden", false)):
			line_pub = "%s %d%s: %s" % [c["name"], int(r["total"]), why, "success" if success else "failure"]
		if not base.is_empty():
			# Evasion: a Dex save for half takes none on a success and half on a failure.
			var evade := ab == "dex" and on_success == "half" and CombatFeatures.evasion(tx.sim, c)
			if evade:
				line_pub += " (Evasion)"
				line_dm += " (Evasion)"
			var parts := {}
			for k: Variant in base:
				if evade:
					parts[k] = 0 if success else floori(int(base[k]) / 2.0)
				else:
					parts[k] = CombatRules.save_damage(int(base[k]), success, on_success)
			var applied := _apply_damage(tx, id, parts, bool(cmd.payload.get("magical", true)), false)
			if not applied.ok:
				return applied
			var o: Dictionary = applied.value
			line_pub += ", %s" % o["public"]
			line_dm += ", %s" % o["explain"]
			row_dm += ", %s" % o["explain"]
			if not row_pub.is_empty():
				row_pub += ", %s" % o["public"]
			amounts[id] = int(o["dealt"])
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
		dm_detail.append(row_dm)
		if not row_pub.is_empty():
			detail.append(row_pub)
	if not src.is_empty():
		_spend(tx, src, cmd.payload)
		_credit(tx, String(src["id"]), total_dealt, false, downed > 0)
	var text := "%s: DC %d %s save. %s." % [label, dc, ab3, "; ".join(results_public)] if not results_public.is_empty() else ""
	_log(tx, "save", text, "%s. %s." % [head, "; ".join(results_dm)], secret_all or results_public.is_empty(),
		{"actor": String(src.get("id", "")), "targets": t.value, "detail": detail, "dm_detail": dm_detail,
			"fx": {"kind": "save", "targets": t.value, "damage_type": str(base.keys()[0]) if not base.is_empty() else "", "amounts": amounts,
			"action_id": _text(cmd.payload.get("action_id", cmd.payload.get("key", "")), 64)}})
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
	_end_spell_effects(tx, String(c["id"]), "conc_effects")  # Bless ends with the caster's concentration
	_end_spell_conditions(tx, String(c["id"]))  # and Hold Person's paralysis


## Ends the conditions a caster's concentration spell put on creatures (rows [target id, condition]) and their timers.
static func _end_spell_conditions(tx: CombatTx, caster_id: String) -> void:
	var rows: Variant = _c(tx, caster_id).get("conc_conditions", [])
	if not (rows is Array) or (rows as Array).is_empty():
		return
	for rv: Variant in rows:
		var row: Array = rv
		var tid := String(row[0])
		var cond := String(row[1])
		if _c(tx, tid).is_empty():
			continue
		for k: Variant in _timers(tx).keys():
			var tm: Dictionary = _timers(tx)[k]
			if String(tm.get("target", "")) == tid and String(tm.get("condition", "")) == cond:
				_put(tx, "timers/%s" % k, null)
		_remove_condition(tx, tid, cond)
	_cput(tx, caster_id, "conc_conditions", [])


## Ends the effects a caster's spell put on creatures: `field` "conc_effects" (while it concentrates) or
## "turn_effects" (until the start of its next turn: Shield). Rows: [target combatant id, effect key].
static func _end_spell_effects(tx: CombatTx, caster_id: String, field: String) -> void:
	var caster := _c(tx, caster_id)
	var rows: Variant = caster.get(field, [])
	if not (rows is Array) or (rows as Array).is_empty():
		return
	for rv: Variant in rows:
		var row: Array = rv
		var t := _c(tx, String(row[0]))
		if t.is_empty():
			continue
		var key := String(row[1])
		if CombatState.home(tx.sim, t) == CombatState.HOME_CHARACTER:
			tx.sub(CharacterModule.EFFECT_REMOVE, {"id": t["character"], "key": key})
		else:
			var kept: Array = []
			for e: Variant in t.get("effects", []):
				if String((e as Dictionary).get("id", "")) != key:
					kept.append(e)
			_cput(tx, String(t["id"]), "effects", kept)
	_cput(tx, caster_id, field, [])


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
	if key == "nonlethal" and bool(cmd.payload.get("value", false)) and not (CombatState.root(tx.sim).get("bout_hp") is Dictionary):
		_put(tx, "bout_hp", _bout_hp(tx))
	return tx.done()


# ------------------------------------------------------------------------------------------------ mounts

## Mounted combat (D7-SYS-09): `c` rides `mount_id` ("" gets it down). A controlled mount moves on its rider's
## turn (its own turn passes: CombatState.carried) and can only Dash, Disengage or Dodge; an independent one keeps
## its own turn. Moving the mount's token with its rider's is the table's.
static func _ride(tx: CombatTx, c: Dictionary, mount_id: String, controlled: bool) -> Result:
	var id := String(c["id"])
	var was := String(c.get("rides", ""))
	if not was.is_empty() and was != mount_id:
		_cput(tx, was, "ridden_by", null)
		_cput(tx, was, "controlled", null)
		_cput(tx, id, "rides", null)
		if mount_id.is_empty():
			_mount_cost(tx, c)
			_log(tx, "mount", "%s gets down from %s." % [c["name"], _name(tx, was)], "", bool(c.get("hidden", false)), {"actor": id})
	if mount_id.is_empty():
		return Result.success()
	var m := _c(tx, mount_id)
	if m.is_empty() or mount_id == id or bool(m.get("object", false)) or bool(m.get("lair", false)):
		return Result.fail(&"bad_mount", "Pick a creature to ride.")
	var other := String(m.get("ridden_by", ""))
	if not other.is_empty() and other != id:
		return Result.fail(&"mount_taken", "%s already carries %s." % [m["name"], _name(tx, other)])
	if not String(c.get("ridden_by", "")).is_empty() or not String(m.get("rides", "")).is_empty():
		return Result.fail(&"bad_mount", "A rider can't be a mount at the same time.")
	_cput(tx, id, "rides", mount_id)
	_cput(tx, mount_id, "ridden_by", id)
	_cput(tx, mount_id, "controlled", controlled)
	if was != mount_id:
		_mount_cost(tx, c)
	var how := (": it moves on %s's turn and can only Dash, Disengage or Dodge." % c["name"]) if controlled else " (it acts on its own turn)."
	_log(tx, "mount", "%s mounts %s%s" % [c["name"], m["name"], how], "", bool(c.get("hidden", false)), {"actor": id, "target": mount_id})
	return Result.success()


## Getting on or off a mount on your own turn costs half your speed.
static func _mount_cost(tx: CombatTx, c: Dictionary) -> void:
	var id := String(c["id"])
	if CombatState.current_id(tx.sim) != id:
		return
	var eco: Dictionary = c.get("economy", {}) if c.get("economy") is Dictionary else {}
	_cput(tx, id, "economy/movement", maxi(0, int(eco.get("movement", 0)) - floori(CombatState.speed(tx.sim, c) / 2.0)))


# ------------------------------------------------------------------------------------------------ shapes

static func _h_shape(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "change a creature's shape")
	if not ok.ok:
		return ok
	var on := _active(state)
	if not on.ok:
		return on
	var fc := _combatant_or_fail(state, cmd.payload.get("id"), "The creature")
	if not fc.ok:
		return fc
	var c: Dictionary = fc.value
	var id := String(c["id"])
	if CombatState.home(state, c) == CombatState.HOME_CHARACTER or String(c.get("kind", "")) == "pc":
		return Result.fail(&"pc_shape", "A hero's Wild Shape or Polymorph lives on their sheet: change it there.")
	if bool(c.get("object", false)) or bool(c.get("lair", false)):
		return Result.fail(&"bad_target", "Only a creature can change its shape.")
	var op := str(cmd.payload.get("op", ""))
	var tx := _begin(state, cmd, ctx, w)
	if op == "swap":
		var mid := _text(cmd.payload.get("monster"), 64)
		var e := MonsterStats.entry(mid)
		if e.is_empty():
			return Result.fail(&"no_monster", "There's no monster called '%s' in the loaded content." % mid)
		var st := MonsterStats.snapshot(e)
		if not (c.get("shape_from") is Dictionary):
			var keep := {"hp": CombatState.hp(state, c)}
			for k: String in FORM_FIELDS:
				keep[k] = c.get(k)
			_cput(tx, id, "shape_from", keep)
		_cput(tx, id, "monster", mid)
		_cput(tx, id, "stat", st)
		_cput(tx, id, "ac", MonsterStats.ac_value(st))
		_cput(tx, id, "ac_text", MonsterStats.ac_text(st))
		_cput(tx, id, "dex", int((st.get("abilities", {}) as Dictionary).get("dex", 10)))
		var spd: Dictionary = st.get("speed", {}) if st.get("speed") is Dictionary else {}
		_cput(tx, id, "speed", maxi(MonsterStats.walk_speed(st), int(spd.get("fly", 0))))
		_cput(tx, id, "uses", MonsterStats.uses(st))
		_cput(tx, id, "legendary", MonsterStats.legendary(st))
		_cput(tx, id, "legendary_resist", MonsterStats.legendary_resistance(st))
		var full := maxi(1, MonsterStats.hp_average(st))
		_set_hp(tx, c, {"cur": full, "max": full, "temp": 0})
		var form := String(st.get("name", mid))
		_cput(tx, id, "form", form)
		_log(tx, "shape", "%s turns into %s %s!" % [c["name"], "an" if "aeiou".contains(form.left(1).to_lower()) else "a", form.to_lower()], "",
			bool(c.get("hidden", false)), {"target": id})
	elif op == "revert":
		if not (c.get("shape_from") is Dictionary):
			return Result.fail(&"not_shaped", "%s is in its own form." % c["name"])
		var own: Dictionary = (c["shape_from"] as Dictionary).get("hp", {})
		_set_hp(tx, c, {"cur": int(own.get("cur", 1)), "max": int(own.get("max", 1)), "temp": int(own.get("temp", 0))})
		_restore_form(tx, c)
		_log(tx, "shape", "%s returns to its own form." % c["name"], "", bool(c.get("hidden", false)), {"target": id})
	else:
		return Result.fail(&"bad_op", "Swap or revert.")
	return tx.done()


## Puts a shapechanged creature's own stat block back (its HP is the caller's to set).
static func _restore_form(tx: CombatTx, c: Dictionary) -> void:
	var id := String(c["id"])
	var keep: Dictionary = c.get("shape_from", {})
	for k: String in FORM_FIELDS:
		_cput(tx, id, k, keep.get(k))
	_cput(tx, id, "shape_from", null)
	_cput(tx, id, "form", null)


## A combatant's HP where it lives: its token's, or the combat row's.
static func _set_hp(tx: CombatTx, c: Dictionary, hp: Dictionary) -> void:
	if CombatState.home(tx.sim, c) == CombatState.HOME_TOKEN:
		var ref := CombatState.token_ref(c)
		tx.add(TableModule.changed(String(ref["map"]), "tokens", CombatState.token_of(tx.sim, c), {"hp": hp}))
	else:
		_cput(tx, String(c["id"]), "hp", hp)


# ------------------------------------------------------------------------------------------------ truce

## A truce (D6-SYS-02, the "truce" setting): the first attack or spell at someone on the other side breaks it.
## The aggressor is named for everyone ("truce_broken": {id, name, round}), the truce is off, and the DM's log
## asks for the consequences.
static func _truce_check(tx: CombatTx, a: Dictionary, target_ids: Array) -> void:
	if not bool(CombatState.setting(tx.sim, "truce")):
		return
	var hit_other_side := false
	for tid: Variant in target_ids:
		var t := _c(tx, String(tid))
		if not t.is_empty() and CombatReach._hostile(a, t):
			hit_other_side = true
	if not hit_other_side:
		return
	_put(tx, "settings/truce", false)
	_put(tx, "truce_broken", {"id": String(a["id"]), "name": String(a["name"]), "round": CombatState.round_number(tx.sim)})
	_log(tx, "truce", "%s breaks the truce!" % a["name"], "", bool(a.get("hidden", false)), {"actor": String(a["id"])})
	_log(tx, "objective", "", "The truce is broken by %s: what does it cost them? (The fight goes on; the truce is off.)" % a["name"], true)


# ------------------------------------------------------------------------------------------------ clocks

static func _h_clock(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "run the fight's clocks")
	if not ok.ok:
		return ok
	var on := _active(state)
	if not on.ok:
		return on
	var op := str(cmd.payload.get("op", ""))
	var tx := _begin(state, cmd, ctx, w)
	if op == "add" and str(cmd.payload.get("kind", "")) == "challenge":
		var cn := _text(cmd.payload.get("name"), 48)
		if cn.is_empty():
			return Result.fail(&"no_name", "Name the challenge: the climb, the chase through the market, the talks.")
		var need := clampi(_int(cmd.payload, "need", 4), 1, CombatClocks.MAX_NEED)
		var fails := clampi(_int(cmd.payload, "fails", 3), 1, CombatClocks.MAX_NEED)
		var seen := bool(cmd.payload.get("visible", true))
		var chid := tx.new_id("clk_")
		var ch := {"id": chid, "name": cn, "kind": "challenge", "need": need, "fails": fails, "ok": 0, "bad": 0, "visible": seen, "done": false}
		if CombatState.root(tx.sim).get("clocks") is Dictionary:
			_put(tx, "clocks/%s" % chid, ch)
		else:
			_put(tx, "clocks", {chid: ch})
		_log(tx, "clock", "A challenge starts: %s (%d success%s before %d failure%s)." % [cn, need, "" if need == 1 else "es", fails, "" if fails == 1 else "s"],
			"", not seen)
		return tx.done()
	if op == "add":
		var nm := _text(cmd.payload.get("name"), 48)
		if nm.is_empty():
			return Result.fail(&"no_name", "Name the clock: a ritual, a flood, help on the way.")
		var stages := clampi(_int(cmd.payload, "stages", 4), 1, CombatClocks.MAX_STAGES)
		var every := clampi(_int(cmd.payload, "every", 1), 1, CombatClocks.MAX_EVERY)
		var effects: Array = []
		if cmd.payload.get("effects") is Array:
			for e: Variant in cmd.payload["effects"]:
				if effects.size() < stages:
					effects.append(_text(e, 200))
		var visible := bool(cmd.payload.get("visible", false))
		var id := tx.new_id("clk_")
		var clk := {"id": id, "name": nm, "stages": stages, "every": every, "stage": 0, "rounds": 0, "effects": effects, "visible": visible, "done": false}
		if CombatState.root(tx.sim).get("clocks") is Dictionary:
			_put(tx, "clocks/%s" % id, clk)
		else:
			_put(tx, "clocks", {id: clk})
		_log(tx, "clock", "A clock starts: %s (%d stage%s, one every %s)." % [nm, stages, "" if stages == 1 else "s", "round" if every == 1 else "%d rounds" % every],
			"", not visible)
		return tx.done()
	var cid := str(cmd.payload.get("id", ""))
	var clk := CombatClocks.clock(state, cid)
	if clk.is_empty():
		return Result.fail(&"no_clock", "That clock isn't running any more.")
	var secret := not bool(clk.get("visible", false))
	if CombatClocks.is_challenge(clk) and op == "push":
		return Result.fail(&"bad_op", "A challenge moves on successes and failures: mark one.")
	match op:
		"mark":
			if not CombatClocks.is_challenge(clk):
				return Result.fail(&"bad_op", "Only a challenge takes successes and failures.")
			if bool(clk.get("done", false)):
				return Result.fail(&"no_change", "%s is over." % clk["name"])
			var good := str(cmd.payload.get("result", "")) == "success"
			if not good and str(cmd.payload.get("result", "")) != "failure":
				return Result.fail(&"bad_result", "A success or a failure.")
			var now := clk.duplicate()
			now["ok" if good else "bad"] = int(clk.get("ok" if good else "bad", 0)) + 1
			var won := int(now["ok"]) >= int(now["need"])
			var lost := int(now["bad"]) >= int(now["fails"])
			_put(tx, "clocks/%s/%s" % [cid, "ok" if good else "bad"], int(now["ok" if good else "bad"]))
			if won or lost:
				_put(tx, "clocks/%s/done" % cid, true)
				_log(tx, "clock", ("%s: success! (%s)" if won else "%s: it fails. (%s)") % [clk["name"], CombatClocks.tally(now)], "", secret)
			else:
				_log(tx, "clock", "%s: a %s (%s)." % [clk["name"], "success" if good else "failure", CombatClocks.tally(now)], "", secret)
		"push":
			var by := clampi(_int(cmd.payload, "by", -1), -CombatClocks.MAX_STAGES, CombatClocks.MAX_STAGES)
			var stages := int(clk["stages"])
			var to := clampi(int(clk.get("stage", 0)) + by, 0, stages)
			if by == 0 or to == int(clk.get("stage", 0)):
				return Result.fail(&"no_change", "%s can't go %s." % [clk["name"], "back further" if by < 0 else "further"])
			_put(tx, "clocks/%s/stage" % cid, to)
			_put(tx, "clocks/%s/rounds" % cid, 0)
			_put(tx, "clocks/%s/done" % cid, to >= stages)
			var text := ("%s is set back: stage %d of %d." % [clk["name"], to, stages]) if by < 0 else CombatClocks.stage_line(clk, to)
			_log(tx, "clock", text, "", secret)
		"remove":
			_put(tx, "clocks/%s" % cid, null)
			_log(tx, "clock", "%s stops." % clk["name"], "", secret)
		_:
			return Result.fail(&"bad_op", "Pick add, push, mark or remove.")
	return tx.done()


## A new round: every running clock moves on (a stage every `every` rounds).
static func _tick_clocks(tx: CombatTx) -> void:
	var all := CombatClocks.clocks(tx.sim)
	for k: Variant in all.keys():
		var clk: Dictionary = all[k]
		if bool(clk.get("done", false)) or CombatClocks.is_challenge(clk):
			continue
		var rounds := int(clk.get("rounds", 0)) + 1
		if rounds < int(clk.get("every", 1)):
			_put(tx, "clocks/%s/rounds" % k, rounds)
			continue
		var stage := mini(int(clk.get("stage", 0)) + 1, int(clk.get("stages", 1)))
		_put(tx, "clocks/%s/rounds" % k, 0)
		_put(tx, "clocks/%s/stage" % k, stage)
		if stage >= int(clk.get("stages", 1)):
			_put(tx, "clocks/%s/done" % k, true)
		_log(tx, "clock", CombatClocks.stage_line(clk, stage), "", not bool(clk.get("visible", false)))


# ------------------------------------------------------------------------------------------------ bouts

## Everyone's hit points now, for a bout's "restore": {combatant id: current HP}.
static func _bout_hp(tx: CombatTx) -> Dictionary:
	var out := {}
	for v: Variant in CombatState.combatants(tx.sim).values():
		var c: Dictionary = v
		if bool(c.get("object", false)) or bool(c.get("lair", false)):
			continue
		var d := CombatState.derived(tx.sim, c) if CombatState.home(tx.sim, c) == CombatState.HOME_CHARACTER else {}
		out[String(c["id"])] = int(CombatState.hp(tx.sim, c, d).get("cur", 0))
	return out


static func _h_bout(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var on := _active(state)
	if not on.ok:
		return on
	if not bool(CombatState.setting(state, "nonlethal")):
		return Result.fail(&"not_a_bout", "Bouts are for a non-lethal fight: turn it on in the Table rules menu first.")
	var op := str(cmd.payload.get("op", ""))
	if op == "restore":
		return _bout_restore(state, cmd, ctx, w)
	if not (op in ["yield", "ring_out", "back"]):
		return Result.fail(&"bad_op", "Pick yield, ring_out, back or restore.")
	var fc := _combatant_or_fail(state, cmd.payload.get("id"), "Who")
	if not fc.ok:
		return fc
	var c: Dictionary = fc.value
	var ok := _dm_or_owner(state, ctx, c) if op == "yield" else _dm(ctx, "call a ring-out or bring someone back")
	if not ok.ok:
		return ok
	var id := String(c["id"])
	var tx := _begin(state, cmd, ctx, w)
	var text := ""
	if op == "back":
		if not c.has("out"):
			return Result.fail(&"not_out", "%s is still in the bout." % c["name"])
		_cput(tx, id, "out", null)
		text = "%s is back in the bout." % c["name"]
	else:
		if c.has("out"):
			return Result.fail(&"already_out", "%s is already out of the bout." % c["name"])
		_cput(tx, id, "out", op)
		text = ("%s yields." if op == "yield" else "%s is out of the ring.") % c["name"]
	_log(tx, "bout", text, "", bool(c.get("hidden", false)), {"target": id})
	return tx.done()  # out on its own turn: Next turn moves on and passes it by from then on


## Everyone back as the bout found them: hit points (a hero's through character.hp.set, which wakes them), no
## knock-outs, nobody out. Whoever joined later comes back to full.
static func _bout_restore(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var ok := _dm(ctx, "restore the fighters for the next bout")
	if not ok.ok:
		return ok
	var tx := _begin(state, cmd, ctx, w)
	var was: Dictionary = CombatState.root(state).get("bout_hp") if CombatState.root(state).get("bout_hp") is Dictionary else {}
	var names: Array[String] = []
	for v: Variant in CombatState.combatants(state).values():
		var c: Dictionary = v
		var id := String(c["id"])
		if bool(c.get("object", false)) or bool(c.get("lair", false)) or bool(c.get("dead", false)):
			continue
		var home := CombatState.home(tx.sim, c)
		var d := CombatState.derived(tx.sim, c) if home == CombatState.HOME_CHARACTER else {}
		var hp := CombatState.hp(tx.sim, c, d)
		var mx := int(hp.get("max", 0))
		var want := clampi(int(was.get(id, mx)), 1, maxi(1, mx))
		var changed := false
		if mx > 0 and int(hp.get("cur", 0)) != want:
			changed = true
			if home == CombatState.HOME_CHARACTER:
				var r := tx.sub(CharacterModule.HP_SET, {"id": c["character"], "current": want})
				if not r.ok and r.code != &"no_change":
					return r
			else:
				var nh := hp.duplicate()
				nh["cur"] = want
				if home == CombatState.HOME_TOKEN:
					var ref := CombatState.token_ref(c)
					tx.add(TableModule.changed(String(ref["map"]), "tokens", CombatState.token_of(tx.sim, c), {"hp": nh}))
				else:
					_cput(tx, id, "hp", nh)
		if home != CombatState.HOME_CHARACTER and CombatState.has_condition(tx.sim, _c(tx, id), "unconscious"):
			changed = true
			_remove_condition(tx, id, "unconscious")
			for k: Variant in _timers(tx).keys():
				var tm: Dictionary = _timers(tx)[k]
				if String(tm.get("target", "")) == id and String(tm.get("condition", "")) == "unconscious":
					_put(tx, "timers/%s" % k, null)
		if c.has("out"):
			changed = true
			_cput(tx, id, "out", null)
		if changed:
			names.append(String(c["name"]))
	if names.is_empty():
		return Result.fail(&"no_change", "Everyone is already as the bout found them.")
	_log(tx, "bout", "Next bout: %s %s back on their feet." % [", ".join(names), "is" if names.size() == 1 else "are"])
	return tx.done()


# ------------------------------------------------------------------------------------------------ grapple and shove

const SIZES: Array[String] = ["tiny", "small", "medium", "large", "huge", "gargantuan"]
const CONTEST_KINDS := {"grapple": "grapples", "shove_prone": "shoves %s prone", "shove_away": "shoves %s 5 feet away",
	"intimidate": "intimidates"}
## An Intimidation contest (D3-ENC-01) is the actor's action, its Intimidation against the target's Insight; what
## the target then does (talks, surrenders, flees) is the DM's call.


static func _h_contest(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	if str(cmd.payload.get("kind", "")) == "escape":
		return _h_escape(state, cmd, ctx, w)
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
		return Result.fail(&"bad_kind", "Pick a grapple, a shove (prone or 5 feet away) or Intimidate.")
	if String(a["id"]) == String(t["id"]):
		return Result.fail(&"self", "A creature can't grapple or shove itself.")
	var sa := SIZES.find(CombatState.size_of(state, a))
	var st := SIZES.find(CombatState.size_of(state, t))
	if kind != "intimidate" and sa >= 0 and st >= 0 and st > sa + 1:
		return Result.fail(&"too_big", "%s is too big: you can grapple or shove a creature at most one size larger than you." % t["name"])
	var ra := _roll(cmd.payload.get("roll"))
	var rd := _roll(cmd.payload.get("defend_roll"))
	if ra.is_empty() or rd.is_empty():
		return Result.fail(&"no_roll", "Both checks are needed. Roll the contest again.")
	var skill := str(cmd.payload.get("defend_skill", "athletics"))
	if kind == "intimidate":
		skill = "insight"
	elif not (skill in ["athletics", "acrobatics"]):
		skill = "athletics"
	var won := int(ra["total"]) > int(rd["total"])  # a tie leaves things as they were
	var tx := _begin(state, cmd, ctx, w)
	if kind == "grapple" or kind.begins_with("shove"):
		_truce_check(tx, a, [String(t["id"])])  # laying hands on the other side breaks a truce too
	var pay := {"spend": "action"} if kind == "intimidate" else {"spend": "attack", "attacks_per_action": int(cmd.payload.get("attacks_per_action", 1))}
	var spent := _spend(tx, a, pay)
	var verb := String(CONTEST_KINDS[kind])
	var did := ("%s %s" % [a["name"], verb % t["name"]]) if verb.contains("%s") else "%s %s %s" % [a["name"], verb, t["name"]]
	var nums := "%s %d vs %s %d" % ["Intimidation" if kind == "intimidate" else "Athletics", int(ra["total"]), skill.capitalize(), int(rd["total"])]
	var text := ""
	if won:
		text = "%s (%s)." % [did, nums]
		match kind:
			"grapple":
				var r := _add_condition(tx, String(t["id"]), "grappled", String(a["name"]), 0)
				if not r.ok:
					return r
				_cput(tx, String(t["id"]), "grappled_by", {"id": String(a["id"]), "name": String(a["name"])})
			"shove_prone":
				var r := _add_condition(tx, String(t["id"]), "prone", String(a["name"]), 0)
				if not r.ok:
					return r
			"shove_away":
				text += " Move its token 5 feet."
	else:
		var tried := "grapple" if kind == "grapple" else ("intimidate" if kind == "intimidate" else "shove")
		text = "%s tries to %s %s and fails (%s)." % [a["name"], tried, t["name"], nums]
	var secret := bool(a.get("hidden", false)) or bool(t.get("hidden", false))
	_log(tx, "contest", text, text + ((" " + spent) if not spent.is_empty() else ""), secret,
		{"actor": String(a["id"]), "target": String(t["id"]), "fx": {"kind": kind if won else "contest_failed", "target": String(t["id"])}})
	return tx.done()


## Escaping a grapple (D2-SYS-58, CONTEST kind "escape"), the grappled creature's action: its Athletics or
## Acrobatics ("roll", "skill") against the grappler's Athletics ("defend_roll"; a tie holds), or against the
## escape DC a monster's grab gave ("dc"). The DM, or whoever plays the grappled creature.
static func _h_escape(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var on := _active(state)
	if not on.ok:
		return on
	var fe := _combatant_or_fail(state, cmd.payload.get("attacker"), "Who escapes")
	if not fe.ok:
		return fe
	var e: Dictionary = fe.value
	var ok := _dm_or_owner(state, ctx, e)
	if not ok.ok:
		return ok
	if not CombatState.has_condition(state, e, "grappled"):
		return Result.fail(&"not_grappled", "%s isn't grappled." % e["name"])
	var ra := _roll(cmd.payload.get("roll"))
	if ra.is_empty():
		return Result.fail(&"no_roll", "The escape check is missing. Roll it again.")
	var skill := str(cmd.payload.get("skill", "athletics"))
	if not (skill in ["athletics", "acrobatics"]):
		skill = "athletics"
	var g := CombatState.combatant(state, str(cmd.payload.get("target", "")))
	var by: Dictionary = e["grappled_by"] if e.get("grappled_by") is Dictionary else {}
	var holder := String(g.get("name", by.get("name", "")))
	var dc := int(cmd.payload.get("dc", 0))
	var against := ""
	var won := false
	if dc > 0:
		won = int(ra["total"]) >= dc
		against = "DC %d" % dc
	else:
		var rd := _roll(cmd.payload.get("defend_roll"))
		if rd.is_empty() or g.is_empty():
			return Result.fail(&"no_roll", "The grappler's Athletics check is missing. Roll the escape again.")
		won = int(ra["total"]) > int(rd["total"])  # a tie: the grapple holds
		against = "Athletics %d" % int(rd["total"])
	var tx := _begin(state, cmd, ctx, w)
	var spent := _spend(tx, e, {"spend": "action"})
	var grip := ("%s's grapple" % holder) if not holder.is_empty() else "the grapple"
	var nums := "%s %d vs %s" % [skill.capitalize(), int(ra["total"]), against]
	var text := ""
	if won:
		var r := _remove_condition(tx, String(e["id"]), "grappled")
		if not r.ok:
			return r
		if e.has("grappled_by"):
			_cput(tx, String(e["id"]), "grappled_by", null)
		text = "%s escapes %s (%s)." % [e["name"], grip, nums]
	else:
		text = "%s fails to escape %s (%s)." % [e["name"], grip, nums]
	var secret := bool(e.get("hidden", false)) or bool(g.get("hidden", false))
	var extra := {"actor": String(e["id"]), "fx": {"kind": "escape" if won else "contest_failed", "target": String(e["id"])}}
	if not g.is_empty():
		extra["target"] = String(g["id"])
	_log(tx, "contest", text, text + ((" " + spent) if not spent.is_empty() else ""), secret, extra)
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
