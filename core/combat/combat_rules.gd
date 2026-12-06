class_name CombatRules
extends RefCounted
## The battle's rules maths (Phase 8), as small pure functions the golden tests pin down: initiative order,
## whose turn is next, hit or miss, critical hits, damage through temporary HP and defences, saves for half,
## and condition durations.

const DURATIONS: Array[String] = ["until_removed", "rounds", "end_of_turn", "start_of_turn", "save_ends"]
const DURATION_LABELS := {"until_removed": "until removed", "rounds": "for some rounds", "end_of_turn": "until the end of a turn",
	"start_of_turn": "until the start of a turn", "save_ends": "save ends"}
const ABILITY_NAMES := {"str": "Strength", "dex": "Dexterity", "con": "Constitution", "int": "Intelligence", "wis": "Wisdom", "cha": "Charisma"}


# ------------------------------------------------------------------------------------------------ initiative

## Higher initiative first; ties go to the higher Dexterity, then the higher roll-off, then by name and id so
## the order never depends on dictionary order.
static func goes_before(a: Dictionary, b: Dictionary) -> bool:
	if int(a.get("init", 0)) != int(b.get("init", 0)):
		return int(a.get("init", 0)) > int(b.get("init", 0))
	if int(a.get("dex", 10)) != int(b.get("dex", 10)):
		return int(a.get("dex", 10)) > int(b.get("dex", 10))
	if int(a.get("tiebreak", 0)) != int(b.get("tiebreak", 0)):
		return int(a.get("tiebreak", 0)) > int(b.get("tiebreak", 0))
	if String(a.get("name", "")) != String(b.get("name", "")):
		return String(a.get("name", "")).naturalnocasecmp_to(String(b.get("name", ""))) < 0
	return String(a.get("id", "")) < String(b.get("id", ""))


## Combatant ids in initiative order.
static func sorted_order(combatants: Dictionary) -> Array:
	var list: Array[Dictionary] = []
	for v: Variant in combatants.values():
		list.append(v)
	list.sort_custom(goes_before)
	var out: Array = []
	for c: Dictionary in list:
		out.append(String(c["id"]))
	return out


## Why `a` goes before `b` when their initiative is tied, in plain words ("" when it isn't tied).
static func tie_reason(a: Dictionary, b: Dictionary) -> String:
	if int(a.get("init", 0)) != int(b.get("init", 0)):
		return ""
	if int(a.get("dex", 10)) != int(b.get("dex", 10)):
		return "tied on %d; higher Dexterity goes first" % int(a.get("init", 0))
	if int(a.get("tiebreak", 0)) != int(b.get("tiebreak", 0)):
		return "tied on %d with the same Dexterity; won the roll-off (%d vs %d)" % [int(a.get("init", 0)), int(a.get("tiebreak", 0)), int(b.get("tiebreak", 0))]
	return "tied on %d" % int(a.get("init", 0))


## The next turn after index `from` in `order`: skips anyone `skip` says to (defeated, delaying).
## {"index": int (-1 when nobody can act), "round": round number, "wrapped": bool, "skipped": [ids]}.
static func next_turn(order: Array, from: int, round_now: int, skip: Callable) -> Dictionary:
	var n := order.size()
	var skipped: Array = []
	var rnd := maxi(round_now, 1)
	if n == 0:
		return {"index": -1, "round": rnd, "wrapped": false, "skipped": skipped}
	var i := mini(from, n - 1) if from >= 0 else -1
	var wrapped := false
	for _step in n:
		i += 1
		if i >= n:
			i = 0
			rnd += 1
			wrapped = true
		var id := String(order[i])
		if bool(skip.call(id)):
			skipped.append(id)
			continue
		return {"index": i, "round": rnd, "wrapped": wrapped, "skipped": skipped}
	return {"index": -1, "round": rnd, "wrapped": wrapped, "skipped": skipped}


# ------------------------------------------------------------------------------------------------ attacks

## Hit or miss, and whether it's a critical hit: a natural 20 (or the attacker's crit range) always hits and
## crits, a natural 1 always misses; otherwise the total must reach the AC. `auto_crit`: a hit from within
## 5 feet on a paralysed or unconscious creature is a critical hit.
static func judge_attack(total: int, natural: int, crit_from: int, ac: int, auto_crit: bool = false) -> Dictionary:
	var nat_crit := natural > 0 and natural >= crit_from
	var fumble := natural == 1
	var hit := (total >= ac or nat_crit) and not fumble
	var crit := hit and (nat_crit or auto_crit)
	var why := ""
	if fumble:
		why = "natural 1: always misses"
	elif nat_crit:
		why = "natural %d: critical hit" % natural
	elif hit:
		why = "%d vs AC %d: hits" % [total, ac] + (", and it's a critical hit (helpless target within 5 ft)" if crit else "")
	else:
		why = "%d vs AC %d: misses" % [total, ac]
	return {"hit": hit, "crit": crit, "fumble": fumble, "why": why}


