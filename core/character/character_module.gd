class_name CharacterModule
extends RefCounted
## Phase 5, The Heroes: player characters as a Lantern module (register(reg) and initial(state), like
## CounterModule). Every change is a command that becomes events; every event can be undone; every change to
## a character lands in its audit trail (who, when, what).
##
## state["heroes"] = {
##   "characters": {chr_id: {"id", "sheet" (content/schemas/character.schema.json), "meta" (owner, status,
##                  appearance, counters, notes, locks, pending, audit, version...)}},
##   "stash": {"items": [item instances], "currency": {cp..pp}},   the party stash
##   "party_notes": String,                                          shared party notes
##   "policy": {...},                                                the DM's rules (data/policy_defaults.json)
##   "archive": {chr_id: [{"version", "seq", "sheet", "meta"}]}      replaced versions ("start over" keeps them)
##   "loot": {loot_id: {"id", "name", "items": [instances + "dm_note"?], "currency", "visible", "note",
##            "dm_note", "place": {...}}}                            loot piles and containers (D2-SYS-46);
##                                                                   hidden ones and every dm_note reach the DM only
## }
##
## COMMANDS (payloads; "id" is the character id). Players may change their own characters; the DM any.
##   character.create        {record?: {sheet, meta}, owner?, source?}   a new character (value: events; id in payload)
##   character.import        {data: Lantern export or bare sheet}        a copy of an exported character
##   character.delete        {id}                                        removes it (undo brings it back)
##   character.claim         {id, owner?, seat?}                         a player takes an unowned character;
##                                                                       the DM can assign any owner and link
##                                                                       it to a lobby seat (the hero id)
##   character.edit          {id, changes: {path: value}}                any field the player may change
##                                                                       ("sheet/details/ideals", "meta/appearance/scale")
##   character.dm.edit       {id, changes: {path: value}, reason}        DM "CATCH UP": set any stat, level,
##                                                                       resource or item list directly, as one
##                                                                       undoable step, reason in the audit trail
##   character.reset         {id, record?: {sheet, meta}}                DM "START OVER": replace with a fresh
##                                                                       build (or a blank one); the old version
##                                                                       goes to the archive
##   character.restore       {id, index}                                 DM: bring back an archived version
##   character.finish        {id, record: {sheet, meta}}                 the builder finishes a draft (a starter
##                                                                       or a sent-back character); the owner
##                                                                       while it's a draft, the DM any time
##   character.submit        {id}                                        the player is done building
##   character.review        {id, approve: bool, note?}                  DM approves or sends back
##   character.ability.set   {id, ability, score}
##   character.hp.damage     {id, amount, type?, magical?, crit?, same_hit?}  resistances, temp HP, death saves
##                                                                       (same_hit: a later part of one hit, so
##                                                                       at 0 HP it costs no more death saves)
##   character.hp.heal       {id, amount}
##   character.hp.temp       {id, amount}                                the higher amount wins
##   character.hp.set        {id, current}
##   character.death_save    {id, roll}                                  d20 rolled on the host
##   character.hit_die.spend {id, die, roll}
##   character.slot.use      {id, level, pact?, n?}                      n = -1 restores one
##   character.resource.use  {id, key, n?}                               class feature id or "counter:<id>"
##   character.counter.add   {id, label, max, recharge}                  custom counters with a recharge rule
##   character.counter.remove {id, counter}
##   character.condition.add {id, condition, level?, source?}
##   character.condition.remove {id, condition}
##   character.concentration.set {id, spell}                             "" ends it
##   character.inspiration.set {id, on}
##   character.item.add      {id, item, qty?, name?, container?, price?: {"gp": 5}}   price is paid with change
##   character.item.remove   {id, uid, qty?}
##   character.item.update   {id, uid, changes: {equipped, attuned, two_handed, container, name, qty}}
##   character.coins.change  {id, delta: {"gp": -3}}                     automatic change-making
##   character.stash.put     {id, uid?, qty?, coins?}                    to the party stash
##   character.stash.take    {id, uid?, qty?, coins?}                    from the party stash
##   character.party_notes.set {text}
##   character.xp.add        {id | ids, amount}                          (DM) plain XP change, no log entry
##   character.xp.award      {characters?: [ids], amount, reason?, split?: "each" | "even", amounts?: {id: n}}
##                                                                       DM: XP into sheet/xp and sheet/xp_log; no ids =
##                                                                       every hero in play; "even" splits the amount
##   character.level.grant   {characters?: [ids], n?}                    DM, milestone levelling: each may level up n
##                                                                       times (meta/level_grants; level_up uses one)
##   character.exhaustion.set {id | characters: [ids] | levels: {id: n}, level?, confirm_death?, source?}
##                                                                       0-6; level 6 (death) needs confirm_death
##   character.give          {id, to, uid?, qty?, coins?}                straight from one character to another
##   character.loot.create   {name, items?: [{item, qty?, name?, note?, dm_note?, effects?}], coins?, visible?,
##                            note?, dm_note?, place?, new_id?}         DM: a loot pile or container
##   character.loot.update   {loot, changes: {name, visible, note, dm_note, place}}   DM
##   character.loot.add      {loot, items?, coins?}                      DM: more in a pile
##   character.loot.take    {id, loot, uid?, qty?, coins?}              a character takes from a visible pile
##   character.loot.put     {id, loot, uid?, qty?, coins?}              a character drops something into a pile
##   character.loot.split   {loot ("stash" = the party stash), characters?: [ids]}   DM: coins split evenly,
##                                                                       the remainder stays
##   character.loot.remove  {loot, to_stash?}                           DM: removes a pile (or empties it into
##                                                                       the party stash)
##   character.coins.pay    {characters?: [ids], coins, split?: "each" | "even"}  DM: pays coins out of nowhere
##                                                                       (a contract reward); "even" leaves the
##                                                                       remainder in the party stash
##   character.override.set {id, stat, value (null clears), reason}     DM: fix any derived number ("ac",
##                                                                       "hp_max", "save.dex", "skill.stealth",
##                                                                       "speed", "speed.fly", "initiative"...)
##   character.confirm      {id, paths?: [...]}                         player or DM: clears "unconfirmed" marks
##                                                                       (no paths: all of them)
##   character.unconfirm    {id, path, note?}                           DM: marks a value as still to confirm
##   character.effect.add   {id, spell? | effects: [...] + key + source, duration?}   an active effect on the sheet
##                                                                       (Mage Armor, Shield of Faith, a potion);
##                                                                       ending concentration ends the spell's ones
##   character.effect.remove {id, key}                                  ends them (key: the spell id)
##   character.level_up      {id, class, hp_mode, hp_roll?, subclass?, asi? | feat?, options?}
##   character.rest          {id, kind: short_rest | long_rest, hit_dice?: [{die, roll}]}
##   character.rest.group    {ids, kind}                                 DM: the whole party rests
##   character.spell.set     {id, spell, list: known | prepared, on}
##   character.lock.set      {id ("" = the whole table), group, locked, reason?}  DM field locks (data/field_groups.json),
##                                                                       the reason shown to players
##   character.policy.set    {changes}                                   DM: approvals, creation methods...
##   character.request.decide {id, request, approve}                     DM answers a change waiting for approval
##
## EVENTS: character.sheet.created / .removed {id, record}; character.sheet.changed {id, ops, what};
## character.party.changed {ops, what}. Ops are CharacterData's. Their inverses undo them exactly. Each change
## lands in the character's audit trail: {seq, actor, role, at, what, changes: [{p, from, to}]}.
##
## WHO MAY ACT (players drop in and out): ownership decides, unless the host has set `control` from the
## lobby (CharacterModule.control = CharacterModule.lobby_control(lobby)). Then a character linked to a seat
## (meta/seat, the lobby's hero id) obeys TableLobby.can_control: its player while here, a stand-in the DM
## named, and always the DM, who plays the heroes of absent players ("piloted by the DM") and hands them back
## when their player rejoins. character.dm.edit stays DM-only either way.
##
## PROJECTION (spoiler firewall): project(state, viewer) is what a viewer may see of state.heroes;
## project_event(event, viewer, state) blanks private values in an event for that viewer.

const CREATE := &"character.create"
const IMPORT := &"character.import"
const DELETE := &"character.delete"
const CLAIM := &"character.claim"
const EDIT := &"character.edit"
const DM_EDIT := &"character.dm.edit"
const RESET := &"character.reset"
const RESTORE := &"character.restore"
const FINISH := &"character.finish"
const SUBMIT := &"character.submit"
const REVIEW := &"character.review"
const ABILITY_SET := &"character.ability.set"
const HP_DAMAGE := &"character.hp.damage"
const HP_HEAL := &"character.hp.heal"
const HP_TEMP := &"character.hp.temp"
const HP_SET := &"character.hp.set"
const DEATH_SAVE := &"character.death_save"
const HIT_DIE := &"character.hit_die.spend"
const SLOT_USE := &"character.slot.use"
const RESOURCE_USE := &"character.resource.use"
const COUNTER_ADD := &"character.counter.add"
const COUNTER_REMOVE := &"character.counter.remove"
const CONDITION_ADD := &"character.condition.add"
const CONDITION_REMOVE := &"character.condition.remove"
const CONCENTRATION := &"character.concentration.set"
const INSPIRATION := &"character.inspiration.set"
const ITEM_ADD := &"character.item.add"
const ITEM_REMOVE := &"character.item.remove"
const ITEM_UPDATE := &"character.item.update"
const COINS := &"character.coins.change"
const STASH_PUT := &"character.stash.put"
const STASH_TAKE := &"character.stash.take"
const PARTY_NOTES := &"character.party_notes.set"
const XP_ADD := &"character.xp.add"
const LEVEL_UP := &"character.level_up"
const REST := &"character.rest"
const GROUP_REST := &"character.rest.group"
const SPELL_SET := &"character.spell.set"
const LOCK := &"character.lock.set"
const POLICY := &"character.policy.set"
const DECIDE := &"character.request.decide"
const XP_AWARD := &"character.xp.award"
const LEVEL_GRANT := &"character.level.grant"
const EXHAUSTION := &"character.exhaustion.set"
const GIVE := &"character.give"
const LOOT_CREATE := &"character.loot.create"
const LOOT_UPDATE := &"character.loot.update"
const LOOT_ADD := &"character.loot.add"
const LOOT_TAKE := &"character.loot.take"
const LOOT_PUT := &"character.loot.put"
const LOOT_SPLIT := &"character.loot.split"
const LOOT_REMOVE := &"character.loot.remove"
const PAY := &"character.coins.pay"
const OVERRIDE := &"character.override.set"
const CONFIRM := &"character.confirm"
const UNCONFIRM := &"character.unconfirm"
const EFFECT_ADD := &"character.effect.add"
const EFFECT_REMOVE := &"character.effect.remove"

const CREATED := &"character.sheet.created"
const REMOVED := &"character.sheet.removed"
const CHANGED := &"character.sheet.changed"
const PARTY_CHANGED := &"character.party.changed"

const ROOT := "heroes"

## Answers of the `control` hook.
const CONTROL_UNKNOWN := 0  # no opinion (no lobby, or the character has no seat): ownership decides
const CONTROL_YES := 1
const CONTROL_NO := 2

## Host-side hook: Callable(actor: String, record: Dictionary) -> int (CONTROL_*). Empty: ownership only.
## Asked when a command is handled (on the host), never when events replay, so replays stay deterministic.
static var control: Callable = Callable()
const MAX_TEXT := 20000


