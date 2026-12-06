class_name CombatSpells
extends RefCounted
## Spells a hero casts in a fight (D2-SYS-13), as rules: which spells they have ready, at which slot levels,
## and what a casting rolls, from the SRD spell data. Pure; CombatRunner.cast rolls and sends combat.cast.
##   kind "attack"  a spell attack per ray or bolt (Fire Bolt, Scorching Ray: 3 rays, +1 per slot above 2nd)
##   kind "save"    one save for every target, damage rolled once (Burning Hands, Thunderwave, Sacred Flame)
##   kind "darts"   automatic hits (Magic Missile: 3 darts of 1d4 + 1 force, +1 dart per slot above 1st)
##   kind "heal"    Cure Wounds, Healing Word (+ the caster's spellcasting modifier, more dice when upcast)
##   kind "sleep"   Sleep: 5d8 HP of creatures (+2d8 per slot above 1st), lowest current HP first
##   kind "buff"    effects on the targets while it lasts (Bless: +1d4 to attacks and saves; Mage Armor;
##                  Shield: +5 AC until the start of the caster's next turn, as a reaction)
##   kind "utility" spends the slot and the action and says so (Misty Step: the DM moves the token)
## Cantrips grow at character levels 5, 11 and 17.

const PREPARES := ["cleric", "druid", "paladin", "wizard"]


