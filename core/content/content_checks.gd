class_name ContentChecks
extends RefCounted
## Checks a schema can't express: the arithmetic inside an entry (Phase 4.2). A stat block's printed
## averages must match its dice, its XP must match its challenge rating, a class table must have its 20 levels
## in order with the right proficiency bonus. Each problem is a phrase; the library puts the entry's name in
## front ("Monster 'Goblin': hit point average 8 doesn't match 2d6 (that averages 7)").

const XP_BY_CR := {
	"0": 10, "1/8": 25, "1/4": 50, "1/2": 100, "1": 200, "2": 450, "3": 700, "4": 1100, "5": 1800, "6": 2300,
	"7": 2900, "8": 3900, "9": 5000, "10": 5900, "11": 7200, "12": 8400, "13": 10000, "14": 11500, "15": 13000,
	"16": 15000, "17": 18000, "18": 20000, "19": 22000, "20": 25000, "21": 33000, "22": 41000, "23": 50000,
	"24": 62000, "25": 75000, "26": 90000, "27": 105000, "28": 120000, "29": 135000, "30": 155000,
}


## Problems with one entry of `type` (already shape-checked against its schema).
static func check(type: String, e: Dictionary) -> PackedStringArray:
	match type:
		"monster":
			return _monster(e)
		"class":
			return _class(e)
		"spell":
			return _spell(e)
		"item":
			return _item(e)
	return PackedStringArray()


## A challenge rating string ("1/4") as a number (0.25).
static func cr_value(cr: String) -> float:
	if cr.contains("/"):
		var parts := cr.split("/")
		return float(parts[0]) / maxf(1.0, float(parts[1]))
	return float(cr)


## Proficiency bonus by challenge rating (also by level: the same table).
static func proficiency_for_cr(cr: String) -> int:
	return 2 + int(floorf((maxf(cr_value(cr), 1.0) - 1.0) / 4.0))


static func _monster(e: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var hp: Dictionary = e.get("hp", {})
	_average(String(hp.get("formula", "")), int(hp.get("average", 0)), "hit point average", out)
	var cr := String(e.get("cr", ""))
	var xp := int(e.get("xp", 0))
	if XP_BY_CR.has(cr) and xp != int(XP_BY_CR[cr]) and not (cr == "0" and xp == 0):
		out.append("XP %d doesn't match challenge rating %s (that's worth %d XP)" % [xp, cr, int(XP_BY_CR[cr])])
	for group: String in ["actions", "bonus_actions", "reactions"]:
		for a: Variant in e.get(group, []):
			_action(a, out)
	var legendary: Variant = e.get("legendary_actions")
	if legendary is Dictionary:
		for a: Variant in (legendary as Dictionary).get("actions", []):
			_action(a, out)
	return out


static func _action(a: Variant, out: PackedStringArray) -> void:
	if not (a is Dictionary):
		return
	var ad: Dictionary = a
	for d: Variant in ad.get("damage", []):
		if d is Dictionary and (d as Dictionary).has("average"):
			var dd: Dictionary = d
			_average(String(dd["formula"]), int(dd["average"]), "%s damage average" % String(ad.get("name", "action")), out)


static func _average(formula: String, printed: int, what: String, out: PackedStringArray) -> void:
	if formula.is_empty() or not Formula.problem(formula).is_empty():
		return  # the schema check already reported a bad formula
	var r := Formula.printed_average(formula)
	if r.ok and int(r.value) != printed:
		out.append("%s %d doesn't match %s (that averages %d)" % [what, printed, formula, int(r.value)])


static func _class(e: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var levels: Array = e.get("levels", [])
	var feature_ids := {}
	for f: Variant in e.get("features", []):
		if f is Dictionary:
			feature_ids[String((f as Dictionary).get("id", ""))] = true
	for i in range(levels.size()):
		var row: Dictionary = levels[i]
		if int(row.get("level", 0)) != i + 1:
			out.append("levels row %d should be level %d" % [i + 1, i + 1])
		var pb := 2 + floori(i / 4.0)
		if int(row.get("proficiency_bonus", 0)) != pb:
			out.append("level %d proficiency bonus should be +%d" % [i + 1, pb])
		for fid: Variant in row.get("features", []):
			if String(fid) != "subclass_feature" and not feature_ids.has(String(fid)):
				out.append("level %d lists the feature '%s', which isn't described in features" % [i + 1, fid])
	return out


static func _spell(e: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var scaling: Variant = e.get("scaling")
	if scaling is Dictionary:
		var kind := String((scaling as Dictionary).get("kind", ""))
		if kind == "cantrip" and int(e.get("level", 0)) != 0:
			out.append("cantrip scaling only works on a level 0 spell")
		if (kind == "cantrip" or kind == "slot") and not (scaling as Dictionary).has("formula"):
			out.append("%s scaling needs a formula" % kind)
	if bool(e.get("concentration", false)):
		var dur: Dictionary = e.get("duration", {})
		if String(dur.get("kind", "")) == "instantaneous":
			out.append("a concentration spell can't be instantaneous")
	return out


static func _item(e: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	if String(e.get("kind", "")) == "weapon":
		var props: Array = e.get("properties", [])
		if props.has("versatile") and not e.has("versatile"):
			out.append("a versatile weapon needs its two-handed damage (versatile)")
		if (props.has("thrown") or props.has("ammunition")) and not e.has("range"):
			out.append("a thrown or ammunition weapon needs a range")
	if String(e.get("kind", "")) == "armor":
		var ac: Dictionary = e.get("ac", {})
		if String(e.get("armor_category", "")) == "shield":
			if not ac.has("bonus"):
				out.append("a shield needs an AC bonus")
		elif not ac.has("base"):
			out.append("armor needs a base AC")
	return out