static func register(reg: ActionRegistry) -> void:
	var table: Dictionary[StringName, Callable] = {
		CREATE: _h_create, IMPORT: _h_import, DELETE: _h_delete, CLAIM: _h_claim, EDIT: _h_edit, DM_EDIT: _h_dm_edit,
		RESET: _h_reset, RESTORE: _h_restore, FINISH: _h_finish, SUBMIT: _h_submit, REVIEW: _h_review, ABILITY_SET: _h_ability,
		HP_DAMAGE: _h_damage, HP_HEAL: _h_heal, HP_TEMP: _h_temp, HP_SET: _h_hp_set, DEATH_SAVE: _h_death_save,
		HIT_DIE: _h_hit_die, SLOT_USE: _h_slot, RESOURCE_USE: _h_resource, COUNTER_ADD: _h_counter_add,
		COUNTER_REMOVE: _h_counter_remove, CONDITION_ADD: _h_condition_add, CONDITION_REMOVE: _h_condition_remove,
		CONCENTRATION: _h_concentration, INSPIRATION: _h_inspiration, ITEM_ADD: _h_item_add, ITEM_REMOVE: _h_item_remove,
		ITEM_UPDATE: _h_item_update, COINS: _h_coins, STASH_PUT: _h_stash_put, STASH_TAKE: _h_stash_take,
		PARTY_NOTES: _h_party_notes, XP_ADD: _h_xp, LEVEL_UP: _h_level_up, REST: _h_rest, GROUP_REST: _h_group_rest,
		SPELL_SET: _h_spell, LOCK: _h_lock, POLICY: _h_policy, DECIDE: _h_decide,
		XP_AWARD: _h_xp_award, LEVEL_GRANT: _h_level_grant, EXHAUSTION: _h_exhaustion, GIVE: _h_give,
		LOOT_CREATE: _h_loot_create, LOOT_UPDATE: _h_loot_update, LOOT_ADD: _h_loot_add, LOOT_TAKE: _h_loot_take,
		LOOT_PUT: _h_loot_put, LOOT_SPLIT: _h_loot_split, LOOT_REMOVE: _h_loot_remove, PAY: _h_pay,
		OVERRIDE: _h_override, CONFIRM: _h_confirm, UNCONFIRM: _h_unconfirm, EFFECT_ADD: _h_effect_add, EFFECT_REMOVE: _h_effect_remove,
	}
	for type: StringName in table:
		reg.command(type, table[type])
	reg.event(CREATED, _reduce_created, _invert_created, _describe, _guard_created)
	reg.event(REMOVED, _reduce_removed, _invert_removed, _describe, _guard_removed)
	reg.event(CHANGED, _reduce_changed, _invert_changed, _describe, _guard_changed)
	reg.event(PARTY_CHANGED, _reduce_party, _invert_party, _describe, _guard_party)


static func initial(state: Dictionary) -> void:
	state[ROOT] = {"characters": {}, "stash": {"items": [], "currency": {"cp": 0, "sp": 0, "ep": 0, "gp": 0, "pp": 0}},
		"party_notes": "", "policy": CharacterData.policy_defaults(), "archive": {}, "loot": {}}


# ------------------------------------------------------------------------------------------------ reading

static func heroes(state: Dictionary) -> Dictionary:
	return state.get(ROOT, {})


static func record(state: Dictionary, id: String) -> Dictionary:
	return (heroes(state).get("characters", {}) as Dictionary).get(id, {})


## Every character, sorted by name.
static func characters(state: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for v: Variant in (heroes(state).get("characters", {}) as Dictionary).values():
		out.append(v)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String((a["sheet"] as Dictionary).get("name", "")) < String((b["sheet"] as Dictionary).get("name", "")))
	return out


