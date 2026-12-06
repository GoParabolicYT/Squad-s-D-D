class_name CombatRiders
extends RefCounted
## What a hit does on top of its damage (D2-SYS-04): the save a monster's attack forces, read from its stat
## block. Pure.
##
##   Ghoul Claws  -> {"ability": "con", "dc": 10, "condition": "paralyzed", "duration": save_ends (Con 10),
##                    "exempt": ["elf", "undead"]}
##   Ghast Claws  -> the same, "exempt": ["undead"] (its paralysis takes elves too)
##   Wolf Bite    -> {"ability": "str", "dc": 11, "condition": "prone"}        Dire wolf: DC 13
##   Specter Life Drain -> {"ability": "con", "dc": 10, "drain": true}          (HP maximum reduced by the damage)
##
## The SRD data gives the attack's "save" ({ability, dc}) and says the rest in words ("text"); this reads the
## words: the condition named after "or be", how long it lasts, who is spared ("other than an elf or undead").

## Words for a condition in an action's text -> the condition.
const CONDITION_WORDS := {"knocked prone": "prone", "paralyzed": "paralyzed", "poisoned": "poisoned", "frightened": "frightened",
	"restrained": "restrained", "grappled": "grappled", "blinded": "blinded", "stunned": "stunned", "charmed": "charmed",
	"incapacitated": "incapacitated", "deafened": "deafened", "unconscious": "unconscious", "petrified": "petrified"}
const EXEMPT_WORDS: Array[String] = ["elf", "undead", "construct", "elemental", "humanoid", "beast", "fiend", "celestial", "fey", "dwarf"]


## The rider of an action ({} when a hit does nothing more). `action`: a stat block action.
static func of(action: Dictionary) -> Dictionary:
	var save: Variant = action.get("save")
	if not (save is Dictionary) or (action.get("attack", {}) as Dictionary).is_empty():
		return {}
	var ab := String((save as Dictionary).get("ability", ""))
	var dc := int((save as Dictionary).get("dc", 0))
	if not CombatRules.ABILITY_NAMES.has(ab) or dc < 1:
		return {}
	var text := String(action.get("text", "")).to_lower()
	var out := {"ability": ab, "dc": dc, "name": String(action.get("name", "the attack"))}
	if text.contains("hit point maximum is reduced"):
		out["drain"] = true
	else:
		var cond := _condition_in(text)
		if cond.is_empty():
			return {}  # a save for half damage and the like: the damage box handles those
		out["condition"] = cond
		if text.contains("repeat the saving throw at the end of each of its turns"):
			out["duration"] = {"kind": "save_ends", "save": {"ability": ab, "dc": dc}}
		elif text.contains("until the end of") and text.contains("next turn"):
			out["duration"] = {"kind": "end_of_turn"}
		elif text.contains("for 1 minute"):
			out["duration"] = {"kind": "rounds", "rounds": 10}
		else:
			out["duration"] = {"kind": "until_removed"}
	var exempt := _exempt_in(text)
	if not exempt.is_empty():
		out["exempt"] = exempt
	return out


## A hit that grapples with no save (a crocodile's bite, a giant crab's claw): {"condition": "grappled",
## "escape_dc", "name"}, or {} for any other action. The DM can wave it off; "auto_traits" off leaves it to them.
static func grab_of(action: Dictionary) -> Dictionary:
	if (action.get("attack", {}) as Dictionary).is_empty() or action.get("save") is Dictionary:
		return {}
	var m := RegEx.create_from_string("is grappled \\(escape dc (\\d+)\\)").search(String(action.get("text", "")).to_lower())
	if m == null:
		return {}
	return {"condition": "grappled", "escape_dc": int(m.get_string(1)), "name": String(action.get("name", "the attack"))}


## The rider of a combatant's action by its key ({} for PCs, unknown keys and plain hits).
static func for_attack(c: Dictionary, key: String) -> Dictionary:
	var st: Variant = c.get("stat")
	if not (st is Dictionary) or key.is_empty():
		return {}
	var act := MonsterStats.find_action(st as Dictionary, key)
	return of(act) if not act.is_empty() else {}


## Why `t` is spared the rider ("an elf", "undead"), or "" when it must save.
static func exempt_reason(state: Dictionary, t: Dictionary, rider: Dictionary) -> String:
	var tags := kinds_of(state, t)
	for w: Variant in rider.get("exempt", []):
		if tags.has(String(w)):
			return "an elf" if String(w) == "elf" else String(w)
	return ""


## What a combatant is, for "other than an elf or undead": its creature type, and "elf" for elves (a hero
## whose species is an elf, not a half-elf; a monster whose type or name says elf, like a drow).
static func kinds_of(state: Dictionary, c: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var st: Dictionary = c.get("stat", {}) if c.get("stat") is Dictionary else {}
	if not st.is_empty():
		var ct := String(st.get("creature_type", st.get("type", ""))).to_lower()
		if not ct.is_empty():
			out.append(ct.get_slice(" ", 0))
		var sub := (String(st.get("subtype", "")) + " " + String(st.get("name", ""))).to_lower()
		if sub.contains("elf") or sub.contains("drow"):
			out.append("elf")
		return out
	if CombatState.home(state, c) == CombatState.HOME_CHARACTER:
		var sheet: Dictionary = CombatState.character_of(state, c).get("sheet", {})
		var sp := (String(sheet.get("species", "")) + " " + String(sheet.get("subspecies", ""))).to_lower().strip_edges()
		out.append("humanoid")
		if (sp.begins_with("elf") or sp.contains(" elf") or sp.contains("drow") or sp.ends_with("elf")) and not sp.contains("half-elf") and not sp.contains("half_elf"):
			out.append("elf")
		if sp.contains("dwarf"):
			out.append("dwarf")
	return out


## A short line for the panel: "On a hit: DC 10 Con save or paralyzed (save ends); elves and undead immune."
static func describe(rider: Dictionary) -> String:
	if rider.is_empty():
		return ""
	var what := "its HP maximum drops by the damage" if bool(rider.get("drain", false)) else String(rider.get("condition", ""))
	var line := "On a hit: DC %d %s save or %s" % [int(rider["dc"]), String(CombatRules.ABILITY_NAMES.get(String(rider["ability"]), "")).left(3), what]
	var d: Dictionary = rider.get("duration", {})
	if String(d.get("kind", "")) == "save_ends":
		line += " (repeats the save at the end of each turn)"
	var ex: Array = rider.get("exempt", [])
	if not ex.is_empty():
		line += "; %s immune" % " and ".join(PackedStringArray(ex.map(func(w: Variant) -> String: return "elves" if String(w) == "elf" else String(w))))
	return line + "."


static func _condition_in(text: String) -> String:
	var best := ""
	var at := 1 << 30
	for w: String in CONDITION_WORDS:
		var i := text.find(w)
		# Only what a failed save does ("or be paralyzed"), not a condition the text mentions in passing.
		if i >= 0 and i < at and (text.substr(maxi(0, i - 20), mini(i, 20) + w.length()).contains("or be") or text.substr(maxi(0, i - 12), 12).contains(" be ")):
			at = i
			best = String(CONDITION_WORDS[w])
	return best


static func _exempt_in(text: String) -> Array:
	var i := text.find("other than ")
	if i < 0:
		return []
	var tail := text.substr(i + 11, 60)
	var stop := tail.find(",")
	if stop >= 0:
		tail = tail.substr(0, stop)
	var out: Array = []
	for w: String in EXEMPT_WORDS:
		if RegEx.create_from_string("\\b%ss?\\b" % w).search(tail) != null:
			out.append(w)
	return out
