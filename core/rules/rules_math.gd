class_name RulesMath
extends RefCounted
## Small, exact 5e rules formulas, each checked by the golden tests (Phase 4.11).
##
## API (all static): ability_mod(score) · proficiency_for_level(lvl) · caster_level([{class, level, progression}])
##   · multiclass_slots(caster_level) -> Array[int] of 9 · concentration_dc(damage, cap) · sneak_attack_dice(lvl)
##   · crit_damage(formula, rule, refs) -> Result · apply_defenses(amount, type, resist, immune, vulnerable,
##   magical, silvered) -> {amount, explain} · carrying(str, size) · encumbrance(weight, str, size, rule)
##   · hit_dice_regained(total, rule) · xp_for_cr(cr) · hit_die_average(die)

## The multiclass spellcaster table (SRD 5.1): slots of levels 1-9 by combined caster level.
const MULTICLASS_SLOTS: Array[Array] = [
	[2, 0, 0, 0, 0, 0, 0, 0, 0], [3, 0, 0, 0, 0, 0, 0, 0, 0], [4, 2, 0, 0, 0, 0, 0, 0, 0], [4, 3, 0, 0, 0, 0, 0, 0, 0],
	[4, 3, 2, 0, 0, 0, 0, 0, 0], [4, 3, 3, 0, 0, 0, 0, 0, 0], [4, 3, 3, 1, 0, 0, 0, 0, 0], [4, 3, 3, 2, 0, 0, 0, 0, 0],
	[4, 3, 3, 3, 1, 0, 0, 0, 0], [4, 3, 3, 3, 2, 0, 0, 0, 0], [4, 3, 3, 3, 2, 1, 0, 0, 0], [4, 3, 3, 3, 2, 1, 0, 0, 0],
	[4, 3, 3, 3, 2, 1, 1, 0, 0], [4, 3, 3, 3, 2, 1, 1, 0, 0], [4, 3, 3, 3, 2, 1, 1, 1, 0], [4, 3, 3, 3, 2, 1, 1, 1, 0],
	[4, 3, 3, 3, 2, 1, 1, 1, 1], [4, 3, 3, 3, 3, 1, 1, 1, 1], [4, 3, 3, 3, 3, 2, 1, 1, 1], [4, 3, 3, 3, 3, 2, 2, 1, 1],
]
const SIZE_CARRY_MULTIPLIER := {"tiny": 0.5, "small": 1.0, "medium": 1.0, "large": 2.0, "huge": 4.0, "gargantuan": 8.0}
const ABILITIES: Array[String] = ["str", "dex", "con", "int", "wis", "cha"]


## Score 10-11 → +0, 16 → +3, 9 → -1, 1 → -5, 30 → +10.
static func ability_mod(score: int) -> int:
	return floori((score - 10) / 2.0)


## +2 at levels 1-4 up to +6 at 17-20 (also by challenge rating for monsters).
static func proficiency_for_level(level: int) -> int:
	return 2 + floori((clampi(level, 1, 20) - 1) / 4.0)


## Combined caster level for the multiclass table: full casters count every level, half casters half (rounded
## down), third casters a third. `casters`: [{"progression": "full" | "half" | "third" | "pact", "level": int}].
static func caster_level(casters: Array) -> int:
	var total := 0
	for c: Variant in casters:
		var cd: Dictionary = c
		var lvl := int(cd.get("level", 0))
		match String(cd.get("progression", "")):
			"full":
				total += lvl
			"half":
				total += floori(lvl / 2.0)
			"third":
				total += floori(lvl / 3.0)
	return total


static func multiclass_slots(level: int) -> Array[int]:
	var out: Array[int] = [0, 0, 0, 0, 0, 0, 0, 0, 0]
	if level >= 1:
		for i in range(9):
			out[i] = int(MULTICLASS_SLOTS[mini(level, 20) - 1][i])
	return out


## The DC of the Constitution save to keep concentration: half the damage (rounded down), at least 10.
## `cap` 30 is the 2024 rule; 0 means no cap (2014).
static func concentration_dc(damage: int, cap: int = 0) -> int:
	var dc := maxi(10, floori(damage / 2.0))
	return mini(dc, cap) if cap > 0 else dc


## Sneak Attack dice for a rogue level: 1d6 at 1st, one more d6 every odd level (10d6 at 19-20).
static func sneak_attack_dice(rogue_level: int) -> String:
	return "%dd6" % ceili(clampi(rogue_level, 1, 20) / 2.0)


## Critical-hit damage for a formula under a ruleset's crit rule: "double_dice" (roll every die twice),
## "max_plus_roll" (maximum of the dice plus a normal roll) or "double_total". Returns a resolved formula with
## an extra "rule" key and, for the non-dice parts, "multiplier".
static func crit_damage(formula: String, rule: String = "double_dice", refs: Dictionary = {}) -> Result:
	var r := Formula.resolve(formula, refs)
	if not r.ok:
		return r
	var base: Dictionary = r.value
	match rule:
		"max_plus_roll":
			var out := base.duplicate(true)
			var max_dice := 0
			for d: Dictionary in base["dice"]:
				max_dice += int(d["count"]) * int(d["sides"]) * int(d["sign"])
			out["constant"] = int(base["constant"]) + max_dice
			(out["flat"] as Array).append({"value": max_dice, "label": "maximum dice (critical)"})
			out["text"] = Formula.to_text(out)
			out["rule"] = rule
			return Result.success(out)
		"double_total":
			var out := base.duplicate(true)
			out["rule"] = rule
			out["multiplier"] = 2
			out["text"] = "(%s) × 2" % Formula.to_text(base)
			return Result.success(out)
	var doubled := Formula.scale_dice(base, 2)
	doubled["rule"] = "double_dice"
	return Result.success(doubled)