## The dice of a damage formula for a critical hit under the ruleset's crit rule, as dice notation plus a
## multiplier for the total: double_dice "1d6 + 2" -> "2d6 + 2"; max_plus_roll -> "1d6 + 2 + 6"; double_total ->
## "1d6 + 2", ×2. {"notation", "multiplier", "explain"}; a failed Result when the formula can't be read.
static func crit_formula(formula: String, rule: String) -> Result:
	var r := RulesMath.crit_damage(formula, rule)
	if not r.ok:
		return r
	var f: Dictionary = r.value
	match rule:
		"max_plus_roll":
			return Result.success({"notation": _dice_text(f), "multiplier": 1, "explain": "critical: maximum dice plus a roll"})
		"double_total":
			var base := Formula.resolve(formula)
			return Result.success({"notation": _dice_text(base.value as Dictionary), "multiplier": 2, "explain": "critical: the total is doubled"})
	return Result.success({"notation": _dice_text(f), "multiplier": 1, "explain": "critical: the damage dice are rolled twice"})


## Dice notation for a resolved formula ("2d6 + 3"), without labels so DiceNotation can read it.
static func _dice_text(resolved: Dictionary) -> String:
	var bits: Array[String] = []
	for d: Dictionary in resolved.get("dice", []):
		var t := "%dd%d" % [int(d["count"]), int(d["sides"])]
		if String(d.get("keep", "")) != "" and int(d.get("keep_count", 0)) > 0:
			t += "%s%d" % [String(d["keep"]), int(d["keep_count"])]
		bits.append(("- " if int(d.get("sign", 1)) < 0 else "+ ") + t)
	var flat := int(resolved.get("constant", 0))
	if flat != 0 or bits.is_empty():
		bits.append(("- %d" if flat < 0 else "+ %d") % absi(flat))
	var out := " ".join(bits)
	if out.begins_with("+ "):
		out = out.substr(2)
	elif out.begins_with("- "):
		out = "-" + out.substr(2)
	return out


# ------------------------------------------------------------------------------------------------ damage

## Damage of several types after immunity → resistance → vulnerability, each explained.
## `parts`: {type: amount}. `defenses`: {resist, immune, vulnerable}. Value: {"total", "parts": [{type, raw, dealt,
## explain}], "explain"}. Types are taken in alphabetical order, so the text never depends on dictionary order.
static func defend(parts: Dictionary, defenses: Dictionary, magical: bool = false, silvered: bool = false) -> Dictionary:
	var total := 0
	var rows: Array = []
	var bits: Array[String] = []
	var types: Array = parts.keys()
	types.sort()
	for t: Variant in types:
		var raw := int(parts[t])
		if raw <= 0:
			continue
		var kind := String(t)
		var d: Dictionary
		if kind.is_empty():
			d = {"amount": raw, "explain": "%d damage" % raw}
		else:
			d = RulesMath.apply_defenses(raw, kind, defenses.get("resist", []), defenses.get("immune", []), defenses.get("vulnerable", []), magical, silvered)
		total += int(d["amount"])
		rows.append({"type": kind, "raw": raw, "dealt": int(d["amount"]), "explain": String(d["explain"])})
		bits.append(String(d["explain"]))
	return {"total": total, "parts": rows, "explain": ", ".join(bits)}


## HP after `amount` damage: temporary HP soak it first, then current HP (never below 0).
## {"hp": {cur, max, temp}, "absorbed", "lost", "overflow" (damage past 0), "dropped" (went from above 0 to 0)}.
static func take_damage(hp: Dictionary, amount: int) -> Dictionary:
	var cur := int(hp.get("cur", 0))
	var mx := int(hp.get("max", 0))
	var temp := int(hp.get("temp", 0))
	var left := maxi(amount, 0)
	var absorbed := mini(temp, left)
	temp -= absorbed
	left -= absorbed
	var lost := mini(maxi(cur, 0), left)
	var after := maxi(cur - left, 0)
	return {"hp": {"cur": after, "max": mx, "temp": temp}, "absorbed": absorbed, "lost": lost, "overflow": maxi(left - maxi(cur, 0), 0),
		"dropped": cur > 0 and after == 0}


static func heal(hp: Dictionary, amount: int) -> Dictionary:
	var cur := maxi(int(hp.get("cur", 0)), 0)
	var mx := int(hp.get("max", 0))
	var after := mini(mx, cur + maxi(amount, 0)) if mx > 0 else cur + maxi(amount, 0)
	return {"cur": after, "max": mx, "temp": int(hp.get("temp", 0))}


