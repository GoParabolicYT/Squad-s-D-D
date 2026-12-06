class_name CombatTactics
extends RefCounted
## Short tactics hints for the DM (Phase 8, DM-only): what a monster's stat block suggests it does this turn.
## Read from the stat block and the fight as it stands; never shown to players, never binding.

const TRAIT_HINTS := {
	"nimble escape": "Nimble Escape: it can Disengage or Hide as a bonus action: strike, then slip away.",
	"pack tactics": "Pack Tactics: advantage when an ally stands next to its target, so it fights beside friends.",
	"sunlight sensitivity": "Sunlight Sensitivity: in sunlight it has disadvantage; it keeps to the shadows.",
	"keen hearing and smell": "Keen senses: hard to sneak up on; it hunts the hidden.",
	"magic resistance": "Magic Resistance: advantage on saves against spells, so it ignores casters' threats.",
	"pounce": "Pounce: a charge that can knock a target prone, then a bonus attack.",
	"charge": "Charge: it moves in a straight line first to hit harder.",
	"aggressive": "Aggressive: a bonus-action dash towards an enemy it can see.",
	"martial advantage": "Martial Advantage: extra damage when an ally is next to its target.",
	"spider climb": "Spider Climb: walls and ceilings are open ground to it.",
	"amphibious": "Amphibious: it may retreat into water.",
	"regeneration": "Regeneration: fire or acid stops it healing; otherwise it comes back.",
	"undead fortitude": "Undead Fortitude: it may stay up at 0 HP (Con save) unless the damage is radiant or a critical hit.",
}


static func hints(state: Dictionary, c: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var st: Dictionary = c.get("stat", {})
	if st.is_empty():
		return out
	var multi := MonsterStats.multiattack(st)
	if not multi.is_empty():
		var parts := PackedStringArray()
		for m: Dictionary in multi:
			parts.append("%s ×%d" % [m["name"], int(m["count"])])
		out.append("Multiattack every turn: %s." % ", ".join(parts))
	var uses: Dictionary = c.get("uses", {})
	for a: Dictionary in MonsterStats.all_actions(st):
		var key := String(a["key"])
		if uses.has(key) and String((uses[key] as Dictionary).get("recharge", "")) == "recharge_roll" and ActionModel.remaining(uses[key]) > 0 and a.has("save"):
			out.append("%s is ready: best against enemies bunched together." % a.get("name", ""))
	var ranged := ""
	var melee := false
	for a: Dictionary in MonsterStats.all_actions(st):
		var atk: Dictionary = a.get("attack", {})
		if atk.is_empty():
			continue
		if String(atk.get("kind", "")).begins_with("ranged") and ranged.is_empty():
			var r: Dictionary = atk.get("range", {}) if atk.get("range") is Dictionary else {}
			ranged = "%s (%d%s ft.)" % [a.get("name", ""), int(r.get("normal", 0)), ("/%d" % int(r["long"])) if r.has("long") else ""]
		elif String(atk.get("kind", "")).begins_with("melee"):
			melee = true
	if not ranged.is_empty():
		out.append("Ranged: %s. It can keep its distance%s." % [ranged, " and close in when cornered" if melee else ""])
	for t: Variant in st.get("traits", []):
		var tn := String((t as Dictionary).get("name", "")).to_lower()
		for k: String in TRAIT_HINTS:
			if tn.begins_with(k):
				out.append(String(TRAIT_HINTS[k]))
	var lg: Dictionary = c.get("legendary", {})
	if int(lg.get("max", 0)) > 0:
		out.append("Legendary actions: %d a round, at the end of other creatures' turns. Spread them out." % int(lg["max"]))
	var intel := int((st.get("abilities", {}) as Dictionary).get("int", 10))
	if intel <= 4:
		out.append("Int %d: it fights by instinct, goes for the nearest or weakest, and flees when badly hurt." % intel)
	elif intel >= 14:
		out.append("Int %d: it plans: it targets casters and the wounded, and uses cover." % intel)
	var hp := CombatState.hp(state, c)
	if int(hp["max"]) > 0 and int(hp["cur"]) > 0 and int(hp["cur"]) * 2 <= int(hp["max"]):
		out.append("Bloodied (%d / %d): many creatures flee, surrender or call for help now." % [int(hp["cur"]), int(hp["max"])])
	return out