static func owned_by(state: Dictionary, actor: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for r: Dictionary in characters(state):
		if String((r["meta"] as Dictionary).get("owner", "")) == actor:
			out.append(r)
	return out


static func policy(state: Dictionary) -> Dictionary:
	var p := CharacterData.policy_defaults()
	p.merge(heroes(state).get("policy", {}), true)
	return p


## Where a character stands on levelling at this table (RulesAdapter.xp_progress with the table's rule and the
## DM's milestone grants): {"xp", "level", "next_level_xp", "to_next", "progress", "ready", "levelling", "grants"...}.
static func xp_status(state: Dictionary, id: String) -> Dictionary:
	var rec := record(state, id)
	if rec.is_empty():
		return {}
	return RulesAdapter.xp_progress(rec.get("sheet", {}), String(policy(state).get("levelling", "xp")), int(CharacterData.read(rec, "meta/level_grants", 0)))


static func archive(state: Dictionary, id: String) -> Array:
	return (heroes(state).get("archive", {}) as Dictionary).get(id, [])


## What `viewer` ({"id": actor, "role": "dm" | "player" | "spectator"}, as in Vis) may see of state.heroes, for
## the per-player snapshot (Phase 3 spoiler firewall):
## - the DM's notes on a character ("dm" groups) only reach the DM;
## - private notes ("owner" groups) reach their owner, and the DM only when the owner shares them;
## - other players' pending requests and the archive of replaced versions stay with the DM.
static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	var who := String(viewer.get("id", ""))
	var dm := String(viewer.get("role", "")) == String(CommandContext.DM)
	var h := heroes(state).duplicate(true)
	for rv: Variant in (h.get("characters", {}) as Dictionary).values():
		_redact_record(rv as Dictionary, who, dm)
	if not dm:
		h["archive"] = {}
		h["loot"] = _loot_view(h.get("loot", {}))
	return h


## The same rule for one event ({"type", "payload", ...} as sent on the wire): private values in a
## character.sheet.changed event are blanked for anyone who may not see them. Returns the event to send.
static func project_event(event: Dictionary, viewer: Dictionary, state: Dictionary = {}) -> Dictionary:
	var who := String(viewer.get("id", ""))
	var dm := String(viewer.get("role", "")) == String(CommandContext.DM)
	var type := String(event.get("type", ""))
	var payload: Dictionary = event.get("payload", {})
	var out := event.duplicate(true)
	var p2: Dictionary = out.get("payload", {})
	if type == String(CREATED) or type == String(REMOVED):
		if p2.get("record") is Dictionary:
			_redact_record(p2["record"], who, dm)
		return out
	if type == String(PARTY_CHANGED) and not dm:
		var kept: Array = []
		for ov: Variant in p2.get("ops", []):
			var op: Dictionary = ov
			if String(op.get("p", "")).begins_with("archive"):
				op = {"p": op["p"], "from": null, "to": null}  # keeps the sequence; the archive isn't theirs to see
			elif String(op.get("p", "")) == "loot" or String(op.get("p", "")).begins_with("loot/"):
				op = {"p": op["p"], "from": _loot_view(op.get("from")), "to": _loot_view(op.get("to"))}
			kept.append(op)
		p2["ops"] = kept
		return out
	if type != String(CHANGED):
		return out
	var rec := record(state, String(payload.get("id", "")))
	var owner := String(CharacterData.read(rec, "meta/owner", ""))
	var shared := bool(CharacterData.read(rec, "meta/notes/share_with_dm", false))
	var ops: Array = []
	for ov: Variant in p2.get("ops", []):
		var op: Dictionary = ov
		var path := String(op.get("p", ""))
		if not _may_see(CharacterData.privacy_of(path), who, dm, owner, shared) or (path == "meta/pending" and not dm and who != owner):
			op = {"p": path, "from": _blank(op.get("from")), "to": _blank(op.get("to"))}
		ops.append(op)
	p2["ops"] = ops
	return out


## Thin wrapper for callers that have an actor and a role rather than a viewer.
static func project_for(state: Dictionary, viewer: String, role: StringName) -> Dictionary:
	return project(state, {"id": viewer, "role": String(role)})


static func _may_see(privacy: String, who: String, dm: bool, owner: String, shared: bool) -> bool:
	match privacy:
		"dm":
			return dm
		"owner":
			if dm:
				return shared or owner.is_empty()
			return who == owner and not owner.is_empty()
	return true


## What a player may see of loot: a pile ({"items"...}) or the whole "loot" map. Hidden piles become null (absent);
## the DM's notes on piles and items are dropped.
static func _loot_view(v: Variant) -> Variant:
	if not (v is Dictionary):
		return v
	var d: Dictionary = v
	if d.has("items") and d.has("currency"):
		if not bool(d.get("visible", false)):
			return null
		var out := d.duplicate(true)
		out.erase("dm_note")
		for iv: Variant in out.get("items", []):
			if iv is Dictionary:
				(iv as Dictionary).erase("dm_note")
		return out
	var all := {}
	for k: Variant in d:
		var one: Variant = _loot_view(d[k])
		if one != null:
			all[k] = one
	return all


static func _blank(v: Variant) -> Variant:
	if v is String:
		return ""
	if v is Dictionary:
		var d: Dictionary = (v as Dictionary).duplicate()
		for k: Variant in d:
			d[k] = _blank(d[k])
		return d
	return v


static func _redact_record(rec: Dictionary, who: String, dm: bool) -> void:
	var meta: Dictionary = rec.get("meta", {})
	var owner := String(meta.get("owner", ""))
	var shared := bool((meta.get("notes", {}) as Dictionary).get("share_with_dm", false))
	for g: Variant in CharacterData.groups():
		var gd: Dictionary = g
		var privacy := String(gd.get("private", ""))
		if privacy.is_empty() or _may_see(privacy, who, dm, owner, shared):
			continue
		for pv: Variant in gd.get("paths", []):
			var now: Variant = CharacterData.read(rec, String(pv))
			if now != null:
				CharacterData.write(rec, String(pv), _blank(now))
	if not dm and who != owner:
		meta["pending"] = []


## Why a group is locked for players on this character ("" when it isn't): the DM's note, or a plain default.
static func lock_reason(state: Dictionary, rec: Dictionary, group_id: String) -> String:
	var meta: Dictionary = rec.get("meta", {})
	var pol := policy(state)
	var on_char := (meta.get("locks", []) as Array).has(group_id)
	var on_table := (pol.get("locked_groups", []) as Array).has(group_id)
	if not on_char and not on_table:
		return ""
	var note := String((meta.get("lock_notes", {}) as Dictionary).get(group_id, "")) if on_char else String((pol.get("lock_notes", {}) as Dictionary).get(group_id, ""))
	var base := "The DM has locked %s%s." % [CharacterData.group_label(group_id), (" on " + CharacterOps.name_of(rec)) if on_char else " for every character"]
	return base + (" " + note if not note.is_empty() else " Ask the DM if it needs to change.")


# ------------------------------------------------------------------------------------------------ gatekeeping

## The lobby seat (hero id) a character is linked to, or "".
static func hero_seat(rec: Dictionary) -> String:
	return String(CharacterData.read(rec, "meta/seat", ""))


## The `control` hook for a TableLobby (anything with can_control(actor, hero_id) -> bool). Holds the lobby
## weakly, so a closed table doesn't linger. Characters without a seat fall back to ownership.
static func lobby_control(lobby: Object) -> Callable:
	var ref: WeakRef = weakref(lobby)
	return func(actor: String, rec: Dictionary) -> int:
		var seat := hero_seat(rec)
		var l: Object = ref.get_ref()
		if seat.is_empty() or l == null or not l.has_method(&"can_control"):
			return CONTROL_UNKNOWN
		return CONTROL_YES if bool(l.call(&"can_control", actor, seat)) else CONTROL_NO


## Forgets the host's control hook (the table closed; tests).
static func reset_control() -> void:
	control = Callable()


static func _target(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var id := String(cmd.payload.get("id", ""))
	var rec := record(state, id)
	if rec.is_empty():
		return Result.fail(&"no_character", "That character isn't at this table any more.")
	if ctx.role == CommandContext.SPECTATOR:
		return Result.fail(&"spectator", "Spectators can look but can't change characters.")
	if ctx.is_dm():
		return Result.success(rec)
	var verdict := int(control.call(ctx.actor, rec)) if control.is_valid() else CONTROL_UNKNOWN
	if verdict == CONTROL_YES:
		return Result.success(rec)
	if verdict == CONTROL_NO:
		return Result.fail(&"not_controlling", "You can't act for %s right now: the DM (or a stand-in the DM chose) is playing them. You get them back when you're at the table again." % CharacterOps.name_of(rec))
	var owner := String((rec["meta"] as Dictionary).get("owner", ""))
	if owner.is_empty():
		return Result.fail(&"unclaimed", "%s isn't anyone's yet. Choose \"Play this character\" first." % CharacterOps.name_of(rec))
	if owner != ctx.actor:
		return Result.fail(&"not_yours", "%s belongs to another player. Only they or the DM can change it." % CharacterOps.name_of(rec))
	return Result.success(rec)


## Locks, DM-only groups and approvals. Value: "apply" or "request".
static func _gate(state: Dictionary, ctx: CommandContext, rec: Dictionary, ops: Array) -> Result:
	if ctx.is_dm():
		return Result.success("apply")
	var pol := policy(state)
	var meta: Dictionary = rec.get("meta", {})
	var locks: Array = (meta.get("locks", []) as Array) + (pol.get("locked_groups", []) as Array)
	var need_ok := false
	for gid: String in CharacterData.groups_of_ops(ops):
		var g := CharacterData.group(gid)
		if bool(g.get("dm_only", false)):
			return Result.fail(&"dm_only", "Only the DM can change %s." % g.get("label", gid))
		if String(g.get("private", "")) == "owner" and String(meta.get("owner", "")) != ctx.actor:
			return Result.fail(&"not_yours", "%s's private notes stay with their own player." % CharacterOps.name_of(rec))
		if locks.has(gid):
			return Result.fail(&"locked", lock_reason(state, rec, gid))
		if (pol.get("approval_groups", []) as Array).has(gid):
			need_ok = true
	if need_ok and String(meta.get("status", "draft")) == "approved":
		return Result.success("request")
	return Result.success("apply")


static func _changed(id: String, ops: Array, what: String) -> Dictionary:
	return {"type": CHANGED, "payload": {"id": id, "ops": ops, "what": what}}


static func _party(ops: Array, what: String) -> Dictionary:
	return {"type": PARTY_CHANGED, "payload": {"ops": ops, "what": what}}


## The usual ending of a handler: an outcome from CharacterOps becomes an event, or a request for the DM.
## `extra`: ops that ride along without being gated (bookkeeping the rules themselves make, like using up a
## milestone level grant).
static func _commit(state: Dictionary, cmd: Command, ctx: CommandContext, rec: Dictionary, outcome: Result, extra: Array = []) -> Result:
	if not outcome.ok:
		return outcome
	var v: Dictionary = outcome.value
	var ops: Array = (v.get("ops", []) as Array).duplicate()
	var what := String(v.get("what", ""))
	if ops.is_empty():
		return Result.fail(&"no_change", what if not what.is_empty() else "Nothing changed.")
	var gate := _gate(state, ctx, rec, ops)
	if not gate.ok:
		return gate
	var id := String(rec["id"])
	if String(gate.value) == "request":
		var pending: Array = ((rec["meta"] as Dictionary).get("pending", []) as Array).duplicate(true)
		pending.append({"id": cmd.id, "actor": ctx.actor, "at": ctx.now_ms, "what": what, "ops": ops + extra})
		return Result.success([_changed(id, [CharacterData.set_op(rec, "meta/pending", pending)], "Asked the DM: " + what)])
	return Result.success([_changed(id, ops + extra, what)])


static func _int(payload: Dictionary, key: String, fallback: int = 0) -> int:
	var v: Variant = payload.get(key, fallback)
	if v is int or v is float:
		return int(v)
	if v is String and (v as String).is_valid_int():
		return (v as String).to_int()
	return fallback


static func _derive(rec: Dictionary) -> Dictionary:
	return RulesAdapter.derive(rec.get("sheet", {}))


# ------------------------------------------------------------------------------------------------ create, import, delete

static func _h_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if ctx.role == CommandContext.SPECTATOR:
		return Result.fail(&"spectator", "Spectators can't make characters.")
	var raw: Variant = cmd.payload.get("record", {})
	if not (raw is Dictionary):
		return Result.fail(&"bad_record", "That character couldn't be read.")
	var given: Dictionary = raw
	var owner := ctx.actor if not ctx.is_dm() else String(cmd.payload.get("owner", ""))
	var id := String(cmd.payload.get("new_id", ""))
	if id.is_empty() or not Ids.is_valid(id, "chr_") or not record(state, id).is_empty():
		id = Ids.make("chr_")
	var rec := CharacterData.new_record(id, given.get("sheet", {}) if given.get("sheet") is Dictionary else {}, owner)
	if given.get("meta") is Dictionary:
		var meta: Dictionary = (given["meta"] as Dictionary).duplicate(true)
		for k: String in ["owner", "audit", "pending", "locks"]:
			meta.erase(k)  # never taken from the request
		(rec["meta"] as Dictionary).merge(meta, true)
	var meta2: Dictionary = rec["meta"]
	meta2["owner"] = owner
	if cmd.payload.has("source"):
		meta2["source"] = String(cmd.payload["source"]).left(80)
	if not ctx.is_dm():
		meta2["status"] = "draft"
	var problem := _check_record(rec)
	if not problem.is_empty():
		return Result.fail(&"bad_record", problem)
	var derived := _derive(rec)
	var sync := CharacterOps.sync_resources(rec, derived)
	CharacterData.apply_ops(rec, sync)
	if CharacterData.read(rec, "sheet/hp/current") == null and not (CharacterData.read(rec, "sheet/classes", []) as Array).is_empty():
		CharacterData.write(rec, "sheet/hp/current", CharacterOps.hp_max(derived))
	return Result.success([{"type": CREATED, "payload": {"id": id, "record": rec, "what": "Created %s" % CharacterOps.name_of(rec)}}])


## Plain-English problems with a record's shape (empty when fine). Drafts may be incomplete.
static func _check_record(rec: Dictionary) -> String:
	var text := JsonUtil.stringify(rec)
	if text.length() > 400000:
		return "That character is too big to keep (over 400 KB)."
	var sheet: Dictionary = rec.get("sheet", {})
	if String(sheet.get("name", "")).length() > 60:
		return "Character names are at most 60 letters."
	for cv: Variant in sheet.get("classes", []):
		if not (cv is Dictionary):
			return "A class entry couldn't be read."
		var lvl := int((cv as Dictionary).get("level", 0))
		if lvl < 1 or lvl > 20:
			return "Class levels go from 1 to 20."
	if CharacterData.total_level(sheet) > 20:
		return "A character's levels add up to at most 20."
	for ab: String in CharacterData.ABILITIES:
		var s: Variant = (sheet.get("abilities", {}) as Dictionary).get(ab, 10)
		if not (s is int or s is float) or int(s) < 1 or int(s) > 30:
			return "Ability scores go from 1 to 30."
	return ""


static func _h_import(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var raw: Variant = cmd.payload.get("data", {})
	var r := CharacterIO.from_export(raw)
	if not r.ok:
		return r
	var c := Command.new()
	c.id = cmd.id
	c.type = CREATE
	c.actor = ctx.actor
	c.payload = {"record": r.value, "owner": cmd.payload.get("owner", ""), "source": "import", "new_id": cmd.payload.get("new_id", "")}
	return _h_create(state, c, ctx)


static func _h_delete(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	if not ctx.is_dm() and String((rec["meta"] as Dictionary).get("status", "")) == "approved":
		return Result.fail(&"in_play", "%s is in play: ask the DM to remove them." % CharacterOps.name_of(rec))
	return Result.success([{"type": REMOVED, "payload": {"id": rec["id"], "record": rec, "what": "Removed %s" % CharacterOps.name_of(rec)}}])


static func _h_claim(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var id := String(cmd.payload.get("id", ""))
	var rec := record(state, id)
	if rec.is_empty():
		return Result.fail(&"no_character", "That character isn't at this table any more.")
	var owner := String((rec["meta"] as Dictionary).get("owner", ""))
	if ctx.is_dm():
		var to := String(cmd.payload.get("owner", owner))
		var ops: Array = []
		if to != owner:
			ops.append(CharacterData.set_op(rec, "meta/owner", to))
		if cmd.payload.has("seat") and String(cmd.payload["seat"]) != hero_seat(rec):
			ops.append(CharacterData.set_op(rec, "meta/seat", String(cmd.payload["seat"]) if not String(cmd.payload["seat"]).is_empty() else null))
		if ops.is_empty():
			return Result.fail(&"no_change", "Nothing to change.")
		return Result.success([_changed(id, ops, "%s now belongs to %s" % [CharacterOps.name_of(rec), to if not to.is_empty() else "the DM"])])
	if ctx.role == CommandContext.SPECTATOR:
		return Result.fail(&"spectator", "Spectators can't play a character.")
	if not owner.is_empty():
		return Result.fail(&"taken", "%s is already someone's character." % CharacterOps.name_of(rec))
	if not bool(policy(state).get("allow_claim", true)):
		return Result.fail(&"dm_assigns", "The DM hands out characters at this table: ask them for this one.")
	return Result.success([_changed(id, [CharacterData.set_op(rec, "meta/owner", ctx.actor)], "%s is now played by %s" % [CharacterOps.name_of(rec), ctx.actor])])


# ------------------------------------------------------------------------------------------------ edits

const _NEVER := ["sheet/id", "sheet/schema_version", "meta/audit", "meta/pending"]


static func _edit_ops(rec: Dictionary, changes: Variant, dm: bool) -> Result:
	if not (changes is Dictionary) or (changes as Dictionary).is_empty():
		return Result.fail(&"no_change", "Nothing to change.")
	var ops: Array = []
	var sim := rec.duplicate(true)
	for k: Variant in changes:
		var path := String(k).strip_edges().trim_prefix("/")
		if not (path.begins_with("sheet/") or path.begins_with("meta/")) or path.contains(".."):
			return Result.fail(&"bad_path", "'%s' isn't part of a character." % path)
		for never: String in _NEVER:
			if path == never or path.begins_with(never + "/"):
				return Result.fail(&"bad_path", "%s can't be edited directly." % CharacterData.path_label(path).capitalize())
		var value: Variant = JsonUtil.round_trip((changes as Dictionary)[k])
		if value is String and (value as String).length() > MAX_TEXT:
			return Result.fail(&"too_long", "That text is too long (the most is %d characters)." % MAX_TEXT)
		var now: Variant = CharacterData.read(sim, path)
		if not dm and now != null and value != null and typeof(now) != typeof(value) and not ((now is int or now is float) and (value is int or value is float)):
			return Result.fail(&"bad_value", "%s needs a different kind of value." % CharacterData.path_label(path).capitalize())
		var op := CharacterData.set_op(sim, path, value)
		if CharacterData.same(op.get("from"), op.get("to")):
			continue
		ops.append(op)
		CharacterData.apply_ops(sim, [op])
	var problem := _check_record(sim)
	if not problem.is_empty():
		return Result.fail(&"bad_value", problem)
	if not dm:
		for op: Variant in ops:
			var p := String((op as Dictionary)["p"])
			for locked: String in _DM_ONLY_PATHS:
				if p == locked or p.begins_with(locked + "/"):
					return Result.fail(&"dm_only", "Only the DM can change %s." % CharacterData.path_label(p))
	var cleared := _cleared_marks(sim, ops)
	if not cleared.is_empty():
		ops.append(cleared)
		CharacterData.apply_ops(sim, [cleared])
	return Result.success({"ops": ops, "sim": sim})


## Paths only the DM changes, even on a player's own character (XP comes from the DM's awards).
const _DM_ONLY_PATHS := ["sheet/xp", "sheet/xp_log", "meta/level_grants", "meta/level_grant_log", "sheet/overrides"]


## The op that drops "unconfirmed" marks covered by these edits ({} when none): editing a value confirms it.
static func _cleared_marks(rec: Dictionary, ops: Array) -> Dictionary:
	var marks: Dictionary = CharacterData.read(rec, "meta/unconfirmed", {}) if CharacterData.read(rec, "meta/unconfirmed") is Dictionary else {}
	if marks.is_empty():
		return {}
	var left := marks.duplicate()
	for ov: Variant in ops:
		var p := String((ov as Dictionary).get("p", ""))
		if p == "meta/unconfirmed":
			return {}
		for k: Variant in marks:
			var mark := String(k)
			if p == mark or p.begins_with(mark + "/") or mark.begins_with(p + "/"):
				left.erase(k)
	if left.size() == marks.size():
		return {}
	return CharacterData.set_op(rec, "meta/unconfirmed", left)


static func _h_edit(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var r := _edit_ops(rec, cmd.payload.get("changes", {}), ctx.is_dm())
	if not r.ok:
		return r
	var ops: Array = (r.value as Dictionary)["ops"]
	var labels: Array[String] = []
	for op: Variant in ops:
		var l := CharacterData.path_label(String((op as Dictionary)["p"]))
		if not labels.has(l):
			labels.append(l)
	return _commit(state, cmd, ctx, rec, CharacterOps.done(ops, "%s: changed %s." % [CharacterOps.name_of(rec), ", ".join(labels)]))


## The DM's "catch up": any fields at once, one undoable step, with the reason in the audit trail.
static func _h_dm_edit(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM can edit a sheet directly. Use the sheet's buttons, or ask the DM.")
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var r := _edit_ops(rec, cmd.payload.get("changes", {}), true)
	if not r.ok:
		return r
	var ops: Array = (r.value as Dictionary)["ops"]
	if ops.is_empty():
		return Result.fail(&"no_change", "Nothing to change.")
	var sim: Dictionary = (r.value as Dictionary)["sim"]
	if (cmd.payload.get("changes", {}) as Dictionary).keys().any(func(k: Variant) -> bool: return String(k).begins_with("sheet/classes")):
		ops.append_array(CharacterOps.sync_resources(sim, _derive(sim)))
	var reason := String(cmd.payload.get("reason", "")).strip_edges().left(200)
	var labels: Array[String] = []
	for op: Variant in ops:
		var l := CharacterData.path_label(String((op as Dictionary)["p"]))
		if not labels.has(l):
			labels.append(l)
	var what := "DM caught up %s: %s" % [CharacterOps.name_of(rec), ", ".join(labels)]
	if not reason.is_empty():
		what += " (%s)" % reason
	return Result.success([_changed(String(rec["id"]), ops, what + ".")])


## The DM's "start over": the current version goes to the archive, and a fresh build (or a blank sheet that
## keeps the name, owner, appearance and notes) takes its place as a draft.
static func _h_reset(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM can start a character over.")
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var id := String(rec["id"])
	var fresh_sheet: Dictionary = {"name": (rec["sheet"] as Dictionary).get("name", "")}
	var given: Variant = cmd.payload.get("record", {})
	if given is Dictionary and (given as Dictionary).get("sheet") is Dictionary:
		fresh_sheet = (given as Dictionary)["sheet"]
	var fresh := CharacterData.new_record(id, fresh_sheet, String((rec["meta"] as Dictionary).get("owner", "")))
	var problem := _check_record(fresh)
	if not problem.is_empty():
		return Result.fail(&"bad_record", problem)
	CharacterData.apply_ops(fresh, CharacterOps.sync_resources(fresh, _derive(fresh)))
	var gm: Dictionary = (given as Dictionary)["meta"] if given is Dictionary and (given as Dictionary).get("meta") is Dictionary else {}
	if CharacterData.read(fresh, "sheet/hp/current") == null and not (CharacterData.read(fresh, "sheet/classes", []) as Array).is_empty():
		CharacterData.write(fresh, "sheet/hp/current", CharacterOps.hp_max(_derive(fresh)))
	# A finished sheet the DM hands over (the campaign's draft of a hero) stays ready to play.
	var status := "approved" if String(gm.get("status", "")) == "approved" else "draft"
	var ops: Array = [
		CharacterData.set_op(rec, "sheet", fresh["sheet"]),
		CharacterData.set_op(rec, "meta/status", status),
		CharacterData.set_op(rec, "meta/counters", {}),
		CharacterData.set_op(rec, "meta/pending", []),
		CharacterData.add_op("meta/version", 1),
	]
	if gm.get("appearance") is Dictionary:
		ops.append(CharacterData.set_op(rec, "meta/appearance", gm["appearance"]))
	for k: String in ["hints", "unconfirmed", "dm_notes"]:
		if gm.has(k) and not CharacterData.same(gm[k], CharacterData.read(rec, "meta/" + k)):
			ops.append(CharacterData.set_op(rec, "meta/" + k, gm[k]))
	var archive_ops := _archive_ops(state, rec, cmd)
	var name := CharacterOps.name_of(rec)
	return Result.success([
		_party(archive_ops, "Kept %s's version %d in the archive" % [name, int((rec["meta"] as Dictionary).get("version", 1))]),
		_changed(id, ops, "DM started %s over (version %d is kept and can be restored)." % [name, int((rec["meta"] as Dictionary).get("version", 1))]),
	])


static func _archive_ops(state: Dictionary, rec: Dictionary, cmd: Command) -> Array:
	var id := String(rec["id"])
	var list: Array = archive(state, id).duplicate(true)
	list.append({"version": int((rec["meta"] as Dictionary).get("version", 1)), "tx": cmd.id, "sheet": rec["sheet"], "meta": _archived_meta(rec["meta"])})
	var keep := int(policy(state).get("archive_keep", 5))
	while list.size() > keep:
		list.remove_at(0)
	return [CharacterData.set_op(heroes(state), "archive/" + id, list)]


static func _archived_meta(meta: Dictionary) -> Dictionary:
	var m := meta.duplicate(true)
	m.erase("audit")
	m.erase("pending")
	m.erase("notes")
	m.erase("dm_notes")
	return m


static func _h_restore(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM can restore an earlier version.")
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var id := String(rec["id"])
	var list := archive(state, id)
	var i := _int(cmd.payload, "index", list.size() - 1)
	if i < 0 or i >= list.size():
		return Result.fail(&"no_version", "There's no archived version %d of %s." % [i, CharacterOps.name_of(rec)])
	var old: Dictionary = list[i]
	var ops: Array = [CharacterData.set_op(rec, "sheet", old.get("sheet", {})), CharacterData.add_op("meta/version", 1)]
	var om: Dictionary = old.get("meta", {})
	for k: String in ["status", "counters", "appearance", "bio"]:
		if om.has(k):
			ops.append(CharacterData.set_op(rec, "meta/" + k, om[k]))
	return Result.success([
		_party(_archive_ops(state, rec, cmd), "Kept %s's current version in the archive" % CharacterOps.name_of(rec)),
		_changed(id, ops, "DM restored %s's version %d." % [CharacterOps.name_of(rec), int(old.get("version", 0))]),
	])


static func _h_finish(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var status := String((rec["meta"] as Dictionary).get("status", "draft"))
	if not ctx.is_dm() and not status in ["draft", "sent_back"]:
		return Result.fail(&"in_play", "%s is already in play: level up from the sheet, or ask the DM to start them over." % CharacterOps.name_of(rec))
	var given: Variant = cmd.payload.get("record", {})
	if not (given is Dictionary) or not ((given as Dictionary).get("sheet") is Dictionary):
		return Result.fail(&"bad_record", "That character couldn't be read.")
	var fresh := CharacterData.new_record(String(rec["id"]), (given as Dictionary)["sheet"], String((rec["meta"] as Dictionary).get("owner", "")))
	var problem := _check_record(fresh)
	if not problem.is_empty():
		return Result.fail(&"bad_record", problem)
	var derived := _derive(fresh)
	CharacterData.apply_ops(fresh, CharacterOps.sync_resources(fresh, derived))
	CharacterData.write(fresh, "sheet/hp/current", CharacterOps.hp_max(derived))
	var ops: Array = [CharacterData.set_op(rec, "sheet", fresh["sheet"])]
	var gm: Dictionary = (given as Dictionary).get("meta", {}) if (given as Dictionary).get("meta") is Dictionary else {}
	for k: String in ["appearance", "hints"]:
		if gm.get(k) is Dictionary:
			ops.append(CharacterData.set_op(rec, "meta/" + k, gm[k]))
	return Result.success([_changed(String(rec["id"]), ops, "%s was finished in the builder." % CharacterOps.name_of(fresh))])


static func _h_submit(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var status := String((rec["meta"] as Dictionary).get("status", "draft"))
	if status in ["pending", "approved"]:
		return Result.fail(&"no_change", "%s is already %s." % [CharacterOps.name_of(rec), CharacterData.status_label(status).to_lower()])
	if (CharacterData.read(rec, "sheet/classes", []) as Array).is_empty() or String(CharacterData.read(rec, "sheet/name", "")).strip_edges().is_empty():
		return Result.fail(&"unfinished", "Give %s a name and a class first." % CharacterOps.name_of(rec))
	var needs := bool(policy(state).get("approval_required", false)) and not ctx.is_dm()
	var to := "pending" if needs else "approved"
	return Result.success([_changed(String(rec["id"]), [CharacterData.set_op(rec, "meta/status", to), CharacterData.set_op(rec, "meta/review_note", "")],
		"%s %s" % [CharacterOps.name_of(rec), "was sent to the DM for approval." if needs else "is ready to play."])])


static func _h_review(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM approves characters.")
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var ok := bool(cmd.payload.get("approve", true))
	var note := String(cmd.payload.get("note", "")).strip_edges().left(500)
	var ops: Array = [CharacterData.set_op(rec, "meta/status", "approved" if ok else "sent_back"), CharacterData.set_op(rec, "meta/review_note", note)]
	var what := "DM approved %s" % CharacterOps.name_of(rec) if ok else "DM sent %s back" % CharacterOps.name_of(rec)
	return Result.success([_changed(String(rec["id"]), ops, what + (": " + note if not note.is_empty() else "") + ".")])


static func _h_ability(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var ab := String(cmd.payload.get("ability", ""))
	if not CharacterData.ABILITIES.has(ab):
		return Result.fail(&"bad_ability", "Pick one of Str, Dex, Con, Int, Wis or Cha.")
	var score := _int(cmd.payload, "score", -1)
	if score < 1 or score > 30:
		return Result.fail(&"bad_score", "Ability scores go from 1 to 30.")
	var op := CharacterData.set_op(rec, "sheet/abilities/" + ab, score)
	if CharacterData.same(op["from"], op["to"]):
		return Result.fail(&"no_change", "%s is already %d." % [CharacterData.ABILITY_LABELS[ab], score])
	return _commit(state, cmd, ctx, rec, CharacterOps.done([op], "%s's base %s is now %d." % [CharacterOps.name_of(rec), CharacterData.ABILITY_LABELS[ab], score]))


# ------------------------------------------------------------------------------------------------ hit points

static func _h_damage(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var dtype := String(cmd.payload.get("type", ""))
	if not dtype.is_empty() and RulesAdapter.entry("damage_type", dtype).is_empty():
		return Result.fail(&"bad_type", "'%s' isn't a damage type." % dtype)
	return _commit(state, cmd, ctx, rec, CharacterOps.damage(rec, _derive(rec), _int(cmd.payload, "amount"), dtype, bool(cmd.payload.get("magical", false)), bool(cmd.payload.get("crit", false)), bool(cmd.payload.get("same_hit", false))))


static func _h_heal(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	return _commit(state, cmd, ctx, t.value, CharacterOps.heal(t.value, _derive(t.value), _int(cmd.payload, "amount")))


static func _h_temp(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	return _commit(state, cmd, ctx, t.value, CharacterOps.temp_hp(t.value, _int(cmd.payload, "amount")))


static func _h_hp_set(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	return _commit(state, cmd, ctx, t.value, CharacterOps.set_hp(t.value, _derive(t.value), _int(cmd.payload, "current")))


static func _h_death_save(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var roll := _int(cmd.payload, "roll")
	if roll < 1 or roll > 20:
		return Result.fail(&"bad_roll", "A death save is a d20 roll, from 1 to 20.")
	return _commit(state, cmd, ctx, t.value, CharacterOps.death_save(t.value, _derive(t.value), roll))


static func _h_hit_die(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	return _commit(state, cmd, ctx, t.value, CharacterOps.spend_hit_die(t.value, _derive(t.value), _int(cmd.payload, "die"), _int(cmd.payload, "roll")))


# ------------------------------------------------------------------------------------------------ resources

static func _h_slot(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	return _commit(state, cmd, ctx, t.value, CharacterOps.use_slot(t.value, _derive(t.value), _int(cmd.payload, "level", 1), bool(cmd.payload.get("pact", false)), _int(cmd.payload, "n", 1)))


static func _h_resource(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	return _commit(state, cmd, ctx, t.value, CharacterOps.use_resource(t.value, _derive(t.value), String(cmd.payload.get("key", "")), _int(cmd.payload, "n", 1)))


static func _h_counter_add(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var label := String(cmd.payload.get("label", ""))
	var cid := String(cmd.payload.get("counter", label.to_snake_case().left(32)))
	if cid.is_empty() or not cid.is_valid_ascii_identifier():
		cid = "counter_%s" % cmd.id.right(6).to_lower()
	return _commit(state, cmd, ctx, t.value, CharacterOps.add_counter(t.value, cid, label, _int(cmd.payload, "max", 1), String(cmd.payload.get("recharge", "long_rest"))))


static func _h_counter_remove(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	return _commit(state, cmd, ctx, t.value, CharacterOps.remove_counter(t.value, String(cmd.payload.get("counter", ""))))


static func _h_condition_add(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	return _commit(state, cmd, ctx, t.value, CharacterOps.add_condition(t.value, String(cmd.payload.get("condition", "")), _int(cmd.payload, "level"), String(cmd.payload.get("source", "")), bool(cmd.payload.get("confirm_death", false))))


static func _h_condition_remove(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	return _commit(state, cmd, ctx, t.value, CharacterOps.remove_condition(t.value, String(cmd.payload.get("condition", ""))))


static func _h_concentration(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	return _commit(state, cmd, ctx, t.value, CharacterOps.set_concentration(t.value, String(cmd.payload.get("spell", ""))))


static func _h_inspiration(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var on := bool(cmd.payload.get("on", true))
	if bool(CharacterData.read(rec, "sheet/inspiration", false)) == on:
		return Result.fail(&"no_change", "Nothing to change.")
	return _commit(state, cmd, ctx, rec, CharacterOps.done([CharacterData.set_op(rec, "sheet/inspiration", on)], "%s %s inspiration." % [CharacterOps.name_of(rec), "has" if on else "used their"]))


# ------------------------------------------------------------------------------------------------ inventory

static func _h_item_add(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var r := CharacterOps.add_item(rec, String(cmd.payload.get("item", "")), _int(cmd.payload, "qty", 1), Ids.make("itm_"), String(cmd.payload.get("name", "")), String(cmd.payload.get("container", "")))
	if not r.ok:
		return r
	var price: Variant = cmd.payload.get("price", {})
	if price is Dictionary and not (price as Dictionary).is_empty():
		var sim := rec.duplicate(true)
		CharacterData.apply_ops(sim, (r.value as Dictionary)["ops"])
		var neg := {}
		for d: Variant in price:
			neg[String(d)] = -absi(int((price as Dictionary)[d]))
		var paid := CharacterOps.change_coins(sim, neg)
		if not paid.ok:
			return paid
		var ops: Array = ((r.value as Dictionary)["ops"] as Array) + ((paid.value as Dictionary)["ops"] as Array)
		return _commit(state, cmd, ctx, rec, CharacterOps.done(ops, "%s Paid %s." % [String((r.value as Dictionary)["what"]), CharacterData.purse_text(price as Dictionary)]))
	return _commit(state, cmd, ctx, rec, r)


static func _h_item_remove(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	return _commit(state, cmd, ctx, t.value, CharacterOps.remove_item(t.value, String(cmd.payload.get("uid", "")), _int(cmd.payload, "qty")))


static func _h_item_update(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var changes: Variant = cmd.payload.get("changes", {})
	if not (changes is Dictionary):
		return Result.fail(&"no_change", "Nothing to change.")
	return _commit(state, cmd, ctx, t.value, CharacterOps.update_item(t.value, String(cmd.payload.get("uid", "")), changes, int(policy(state).get("max_attuned", 3))))


static func _h_coins(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var delta: Variant = cmd.payload.get("delta", {})
	if not (delta is Dictionary):
		return Result.fail(&"no_change", "Enter an amount of coins.")
	return _commit(state, cmd, ctx, t.value, CharacterOps.change_coins(t.value, delta))


## Stash moves touch a character and the party at once; they can't wait for approval half-done.
static func _stash_gate(state: Dictionary, ctx: CommandContext, rec: Dictionary, ops: Array) -> Result:
	var g := _gate(state, ctx, rec, ops)
	if g.ok and String(g.value) == "request":
		return Result.fail(&"needs_dm", "The DM approves item and coin changes at this table: ask the DM to move it for you.")
	return g


static func _h_stash_put(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var h := heroes(state)
	var coins: Variant = cmd.payload.get("coins", {})
	if coins is Dictionary and not (coins as Dictionary).is_empty():
		var neg := {}
		for d: Variant in coins:
			neg[String(d)] = -absi(int((coins as Dictionary)[d]))
		var paid := CharacterOps.change_coins(rec, neg)
		if not paid.ok:
			return paid
		var g := _stash_gate(state, ctx, rec, (paid.value as Dictionary)["ops"])
		if not g.ok:
			return g
		var pos := {}
		for d: Variant in coins:
			pos[String(d)] = absi(int((coins as Dictionary)[d]))
		var got := CharacterOps.change_coins(h, pos, "stash/currency", "The party stash")
		if not got.ok:
			return got
		var what := "%s put %s in the party stash." % [CharacterOps.name_of(rec), CharacterData.purse_text(pos)]
		return Result.success([_changed(String(rec["id"]), (paid.value as Dictionary)["ops"], what), _party((got.value as Dictionary)["ops"], what)])
	var r := CharacterOps.remove_item(rec, String(cmd.payload.get("uid", "")), _int(cmd.payload, "qty"))
	if not r.ok:
		return r
	var g2 := _stash_gate(state, ctx, rec, (r.value as Dictionary)["ops"])
	if not g2.ok:
		return g2
	var removed: Dictionary = (r.value as Dictionary)["removed"]
	var items: Array = ((h.get("stash", {}) as Dictionary).get("items", []) as Array).duplicate(true)
	removed["uid"] = Ids.make("itm_")
	removed["from"] = String(rec["id"])
	items.append(removed)
	var what2 := "%s put %s in the party stash." % [CharacterOps.name_of(rec), CharacterOps.item_label(removed)]
	# "from" isn't part of the character schema, so it only lives in the stash
	return Result.success([_changed(String(rec["id"]), (r.value as Dictionary)["ops"], what2), _party([CharacterData.set_op(h, "stash/items", items)], what2)])


static func _h_stash_take(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var h := heroes(state)
	var coins: Variant = cmd.payload.get("coins", {})
	if coins is Dictionary and not (coins as Dictionary).is_empty():
		var neg := {}
		var pos := {}
		for d: Variant in coins:
			neg[String(d)] = -absi(int((coins as Dictionary)[d]))
			pos[String(d)] = absi(int((coins as Dictionary)[d]))
		var paid := CharacterOps.change_coins(h, neg, "stash/currency", "The party stash")
		if not paid.ok:
			return paid
		var got := CharacterOps.change_coins(rec, pos)
		if not got.ok:
			return got
		var g := _stash_gate(state, ctx, rec, (got.value as Dictionary)["ops"])
		if not g.ok:
			return g
		var what := "%s took %s from the party stash." % [CharacterOps.name_of(rec), CharacterData.purse_text(pos)]
		return Result.success([_party((paid.value as Dictionary)["ops"], what), _changed(String(rec["id"]), (got.value as Dictionary)["ops"], what)])
	var uid := String(cmd.payload.get("uid", ""))
	var items: Array = ((h.get("stash", {}) as Dictionary).get("items", []) as Array).duplicate(true)
	var idx := -1
	for i in range(items.size()):
		if String((items[i] as Dictionary).get("uid", "")) == uid:
			idx = i
	if idx < 0:
		return Result.fail(&"no_item", "That item isn't in the party stash any more.")
	var inst: Dictionary = items[idx]
	var have := int(inst.get("qty", 1))
	var take := _int(cmd.payload, "qty", have)
	take = clampi(take if take > 0 else have, 1, have)
	if take < have:
		inst["qty"] = have - take
	else:
		items.remove_at(idx)
	var moved := inst.duplicate(true)
	moved["qty"] = take
	var r := CharacterOps.add_instance(rec, moved, Ids.make("itm_"))
	if not r.ok:
		return r
	var g2 := _stash_gate(state, ctx, rec, (r.value as Dictionary)["ops"])
	if not g2.ok:
		return g2
	var what2 := "%s took %s%s from the party stash." % [CharacterOps.name_of(rec), ("%d × " % take) if take > 1 else "", CharacterOps.item_label(inst)]
	return Result.success([_party([CharacterData.set_op(h, "stash/items", items)], what2), _changed(String(rec["id"]), (r.value as Dictionary)["ops"], what2)])


static func _h_party_notes(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if ctx.role == CommandContext.SPECTATOR:
		return Result.fail(&"spectator", "Spectators can't edit the party notes.")
	var text := String(cmd.payload.get("text", ""))
	if text.length() > MAX_TEXT:
		return Result.fail(&"too_long", "The party notes can hold up to %d characters." % MAX_TEXT)
	var op := CharacterData.set_op(heroes(state), "party_notes", text)
	if CharacterData.same(op["from"], op["to"]):
		return Result.fail(&"no_change", "Nothing to change.")
	return Result.success([_party([op], "Updated the party notes")])


# ------------------------------------------------------------------------------------------------ progression and rest

static func _h_xp(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var amount := _int(cmd.payload, "amount")
	var ids: Array = cmd.payload.get("ids", []) if cmd.payload.get("ids") is Array else []
	if ids.is_empty():
		var t := _target(state, cmd, ctx)
		if not t.ok:
			return t
		return _commit(state, cmd, ctx, t.value, CharacterOps.add_xp(t.value, amount))
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM awards XP to the whole party.")
	var specs: Array = []
	for idv: Variant in ids:
		var rec := record(state, String(idv))
		if rec.is_empty():
			continue
		var r := CharacterOps.add_xp(rec, amount)
		if r.ok:
			specs.append(_changed(String(rec["id"]), (r.value as Dictionary)["ops"], String((r.value as Dictionary)["what"])))
	if specs.is_empty():
		return Result.fail(&"no_change", "Nobody to award XP to.")
	return Result.success(specs)


static func _h_level_up(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var choices := cmd.payload.duplicate(true)
	var rule := String(policy(state).get("level_up_hp", "player_choice"))
	if rule == "average":
		choices["hp_mode"] = "average"
	elif rule == "roll" and String(choices.get("hp_mode", "")) != "roll":
		return Result.fail(&"must_roll", "The DM has hit points rolled on level up: roll your hit die.")
	var levelling := String(policy(state).get("levelling", "xp"))
	var grants := int(CharacterData.read(rec, "meta/level_grants", 0))
	if not ctx.is_dm() and String((rec["meta"] as Dictionary).get("status", "")) == "approved":
		var lvl := CharacterData.total_level(rec["sheet"])
		if levelling == "milestone":
			if grants <= 0:
				return Result.fail(&"no_milestone", "This table levels up by milestones: the DM grants the level when the party reaches one.")
		else:
			var xp := int(CharacterData.read(rec, "sheet/xp", 0))
			if CharacterData.level_for_xp(xp) <= lvl:
				return Result.fail(&"not_enough_xp", "Level %d needs %d XP; %s has %d. The DM can level you up anyway." % [lvl + 1, CharacterData.xp_for_level(lvl + 1), CharacterOps.name_of(rec), xp])
	var extra: Array = []
	if grants > 0:
		extra.append(CharacterData.add_op("meta/level_grants", -1))  # the granted level is taken
	return _commit(state, cmd, ctx, rec, LevelUp.apply(rec, choices), extra)


static func _h_rest(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var dice: Array = cmd.payload.get("hit_dice", []) if cmd.payload.get("hit_dice") is Array else []
	return _commit(state, cmd, ctx, t.value, CharacterOps.rest(t.value, _derive(t.value), String(cmd.payload.get("kind", "")), dice))


static func _h_group_rest(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM calls a rest for the whole party.")
	var ids: Array = cmd.payload.get("ids", []) if cmd.payload.get("ids") is Array else []
	if ids.is_empty():
		for r: Dictionary in characters(state):
			if String((r["meta"] as Dictionary).get("status", "")) == "approved":
				ids.append(r["id"])
	var kind := String(cmd.payload.get("kind", ""))
	var specs: Array = []
	for idv: Variant in ids:
		var rec := record(state, String(idv))
		if rec.is_empty():
			continue
		var r := CharacterOps.rest(rec, _derive(rec), kind)
		if not r.ok:
			if r.code == &"bad_rest":
				return r
			continue
		if not ((r.value as Dictionary)["ops"] as Array).is_empty():
			specs.append(_changed(String(rec["id"]), (r.value as Dictionary)["ops"], String((r.value as Dictionary)["what"])))
	if specs.is_empty():
		return Result.fail(&"no_change", "Everyone is already rested.")
	return Result.success(specs)


static func _h_spell(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	return _commit(state, cmd, ctx, t.value, CharacterOps.set_spell(t.value, String(cmd.payload.get("spell", "")), String(cmd.payload.get("list", "known")), bool(cmd.payload.get("on", true))))


# ------------------------------------------------------------------------------------------------ the DM's controls

static func _h_lock(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM locks fields.")
	var gid := String(cmd.payload.get("group", ""))
	if CharacterData.group(gid).is_empty():
		return Result.fail(&"bad_group", "There's no field group '%s'." % gid)
	var on := bool(cmd.payload.get("locked", true))
	var reason := String(cmd.payload.get("reason", "")).strip_edges().left(200)
	var id := String(cmd.payload.get("id", ""))
	if id.is_empty():
		var pol := policy(state)
		var locks: Array = (pol.get("locked_groups", []) as Array).duplicate()
		if locks.has(gid) == on:
			return Result.fail(&"no_change", "Nothing to change.")
		if on:
			locks.append(gid)
		else:
			locks.erase(gid)
		var pops: Array = [CharacterData.set_op(heroes(state), "policy/locked_groups", locks)]
		var notes: Dictionary = (pol.get("lock_notes", {}) as Dictionary).duplicate()
		if on and not reason.is_empty():
			notes[gid] = reason
		else:
			notes.erase(gid)
		if not CharacterData.same(notes, pol.get("lock_notes", {})):
			pops.append(CharacterData.set_op(heroes(state), "policy/lock_notes", notes))
		return Result.success([_party(pops, "%s %s for every character" % ["Locked" if on else "Unlocked", CharacterData.group_label(gid)])])
	var rec := record(state, id)
	if rec.is_empty():
		return Result.fail(&"no_character", "That character isn't at this table any more.")
	var list: Array = ((rec["meta"] as Dictionary).get("locks", []) as Array).duplicate()
	if list.has(gid) == on:
		return Result.fail(&"no_change", "Nothing to change.")
	if on:
		list.append(gid)
	else:
		list.erase(gid)
	var cops: Array = [CharacterData.set_op(rec, "meta/locks", list)]
	var cnotes: Dictionary = ((rec["meta"] as Dictionary).get("lock_notes", {}) as Dictionary).duplicate()
	if on and not reason.is_empty():
		cnotes[gid] = reason
	else:
		cnotes.erase(gid)
	if not CharacterData.same(cnotes, (rec["meta"] as Dictionary).get("lock_notes", {})):
		cops.append(CharacterData.set_op(rec, "meta/lock_notes", cnotes))
	return Result.success([_changed(id, cops, "DM %s %s on %s%s." % ["locked" if on else "unlocked", CharacterData.group_label(gid), CharacterOps.name_of(rec), (" (%s)" % reason) if on and not reason.is_empty() else ""])])


static func _h_policy(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM sets the table's character rules.")
	var changes: Variant = cmd.payload.get("changes", {})
	if not (changes is Dictionary):
		return Result.fail(&"no_change", "Nothing to change.")
	var defaults := CharacterData.policy_defaults()
	var ops: Array = []
	for k: Variant in changes:
		var key := String(k)
		if not defaults.has(key):
			return Result.fail(&"bad_setting", "There's no character setting '%s'." % key)
		var v: Variant = JsonUtil.round_trip((changes as Dictionary)[k])
		if typeof(v) != typeof(defaults[key]) and not ((v is int or v is float) and (defaults[key] is int or defaults[key] is float)):
			return Result.fail(&"bad_value", "The setting '%s' needs a different kind of value." % key)
		if key == "levelling" and not String(v) in ["xp", "milestone"]:
			return Result.fail(&"bad_value", "Levelling is either \"xp\" or \"milestone\".")
		var op := CharacterData.set_op(heroes(state), "policy/" + key, v)
		if not CharacterData.same(op["from"], op["to"]):
			ops.append(op)
	if ops.is_empty():
		return Result.fail(&"no_change", "Nothing to change.")
	return Result.success([_party(ops, "DM changed the character rules")])


static func _h_decide(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM answers requests.")
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var pending: Array = ((rec["meta"] as Dictionary).get("pending", []) as Array).duplicate(true)
	var rid := String(cmd.payload.get("request", ""))
	var found: Dictionary = {}
	for p: Variant in pending:
		if String((p as Dictionary).get("id", "")) == rid:
			found = p
	if found.is_empty():
		return Result.fail(&"no_request", "That request has already been answered.")
	pending.erase(found)
	var ops: Array = [CharacterData.set_op(rec, "meta/pending", pending)]
	var approve := bool(cmd.payload.get("approve", true))
	if approve:
		var sim := rec.duplicate(true)
		CharacterData.apply_ops(sim, ops)
		var fits := CharacterData.ops_fit(sim, found.get("ops", []))
		if not fits.ok:
			return Result.fail(&"stale", "That request no longer fits: %s Decline it and ask again." % fits.message)
		ops.append_array(found.get("ops", []))
	return Result.success([_changed(String(rec["id"]), ops, "DM %s: %s" % ["approved" if approve else "declined", found.get("what", "a change")])])


# ------------------------------------------------------------------------------------------------ XP, milestones, exhaustion

## The characters a party-wide DM command means: the ids given, or every hero in play (approved, or linked
## to a lobby seat). Only ids that exist.
static func _party_ids(state: Dictionary, payload: Dictionary) -> Array[String]:
	var given: Variant = payload.get("characters", payload.get("ids", []))
	var out: Array[String] = []
	if given is Array and not (given as Array).is_empty():
		for v: Variant in given:
			if not record(state, String(v)).is_empty() and not out.has(String(v)):
				out.append(String(v))
		return out
	for r: Dictionary in characters(state):
		if String((r["meta"] as Dictionary).get("status", "")) == "approved" or not hero_seat(r).is_empty():
			out.append(String(r["id"]))
	return out


static func _h_xp_award(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM awards XP.")
	var reason := String(cmd.payload.get("reason", "")).strip_edges()
	var amounts: Dictionary = {}
	var leftover := 0
	if cmd.payload.get("amounts") is Dictionary and not (cmd.payload["amounts"] as Dictionary).is_empty():
		for k: Variant in cmd.payload["amounts"]:
			if not record(state, String(k)).is_empty():
				amounts[String(k)] = int((cmd.payload["amounts"] as Dictionary)[k])
	else:
		var ids := _party_ids(state, cmd.payload)
		if ids.is_empty():
			return Result.fail(&"nobody", "There's nobody to award XP to yet.")
		var amount := _int(cmd.payload, "amount")
		if amount == 0:
			return Result.fail(&"no_change", "Enter some XP, like 300.")
		var each := amount
		if String(cmd.payload.get("split", "each")) == "even":
			each = int(float(amount) / ids.size())  # toward zero, so a negative correction splits the same way
			leftover = amount - each * ids.size()
		for id: String in ids:
			amounts[id] = each
	var specs: Array = []
	var keep := int(policy(state).get("xp_log_keep", 100))
	for id: Variant in amounts:
		var rec := record(state, String(id))
		var r := CharacterOps.award_xp(rec, int(amounts[id]), reason, ctx.actor, ctx.now_ms, keep)
		if r.ok:
			specs.append(_changed(String(id), (r.value as Dictionary)["ops"], "DM: " + String((r.value as Dictionary)["what"])))
	if specs.is_empty():
		return Result.fail(&"no_change", "Nobody's XP changed.")
	if leftover != 0:
		var last: Dictionary = specs.back()
		(last["payload"] as Dictionary)["what"] = String((last["payload"] as Dictionary)["what"]).trim_suffix(".") + " (%d XP didn't split evenly and was left over)." % leftover
	return Result.success(specs)


static func _h_level_grant(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM grants levels.")
	var n := clampi(_int(cmd.payload, "n", 1), -20, 20)
	if n == 0:
		return Result.fail(&"no_change", "Grant at least one level.")
	var specs: Array = []
	for id: String in _party_ids(state, cmd.payload):
		var rec := record(state, id)
		var have := int(CharacterData.read(rec, "meta/level_grants", 0))
		var to := maxi(0, have + n)
		if CharacterData.total_level(rec["sheet"]) >= 20 and n > 0 or to == have:
			continue
		var log: Array = (CharacterData.read(rec, "meta/level_grant_log", []) as Array).duplicate(true)
		log.append({"n": to - have, "by": ctx.actor, "at": ctx.now_ms})
		if log.size() > 50:
			log = log.slice(log.size() - 50)
		specs.append(_changed(id, [CharacterData.add_op("meta/level_grants", to - have), CharacterData.set_op(rec, "meta/level_grant_log", log)],
			"DM %s %s %s (milestone): %d to take." % ["granted" if n > 0 else "took back", CharacterOps.name_of(rec), "a level" if absi(to - have) == 1 else "%d levels" % absi(to - have), to]))
	if specs.is_empty():
		return Result.fail(&"no_change", "Nobody to grant a level to.")
	return Result.success(specs)


static func _h_exhaustion(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var confirm := bool(cmd.payload.get("confirm_death", false))
	var source := String(cmd.payload.get("source", ""))
	if cmd.payload.has("id") and not cmd.payload.has("characters") and not cmd.payload.has("levels"):
		var t := _target(state, cmd, ctx)
		if not t.ok:
			return t
		var one := CharacterOps.set_exhaustion(t.value, _int(cmd.payload, "level"), confirm, source)
		return _commit(state, cmd, ctx, t.value, one, _confirming(t.value, one, ctx))
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM sets the whole party's exhaustion.")
	var levels: Dictionary = {}
	if cmd.payload.get("levels") is Dictionary:
		for k: Variant in cmd.payload["levels"]:
			levels[String(k)] = int((cmd.payload["levels"] as Dictionary)[k])
	else:
		for id: String in _party_ids(state, cmd.payload):
			levels[id] = _int(cmd.payload, "level")
	var specs: Array = []
	for id: Variant in levels:
		var rec := record(state, String(id))
		if rec.is_empty():
			continue
		var r := CharacterOps.set_exhaustion(rec, int(levels[id]), confirm, source)
		if not r.ok:
			if r.code == &"confirm_death":
				return r
			continue
		specs.append(_changed(String(id), ((r.value as Dictionary)["ops"] as Array) + _confirming(rec, r, ctx), String((r.value as Dictionary)["what"])))
	if specs.is_empty():
		return Result.fail(&"no_change", "Nobody's exhaustion changed.")
	return Result.success(specs)


## When the DM sets a value directly, its "unconfirmed" mark goes (the DM has decided). [] or [the op].
static func _confirming(rec: Dictionary, outcome: Result, ctx: CommandContext) -> Array:
	if not ctx.is_dm() or not outcome.ok:
		return []
	var op := _cleared_marks(rec, (outcome.value as Dictionary).get("ops", []))
	return [] if op.is_empty() else [op]


# ------------------------------------------------------------------------------------------------ giving and loot

## Coins as {denom: positive amount} from a payload value, or {} (the reason in `why`).
static func _coins_of(v: Variant) -> Dictionary:
	var out := {}
	if not (v is Dictionary):
		return out
	for d: Variant in v:
		var n := absi(int((v as Dictionary)[d]))
		if n > 0 and CharacterData.coin_value(String(d)) > 0:
			out[String(d)] = n
	return out


static func _negated(coins: Dictionary) -> Dictionary:
	var out := {}
	for d: Variant in coins:
		out[d] = -int(coins[d])
	return out


static func _h_give(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var to_id := String(cmd.payload.get("to", ""))
	var dest := record(state, to_id)
	if dest.is_empty():
		return Result.fail(&"no_character", "The character to give it to isn't at this table.")
	if to_id == String(rec["id"]):
		return Result.fail(&"same", "%s already has it." % CharacterOps.name_of(rec))
	var coins := _coins_of(cmd.payload.get("coins", {}))
	var out_ops: Array = []
	var in_ops: Array = []
	var what := ""
	if not coins.is_empty():
		var paid := CharacterOps.change_coins(rec, _negated(coins))
		if not paid.ok:
			return paid
		var got := CharacterOps.change_coins(dest, coins)
		if not got.ok:
			return got
		out_ops = (paid.value as Dictionary)["ops"]
		in_ops = (got.value as Dictionary)["ops"]
		what = "%s gave %s to %s." % [CharacterOps.name_of(rec), CharacterData.purse_text(coins), CharacterOps.name_of(dest)]
	else:
		var r := CharacterOps.remove_item(rec, String(cmd.payload.get("uid", "")), _int(cmd.payload, "qty"))
		if not r.ok:
			return r
		var removed: Dictionary = (r.value as Dictionary)["removed"]
		var add := CharacterOps.add_instance(dest, removed, Ids.make("itm_"))
		if not add.ok:
			return add
		out_ops = (r.value as Dictionary)["ops"]
		in_ops = (add.value as Dictionary)["ops"]
		var qty := int(removed.get("qty", 1))
		what = "%s gave %s%s to %s." % [CharacterOps.name_of(rec), ("%d × " % qty) if qty > 1 else "", CharacterOps.item_label(removed), CharacterOps.name_of(dest)]
	for pair: Array in [[rec, out_ops], [dest, in_ops]]:
		var g := _stash_gate(state, ctx, pair[0], pair[1])
		if not g.ok:
			return g
	return Result.success([_changed(String(rec["id"]), out_ops, what), _changed(to_id, in_ops, what)])


static func loot(state: Dictionary) -> Dictionary:
	return heroes(state).get("loot", {}) if heroes(state).get("loot") is Dictionary else {}


static func loot_pile(state: Dictionary, loot_id: String) -> Dictionary:
	return loot(state).get(loot_id, {})


## Loot items from a payload: [{uid, item, qty, name?, note?, dm_note?, effects?}] (problems in the value's "error").
static func _loot_items(raw: Variant) -> Result:
	var out: Array = []
	if raw == null:
		return Result.success(out)
	if not (raw is Array):
		return Result.fail(&"bad_items", "Loot items should be a list.")
	for v: Variant in raw:
		var d: Dictionary = {"item": String(v)} if v is String else (v as Dictionary) if v is Dictionary else {}
		var item := String(d.get("item", "")).strip_edges()
		var name := String(d.get("name", "")).strip_edges().left(60)
		if item.is_empty() and name.is_empty():
			return Result.fail(&"bad_items", "Each loot item needs an item id or a name.")
		if item.is_empty():
			item = "trinket"  # a named curio when the DM types only a name
		var qty := clampi(int(d.get("qty", 1)), 1, 9999)
		var inst := {"uid": Ids.make("itm_"), "item": item, "qty": qty}
		if not name.is_empty():
			inst["name"] = name
		for k: String in ["note", "dm_note"]:
			if not String(d.get(k, "")).strip_edges().is_empty():
				inst[k] = String(d[k]).strip_edges().left(2000)
		if d.get("effects") is Array and not (d["effects"] as Array).is_empty():
			inst["effects"] = JsonUtil.round_trip(d["effects"])
		out.append(inst)
	return Result.success(out)


static func _loot_op(state: Dictionary, loot_id: String, pile: Variant) -> Dictionary:
	return CharacterData.set_op(heroes(state), "loot/" + loot_id, pile)


static func _pile_label(pile: Dictionary) -> String:
	return String(pile.get("name", "the loot"))


static func _h_loot_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM places loot.")
	var name := String(cmd.payload.get("name", "")).strip_edges().left(60)
	if name.is_empty():
		name = "Loot"
	var items := _loot_items(cmd.payload.get("items", []))
	if not items.ok:
		return items
	var id := String(cmd.payload.get("new_id", ""))
	if id.is_empty() or not Ids.is_valid(id, "loot_") or not loot_pile(state, id).is_empty():
		id = Ids.make("loot_")
	var purse := {"cp": 0, "sp": 0, "ep": 0, "gp": 0, "pp": 0}
	purse.merge(_coins_of(cmd.payload.get("coins", {})), true)
	var pile := {"id": id, "name": name, "items": items.value, "currency": purse, "visible": bool(cmd.payload.get("visible", false)),
		"note": String(cmd.payload.get("note", "")).left(2000), "dm_note": String(cmd.payload.get("dm_note", "")).left(4000),
		"place": JsonUtil.round_trip(cmd.payload.get("place", {})) if cmd.payload.get("place") is Dictionary else {}}
	return Result.success([_party([_loot_op(state, id, pile)], "DM placed %s%s" % [name, "" if pile["visible"] else " (hidden)"])])


static func _h_loot_update(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM changes loot piles.")
	var lid := String(cmd.payload.get("loot", ""))
	var pile := loot_pile(state, lid).duplicate(true)
	if pile.is_empty():
		return Result.fail(&"no_loot", "That loot isn't there any more.")
	var changes: Dictionary = cmd.payload.get("changes", {}) if cmd.payload.get("changes") is Dictionary else {}
	for k: Variant in changes:
		match String(k):
			"name":
				pile["name"] = String(changes[k]).strip_edges().left(60)
			"visible":
				pile["visible"] = bool(changes[k])
			"note":
				pile["note"] = String(changes[k]).left(2000)
			"dm_note":
				pile["dm_note"] = String(changes[k]).left(4000)
			"place":
				pile["place"] = JsonUtil.round_trip(changes[k]) if changes[k] is Dictionary else {}
			_:
				return Result.fail(&"bad_field", "Loot piles can't change '%s'." % k)
	if CharacterData.same(pile, loot_pile(state, lid)):
		return Result.fail(&"no_change", "Nothing to change.")
	var what := "DM updated %s" % _pile_label(pile)
	if changes.has("visible"):
		what = "DM %s %s" % ["revealed" if bool(pile["visible"]) else "hid", _pile_label(pile)]
	return Result.success([_party([_loot_op(state, lid, pile)], what)])


static func _h_loot_add(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM adds loot.")
	var lid := String(cmd.payload.get("loot", ""))
	var pile := loot_pile(state, lid).duplicate(true)
	if pile.is_empty():
		return Result.fail(&"no_loot", "That loot isn't there any more.")
	var items := _loot_items(cmd.payload.get("items", []))
	if not items.ok:
		return items
	var coins := _coins_of(cmd.payload.get("coins", {}))
	if (items.value as Array).is_empty() and coins.is_empty():
		return Result.fail(&"no_change", "Add items or coins.")
	(pile["items"] as Array).append_array(items.value)
	for d: Variant in coins:
		(pile["currency"] as Dictionary)[d] = int((pile["currency"] as Dictionary).get(d, 0)) + int(coins[d])
	return Result.success([_party([_loot_op(state, lid, pile)], "DM added to %s" % _pile_label(pile))])


## A character takes items or coins from a pile. Players only from piles the DM has revealed. A DM note on a
## taken item moves to the character's DM notes, so a clue stays secret until it's understood.
static func _h_loot_take(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var lid := String(cmd.payload.get("loot", ""))
	var pile := loot_pile(state, lid).duplicate(true)
	if pile.is_empty() or (not ctx.is_dm() and not bool(pile.get("visible", false))):
		return Result.fail(&"no_loot", "That loot isn't there any more.")
	var coins := _coins_of(cmd.payload.get("coins", {}))
	var who := CharacterOps.name_of(rec)
	if not coins.is_empty():
		var purse: Dictionary = (pile["currency"] as Dictionary).duplicate()
		for d: Variant in coins:
			if int(purse.get(d, 0)) < int(coins[d]):
				return Result.fail(&"not_enough", "%s only holds %s." % [_pile_label(pile), CharacterData.purse_text(purse)])
			purse[d] = int(purse.get(d, 0)) - int(coins[d])
		pile["currency"] = purse
		var got := CharacterOps.change_coins(rec, coins)
		if not got.ok:
			return got
		var g := _stash_gate(state, ctx, rec, (got.value as Dictionary)["ops"])
		if not g.ok:
			return g
		var what := "%s took %s from %s." % [who, CharacterData.purse_text(coins), _pile_label(pile)]
		return Result.success([_party([_loot_op(state, lid, pile)], what), _changed(String(rec["id"]), (got.value as Dictionary)["ops"], what)])
	var uid := String(cmd.payload.get("uid", ""))
	var items: Array = pile["items"]
	var idx := -1
	for i in range(items.size()):
		if String((items[i] as Dictionary).get("uid", "")) == uid:
			idx = i
	if idx < 0:
		return Result.fail(&"no_item", "That isn't in %s any more." % _pile_label(pile))
	var inst: Dictionary = items[idx]
	var have := int(inst.get("qty", 1))
	var take := clampi(_int(cmd.payload, "qty", have) if _int(cmd.payload, "qty", have) > 0 else have, 1, have)
	var moved := inst.duplicate(true)
	moved["qty"] = take
	var secret := String(moved.get("dm_note", ""))
	moved.erase("dm_note")
	moved.erase("uid")
	if take < have:
		inst["qty"] = have - take
	else:
		items.remove_at(idx)
	var add := CharacterOps.add_instance(rec, moved, Ids.make("itm_"))
	if not add.ok:
		return add
	var ops: Array = (add.value as Dictionary)["ops"]
	var g2 := _stash_gate(state, ctx, rec, ops)
	if not g2.ok:
		return g2
	if not secret.is_empty():
		var notes := String(CharacterData.read(rec, "meta/dm_notes", ""))
		var line := "[%s, from %s] %s" % [CharacterOps.item_label(moved), _pile_label(pile), secret]
		ops = ops + [CharacterData.set_op(rec, "meta/dm_notes", (notes + "\n" + line).strip_edges() if not notes.is_empty() else line)]
	var what2 := "%s took %s%s from %s." % [who, ("%d × " % take) if take > 1 else "", CharacterOps.item_label(moved), _pile_label(pile)]
	return Result.success([_party([_loot_op(state, lid, pile)], what2), _changed(String(rec["id"]), ops, what2)])


static func _h_loot_put(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var lid := String(cmd.payload.get("loot", ""))
	var pile := loot_pile(state, lid).duplicate(true)
	if pile.is_empty() or (not ctx.is_dm() and not bool(pile.get("visible", false))):
		return Result.fail(&"no_loot", "That loot isn't there any more.")
	var coins := _coins_of(cmd.payload.get("coins", {}))
	var who := CharacterOps.name_of(rec)
	var ops: Array = []
	var what := ""
	if not coins.is_empty():
		var paid := CharacterOps.change_coins(rec, _negated(coins))
		if not paid.ok:
			return paid
		ops = (paid.value as Dictionary)["ops"]
		for d: Variant in coins:
			(pile["currency"] as Dictionary)[d] = int((pile["currency"] as Dictionary).get(d, 0)) + int(coins[d])
		what = "%s left %s in %s." % [who, CharacterData.purse_text(coins), _pile_label(pile)]
	else:
		var r := CharacterOps.remove_item(rec, String(cmd.payload.get("uid", "")), _int(cmd.payload, "qty"))
		if not r.ok:
			return r
		ops = (r.value as Dictionary)["ops"]
		var removed: Dictionary = (r.value as Dictionary)["removed"]
		removed["uid"] = Ids.make("itm_")
		(pile["items"] as Array).append(removed)
		what = "%s left %s in %s." % [who, CharacterOps.item_label(removed), _pile_label(pile)]
	var g := _stash_gate(state, ctx, rec, ops)
	if not g.ok:
		return g
	return Result.success([_changed(String(rec["id"]), ops, what), _party([_loot_op(state, lid, pile)], what)])


## Splits the coins of a pile (or the party stash) evenly between characters; what doesn't divide stays.
static func _h_loot_split(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM splits the loot.")
	var lid := String(cmd.payload.get("loot", "stash"))
	var path := "stash/currency" if lid == "stash" else "loot/%s/currency" % lid
	var src: Variant = CharacterData.read(heroes(state), path)
	if not (src is Dictionary):
		return Result.fail(&"no_loot", "That loot isn't there any more.")
	var ids := _party_ids(state, cmd.payload)
	if ids.is_empty():
		return Result.fail(&"nobody", "Nobody to share it with.")
	var share := {}
	var rest := {}
	for d: Variant in CharacterData.coin_order():
		var n := int((src as Dictionary).get(d, 0))
		share[d] = floori(float(n) / ids.size())
		rest[d] = n - int(share[d]) * ids.size()
	var each := _coins_of(share)
	if each.is_empty():
		return Result.fail(&"no_change", "There aren't enough coins to share between %d." % ids.size())
	var label := "the party stash" if lid == "stash" else _pile_label(loot_pile(state, lid))
	var what := "DM split %s: %s each for %d, %s left over." % [label, CharacterData.purse_text(each), ids.size(), CharacterData.purse_text(rest)]
	var specs: Array = [_party([CharacterData.set_op(heroes(state), path, rest)], what)]
	for id: String in ids:
		var got := CharacterOps.change_coins(record(state, id), each)
		if got.ok:
			specs.append(_changed(id, (got.value as Dictionary)["ops"], what))
	return Result.success(specs)


static func _h_loot_remove(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM removes loot.")
	var lid := String(cmd.payload.get("loot", ""))
	var pile := loot_pile(state, lid)
	if pile.is_empty():
		return Result.fail(&"no_loot", "That loot isn't there any more.")
	var ops: Array = [_loot_op(state, lid, null)]
	var what := "DM removed %s" % _pile_label(pile)
	if bool(cmd.payload.get("to_stash", false)):
		var h := heroes(state)
		var items: Array = ((h.get("stash", {}) as Dictionary).get("items", []) as Array).duplicate(true)
		for iv: Variant in pile.get("items", []):
			var inst: Dictionary = (iv as Dictionary).duplicate(true)
			inst.erase("dm_note")
			inst["from"] = lid
			items.append(inst)
		ops.append(CharacterData.set_op(h, "stash/items", items))
		var purse: Dictionary = ((h.get("stash", {}) as Dictionary).get("currency", {}) as Dictionary).duplicate()
		for d: Variant in pile.get("currency", {}):
			purse[d] = int(purse.get(d, 0)) + int((pile["currency"] as Dictionary)[d])
		ops.append(CharacterData.set_op(h, "stash/currency", purse))
		what = "DM moved %s into the party stash" % _pile_label(pile)
	return Result.success([_party(ops, what)])


## The DM pays coins to characters (a contract reward): each gets `coins`, or with split "even" they share
## it and the remainder goes to the party stash.
static func _h_pay(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM pays the party.")
	var coins := _coins_of(cmd.payload.get("coins", {}))
	if coins.is_empty():
		return Result.fail(&"no_change", "Enter an amount, like {\"gp\": 50}.")
	var ids := _party_ids(state, cmd.payload)
	if ids.is_empty():
		return Result.fail(&"nobody", "Nobody to pay.")
	var each := coins.duplicate()
	var rest := {}
	if String(cmd.payload.get("split", "each")) == "even":
		for d: Variant in coins:
			each[d] = floori(float(coins[d]) / ids.size())
			rest[d] = int(coins[d]) - int(each[d]) * ids.size()
	var share := _coins_of(each)
	var left := _coins_of(rest)
	var specs: Array = []
	var what := "DM paid %s each to %d character%s" % [CharacterData.purse_text(share), ids.size(), "" if ids.size() == 1 else "s"]
	if not left.is_empty():
		what += " (%s to the party stash)" % CharacterData.purse_text(left)
	if not share.is_empty():
		for id: String in ids:
			var got := CharacterOps.change_coins(record(state, id), share)
			if got.ok:
				specs.append(_changed(id, (got.value as Dictionary)["ops"], what + "."))
	if not left.is_empty():
		var put := CharacterOps.change_coins(heroes(state), left, "stash/currency", "The party stash")
		if put.ok:
			specs.append(_party((put.value as Dictionary)["ops"], what))
	if specs.is_empty():
		return Result.fail(&"no_change", "That's too little to share.")
	return Result.success(specs)


# ------------------------------------------------------------------------------------------------ overrides and confirmations

static func _h_override(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM overrides a number.")
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var stat := String(cmd.payload.get("stat", "")).strip_edges()
	if stat.is_empty() or stat.length() > 40 or stat.contains("/") or not stat.replace(".", "_").is_valid_ascii_identifier():
		return Result.fail(&"bad_stat", "Name the number to override, like ac, hp_max, speed, save.dex or skill.stealth.")
	var path := "sheet/overrides/" + stat
	var value: Variant = cmd.payload.get("value")
	var reason := String(cmd.payload.get("reason", "")).strip_edges().left(120)
	var to: Variant = null
	if value != null:
		if not (value is int or value is float or (value is String and (value as String).is_valid_int())):
			return Result.fail(&"bad_value", "An override is a whole number.")
		to = {"value": int(value), "reason": reason if not reason.is_empty() else "DM", "by": ctx.actor}
	var op := CharacterData.set_op(rec, path, to)
	if CharacterData.same(op["from"], op["to"]):
		return Result.fail(&"no_change", "Nothing to change.")
	var what := "DM set %s's %s to %d%s." % [CharacterOps.name_of(rec), stat, int(value), (" (%s)" % reason) if not reason.is_empty() else ""] if to != null else "DM cleared the override on %s's %s." % [CharacterOps.name_of(rec), stat]
	return Result.success([_changed(String(rec["id"]), [op], what)])


static func _h_confirm(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var marks: Dictionary = CharacterData.read(rec, "meta/unconfirmed", {}) if CharacterData.read(rec, "meta/unconfirmed") is Dictionary else {}
	if marks.is_empty():
		return Result.fail(&"no_change", "Nothing on %s's sheet is waiting to be confirmed." % CharacterOps.name_of(rec))
	var paths: Array = cmd.payload.get("paths", []) if cmd.payload.get("paths") is Array else []
	var left := {}
	var done: Array[String] = []
	for k: Variant in marks:
		if paths.is_empty() or paths.has(String(k)):
			done.append(CharacterData.path_label(String(k)))
		else:
			left[k] = marks[k]
	if left.size() == marks.size():
		return Result.fail(&"no_change", "Those values aren't marked as unconfirmed.")
	var what := "%s confirmed %s." % [CharacterOps.name_of(rec), "the whole sheet" if left.is_empty() else ", ".join(done)]
	return _commit(state, cmd, ctx, rec, CharacterOps.done([CharacterData.set_op(rec, "meta/unconfirmed", left)], what))


## The name to show for an actor id at this table, "" when unknown: "dm" is "DM"; a seated player's name comes
## from the session roster (state.session.roster, filled from the lobby's seats). For the XP log and the audit trail.
static func actor_name(state: Dictionary, actor: String) -> String:
	if actor.is_empty():
		return ""
	if actor == "dm":
		return "DM"
	var session: Variant = state.get("session")
	if session is Dictionary:
		var roster: Variant = (session as Dictionary).get("roster")
		if roster is Dictionary and (roster as Dictionary).get(actor) is Dictionary:
			return String(((roster as Dictionary)[actor] as Dictionary).get("name", ""))
	return ""


static func _h_effect_add(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var effects: Array = cmd.payload.get("effects", []) if cmd.payload.get("effects") is Array else []
	var key := String(cmd.payload.get("key", ""))
	var source := String(cmd.payload.get("source", ""))
	var spell := String(cmd.payload.get("spell", ""))
	if not spell.is_empty():
		var entry := RulesAdapter.entry("spell", spell)
		if entry.is_empty():
			return Result.fail(&"unknown", "There's no spell '%s' in the loaded content." % spell)
		effects = entry.get("effects", []) if entry.get("effects") is Array else []
		key = spell
		source = String(entry.get("name", spell))
	var duration: Dictionary = cmd.payload.get("duration", {}) if cmd.payload.get("duration") is Dictionary else {}
	return _commit(state, cmd, ctx, t.value, CharacterOps.add_effects(t.value, effects, key, source, duration))


static func _h_effect_remove(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	return _commit(state, cmd, ctx, t.value, CharacterOps.remove_effects(t.value, String(cmd.payload.get("key", cmd.payload.get("spell", "")))))


static func _h_unconfirm(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM marks values to confirm.")
	var t := _target(state, cmd, ctx)
	if not t.ok:
		return t
	var rec: Dictionary = t.value
	var path := String(cmd.payload.get("path", "")).strip_edges().trim_prefix("/")
	if not (path.begins_with("sheet/") or path.begins_with("meta/")) or path.contains(".."):
		return Result.fail(&"bad_path", "'%s' isn't part of a character." % path)
	var marks: Dictionary = (CharacterData.read(rec, "meta/unconfirmed", {}) as Dictionary).duplicate() if CharacterData.read(rec, "meta/unconfirmed") is Dictionary else {}
	marks[path] = String(cmd.payload.get("note", "to confirm with the player")).left(300)
	return Result.success([_changed(String(rec["id"]), [CharacterData.set_op(rec, "meta/unconfirmed", marks)], "DM marked %s's %s to confirm." % [CharacterOps.name_of(rec), CharacterData.path_label(path)])])


# ------------------------------------------------------------------------------------------------ events

static func _audit(rec: Dictionary, e: GameEvent, state: Dictionary) -> void:
	var meta: Dictionary = rec.get_or_add("meta", {})
	var audit: Array = meta.get_or_add("audit", [])
	var what := String(e.payload.get("what", e.type))
	if e.is_undo():
		what = "Undid: " + what.trim_prefix("Undid: ")
	elif e.is_redo():
		what = "Redid: " + what
	var entry := {"seq": e.seq, "actor": e.actor, "role": String(e.role), "at": e.at_ms, "what": what}
	var diff := _diff_of(e.payload.get("ops", []))
	if not diff.is_empty():
		entry["changes"] = diff
	audit.append(entry)
	var keep := int(((state.get(ROOT, {}) as Dictionary).get("policy", {}) as Dictionary).get("audit_keep", 200))
	while audit.size() > maxi(10, keep):
		audit.remove_at(0)


## Before and after for the audit trail: [{"p", "from", "to"}] (or {"p", "add"}), at most 12, long values
## summarised, and private values never written down (the audit is visible to the whole table).
static func _diff_of(ops: Array) -> Array:
	var out: Array = []
	for ov: Variant in ops:
		if out.size() >= 12:
			break
		var op: Dictionary = ov
		var path := String(op.get("p", ""))
		if path == "meta/pending" or path == "meta/audit":
			continue
		if op.has("add"):
			out.append({"p": path, "add": int(op["add"])})
			continue
		if not CharacterData.privacy_of(path).is_empty():
			out.append({"p": path, "from": "(private)", "to": "(private)"})
			continue
		out.append({"p": path, "from": _short(op.get("from")), "to": _short(op.get("to"))})
	return out


static func _short(v: Variant) -> Variant:
	if v is String:
		return (v as String).left(80) + ("…" if (v as String).length() > 80 else "")
	if v is Array:
		var a: Array = v
		var simple := a.size() <= 9 and a.all(func(x: Variant) -> bool: return x is int or x is float or (x is String and (x as String).length() < 24))
		return a.duplicate() if simple else "%d entr%s" % [a.size(), "y" if a.size() == 1 else "ies"]
	if v is Dictionary:
		var d: Dictionary = v
		if d.size() <= 5 and d.values().all(func(x: Variant) -> bool: return x is int or x is float or x is bool or (x is String and (x as String).length() < 24)):
			return d.duplicate()
		return "%d field%s" % [d.size(), "" if d.size() == 1 else "s"]
	return v


static func _chars(state: Dictionary) -> Dictionary:
	var h: Dictionary = state.get_or_add(ROOT, {})
	return h.get_or_add("characters", {})


static func _reduce_created(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var id := String(e.payload.get("id", ""))
	var rec: Dictionary = (e.payload.get("record", {}) as Dictionary).duplicate(true)
	_chars(state)[id] = rec
	_audit(rec, e, state)
	return PackedStringArray(["%s/characters/%s" % [ROOT, id]])


static func _reduce_removed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var id := String(e.payload.get("id", ""))
	_chars(state).erase(id)
	return PackedStringArray(["%s/characters/%s" % [ROOT, id]])


static func _reduce_changed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var id := String(e.payload.get("id", ""))
	var rec: Dictionary = _chars(state).get(id, {})
	if rec.is_empty():
		return PackedStringArray()
	CharacterData.apply_ops(rec, e.payload.get("ops", []))
	_audit(rec, e, state)
	return PackedStringArray(["%s/characters/%s" % [ROOT, id]])


static func _reduce_party(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var h: Dictionary = state.get_or_add(ROOT, {})
	var touched := CharacterData.apply_ops(h, e.payload.get("ops", []))
	var out := PackedStringArray()
	for p: String in touched:
		out.append("%s/%s" % [ROOT, p.get_slice("/", 0)])
	return out


static func _invert_created(e: GameEvent) -> Array:
	return [{"type": REMOVED, "payload": {"id": e.payload.get("id", ""), "record": e.payload.get("record", {}), "what": e.payload.get("what", "")}}]


## Undoing a removal brings the character back exactly as it was when removed.
static func _invert_removed(e: GameEvent) -> Array:
	return [{"type": CREATED, "payload": {"id": e.payload.get("id", ""), "record": e.payload.get("record", {}), "what": e.payload.get("what", "")}}]


static func _invert_changed(e: GameEvent) -> Array:
	return [{"type": CHANGED, "payload": {"id": e.payload.get("id", ""), "ops": CharacterData.invert_ops(e.payload.get("ops", [])), "what": e.payload.get("what", "")}}]


static func _invert_party(e: GameEvent) -> Array:
	return [{"type": PARTY_CHANGED, "payload": {"ops": CharacterData.invert_ops(e.payload.get("ops", [])), "what": e.payload.get("what", "")}}]


static func _guard_created(state: Dictionary, e: GameEvent) -> Result:
	if _chars(state).has(String(e.payload.get("id", ""))):
		return Result.fail(&"exists", "that character is already here.")
	return Result.success()


static func _guard_removed(state: Dictionary, e: GameEvent) -> Result:
	if not _chars(state).has(String(e.payload.get("id", ""))):
		return Result.fail(&"gone", "that character isn't here any more.")
	return Result.success()


static func _guard_changed(state: Dictionary, e: GameEvent) -> Result:
	var rec: Dictionary = _chars(state).get(String(e.payload.get("id", "")), {})
	if rec.is_empty():
		return Result.fail(&"gone", "that character isn't here any more.")
	return CharacterData.ops_fit(rec, e.payload.get("ops", []))


static func _guard_party(state: Dictionary, e: GameEvent) -> Result:
	return CharacterData.ops_fit(state.get(ROOT, {}), e.payload.get("ops", []))


static func _describe(e: GameEvent) -> String:
	return String(e.payload.get("what", e.type)).trim_suffix(".")
