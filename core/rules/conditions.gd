class_name Conditions
extends RefCounted
## The conditions engine (Phase 4.6): turns a creature's conditions into effects for the pipeline, plus the
## reminder text for the table. The 15 conditions and their mechanics are data (the condition entries in
## content packs), so a DM's custom condition works the same way.
##
## A creature's conditions: [{"id": "poisoned"}, {"id": "exhaustion", "level": 3}, {"id": "frightened",
## "source": "the dragon"}]. `defs` looks an id up: a ContentLibrary, or a Dictionary id -> entry (for tests).
##
## Questions it answers:
## - effects_of(): every effect, tagged with its condition ("Poisoned"), "paralyzed" bringing "incapacitated";
## - roll(): advantage / disadvantage / auto-fail for a roll ("attack", "save.dex", "check.str");
## - attacked(): how attacks against the creature roll, and whether a hit is a critical (within 5 ft);
## - speed_zero(), incapacitated(), reminders().

const ALL: Array[String] = ["blinded", "charmed", "deafened", "exhaustion", "frightened", "grappled", "incapacitated", "invisible", "paralyzed", "petrified", "poisoned", "prone", "restrained", "stunned", "unconscious"]


## Every effect of the active conditions, with "source" and layer "conditions". Conditions that include others
## (paralyzed → incapacitated, unconscious → prone) bring them along; immunities (petrified → poisoned) remove them.
static func effects_of(active: Array, defs: Variant, ruleset: Ruleset = null) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var ids := expand(active, defs)
	var immune := {}
	for id: String in ids:
		var def := _def(defs, id)
		for e: Variant in def.get("effects", []):
			var ed: Dictionary = e
			if String(ed.get("target", "")) == "condition" and String(ed.get("op", "")) == "immune":
				immune[String(ed.get("value", ""))] = true
	for id: String in ids:
		if immune.has(id):
			continue
		var def := _def(defs, id)
		if def.is_empty():
			continue
		var cname := String(def.get("name", id.capitalize()))
		var level := _level_of(active, id)
		if def.has("levels") and level > 0:
			var model := "levels"
			if ruleset != null and String(ruleset.value("exhaustion")) == "minus_2024" and def.has("levels_2024"):
				model = "levels_2024"
			for row: Variant in def[model]:
				var rd: Dictionary = row
				if int(rd.get("level", 0)) <= level:
					out.append_array(Effects.tag(rd.get("effects", []), "%s %d" % [cname, int(rd["level"])], "conditions"))
		out.append_array(Effects.tag(def.get("effects", []), cname, "conditions"))
	return out


## The ids in effect, including conditions that others include, without repeats.
static func expand(active: Array, defs: Variant) -> PackedStringArray:
	var out := PackedStringArray()
	var queue: Array[String] = []
	for a: Variant in active:
		queue.append(String((a as Dictionary).get("id", "")) if a is Dictionary else String(a))
	var guard := 0
	while not queue.is_empty() and guard < 64:
		guard += 1
		var id: String = queue.pop_front()
		if id.is_empty() or out.has(id):
			continue
		out.append(id)
		for e: Variant in _def(defs, id).get("effects", []):
			var ed: Dictionary = e
			if String(ed.get("target", "")) == "condition" and String(ed.get("op", "")) == "includes":
				queue.append(String(ed.get("value", "")))
	return out


## How a creature with these effects rolls `stat` ("attack", "save.dex", "check.str"); see Effects.roll_mode.
static func roll(effects: Array, stat: String, flags: Dictionary = {}) -> Dictionary:
	var stats := PackedStringArray([stat])
	if stat.begins_with("check.") or stat.begins_with("save.") or stat.begins_with("attack"):
		stats.append("d20")
	return Effects.roll_mode(effects, stats, flags)


## How attacks against a creature with these effects roll, and whether a hit is a critical:
## {"mode", "advantage", "disadvantage", "auto_crit": [sources]...}. `within_5ft`: the attacker is within 5 feet.
static func attacked(effects: Array, within_5ft: bool, flags: Dictionary = {}) -> Dictionary:
	var f := flags.duplicate()
	f["within_5ft"] = within_5ft
	return Effects.roll_mode(effects, PackedStringArray(["attacked"]), f)


static func incapacitated(effects: Array) -> bool:
	return not Effects.roll_mode(effects, PackedStringArray(["actions"]), {})["denied"].is_empty()


static func speed_zero(effects: Array) -> bool:
	for e: Dictionary in Effects.for_stats(effects, PackedStringArray(["speed"]), {}, ["set"]):
		if int(e.get("value", 1)) == 0:
			return true
	return false


static func dies(effects: Array) -> bool:
	return not Effects.for_stats(effects, PackedStringArray(["dies"]), {}, ["grant"]).is_empty()


## Plain-text reminders for the table: every rule of every active condition, with the exhaustion level's text.
static func reminders(active: Array, defs: Variant, ruleset: Ruleset = null) -> PackedStringArray:
	var out := PackedStringArray()
	for id: String in expand(active, defs):
		var def := _def(defs, id)
		if def.is_empty():
			continue
		var cname := String(def.get("name", id))
		var level := _level_of(active, id)
		if def.has("levels") and level > 0:
			var model := "levels"
			if ruleset != null and String(ruleset.value("exhaustion")) == "minus_2024" and def.has("levels_2024"):
				model = "levels_2024"
			var bits: Array[String] = []
			for row: Variant in def[model]:
				if int((row as Dictionary).get("level", 0)) <= level:
					bits.append(String((row as Dictionary).get("text", "")))
			out.append("%s %d: %s." % [cname, level, "; ".join(bits)])
			continue
		out.append("%s: %s" % [cname, " ".join(PackedStringArray(def.get("rules", [def.get("summary", "")])))])
	return out


static func _level_of(active: Array, id: String) -> int:
	for a: Variant in active:
		if a is Dictionary and String((a as Dictionary).get("id", "")) == id:
			return int((a as Dictionary).get("level", 1))
	return 1


static func _def(defs: Variant, id: String) -> Dictionary:
	if defs is ContentLibrary:
		return (defs as ContentLibrary).get_entry("condition", id)
	if defs is Dictionary:
		return (defs as Dictionary).get(id, {})
	return {}
