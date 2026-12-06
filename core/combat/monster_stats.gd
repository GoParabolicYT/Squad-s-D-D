class_name MonsterStats
extends RefCounted
## A monster's stat block (content/schemas/monster.schema.json) as the battle uses it (Phase 8): the snapshot
## a combatant keeps, its limited uses (recharge, per day), legendary actions and resistances, multiattack,
## and the plain-text lines of the stat panel. Pure functions over Dictionaries.

const NUMBER_WORDS := {"one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "a": 1, "an": 1}
const SIZES := {"tiny": "Tiny", "small": "Small", "medium": "Medium", "large": "Large", "huge": "Huge", "gargantuan": "Gargantuan"}
const SKILL_NAMES := {"acrobatics": "Acrobatics", "animal_handling": "Animal Handling", "arcana": "Arcana", "athletics": "Athletics",
	"deception": "Deception", "history": "History", "insight": "Insight", "intimidation": "Intimidation", "investigation": "Investigation",
	"medicine": "Medicine", "nature": "Nature", "perception": "Perception", "performance": "Performance", "persuasion": "Persuasion",
	"religion": "Religion", "sleight_of_hand": "Sleight of Hand", "stealth": "Stealth", "survival": "Survival"}
const ACTION_LISTS: Array[String] = ["actions", "bonus_actions", "reactions"]


## The SRD (or homebrew) monster entry, or {}.
static func entry(monster_id: String) -> Dictionary:
	if monster_id.is_empty():
		return {}
	return RulesAdapter.library().get_entry("monster", monster_id)


## Every monster in the loaded packs: [{"id", "name", "cr", "xp"}], by name.
static func catalog() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Dictionary in RulesAdapter.library().entries("monster"):
		out.append({"id": String(e["id"]), "name": String(e.get("name", e["id"])), "cr": String(e.get("cr", "0")), "xp": int(e.get("xp", 0))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a["name"]) < String(b["name"]))
	return out


## What a combatant keeps of the stat block: a copy, so later changes to a pack don't change a fight.
static func snapshot(e: Dictionary) -> Dictionary:
	var out := e.duplicate(true)
	out.erase("notes")
	out.erase("tags")
	return out


static func ac_value(stat: Dictionary) -> int:
	var acs: Array = stat.get("ac", [])
	if acs.is_empty():
		return 10
	return int((acs[0] as Dictionary).get("value", 10))


## "15 (leather armor, shield)"
static func ac_text(stat: Dictionary) -> String:
	var parts: Array[String] = []
	for a: Variant in stat.get("ac", []):
		var ad: Dictionary = a
		var t := str(int(ad.get("value", 10)))
		var src := String(ad.get("source", ""))
		if not src.is_empty():
			t += " (%s)" % src
		if ad.has("condition"):
			t += " %s" % String(ad["condition"])
		parts.append(t)
	return ", ".join(parts) if not parts.is_empty() else "10"


static func hp_average(stat: Dictionary) -> int:
	return maxi(1, int((stat.get("hp", {}) as Dictionary).get("average", 1)))


static func hp_formula(stat: Dictionary) -> String:
	return String((stat.get("hp", {}) as Dictionary).get("formula", ""))


static func walk_speed(stat: Dictionary) -> int:
	return int((stat.get("speed", {}) as Dictionary).get("walk", 30))


## A stable key for an action: "fire_breath".
static func action_key(action: Dictionary) -> String:
	return String(action.get("name", "")).to_snake_case().replace("(", "").replace(")", "").replace("/", "_").left(48)


## Every action of every list, tagged with its list ("actions", "bonus_actions", "reactions", "legendary").
static func all_actions(stat: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for list: String in ACTION_LISTS:
		for a: Variant in stat.get(list, []):
			var ad: Dictionary = (a as Dictionary).duplicate(true)
			ad["list"] = list
			ad["key"] = action_key(ad)
			out.append(ad)
	var la: Variant = stat.get("legendary_actions")
	if la is Dictionary:
		for a: Variant in (la as Dictionary).get("actions", []):
			var ad: Dictionary = (a as Dictionary).duplicate(true)
			ad["list"] = "legendary"
			ad["key"] = "legendary_" + action_key(ad)
			out.append(ad)
	return out


static func find_action(stat: Dictionary, key: String) -> Dictionary:
	for a: Dictionary in all_actions(stat):
		if String(a["key"]) == key or String(a.get("name", "")) == key:
			return a
	return {}


## Limited uses the battle tracks: recharge rolls ("Recharge 5-6") and per-day uses.
## {key: {"max", "used", "recharge", "recharge_on"?, "label"}}.
static func uses(stat: Dictionary) -> Dictionary:
	var out := {}
	for a: Dictionary in all_actions(stat):
		var u := ActionModel.uses_for_action(a)
		if u.is_empty():
			continue
		u["label"] = String(a.get("name", ""))
		out[String(a["key"])] = u
	return out


## {"max", "used"} for legendary actions, or {}.
static func legendary(stat: Dictionary) -> Dictionary:
	var la: Variant = stat.get("legendary_actions")
	if not (la is Dictionary):
		return {}
	return {"max": maxi(1, int((la as Dictionary).get("per_round", 3))), "used": 0}


## {"max", "used"} for a "Legendary Resistance (3/Day)" trait, or {}.
static func legendary_resistance(stat: Dictionary) -> Dictionary:
	for t: Variant in stat.get("traits", []):
		var name := String((t as Dictionary).get("name", ""))
		if name.to_lower().begins_with("legendary resistance"):
			var m := RegEx.create_from_string("\\((\\d+)\\s*/\\s*day").search(name.to_lower())
			return {"max": int(m.get_string(1)) if m != null else 3, "used": 0}
	return {}


## The attacks a Multiattack action names: [{"name": "Claw", "count": 2}], or [] when it can't be read (the
## text is still shown).
static func multiattack(stat: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var text := ""
	for a: Variant in stat.get("actions", []):
		if String((a as Dictionary).get("name", "")).to_lower() == "multiattack":
			text = String((a as Dictionary).get("text", "")).to_lower()
	if text.is_empty():
		return out
	var names: Dictionary = {}
	for a: Variant in stat.get("actions", []):
		var ad: Dictionary = a
		if ad.has("attack"):
			names[String(ad["name"]).to_lower()] = String(ad["name"])
	var re := RegEx.create_from_string("\\b(one|two|three|four|five|six|a|an)\\s+(?:attacks?\\s+)?(?:with\\s+its\\s+|with\\s+)?([a-z ]+?)(?=\\s+attacks?\\b|,|\\.|\\s+and\\b|$)")
	for m: RegExMatch in re.search_all(text):
		var count: int = NUMBER_WORDS.get(m.get_string(1), 1)
		var what := m.get_string(2).strip_edges()
		for key: String in names:
			if what == key or what == key + "s" or what.ends_with(" " + key) or what.ends_with(" " + key + "s"):
				out.append({"name": names[key], "count": count})
				break
	return out


static func xp(stat: Dictionary) -> int:
	if stat.has("xp"):
		return int(stat["xp"])
	return RulesMath.xp_for_cr(String(stat.get("cr", "0")))


# ------------------------------------------------------------------------------------------------ panel text

## "Small humanoid (goblinoid), neutral evil"
static func type_line(stat: Dictionary) -> String:
	var t := "%s %s" % [SIZES.get(String(stat.get("size", "medium")), "Medium"), String(stat.get("creature_type", "creature"))]
	var sub := String(stat.get("subtype", ""))
	if not sub.is_empty():
		t += " (%s)" % sub
	return "%s, %s" % [t, String(stat.get("alignment", "unaligned"))]


## "30 ft., climb 40 ft., fly 80 ft."
static func speed_text(stat: Dictionary) -> String:
	var sp: Dictionary = stat.get("speed", {})
	var parts: Array[String] = []
	if sp.has("walk"):
		parts.append("%d ft." % int(sp["walk"]))
	for k: String in ["burrow", "climb", "fly", "swim"]:
		if sp.has(k):
			parts.append("%s %d ft.%s" % [k, int(sp[k]), " (hover)" if k == "fly" and bool(sp.get("hover", false)) else ""])
	return ", ".join(parts) if not parts.is_empty() else "0 ft."


## [{"id": "str", "score": 8, "mod": -1}, ...]
static func abilities(stat: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var ab: Dictionary = stat.get("abilities", {})
	for k: String in RulesMath.ABILITIES:
		var score := int(ab.get(k, 10))
		out.append({"id": k, "score": score, "mod": RulesMath.ability_mod(score)})
	return out


## "Dex +4, Con +9"
static func saves_text(stat: Dictionary) -> String:
	var s: Dictionary = stat.get("saves", {})
	var parts: Array[String] = []
	for k: String in RulesMath.ABILITIES:
		if s.has(k):
			parts.append("%s %s" % [k.capitalize(), CombatRules.mod_text(int(s[k]))])
	return ", ".join(parts)


static func skills_text(stat: Dictionary) -> String:
	var s: Dictionary = stat.get("skills", {})
	var keys: Array = s.keys()
	keys.sort()
	var parts: Array[String] = []
	for k: Variant in keys:
		parts.append("%s %s" % [SKILL_NAMES.get(String(k), String(k).capitalize()), CombatRules.mod_text(int(s[k]))])
	return ", ".join(parts)


## "darkvision 60 ft., passive Perception 9"
static func senses_text(stat: Dictionary) -> String:
	var s: Dictionary = stat.get("senses", {})
	var parts: Array[String] = []
	for k: String in ["blindsight", "darkvision", "tremorsense", "truesight"]:
		if s.has(k):
			parts.append("%s %d ft.%s" % [k, int(s[k]), " (blind beyond this radius)" if k == "blindsight" and bool(s.get("blind_beyond", false)) else ""])
	parts.append("passive Perception %d" % int(s.get("passive_perception", 10)))
	return ", ".join(parts)


const DEFENSE_WORDS := {"bps_nonmagical": "bludgeoning, piercing, and slashing from nonmagical attacks",
	"bps_nonmagical_nonsilvered": "bludgeoning, piercing, and slashing from nonmagical attacks that aren't silvered",
	"bps_nonmagical_nonadamantine": "bludgeoning, piercing, and slashing from nonmagical attacks that aren't adamantine"}


static func defense_text(list: Array) -> String:
	var parts: Array[String] = []
	for v: Variant in list:
		parts.append(String(DEFENSE_WORDS.get(String(v), String(v))))
	return ", ".join(parts)


## Every line of the stat panel under its heading, for the UI and for tests: [{"label", "text"}].
static func lines(stat: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	out.append({"label": "Armor Class", "text": ac_text(stat)})
	out.append({"label": "Hit Points", "text": "%d (%s)" % [hp_average(stat), hp_formula(stat)]})
	out.append({"label": "Speed", "text": speed_text(stat)})
	if not saves_text(stat).is_empty():
		out.append({"label": "Saving Throws", "text": saves_text(stat)})
	if not skills_text(stat).is_empty():
		out.append({"label": "Skills", "text": skills_text(stat)})
	for pair: Array in [["damage_vulnerabilities", "Damage Vulnerabilities"], ["damage_resistances", "Damage Resistances"], ["damage_immunities", "Damage Immunities"], ["condition_immunities", "Condition Immunities"]]:
		var list: Array = stat.get(String(pair[0]), [])
		if not list.is_empty():
			out.append({"label": String(pair[1]), "text": defense_text(list)})
	out.append({"label": "Senses", "text": senses_text(stat)})
	out.append({"label": "Languages", "text": String(stat.get("languages", "—"))})
	out.append({"label": "Challenge", "text": "%s (%d XP)" % [String(stat.get("cr", "0")), xp(stat)]})
	return out


## The attack bonus and damage of an action as one line: "+4 to hit, reach 5 ft. · 1d6 + 2 slashing".
static func action_summary(action: Dictionary) -> String:
	var bits: Array[String] = []
	var atk: Dictionary = action.get("attack", {})
	if not atk.is_empty():
		var reach := ""
		if atk.has("reach"):
			reach = ", reach %d ft." % int(atk["reach"])
		elif atk.has("range"):
			var r: Dictionary = atk["range"]
			reach = ", range %d%s ft." % [int(r.get("normal", 0)), ("/%d" % int(r["long"])) if r.has("long") else ""]
		bits.append("%s to hit%s" % [CombatRules.mod_text(int(atk.get("bonus", 0))), reach])
	var save: Dictionary = action.get("save", {})
	if not save.is_empty():
		bits.append("DC %d %s save" % [int(save.get("dc", 10)), String(CombatRules.ABILITY_NAMES.get(String(save.get("ability", "dex")), "")).left(3)])
	var dmg: Array[String] = []
	for d: Variant in action.get("damage", []):
		dmg.append("%s %s" % [String((d as Dictionary).get("formula", "")), String((d as Dictionary).get("type", ""))])
	if not dmg.is_empty():
		bits.append(" plus ".join(dmg))
	if action.has("recharge"):
		bits.append("Recharge %s" % String(action["recharge"]))
	if action.has("uses"):
		var u: Dictionary = action["uses"]
		bits.append("%d/%s" % [int(u.get("count", 1)), String(u.get("per", "day")).replace("_", " ")])
	if action.has("cost"):
		bits.append("costs %d" % int(action["cost"]))
	return " · ".join(bits)
