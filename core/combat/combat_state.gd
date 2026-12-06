class_name CombatState
extends RefCounted
## Readers for the battle's state (Phase 8). Pure functions over the JSON-shaped table state; nothing here
## changes anything.
##
## state["combat"] = {
##   "active": bool, "ended": bool, "id": encounter id, "name": String,
##   "round": int (0 before the first turn), "turn": index into "order" (-1 = nobody yet),
##   "order": [combatant ids, initiative order], "combatants": {id: combatant},
##   "log": [log entries, oldest first], "prompts": {id: prompt}, "settings": {...}
## }
##
## A combatant: {id, name, kind ("pc" | "monster" | "npc"), character (PC: character id), monster (SRD id),
##   token {map, id} or {}, owner (actor id, "" = the DM), group, hidden (not yet revealed to players),
##   init, dex, tiebreak, init_text, ac, ac_text, ac_hidden, hp {cur, max, temp} (only when the combatant itself is
##   the HP home), hp_visible (dm | owner | party | all), conditions [{id, source, level}] (only when it is the
##   home), timers [condition durations], economy {action, bonus_action, reaction, movement, object_interaction,
##   attacks_left}, speed, delayed, ready (trigger text), knock_out (drops unconscious instead of dying), dead,
##   uses {key: limited use}, legendary {max, used}, legendary_resist {max, used}, concentration (spell),
##   stat (the monster's stat block, snapshotted when it joined), stats {dealt, taken, crits, downed}}
##
## HP and conditions have ONE home each (docs/data/ownership.json, battle):
##   "character": a PC's sheet (core/character), changed only through CharacterModule's commands;
##   "token":     a monster's token on the map (core/table), when it has one;
##   "self":      the combatant record, for a monster without a token.

const ROOT := "combat"
const HOME_CHARACTER := "character"
const HOME_TOKEN := "token"
const HOME_SELF := "self"
const KINDS: Array[String] = ["pc", "monster", "npc"]
## prompt_riders: an on-hit rider's save (a ghoul's paralysis) waits for the DM's "Roll" (or a result by hand)
## instead of rolling with the attack.
## auto_traits: monster traits that change the numbers apply by themselves (a boar's Relentless keeps it at 1 HP);
## off, the DM applies them by hand.
## nonlethal: a brawl or a bout (D2-ENC-10, D4-SYS-17): whoever drops to 0 HP is knocked out, not killed; a hero
## is stable at once (no death saves, no blow past 0 HP).
## truce: a parley in the middle of a fight (D6-SYS-02): the first attack or spell at the other side breaks it;
## the aggressor is named in the log ("truce_broken") and the truce is off.
const DEFAULT_SETTINGS := {"hide_monster_ac": true, "hide_monster_rolls": true, "hide_monster_hp": true, "prompt_riders": false, "auto_traits": true,
	"nonlethal": false, "truce": false}


static func blank() -> Dictionary:
	return {"active": false, "ended": false, "id": "", "name": "", "round": 0, "turn": -1, "order": [], "combatants": {},
		"log": [], "prompts": {}, "settings": DEFAULT_SETTINGS.duplicate()}


static func root(state: Dictionary) -> Dictionary:
	var c: Variant = state.get(ROOT, {})
	return c if c is Dictionary else {}


static func is_active(state: Dictionary) -> bool:
	return bool(root(state).get("active", false))


static func combatants(state: Dictionary) -> Dictionary:
	var c: Variant = root(state).get("combatants", {})
	return c if c is Dictionary else {}


static func combatant(state: Dictionary, id: String) -> Dictionary:
	var c: Variant = combatants(state).get(id, {})
	return c if c is Dictionary else {}


static func order(state: Dictionary) -> Array:
	var o: Variant = root(state).get("order", [])
	return o if o is Array else []


static func round_number(state: Dictionary) -> int:
	return int(root(state).get("round", 0))


## The combatant whose turn it is ({} between fights or before the first turn).
static func current(state: Dictionary) -> Dictionary:
	var o := order(state)
	var i := int(root(state).get("turn", -1))
	if i < 0 or i >= o.size():
		return {}
	return combatant(state, String(o[i]))


static func current_id(state: Dictionary) -> String:
	return String(current(state).get("id", ""))