## Damage on a saving throw: full on a failure; on a success half (rounded down) or none. Halving comes
## before resistance (PHB p.197).
static func save_damage(base: int, success: bool, on_success: String) -> int:
	if not success:
		return base
	match on_success:
		"half":
			return floori(base / 2.0)
		"none", "negates":
			return 0
	return base


## The DC to keep concentration after `damage`: half of it, at least 10 (capped at 30 by the 2024 toggle).
static func concentration_dc(damage: int) -> int:
	return RulesMath.concentration_dc(damage, int(RulesAdapter.rule("concentration_dc_cap", 0)))


# ------------------------------------------------------------------------------------------------ durations

## A clean condition duration from untrusted input, or a plain-English refusal.
## {"kind", "rounds"?, "who"? (whose turn ends or starts it), "save"?: {"ability", "dc"}}.
static func clean_duration(raw: Variant, default_who: String) -> Result:
	var d: Dictionary = raw if raw is Dictionary else {}
	var kind := String(d.get("kind", "until_removed"))
	if not DURATIONS.has(kind):
		return Result.fail(&"bad_duration", "Pick how long it lasts: until removed, a number of rounds, until the end or start of a turn, or until a save ends it.")
	var out := {"kind": kind}
	match kind:
		"rounds":
			var n := int(d.get("rounds", 0))
			if n < 1 or n > 1000:
				return Result.fail(&"bad_rounds", "Give the number of rounds, from 1 to 1000 (1 minute is 10 rounds).")
			out["rounds"] = n
			out["who"] = String(d.get("who", default_who))
		"end_of_turn", "start_of_turn":
			out["who"] = String(d.get("who", default_who))
		"save_ends":
			var save: Dictionary = d.get("save", {}) if d.get("save", {}) is Dictionary else {}
			var ab := String(save.get("ability", ""))
			var dc := int(save.get("dc", 0))
			if not ABILITY_NAMES.has(ab) or dc < 1 or dc > 40:
				return Result.fail(&"bad_save", "A \"save ends\" condition needs the ability and the DC, like a DC 13 Wisdom save.")
			out["save"] = {"ability": ab, "dc": dc}
	return Result.success(out)


## Plain words for a duration: "for 3 more rounds", "until the end of Goblin 2's next turn", "save ends (DC 13 Wis)".
static func describe_duration(t: Dictionary, name_of: Callable) -> String:
	match String(t.get("kind", "")):
		"rounds":
			var n := int(t.get("rounds", 0))
			return "for %d more round%s" % [n, "" if n == 1 else "s"]
		"end_of_turn":
			var whose := String(name_of.call(String(t.get("who", ""))))
			return "until the end of %s's %sturn" % [whose, "next " if int(t.get("skip", 0)) > 0 else ""]
		"start_of_turn":
			return "until the start of %s's next turn" % String(name_of.call(String(t.get("who", ""))))
		"save_ends":
			var s: Dictionary = t.get("save", {})
			return "until a DC %d %s save at the end of its turn" % [int(s.get("dc", 0)), String(ABILITY_NAMES.get(String(s.get("ability", "")), "")).left(3)]
	return "until removed"


## What happens to the timers when `who`'s turn ends: {"expire": [timer ids], "update": {id: timer}, "saves": [timer
## ids whose creature must save now]}.
static func tick_end_of_turn(timers: Dictionary, who: String) -> Dictionary:
	var expire: Array = []
	var update := {}
	var saves: Array = []
	var ids: Array = timers.keys()
	ids.sort()
	for id: Variant in ids:
		var t: Dictionary = timers[id]
		match String(t.get("kind", "")):
			"end_of_turn":
				if String(t.get("who", "")) == who:
					if int(t.get("skip", 0)) > 0:
						var u := t.duplicate(true)
						u["skip"] = int(t["skip"]) - 1
						update[id] = u
					else:
						expire.append(id)
			"save_ends":
				if String(t.get("target", "")) == who:
					saves.append(id)
	return {"expire": expire, "update": update, "saves": saves}


## What happens to the timers when `who`'s turn starts: "start of turn" ones end; round counters count down.
static func tick_start_of_turn(timers: Dictionary, who: String) -> Dictionary:
	var expire: Array = []
	var update := {}
	var ids: Array = timers.keys()
	ids.sort()
	for id: Variant in ids:
		var t: Dictionary = timers[id]
		if String(t.get("who", "")) != who:
			continue
		match String(t.get("kind", "")):
			"start_of_turn":
				expire.append(id)
			"rounds":
				var left := int(t.get("rounds", 1)) - 1
				if left <= 0:
					expire.append(id)
				else:
					var u := t.duplicate(true)
					u["rounds"] = left
					update[id] = u
	return {"expire": expire, "update": update}


# ------------------------------------------------------------------------------------------------ helpers

## The ability modifier from a monster's or character's raw score.
static func mod_text(n: int) -> String:
	return ("+%d" % n) if n >= 0 else str(n)