## Damage after immunity → resistance → vulnerability, in that order, with the maths explained.
## Resistance halves (rounded down) and vulnerability doubles; several resistances don't stack.
static func apply_defenses(amount: int, damage_type: String, resist: Array, immune: Array, vulnerable: Array, magical: bool = false, silvered: bool = false) -> Dictionary:
	var notes: Array[String] = []
	var dt := damage_type
	var bps := dt in ["bludgeoning", "piercing", "slashing"]
	var matches := func(list: Array) -> bool:
		if list.has(dt) or list.has("all"):
			return true
		if bps and not magical:
			if list.has("bps_nonmagical"):
				return true
			if list.has("bps_nonmagical_nonsilvered") and not silvered:
				return true
			if list.has("bps_nonmagical_nonadamantine"):
				return true
		return false
	if matches.call(immune):
		return {"amount": 0, "explain": "%d %s → 0 (immune)" % [amount, dt]}
	var result := amount
	if matches.call(resist):
		result = floori(result / 2.0)
		notes.append("resistant: halved")
	if matches.call(vulnerable):
		result *= 2
		notes.append("vulnerable: doubled")
	var explain := "%d %s" % [amount, dt]
	if not notes.is_empty():
		explain += " → %d (%s)" % [result, ", ".join(notes)]
	return {"amount": result, "explain": explain}


## Carrying capacity (Str × 15 lb), push/drag/lift (Str × 30), and the variant encumbrance thresholds
## (Str × 5 and × 10), scaled by size (Large ×2, Tiny ×½).
static func carrying(strength: int, size: String = "medium") -> Dictionary:
	var m: float = SIZE_CARRY_MULTIPLIER.get(size, 1.0)
	return {
		"capacity": int(strength * 15 * m),
		"push_drag_lift": int(strength * 30 * m),
		"encumbered_over": int(strength * 5 * m),
		"heavily_encumbered_over": int(strength * 10 * m),
	}


## How carried weight affects a creature: {"status": "normal" | "encumbered" | "heavily_encumbered" |
## "over_capacity", "speed_penalty": feet, "disadvantage": bool, "text": plain English}.
## `rule`: the ruleset's encumbrance toggle ("off", "capacity", "variant").
static func encumbrance(weight: float, strength: int, size: String = "medium", rule: String = "capacity") -> Dictionary:
	var c := carrying(strength, size)
	if rule == "off":
		return {"status": "normal", "speed_penalty": 0, "disadvantage": false, "text": "Encumbrance is off."}
	if weight > float(c["push_drag_lift"]):
		return {"status": "cant_move", "speed_penalty": 0, "disadvantage": false, "speed_zero": true,
			"text": "Over %d lb: too heavy to move at all." % int(c["push_drag_lift"])}
	if weight > float(c["capacity"]):
		return {"status": "over_capacity", "speed_penalty": 0, "disadvantage": false, "speed_5": true,
			"text": "Over the %d lb carrying capacity: you can push or drag it, but your speed drops to 5 feet." % int(c["capacity"])}
	if rule == "variant":
		if weight > float(c["heavily_encumbered_over"]):
			return {"status": "heavily_encumbered", "speed_penalty": 20, "disadvantage": true,
				"text": "Heavily encumbered (over %d lb): speed -20 ft. and disadvantage on Str, Dex and Con checks, attacks and saves." % int(c["heavily_encumbered_over"])}
		if weight > float(c["encumbered_over"]):
			return {"status": "encumbered", "speed_penalty": 10, "disadvantage": false,
				"text": "Encumbered (over %d lb): speed -10 ft." % int(c["encumbered_over"])}
	return {"status": "normal", "speed_penalty": 0, "disadvantage": false, "text": "Carrying %s of %d lb." % [_lb(weight), int(c["capacity"])]}


## Hit Dice regained on a long rest: half the total (at least one) in 2014, all of them in 2024.
static func hit_dice_regained(total: int, rule: String = "half") -> int:
	if rule == "all":
		return total
	return maxi(1, floori(total / 2.0))


## XP for a challenge rating ("1/4" → 50).
static func xp_for_cr(cr: String) -> int:
	return int(ContentChecks.XP_BY_CR.get(cr, 0))


## A hit die's fixed average for levels after the first (d8 → 5, d10 → 6).
static func hit_die_average(die: int) -> int:
	return floori(die / 2.0) + 1


static func _lb(w: float) -> String:
	return ("%d lb" % int(w)) if w == floorf(w) else ("%.2f lb" % w).replace(".00", "")