static func setting(state: Dictionary, key: String) -> Variant:
	var s: Dictionary = root(state).get("settings", {})
	return s.get(key, DEFAULT_SETTINGS.get(key))


static func log_entries(state: Dictionary) -> Array:
	var l: Variant = root(state).get("log", [])
	return l if l is Array else []


static func prompts(state: Dictionary) -> Dictionary:
	var p: Variant = root(state).get("prompts", {})
	return p if p is Dictionary else {}


## Combatants in initiative order, as records.
static func in_order(state: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: Variant in order(state):
		var c := combatant(state, String(id))
		if not c.is_empty():
			out.append(c)
	return out


# ------------------------------------------------------------------------------------------------ homes

## Where this combatant's HP and conditions live: HOME_CHARACTER, HOME_TOKEN or HOME_SELF.
static func home(state: Dictionary, c: Dictionary) -> String:
	if String(c.get("kind", "")) == "pc" and not String(c.get("character", "")).is_empty():
		if not CharacterModule.record(state, String(c["character"])).is_empty():
			return HOME_CHARACTER
	if not token_of(state, c).is_empty():
		return HOME_TOKEN
	return HOME_SELF


static func token_ref(c: Dictionary) -> Dictionary:
	var t: Variant = c.get("token", {})
	return t if t is Dictionary else {}


## The combatant's token on the map ({} when it has none, or it was removed).
static func token_of(state: Dictionary, c: Dictionary) -> Dictionary:
	var ref := token_ref(c)
	if ref.is_empty():
		return {}
	return TableData.token(state, String(ref.get("map", "")), String(ref.get("id", "")))


static func character_of(state: Dictionary, c: Dictionary) -> Dictionary:
	return CharacterModule.record(state, String(c.get("character", "")))


## Every derived number for a PC's sheet (CharacterRules through the heroes' adapter), or {}.
static func derived(state: Dictionary, c: Dictionary) -> Dictionary:
	var rec := character_of(state, c)
	if rec.is_empty():
		return {}
	return RulesAdapter.derive(rec.get("sheet", {}))


## {cur, max, temp} from the combatant's HP home. `d` (optional) is derived(), when the caller has it already.
## Troops (D6-SYS-06): the most members one row stands for.
const MAX_TROOP := 20


## How many of a troop are still fighting with `cur` pooled HP, `each` HP apiece (rounded up), out of `size`.
static func troop_count(cur: int, each: int, size: int) -> int:
	if cur <= 0:
		return 0
	return clampi(ceili(float(cur) / float(maxi(1, each))), 1, size)


## A troop's strength now (0 for anything that isn't a troop).
static func troop_strength(state: Dictionary, c: Dictionary) -> int:
	if not (c.get("troop") is Dictionary):
		return 0
	var t: Dictionary = c["troop"]
	return troop_count(int(hp(state, c).get("cur", 0)), int(t.get("hp_each", 1)), int(t.get("size", 1)))


static func hp(state: Dictionary, c: Dictionary, d: Dictionary = {}) -> Dictionary:
	match home(state, c):
		HOME_CHARACTER:
			var rec := character_of(state, c)
			var dd := d if not d.is_empty() else derived(state, c)
			return {"cur": CharacterOps.hp_current(rec, dd), "max": CharacterOps.hp_max(dd), "temp": CharacterOps.hp_temp(rec)}
		HOME_TOKEN:
			var h: Dictionary = token_of(state, c).get("hp", {})
			return {"cur": int(h.get("cur", 0)), "max": int(h.get("max", 0)), "temp": int(h.get("temp", 0))}
	var own: Dictionary = c.get("hp", {})
	return {"cur": int(own.get("cur", 0)), "max": int(own.get("max", 0)), "temp": int(own.get("temp", 0))}


## Active conditions from the home, as [{id, source?, level?}].
static func conditions(state: Dictionary, c: Dictionary) -> Array:
	var out: Array = []
	match home(state, c):
		HOME_CHARACTER:
			for v: Variant in (character_of(state, c).get("sheet", {}) as Dictionary).get("conditions", []):
				if v is Dictionary:
					out.append((v as Dictionary).duplicate())
		HOME_TOKEN:
			for v: Variant in token_of(state, c).get("conditions", []):
				out.append({"id": String(v)})
		_:
			for v: Variant in c.get("conditions", []):
				if v is Dictionary:
					out.append((v as Dictionary).duplicate())
	return out


static func has_condition(state: Dictionary, c: Dictionary, cid: String) -> bool:
	for v: Variant in conditions(state, c):
		if String((v as Dictionary).get("id", "")) == cid:
			return true
	return false


## Every rules effect on the creature: a PC's whole pipeline (items, features, conditions), or a monster's
## conditions.
static func effects(state: Dictionary, c: Dictionary, d: Dictionary = {}) -> Array:
	var out: Array = []
	if home(state, c) == HOME_CHARACTER:
		var dd := d if not d.is_empty() else derived(state, c)
		out = (dd.get("effects", []) as Array).duplicate()
	else:
		out = Conditions.effects_of(conditions(state, c), RulesAdapter.library(), RulesAdapter.ruleset())
		if c.get("effects") is Array:
			out.append_array(c["effects"])  # spells on a monster or an NPC (Bless on an ally), from combat.cast
	for st: String in states(c):
		out.append_array(Effects.tag(STATE_EFFECTS.get(st, []), String(STATE_LABELS.get(st, st)), "combat"))
	return out


## Turn states from the standard actions (D2-SYS-53): Dodge (until the start of its next turn), Disengage
## (its moves this turn provoke no opportunity attacks), Hide (unseen until it attacks or is found), Help (its
## next attack roll has advantage).
const STATES: Array[String] = ["dodging", "disengaged", "hidden", "helped"]
const STATE_LABELS := {"dodging": "Dodging", "disengaged": "Disengaged", "hidden": "Hidden", "helped": "Helped"}
const STATE_EFFECTS := {
	"dodging": [{"target": "attacked", "op": "disadvantage", "text": "Attacks against a dodging creature have disadvantage."},
		{"target": "save.dex", "op": "advantage", "text": "Dodging: advantage on Dexterity saves."}],
	"hidden": [{"target": "attack", "op": "advantage", "text": "An unseen attacker has advantage."},
		{"target": "attacked", "op": "disadvantage", "text": "Attacks against a hidden creature have disadvantage."}],
	"helped": [{"target": "attack", "op": "advantage", "text": "Helped: advantage on its next attack roll."}],
}


## The combatant's turn states ({"dodging": {...}, ...} keys).
static func states(c: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var raw: Variant = c.get("states", {})
	if raw is Dictionary:
		for k: Variant in raw:
			out.append(String(k))
	out.sort()
	return out


static func has_state(c: Dictionary, st: String) -> bool:
	var raw: Variant = c.get("states", {})
	return raw is Dictionary and (raw as Dictionary).has(st)


## Armour class as a number (PC: the sheet's derived AC; others: the stat block's or the DM's).
static func ac(state: Dictionary, c: Dictionary, d: Dictionary = {}) -> int:
	if home(state, c) == HOME_CHARACTER:
		var dd := d if not d.is_empty() else derived(state, c)
		var b: Variant = dd.get("ac")
		return (b as Breakdown).total() if b is Breakdown else int(c.get("ac", 10))
	return int(c.get("ac", 10))


## {resist, immune, vulnerable} lists for RulesMath.apply_defenses.
static func defenses(state: Dictionary, c: Dictionary, d: Dictionary = {}) -> Dictionary:
	if home(state, c) == HOME_CHARACTER:
		var dd := d if not d.is_empty() else derived(state, c)
		return {"resist": dd.get("resistances", []), "immune": dd.get("immunities", []),
			"vulnerable": Effects.values(dd.get("effects", []), "damage", "vulnerable", {})}
	var st: Dictionary = c.get("stat", {})
	var resist: Array = (st.get("damage_resistances", []) as Array).duplicate()
	for e: Variant in Effects.values(effects(state, c), "damage", "resist", {}):
		resist.append(e)
	var immune: Array = (st.get("damage_immunities", []) as Array).duplicate()
	if bool(c.get("object", false)):
		immune.append_array(CombatObjects.IMMUNE)  # a door or a crate shrugs off poison and psychic damage
	return {"resist": resist, "immune": immune, "vulnerable": st.get("damage_vulnerabilities", [])}


## The spell a creature is concentrating on ("" when none).
static func concentration(state: Dictionary, c: Dictionary) -> String:
	if home(state, c) == HOME_CHARACTER:
		var v: Variant = CharacterData.read(character_of(state, c), "sheet/spellcasting/concentrating_on")
		return "" if v == null else String(v)
	return String(c.get("concentration", ""))


## Out of the fight: dead, or a monster at 0 HP (knocked out counts too). A dying PC is not: they still
## make death saves on their turn.
## A controlled mount (D7-SYS-09) moves on its rider's turn: its own turn passes while its rider is up.
static func carried(state: Dictionary, c: Dictionary) -> bool:
	if not bool(c.get("controlled", false)) or String(c.get("ridden_by", "")).is_empty():
		return false
	var r := combatant(state, String(c["ridden_by"]))
	return not r.is_empty() and not is_defeated(state, r)


static func is_defeated(state: Dictionary, c: Dictionary) -> bool:
	if home(state, c) == HOME_CHARACTER:
		return bool(CharacterData.read(character_of(state, c), "sheet/flags/dead", false))
	if bool(c.get("dead", false)):
		return true
	var h := hp(state, c)
	return int(h["max"]) > 0 and int(h["cur"]) <= 0


static func is_dying(state: Dictionary, c: Dictionary) -> bool:
	if home(state, c) != HOME_CHARACTER:
		return false
	var rec := character_of(state, c)
	if bool(CharacterData.read(rec, "sheet/flags/dead", false)) or bool(CharacterData.read(rec, "sheet/flags/stable", false)):
		return false
	return int(hp(state, c)["cur"]) <= 0


static func death_saves(state: Dictionary, c: Dictionary) -> Dictionary:
	var ds: Variant = CharacterData.read(character_of(state, c), "sheet/death_saves", {})
	var d: Dictionary = ds if ds is Dictionary else {}
	return {"successes": int(d.get("successes", 0)), "failures": int(d.get("failures", 0))}


## Ability modifier for a combatant (PC from the sheet; others from the stat block).
static func ability_mod(state: Dictionary, c: Dictionary, ability: String, d: Dictionary = {}) -> int:
	if home(state, c) == HOME_CHARACTER:
		var dd := d if not d.is_empty() else derived(state, c)
		return int(((dd.get("abilities", {}) as Dictionary).get(ability, {}) as Dictionary).get("mod", 0))
	var abilities: Dictionary = (c.get("stat", {}) as Dictionary).get("abilities", {})
	return RulesMath.ability_mod(int(abilities.get(ability, 10)))


## A saving throw's bonus as a Breakdown ("Dex save +4 = +2 Dex + 2 proficiency").
static func save_bonus(state: Dictionary, c: Dictionary, ability: String, d: Dictionary = {}) -> Breakdown:
	if home(state, c) == HOME_CHARACTER:
		var dd := d if not d.is_empty() else derived(state, c)
		var b: Variant = (dd.get("saves", {}) as Dictionary).get(ability)
		if b is Breakdown:
			return b
		return Breakdown.new("%s save" % ability.capitalize()).add(ability.capitalize(), ability_mod(state, c, ability, dd))
	var saves: Dictionary = (c.get("stat", {}) as Dictionary).get("saves", {})
	var out := Breakdown.new("%s save" % ability.capitalize())
	if saves.has(ability):
		out.add("stat block", int(saves[ability]))
	else:
		out.add(ability.capitalize(), ability_mod(state, c, ability))
	return out


## A skill check bonus (athletics, acrobatics...): a PC's from the sheet, a monster's from its stat block's
## skills, else its ability modifier.
const SKILL_ABILITY := {"athletics": "str", "acrobatics": "dex", "stealth": "dex", "perception": "wis"}


static func skill_bonus(state: Dictionary, c: Dictionary, skill: String, d: Dictionary = {}) -> Breakdown:
	var ab := String(SKILL_ABILITY.get(skill, "str"))
	if home(state, c) == HOME_CHARACTER:
		var dd := d if not d.is_empty() else derived(state, c)
		var b: Variant = (dd.get("skills", {}) as Dictionary).get(skill)
		if b is Breakdown:
			return b
	var out := Breakdown.new(skill.capitalize())
	var sk: Dictionary = (c.get("stat", {}) as Dictionary).get("skills", {})
	if sk.has(skill):
		out.add("stat block", int(sk[skill]))
	else:
		out.add(ab.capitalize(), ability_mod(state, c, ab))
	return out


## The creature's size (tiny..gargantuan): the stat block's, the token's, else medium.
static func size_of(state: Dictionary, c: Dictionary) -> String:
	var st: Dictionary = c.get("stat", {})
	if not String(st.get("size", "")).is_empty():
		return String(st["size"]).to_lower()
	var tok := token_of(state, c)
	return String(tok.get("size", "medium")).to_lower()


static func initiative_bonus(state: Dictionary, c: Dictionary, d: Dictionary = {}) -> int:
	if home(state, c) == HOME_CHARACTER:
		var dd := d if not d.is_empty() else derived(state, c)
		var b: Variant = dd.get("initiative")
		if b is Breakdown:
			return (b as Breakdown).total()
	return ability_mod(state, c, "dex", d)


static func dex_score(state: Dictionary, c: Dictionary) -> int:
	if home(state, c) == HOME_CHARACTER:
		return int(CharacterData.read(character_of(state, c), "sheet/abilities/dex", 10))
	return int(((c.get("stat", {}) as Dictionary).get("abilities", {}) as Dictionary).get("dex", c.get("dex", 10)))


static func speed(state: Dictionary, c: Dictionary, d: Dictionary = {}) -> int:
	if home(state, c) == HOME_CHARACTER:
		var dd := d if not d.is_empty() else derived(state, c)
		var b: Variant = dd.get("speed")
		if b is Breakdown:
			return (b as Breakdown).total()
	return int(c.get("speed", 30))


## Who an alarm in `group` would bring in (D2-SYS-85): the group's hidden or sleeping combatants, by id.
static func alarm_targets(state: Dictionary, group: String) -> Array[String]:
	var out: Array[String] = []
	if group.is_empty():
		return out
	for v: Variant in combatants(state).values():
		var c: Dictionary = v
		if String(c.get("group", "")) == group and (bool(c.get("hidden", false)) or bool(c.get("asleep", false))):
			out.append(String(c.get("id", "")))
	return out


## Movement left this turn, in feet: the turn's budget (economy "movement": speed, plus Dash) less what its token
## has walked since the turn began (the table counts that on the token as "moved_ft", and each turn start resets
## it). Works on a player's projected state too: their own economy and the token they see.
static func movement_left(state: Dictionary, c: Dictionary) -> int:
	var eco: Variant = c.get("economy", {})
	var budget := int((eco as Dictionary).get("movement", 0)) if eco is Dictionary else 0
	var tok := token_of(state, c)
	if tok.is_empty():
		return maxi(0, budget)
	return maxi(0, budget - roundi(float(tok.get("moved_ft", 0.0))))


## For the table's move check: the feet this token may still walk. In a fight, on its combatant's own turn, the
## battle's budget (movement_left, Dash included); -1.0 otherwise (the table's own rule applies).
static func token_movement_left(state: Dictionary, map_id: String, token_id: String) -> float:
	if not is_active(state):
		return -1.0
	var c := by_token(state, map_id, token_id)
	if c.is_empty() or current_id(state) != String(c.get("id", "")):
		return -1.0
	return float(movement_left(state, c))


## The combatant with this token on this map ({} when none).
static func by_token(state: Dictionary, map_id: String, token_id: String) -> Dictionary:
	for v: Variant in combatants(state).values():
		var ref := token_ref(v as Dictionary)
		if String(ref.get("map", "")) == map_id and String(ref.get("id", "")) == token_id:
			return v
	return {}


## The combatant playing this character ({} when none).
static func by_character(state: Dictionary, character_id: String) -> Dictionary:
	for v: Variant in combatants(state).values():
		if String((v as Dictionary).get("character", "")) == character_id:
			return v
	return {}


static func name_of(state: Dictionary, id: String) -> String:
	var c := combatant(state, id)
	return String(c.get("name", "Someone")) if not c.is_empty() else "Someone"
