class_name EncounterMath
extends RefCounted
## How hard a fight is, by the 2014 rules (Dungeon Master's Guide, "Creating a Combat Encounter"): add up the
## monsters' XP, multiply by the number of monsters (more of them is harder than their XP says), adjusted
## for a small or large party, and compare with the party's XP thresholds. Pure: no state is changed.
##
##   var d := EncounterMath.evaluate([3, 3, 3, 3], [50, 50, 50, 50])
##   d["difficulty"]  # "deadly"
##   d["explain"]     # "4 monsters: 200 XP × 2 = 400 adjusted XP. Party of 4 (levels 3, 3, 3, 3): ..."

const LEVELS := ["easy", "medium", "hard", "deadly"]
const LABELS := {"trivial": "Trivial", "easy": "Easy", "medium": "Medium", "hard": "Hard", "deadly": "Deadly"}
## XP thresholds by character level 1-20: [easy, medium, hard, deadly].
const THRESHOLDS: Array = [
	[25, 50, 75, 100], [50, 100, 150, 200], [75, 150, 225, 400], [125, 250, 375, 500], [250, 500, 750, 1100],
	[300, 600, 900, 1400], [350, 750, 1100, 1700], [450, 900, 1400, 2100], [550, 1100, 1600, 2400], [600, 1200, 1900, 2800],
	[800, 1600, 2400, 3600], [1000, 2000, 3000, 4500], [1100, 2200, 3400, 5100], [1250, 2500, 3800, 5700], [1400, 2800, 4300, 6400],
	[1600, 3200, 4800, 7200], [2000, 3900, 5900, 8800], [2100, 4200, 6300, 9500], [2400, 4900, 7300, 10900], [2800, 5700, 8500, 12700],
]
## The multiplier steps. The usual step for a number of monsters is MULTIPLIERS[_step(count)]; a party of
## fewer than three moves one step up, a party of six or more one step down.
const MULTIPLIERS: Array[float] = [0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0]


## {easy, medium, hard, deadly} for one character of `level` (clamped to 1-20).
static func thresholds(level: int) -> Dictionary:
	var row: Array = THRESHOLDS[clampi(level, 1, 20) - 1]
	return {"easy": int(row[0]), "medium": int(row[1]), "hard": int(row[2]), "deadly": int(row[3])}


## The party's thresholds: each character's, added up.
static func party_thresholds(levels: Array) -> Dictionary:
	var out := {"easy": 0, "medium": 0, "hard": 0, "deadly": 0}
	for l: Variant in levels:
		var t := thresholds(int(l))
		for k: String in LEVELS:
			out[k] = int(out[k]) + int(t[k])
	return out


static func _step(count: int) -> int:
	if count <= 1:
		return 1
	if count == 2:
		return 2
	if count <= 6:
		return 3
	if count <= 10:
		return 4
	if count <= 14:
		return 5
	return 6


## The XP multiplier for `monster_count` monsters against a party of `party_size`.
static func multiplier(monster_count: int, party_size: int) -> float:
	if monster_count <= 0:
		return 0.0
	var step := _step(monster_count)
	if party_size > 0 and party_size < 3:
		step += 1
	elif party_size >= 6:
		step -= 1
	return MULTIPLIERS[clampi(step, 0, MULTIPLIERS.size() - 1)]


## The whole picture. `levels`: the party's character levels; `monster_xp`: each monster's XP (one entry per
## monster). Value: {"base_xp", "multiplier", "adjusted_xp", "thresholds", "difficulty", "label", "explain",
## "xp_each", "next"} where "next" says how much more adjusted XP reaches the next band ("" at Deadly).
static func evaluate(levels: Array, monster_xp: Array) -> Dictionary:
	var base := 0
	for x: Variant in monster_xp:
		base += maxi(0, int(x))
	var m := multiplier(monster_xp.size(), levels.size())
	var adjusted := int(round(base * m))
	var th := party_thresholds(levels)
	var diff := "trivial"
	for k: String in LEVELS:
		if adjusted >= int(th[k]) and int(th[k]) > 0:
			diff = k
	var next := ""
	var at := LEVELS.find(diff)
	if at < LEVELS.size() - 1 and not levels.is_empty():
		var nk := String(LEVELS[at + 1])
		next = "%d more adjusted XP makes it %s." % [int(th[nk]) - adjusted, LABELS[nk]]
	var lv := PackedStringArray()
	for l: Variant in levels:
		lv.append(str(int(l)))
	var n := monster_xp.size()
	var explain := "%d monster%s: %d XP × %s = %d adjusted XP. " % [n, "" if n == 1 else "s", base, _num(m), adjusted]
	if levels.is_empty():
		explain += "No party to compare with."
	else:
		explain += "Party of %d (level%s %s): Easy %d, Medium %d, Hard %d, Deadly %d → %s." % [levels.size(), "" if levels.size() == 1 else "s",
			", ".join(lv), int(th["easy"]), int(th["medium"]), int(th["hard"]), int(th["deadly"]), LABELS[diff]]
		if levels.size() < 3:
			explain += " (A party of fewer than three: one multiplier step harder.)"
		elif levels.size() >= 6:
			explain += " (A party of six or more: one multiplier step easier.)"
	return {"base_xp": base, "multiplier": m, "adjusted_xp": adjusted, "thresholds": th, "difficulty": diff, "label": String(LABELS[diff]),
		"explain": explain, "xp_each": floori(base / float(maxi(levels.size(), 1))), "next": next}


static func _num(f: float) -> String:
	return str(int(f)) if is_equal_approx(f, round(f)) else str(f)


## A character's total level (all classes).
static func character_level(rec: Dictionary) -> int:
	var total := 0
	var classes: Variant = CharacterData.read(rec, "sheet/classes", [])
	if classes is Array:
		for c: Variant in classes:
			if c is Dictionary:
				total += int((c as Dictionary).get("level", 0))
	return maxi(total, 1)


## The levels of these characters, from the table's state.
static func party_levels(state: Dictionary, character_ids: Array) -> Array:
	var out: Array = []
	for id: Variant in character_ids:
		var rec := CharacterModule.record(state, String(id))
		if not rec.is_empty():
			out.append(character_level(rec))
	return out