## The spells this hero can cast now: [{spell, name, level, kind, casting, concentration, slots: [levels],
## summary}], cantrips first. Leveled spells need a free slot of their level or higher.
static func spells_for(state: Dictionary, c: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if CombatState.home(state, c) != CombatState.HOME_CHARACTER:
		return _monster_spells(c)
	var sheet: Dictionary = CombatState.character_of(state, c).get("sheet", {})
	var sc: Dictionary = sheet.get("spellcasting", {}) if sheet.get("spellcasting") is Dictionary else {}
	var known: Array = sc.get("known", []) if sc.get("known") is Array else []
	var prepared: Array = sc.get("prepared", []) if sc.get("prepared") is Array else []
	var prepares := false
	for cv: Variant in sheet.get("classes", []):
		if cv is Dictionary and PREPARES.has(String((cv as Dictionary).get("id", ""))):
			prepares = true
	var ids: Array[String] = []
	for v: Variant in known:
		var e := RulesAdapter.entry("spell", String(v))
		if not e.is_empty() and (int(e.get("level", 0)) == 0 or not prepares):
			ids.append(String(v))
	for v: Variant in prepared:
		if not ids.has(String(v)):
			ids.append(String(v))
	var free := CombatFeatures.free_slot_levels(state, c)
	for id: String in ids:
		var e := RulesAdapter.entry("spell", id)
		if e.is_empty():
			continue
		var lvl := int(e.get("level", 0))
		var slots: Array[int] = []
		for f: int in free:
			if f >= lvl and lvl > 0 and not slots.has(f):
				slots.append(f)
		out.append({"spell": id, "name": String(e.get("name", id)), "level": lvl, "kind": kind_of(e), "casting": casting_of(e),
			"concentration": bool(e.get("concentration", false)), "slots": slots, "summary": String(e.get("summary", ""))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["level"]) != int(b["level"]):
			return int(a["level"]) < int(b["level"])
		return String(a["name"]) < String(b["name"]))
	return out


## A caster monster's spells (D2-SYS-13): its stat block's "spellcasting" lists them by level, with its slots;
## the slots it has spent this fight are its row's "slots_used" {level: n}.
static func _monster_spells(c: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var sc := monster_casting(c)
	var by_level: Dictionary = sc.get("spells", {}) if sc.get("spells") is Dictionary else {}
	var free := monster_free_slots(c)
	for lv: Variant in by_level:
		for v: Variant in (by_level[lv] if by_level[lv] is Array else []):
			var e := RulesAdapter.entry("spell", String(v))
			if e.is_empty():
				continue
			var lvl := int(e.get("level", 0))
			var slots: Array[int] = []
			for f: int in free:
				if f >= lvl and lvl > 0:
					slots.append(f)
			out.append({"spell": String(v), "name": String(e.get("name", v)), "level": lvl, "kind": kind_of(e), "casting": casting_of(e),
				"concentration": bool(e.get("concentration", false)), "slots": slots, "summary": String(e.get("summary", ""))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["level"]) != int(b["level"]):
			return int(a["level"]) < int(b["level"])
		return String(a["name"]) < String(b["name"]))
	return out


## A monster's spellcasting block ({ability, dc, attack, caster_level, slots: {"1": n}, spells: {"0": [ids]}}), or {}.
static func monster_casting(c: Dictionary) -> Dictionary:
	var st: Dictionary = c.get("stat", {}) if c.get("stat") is Dictionary else {}
	return st.get("spellcasting", {}) if st.get("spellcasting") is Dictionary else {}


## The slot levels a caster monster still has this fight, lowest first.
static func monster_free_slots(c: Dictionary) -> Array[int]:
	var out: Array[int] = []
	var sc := monster_casting(c)
	var slots: Dictionary = sc.get("slots", {}) if sc.get("slots") is Dictionary else {}
	var used: Dictionary = c.get("slots_used", {}) if c.get("slots_used") is Dictionary else {}
	for k: Variant in slots:
		if int(slots[k]) - int(used.get(str(k), 0)) > 0:
			out.append(str(k).to_int())
	out.sort()
	return out


static func kind_of(e: Dictionary) -> String:
	var id := String(e.get("id", ""))
	if id == "sleep":
		return "sleep"
	if id == "magic_missile":
		return "darts"
	if e.has("attack"):
		return "attack"
	if e.get("save") is Dictionary and e.has("damage"):
		return "save"
	if e.has("healing"):
		return "heal"
	if e.get("effects") is Array and not (e["effects"] as Array).is_empty():
		return "buff"
	if e.get("save") is Dictionary:
		return "save"
	return "utility"


## "action", "bonus_action" or "reaction" (longer casting times count as an action in a fight).
static func casting_of(e: Dictionary) -> String:
	var u := String((e.get("casting_time", {}) as Dictionary).get("unit", "action"))
	return u if u in ["action", "bonus_action", "reaction"] else "action"


## The caster's spellcasting numbers: {"ability", "mod", "dc", "attack"} (the first spellcasting class).
static func numbers(state: Dictionary, c: Dictionary) -> Dictionary:
	if CombatState.home(state, c) != CombatState.HOME_CHARACTER:
		var sc := monster_casting(c)  # a caster monster's own numbers
		if sc.is_empty():
			return {}
		var ab := String(sc.get("ability", "int"))
		var score := int(((c.get("stat", {}) as Dictionary).get("abilities", {}) as Dictionary).get(ab, 10))
		return {"ability": ab, "mod": floori((score - 10) / 2.0), "dc": int(sc.get("dc", 10)), "attack": int(sc.get("attack", 0)),
			"attack_parts": [], "caster_level": int(sc.get("caster_level", 1))}
	var d := CombatState.derived(state, c)
	var rows: Array = d.get("spellcasting", []) if d.get("spellcasting") is Array else []
	if rows.is_empty():
		return {}
	var r: Dictionary = rows[0]
	var ab := String(r.get("ability", "int"))
	return {"ability": ab, "mod": CombatState.ability_mod(state, c, ab, d), "dc": (r["dc"] as Breakdown).total() if r.get("dc") is Breakdown else 10,
		"attack": (r["attack"] as Breakdown).total() if r.get("attack") is Breakdown else 0,
		"attack_parts": CombatRunner._parts_of(r.get("attack"))}


## A formula with "@mod" replaced by the caster's modifier: "1d8 + @mod" -> "1d8+3".
static func with_mod(formula: String, mod: int) -> String:
	var f := formula.replace(" ", "")
	if not f.contains("@mod"):
		return f
	var m := "%+d" % mod
	return f.replace("+@mod", m if mod != 0 else "").replace("@mod", str(mod))


## Adds `extra` dice of the same kind to a formula's first dice term: ("2d6", 1) -> "3d6".
static func more_dice(formula: String, per: String, times: int) -> String:
	if times <= 0 or per.is_empty():
		return formula
	var re := RegEx.create_from_string("^(\\d+)d(\\d+)")
	var m := re.search(formula)
	var pm := re.search(per.replace(" ", ""))
	if m == null or pm == null or m.get_string(2) != pm.get_string(2):
		return "%s+%s" % [formula, "+".join(PackedStringArray(_repeat(per.replace(" ", ""), times)))]
	var n := int(m.get_string(1)) + int(pm.get_string(1)) * times
	return "%dd%s%s" % [n, m.get_string(2), formula.substr(m.get_string(0).length())]


static func _repeat(s: String, n: int) -> Array[String]:
	var out: Array[String] = []
	for i in n:
		out.append(s)
	return out


## How many times a cantrip's dice grow at this character level (5th, 11th, 17th).
static func cantrip_steps(char_level: int) -> int:
	return (1 if char_level >= 5 else 0) + (1 if char_level >= 11 else 0) + (1 if char_level >= 17 else 0)


## The damage a casting deals: [{formula, type, instances}], scaled for the slot (or the caster's level for
## a cantrip). Scorching Ray and Magic Missile get more instances instead of more dice.
static func damage(e: Dictionary, slot_level: int, char_level: int, mod: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var base := int(e.get("level", 0))
	var sc: Dictionary = e.get("scaling", {}) if e.get("scaling") is Dictionary else {}
	var above := maxi(0, slot_level - base) if base > 0 else 0
	for dv: Variant in e.get("damage", []):
		var d: Dictionary = dv
		var f := with_mod(String(d.get("formula", "")), mod)
		var inst := int(d.get("instances", 1))
		match String(sc.get("kind", "")):
			"slot":
				if String(sc.get("applies_to", "damage")) == "damage":
					f = more_dice(f, String(sc.get("formula", "")), above)
			"cantrip":
				f = more_dice(f, String(sc.get("formula", "")), cantrip_steps(char_level))
			"other":
				if String(e.get("id", "")) in ["magic_missile", "scorching_ray"]:
					inst += above
		out.append({"formula": f, "type": String(d.get("type", "")), "instances": inst})
	return out


## The healing a casting rolls ("1d8+3", "2d8+3" from a 2nd-level slot), or "".
static func healing(e: Dictionary, slot_level: int, mod: int) -> String:
	if not e.has("healing"):
		return ""
	var f := with_mod(String(e["healing"]), mod)
	var sc: Dictionary = e.get("scaling", {}) if e.get("scaling") is Dictionary else {}
	if String(sc.get("kind", "")) == "slot" and String(sc.get("applies_to", "")) == "healing":
		f = more_dice(f, String(sc.get("formula", "")), maxi(0, slot_level - int(e.get("level", 1))))
	return f


## Sleep's pool of hit points: 5d8, +2d8 per slot level above 1st.
static func sleep_pool(slot_level: int) -> String:
	return "%dd8" % (5 + 2 * maxi(0, slot_level - 1))


## How many creatures a casting can take: Bless 3, +1 per slot level above 1st; self-only spells 1 (a cone or
## cube from the caster, like Burning Hands or Thunderwave, takes everyone in it).
static func max_targets(e: Dictionary, slot_level: int) -> int:
	if String(e.get("id", "")) == "bless":
		return 3 + maxi(0, slot_level - 1)
	if String((e.get("range", {}) as Dictionary).get("kind", "")) == "self" and not (e.get("area") is Dictionary):
		return 1
	return 99


## What a failed save against a spell does besides damage (the SRD data says it in words only): the conditions,
## each with how long it lasts. "save_ends" repeats the save at the end of each of the target's turns.
const SPELL_CONDITIONS := {
	"hold_person": [{"condition": "paralyzed", "save_ends": true}],
	"hideous_laughter": [{"condition": "prone"}, {"condition": "incapacitated", "save_ends": true}],
	"command": [{"condition": "prone"}],  # "Grovel": it falls prone (and stands up as usual); other words the DM narrates
	"entangle": [{"condition": "restrained"}],
}


## The conditions a failed save against spell `e` brings, in the save's shape: [{"condition", "duration"}].
## Those that last "while the caster concentrates" end with it (combat tracks them); `dc`: the caster's.
static func conditions_for(e: Dictionary, dc: int) -> Array:
	var out: Array = []
	var s: Dictionary = e.get("save", {}) if e.get("save") is Dictionary else {}
	for cv: Variant in SPELL_CONDITIONS.get(String(e.get("id", "")), []):
		var cd: Dictionary = cv
		var dur := {"kind": "until_removed"}
		if bool(cd.get("save_ends", false)):
			dur = {"kind": "save_ends", "save": {"ability": String(s.get("ability", "wis")), "dc": dc}}
		out.append({"condition": String(cd["condition"]), "duration": dur})
	return out


## Whether a casting would turn a hit into a miss with Shield (+5 AC): the attack total, the AC it hit.
static func shield_turns(total: int, ac: int, crit: bool) -> bool:
	return not crit and total >= ac and total < ac + 5


## Whether a hero can cast Shield now: prepared or known, a free slot, and a reaction left.
static func can_shield(state: Dictionary, c: Dictionary) -> bool:
	return shield_slot(state, c) > 0


## The lowest slot a hero would spend on Shield now (0: they can't cast it: no spell, slot or reaction).
static func shield_slot(state: Dictionary, c: Dictionary) -> int:
	if int((c.get("economy", {}) as Dictionary).get("reaction", 0)) <= 0:
		return 0
	for s: Dictionary in spells_for(state, c):
		if String(s["spell"]) == "shield" and not (s["slots"] as Array).is_empty():
			return int((s["slots"] as Array).min())
	return 0
