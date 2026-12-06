class_name RollHook
extends RefCounted
## Roll requests from the sheet and the builder ("everything is a button", Phase 5.3). The sheet never
## rolls by itself: it builds a request and hands it to an injectable Callable, so the dice stream
## (core/dice, Phase 6) rolls it on the host with receipts, and the declaration stream can turn it into a
## declaration instead.
##
## A request (plain data, JSON-safe):
##   {"kind": "check" | "save" | "attack" | "damage" | "initiative" | "death_save" | "hit_die" | "ability_scores"
##            | "custom", "label": "Stealth", "formula": "1d20+7", "mode": "normal" | "advantage" | "disadvantage",
##    "character": "<chr id>", "stat": "skill.stealth", "explain": "Stealth +7 = 3 Dex + 4 expertise", "crit_on": 20,
##    "damage_type": "piercing"}
## A result: {"total": int, "dice": [ints], "kept": [ints], "formula", "label", "provisional": bool}.
##
## Until core/dice lands, `provisional_roll` rolls locally (not host-side, no receipts): the result says
## "provisional": true so nothing mistakes it for a host roll.

const KINDS: Array[String] = ["check", "save", "attack", "damage", "initiative", "death_save", "hit_die", "ability_scores", "custom"]


static func d20(kind: String, label: String, bonus: int, character_id: String = "", stat: String = "", mode: String = "normal", explain: String = "") -> Dictionary:
	return {"kind": kind, "label": label, "formula": "1d20%s" % _signed(bonus), "mode": mode, "character": character_id, "stat": stat, "explain": explain}


static func damage(label: String, formula: String, damage_type: String, character_id: String = "", explain: String = "") -> Dictionary:
	return {"kind": "damage", "label": label, "formula": formula, "mode": "normal", "character": character_id, "stat": "damage", "explain": explain, "damage_type": damage_type}


static func from_breakdown(kind: String, b: Breakdown, character_id: String, stat: String, mode: String = "normal") -> Dictionary:
	return d20(kind, b.label, b.total(), character_id, stat, mode, b.explain())


## "4d6, drop the lowest", six times: the builder's rolled ability scores (rolled on the host).
static func ability_scores(character_id: String = "") -> Dictionary:
	var r: Dictionary = CharacterData.progression().get("roll", {})
	return {"kind": "ability_scores", "label": "Ability scores (4d6, drop the lowest)", "formula": String(r.get("formula", "4d6")),
		"drop_lowest": int(r.get("drop_lowest", 1)), "sets": int(r.get("sets", 6)), "mode": "normal", "character": character_id, "stat": "abilities"}


static func _signed(n: int) -> String:
	if n == 0:
		return ""
	return ("+%d" % n) if n > 0 else ("-%d" % -n)


## A local roll for when no dice service is plugged in. `rng` may be seeded for tests.
static func provisional_roll(request: Dictionary, rng: RandomNumberGenerator = null) -> Dictionary:
	var g := rng if rng != null else RandomNumberGenerator.new()
	if rng == null:
		g.randomize()
	if String(request.get("kind", "")) == "ability_scores":
		var sets: Array = []
		for i in range(int(request.get("sets", 6))):
			var dice: Array = []
			for j in range(4):
				dice.append(g.randi_range(1, 6))
			sets.append({"dice": dice, "total": drop_lowest_total(dice, int(request.get("drop_lowest", 1)))})
		return {"kind": "ability_scores", "sets": sets, "label": request.get("label", ""), "provisional": true}
	var parsed := parse(String(request.get("formula", "1d20")))
	var dice_out: Array = []
	var kept: Array = []
	var total := int(parsed["bonus"])
	var mode := String(request.get("mode", "normal"))
	for t: Variant in parsed["dice"]:
		var term: Dictionary = t
		for i in range(int(term["count"])):
			var sides := int(term["sides"])
			var a := g.randi_range(1, sides)
			var chosen := a
			if sides == 20 and mode != "normal":
				var b := g.randi_range(1, sides)
				dice_out.append(a)
				dice_out.append(b)
				chosen = maxi(a, b) if mode == "advantage" else mini(a, b)
			else:
				dice_out.append(a)
			kept.append(chosen)
			total += chosen * int(term["sign"])
	return {"total": total, "dice": dice_out, "kept": kept, "formula": request.get("formula", ""), "label": request.get("label", ""), "provisional": true}


## "2d6+1d4-1" → {"dice": [{"count", "sides", "sign"}], "bonus": int}. Anything it can't read counts as 0.
static func parse(formula: String) -> Dictionary:
	var text := formula.replace(" ", "").to_lower()
	var out := {"dice": [], "bonus": 0}
	var term := ""
	var sign := 1
	for i in range(text.length() + 1):
		var ch := text[i] if i < text.length() else "+"
		if ch == "+" or ch == "-":
			if not term.is_empty():
				if term.contains("d"):
					var c := term.get_slice("d", 0)
					var s := term.get_slice("d", 1)
					if s.is_valid_int() and int(s) > 0:
						(out["dice"] as Array).append({"count": int(c) if c.is_valid_int() else 1, "sides": int(s), "sign": sign})
				elif term.is_valid_int():
					out["bonus"] = int(out["bonus"]) + sign * int(term)
			term = ""
			sign = -1 if ch == "-" else 1
		else:
			term += ch
	return out


static func drop_lowest_total(dice: Array, drop: int = 1) -> int:
	var sorted := dice.duplicate()
	sorted.sort()
	var t := 0
	for i in range(mini(drop, sorted.size()), sorted.size()):
		t += int(sorted[i])
	return t
