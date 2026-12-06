class_name CharacterBuilder
extends RefCounted
## The guided builder's rules (Phase 5.1), separate from its screen: a draft Dictionary that each step fills,
## checks for each step, and the finished record. Steps come from data/builder_steps.json.
##
## A draft: {"mode": "quick" | "guided", "name", "species", "subspecies", "species_choices": {"abilities",
##   "skills", "languages"}, "class", "subclass", "background", "ability_method": "standard_array" | "point_buy" |
##   "roll" | "manual", "abilities": {str..cha}, "rolled": [six totals rolled on the host], "skills": [ids],
##   "equipment_mode": "kit" | "gold", "equipment": [chosen option index per line], "picks": {"<line>.<option>.<slot>":
##   item id for "any martial weapon"}, "gold": int, "details": {...}, "appearance": {...}, "level": int,
##   "hints": {field: "to fill in" note}, "keep_sheet": the sheet it was opened from, "keep_meta": its meta}
##
## Finishing a character opened from a record (from_record) never loses what the builder has no step for:
## spells, class choices (fighting style), expertise, tools and languages, feats, XP and its log, hit points,
## conditions, resources, DM overrides, "unconfirmed" marks and DM notes all carry over (to_record merges).
##
##   var d := CharacterBuilder.new_draft("guided")
##   d["species"] = "gnome"; d["class"] = "rogue"
##   CharacterBuilder.quick_fill(d)                  # sensible defaults for anything left
##   var rec := CharacterBuilder.to_record(d)       # {"sheet", "meta"}, ready for character.create

const METHOD_LABELS := {"standard_array": "Standard array", "point_buy": "Point buy", "roll": "Roll (4d6, drop lowest)", "manual": "Enter scores"}


static func steps(mode: String = "guided") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for sv: Variant in CharacterData.data("builder_steps").get("steps", []):
		var st: Dictionary = sv
		if mode == "quick" and not bool(st.get("quick", false)):
			continue
		out.append(st)
	return out


static func new_draft(mode: String = "guided") -> Dictionary:
	return {"mode": mode, "name": "", "species": "", "subspecies": "", "species_choices": {}, "class": "", "subclass": "",
		"background": "", "ability_method": "standard_array", "abilities": {}, "rolled": [], "skills": [],
		"equipment_mode": "kit", "equipment": [], "picks": {}, "gold": 0, "details": {}, "appearance": {}, "level": 1, "hints": {}}


## A draft that continues a record ("finish Brisky": the known parts filled in, the rest to choose).
static func from_record(record: Dictionary) -> Dictionary:
	var sheet: Dictionary = record.get("sheet", {})
	var meta: Dictionary = record.get("meta", {})
	var d := new_draft("guided")
	d["name"] = String(sheet.get("name", ""))
	d["species"] = String(sheet.get("species", ""))
	d["subspecies"] = String(sheet.get("subspecies", ""))
	d["species_choices"] = (sheet.get("species_choices", {}) as Dictionary).duplicate(true)
	d["background"] = String(sheet.get("background", ""))
	var classes: Array = sheet.get("classes", [])
	if not classes.is_empty():
		d["class"] = String((classes[0] as Dictionary).get("id", ""))
		d["subclass"] = String((classes[0] as Dictionary).get("subclass", ""))
		d["level"] = int((classes[0] as Dictionary).get("level", 1))
	var scores: Dictionary = sheet.get("abilities", {})
	var all_ten := true
	for ab: String in CharacterData.ABILITIES:
		all_ten = all_ten and int(scores.get(ab, 10)) == 10
	if not all_ten:
		d["abilities"] = scores.duplicate()
		d["ability_method"] = "manual"
	d["skills"] = ((sheet.get("proficiencies", {}) as Dictionary).get("skills", []) as Array).duplicate()
	d["details"] = (sheet.get("details", {}) as Dictionary).duplicate()
	d["appearance"] = (meta.get("appearance", {}) as Dictionary).duplicate()
	d["hints"] = (meta.get("hints", {}) as Dictionary).duplicate()
	if not (sheet.get("inventory", []) as Array).is_empty():
		d["equipment_mode"] = "keep"
		d["keep_inventory"] = (sheet["inventory"] as Array).duplicate(true)
		d["keep_currency"] = (sheet.get("currency", {}) as Dictionary).duplicate()
	d["keep_sheet"] = sheet.duplicate(true)
	d["keep_meta"] = meta.duplicate(true)
	return d


## Base scores from the scores a paper sheet shows (final, with the race's bonuses and any increases in): what
## the builder and sheet/abilities store. `sheet` gives the race, subrace, race choices and increases.
static func base_scores_from_final(sheet: Dictionary, finals: Dictionary) -> Dictionary:
	var race := RulesAdapter.entry("race", String(sheet.get("species", "")))
	var sub := RulesAdapter.entry("subrace", String(sheet.get("subspecies", "")))
	var picks: Array = (sheet.get("species_choices", {}) as Dictionary).get("abilities", []) if (sheet.get("species_choices", {}) as Dictionary).get("abilities") is Array else []
	var amount := int((race.get("ability_choices", {}) as Dictionary).get("amount", 1)) if race.get("ability_choices") is Dictionary else 1
	var out := {}
	for ab: String in CharacterData.ABILITIES:
		var v := int(finals.get(ab, 10))
		v -= int((race.get("ability_bonuses", {}) as Dictionary).get(ab, 0))
		v -= int((sub.get("ability_bonuses", {}) as Dictionary).get(ab, 0))
		if picks.has(ab):
			v -= amount
		v -= int((sheet.get("ability_increases", {}) as Dictionary).get(ab, 0))
		out[ab] = clampi(v, 1, 30)
	return out


# ------------------------------------------------------------------------------------------------ options

static func species_options() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Dictionary in RulesAdapter.entries("race"):
		var subs: Array[Dictionary] = []
		for sv: Variant in e.get("subraces", []):
			var se := RulesAdapter.entry("subrace", String(sv))
			if not se.is_empty():
				subs.append({"id": String(sv), "name": String(se.get("name", sv)), "summary": String(se.get("summary", ""))})
		out.append({"id": String(e["id"]), "name": String(e.get("name", e["id"])), "summary": String(e.get("summary", "")), "size": String(e.get("size", "medium")),
			"speed": int((e.get("speed", {}) as Dictionary).get("walk", 30)), "subraces": subs, "bonuses": e.get("ability_bonuses", {})})
	return out


static func class_options() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Dictionary in RulesAdapter.entries("class"):
		out.append({"id": String(e["id"]), "name": String(e.get("name", e["id"])), "summary": String(e.get("summary", "")),
			"hit_die": int(e.get("hit_die", 8)), "primary": e.get("primary_abilities", []), "saves": e.get("saving_throws", []),
			"caster": e.get("spellcasting") is Dictionary})
	return out


static func background_options() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Dictionary in RulesAdapter.entries("background"):
		out.append({"id": String(e["id"]), "name": String(e.get("name", e["id"])), "summary": String(e.get("summary", "")), "skills": e.get("skill_proficiencies", [])})
	return out


## The subclass the class asks for at level 1 (cleric, sorcerer, warlock), or {}.
static func first_level_subclass(class_id: String) -> Dictionary:
	var def := RulesAdapter.entry("class", class_id)
	var sc: Variant = def.get("subclass")
	if not (sc is Dictionary) or int((sc as Dictionary).get("level", 99)) > 1:
		return {}
	var opts: Array[Dictionary] = []
	for sv: Variant in (sc as Dictionary).get("options", []):
		var se := RulesAdapter.entry("subclass", String(sv))
		opts.append({"id": String(sv), "name": String(se.get("name", sv)), "summary": String(se.get("summary", ""))})
	return {"label": String((sc as Dictionary).get("label", "Subclass")), "options": opts}


# ------------------------------------------------------------------------------------------------ abilities

static func standard_array() -> Array:
	return CharacterData.progression().get("standard_array", [15, 14, 13, 12, 10, 8])


## The standard array placed by the class's priorities: primary abilities first, then Con, Dex, Wis...
static func suggested_scores(class_id: String, pool: Array = []) -> Dictionary:
	var values: Array = (pool if not pool.is_empty() else standard_array()).duplicate()
	values.sort()
	values.reverse()
	var order: Array[String] = []
	var def := RulesAdapter.entry("class", class_id)
	for p: Variant in def.get("primary_abilities", []):
		order.append(String(p))
	for ab: String in ["con", "dex", "wis", "cha", "int", "str"]:
		if not order.has(ab):
			order.append(ab)
	var out := {}
	for i in range(order.size()):
		out[order[i]] = int(values[i]) if i < values.size() else 10
	return out


static func point_buy_cost(scores: Dictionary) -> int:
	var costs: Dictionary = (CharacterData.progression().get("point_buy", {}) as Dictionary).get("costs", {})
	var t := 0
	for ab: String in CharacterData.ABILITIES:
		t += int(costs.get(str(int(scores.get(ab, 8))), 99))
	return t


static func point_buy_budget() -> int:
	return int((CharacterData.progression().get("point_buy", {}) as Dictionary).get("budget", 27))


## Problems with the scores for the chosen method (empty when fine).
static func ability_problems(draft: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var scores: Dictionary = draft.get("abilities", {})
	if scores.size() < 6:
		out.append("Give all six abilities a score.")
		return out
	match String(draft.get("ability_method", "")):
		"standard_array":
			var got: Array = []
			for ab: String in CharacterData.ABILITIES:
				got.append(int(scores.get(ab, 0)))
			got.sort()
			var want := standard_array().duplicate()
			want.sort()
			if not CharacterData.same(got, want):
				out.append("Use each number of the standard array (15, 14, 13, 12, 10, 8) once.")
		"point_buy":
			var pb: Dictionary = CharacterData.progression().get("point_buy", {})
			for ab: String in CharacterData.ABILITIES:
				var v := int(scores.get(ab, 0))
				if v < int(pb.get("min", 8)) or v > int(pb.get("max", 15)):
					out.append("Point buy scores go from %d to %d." % [int(pb.get("min", 8)), int(pb.get("max", 15))])
					return out
			var cost := point_buy_cost(scores)
			if cost > point_buy_budget():
				out.append("That costs %d points; you have %d." % [cost, point_buy_budget()])
		"roll":
			var pool: Array = draft.get("rolled", [])
			if pool.size() < 6:
				out.append("Roll your scores first (the DM's PC rolls them, so everyone can trust them).")
				return out
			var got2: Array = []
			for ab: String in CharacterData.ABILITIES:
				got2.append(int(scores.get(ab, 0)))
			got2.sort()
			var want2 := pool.duplicate()
			want2.sort()
			if not CharacterData.same(got2, want2):
				out.append("Use each rolled number once.")
		_:
			var m: Dictionary = CharacterData.progression().get("manual", {})
			for ab: String in CharacterData.ABILITIES:
				var v := int(scores.get(ab, 0))
				if v < int(m.get("min", 3)) or v > int(m.get("max", 20)):
					out.append("Scores go from %d to %d." % [int(m.get("min", 3)), int(m.get("max", 20))])
					return out
	return out


## Stores a host roll (RollHook.ability_scores result) as the draft's pool and places it by class priority.
static func apply_rolled(draft: Dictionary, roll_result: Dictionary) -> void:
	var pool: Array = []
	for sv: Variant in roll_result.get("sets", []):
		pool.append(int((sv as Dictionary).get("total", 0)))
	draft["rolled"] = pool
	draft["ability_method"] = "roll"
	draft["abilities"] = suggested_scores(String(draft.get("class", "")), pool)


# ------------------------------------------------------------------------------------------------ skills

## {"choose": n, "from": [ids], "fixed": [ids from background and race]}. "any" means any skill.
static func skill_choices(draft: Dictionary) -> Dictionary:
	var def := RulesAdapter.entry("class", String(draft.get("class", "")))
	var sc: Dictionary = def.get("skill_choices", {}) if def.get("skill_choices") is Dictionary else {}
	var fixed: Array = []
	var bg := RulesAdapter.entry("background", String(draft.get("background", "")))
	for s: Variant in bg.get("skill_proficiencies", []):
		fixed.append(String(s))
	var from: Array = (sc.get("from", []) as Array).duplicate()
	if from.has("any"):
		from = CharacterRules.SKILL_ABILITY.keys()
	return {"choose": int(sc.get("choose", 0)), "from": from, "fixed": fixed}


static func skill_problems(draft: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var sc := skill_choices(draft)
	var chosen: Array = draft.get("skills", [])
	var picked := 0
	for s: Variant in chosen:
		if (sc["from"] as Array).has(s) and not (sc["fixed"] as Array).has(s):
			picked += 1
	if picked < int(sc["choose"]):
		out.append("Choose %d more skill%s from your class list." % [int(sc["choose"]) - picked, "" if int(sc["choose"]) - picked == 1 else "s"])
	return out


# ------------------------------------------------------------------------------------------------ equipment

## The class's starting equipment as lines to choose from: [{"options": [{"label", "items": [{"item", "qty",
## "any"?, "slot"}]}]}]. "any" entries ("any martial weapon") use the draft's pick or the first candidate.
static func equipment_lines(draft: Dictionary) -> Array[Dictionary]:
	var def := RulesAdapter.entry("class", String(draft.get("class", "")))
	var picks: Dictionary = draft.get("picks", {})
	var out: Array[Dictionary] = []
	var li := 0
	for lv: Variant in def.get("starting_equipment", []):
		var line: Dictionary = lv
		var opts: Array[Dictionary] = []
		var oi := 0
		for ov: Variant in line.get("options", []):
			var items: Array[Dictionary] = []
			var labels: Array[String] = []
			var si := 0
			for iv: Variant in ov:
				var it: Dictionary = iv
				var qty := int(it.get("qty", 1))
				if it.has("any"):
					var key := "%d.%d.%d" % [li, oi, si]
					var cands := any_candidates(String(it["any"]))
					var chosen := String(picks.get(key, cands[0] if not cands.is_empty() else ""))
					items.append({"item": chosen, "qty": qty, "any": String(it["any"]), "slot": key})
					labels.append("%s (%s)" % [RulesAdapter.name_of("item", chosen), String(it["any"]).replace("_", " ")])
				else:
					items.append({"item": String(it.get("item", "")), "qty": qty, "slot": ""})
					labels.append(("%d × " % qty if qty > 1 else "") + RulesAdapter.name_of("item", String(it.get("item", ""))))
				si += 1
			opts.append({"label": ", ".join(labels), "items": items})
			oi += 1
		out.append({"options": opts})
		li += 1
	return out


## Items that fit "any martial weapon", "any holy symbol"...
static func any_candidates(group: String) -> Array:
	var out: Array = []
	for e: Dictionary in RulesAdapter.entries("item"):
		var ok := false
		if group.ends_with("_weapon"):
			if String(e.get("kind", "")) == "weapon":
				var parts := group.trim_suffix("_weapon").split("_")
				ok = String(e.get("category", "")) == parts[0]
				if ok and parts.size() > 1:
					ok = String(e.get("range_type", "")) == parts[1]
		else:
			ok = String(e.get("category", "")) == group or String(e.get("tool_category", "")) == group
		if ok:
			out.append(String(e["id"]))
	return out


static func _background_items(draft: Dictionary) -> Array[Dictionary]:
	var bg := RulesAdapter.entry("background", String(draft.get("background", "")))
	var out: Array[Dictionary] = []
	for iv: Variant in bg.get("equipment", []):
		var it: Dictionary = iv
		var id := String(it.get("item", ""))
		if it.has("any"):
			var c := any_candidates(String(it["any"]))
			id = String(c[0]) if not c.is_empty() else ""
		if not id.is_empty():
			out.append({"item": id, "qty": int(it.get("qty", 1))})
	return out


## The inventory and coins the equipment step gives. Packs are unpacked into a container.
static func starting_inventory(draft: Dictionary) -> Dictionary:
	var inv: Array = []
	var coins := {"cp": 0, "sp": 0, "ep": 0, "gp": 0, "pp": 0}
	if String(draft.get("equipment_mode", "kit")) == "keep":
		return {"inventory": (draft.get("keep_inventory", []) as Array).duplicate(true), "currency": (draft.get("keep_currency", coins) as Dictionary).duplicate()}
	var counter: Array[int] = [0]  # lambdas capture locals by value, so the count lives in an array
	var add := func(item_id: String, qty: int, extra: Dictionary) -> String:
		counter[0] += 1
		var inst := {"uid": "itm_start_%02d" % counter[0], "item": item_id, "qty": qty}
		inst.merge(extra)
		inv.append(inst)
		return String(inst["uid"])
	if String(draft.get("equipment_mode", "kit")) == "gold":
		coins["gp"] = maxi(0, int(draft.get("gold", 0)))
	else:
		var chosen: Array = draft.get("equipment", [])
		var lines := equipment_lines(draft)
		for i in range(lines.size()):
			var opts: Array = (lines[i] as Dictionary)["options"]
			var pick := int(chosen[i]) if i < chosen.size() else 0
			pick = clampi(pick, 0, opts.size() - 1)
			for itv: Variant in (opts[pick] as Dictionary)["items"]:
				var it: Dictionary = itv
				if String(it["item"]).is_empty():
					continue
				var entry := RulesAdapter.entry("item", String(it["item"]))
				if String(entry.get("kind", "")) == "pack":
					var holder := ""
					for cv: Variant in entry.get("contents", []):
						var c: Dictionary = cv
						var cid := String(c.get("item", ""))
						if holder.is_empty() and RulesAdapter.entry("item", cid).get("category", "") == "container":
							holder = add.call(cid, int(c.get("qty", 1)), {})
						else:
							add.call(cid, int(c.get("qty", 1)), {"container": holder} if not holder.is_empty() else {})
				else:
					var kind := String(entry.get("kind", ""))
					var equip := kind == "armor" or kind == "weapon"
					add.call(String(it["item"]), int(it["qty"]), {"equipped": true} if equip else {})
	for b: Dictionary in _background_items(draft):
		add.call(String(b["item"]), int(b["qty"]), {})
	var bg := RulesAdapter.entry("background", String(draft.get("background", "")))
	coins["gp"] = int(coins["gp"]) + int(bg.get("starting_gold", 0))
	_tidy_equipped(inv)
	return {"inventory": inv, "currency": coins}


## Only one suit of armor, one shield and two weapons start equipped.
static func _tidy_equipped(inv: Array) -> void:
	var armor := false
	var shield := false
	var weapons := 0
	for iv: Variant in inv:
		var inst: Dictionary = iv
		if not bool(inst.get("equipped", false)):
			continue
		var e := RulesAdapter.entry("item", String(inst["item"]))
		var keep := true
		if String(e.get("kind", "")) == "armor":
			if String(e.get("armor_category", "")) == "shield":
				keep = not shield
				shield = true
			else:
				keep = not armor
				armor = true
		elif String(e.get("kind", "")) == "weapon":
			keep = weapons < (1 if shield else 2)
			weapons += 1
		if not keep:
			inst.erase("equipped")


# ------------------------------------------------------------------------------------------------ checks and the record

## What a step still needs (plain English; empty when it's done).
static func step_problems(draft: Dictionary, step_id: String) -> PackedStringArray:
	var out := PackedStringArray()
	match step_id:
		"species":
			if String(draft.get("species", "")).is_empty():
				out.append("Choose a race.")
			else:
				var race := RulesAdapter.entry("race", String(draft["species"]))
				var ac: Dictionary = race.get("ability_choices", {}) if race.get("ability_choices") is Dictionary else {}
				if not ac.is_empty() and ((draft.get("species_choices", {}) as Dictionary).get("abilities", []) as Array).size() != int(ac.get("choose", 0)):
					out.append("Choose %d abilities to raise by %d." % [int(ac.get("choose", 0)), int(ac.get("amount", 1))])
		"class":
			if String(draft.get("class", "")).is_empty():
				out.append("Choose a class.")
			elif not first_level_subclass(String(draft["class"])).is_empty() and String(draft.get("subclass", "")).is_empty():
				out.append("Choose your %s." % String(first_level_subclass(String(draft["class"]))["label"]).to_lower())
		"background":
			if String(draft.get("background", "")).is_empty():
				out.append("Choose a background.")
		"abilities":
			out.append_array(ability_problems(draft))
		"skills":
			if not String(draft.get("class", "")).is_empty():
				out.append_array(skill_problems(draft))
		"details":
			if String(draft.get("name", "")).strip_edges().is_empty():
				out.append("Give your character a name.")
	return out


## Every step's problems: {step_id: PackedStringArray}, only the steps with any.
static func all_problems(draft: Dictionary) -> Dictionary:
	var out := {}
	for st: Dictionary in steps("guided"):
		var p := step_problems(draft, String(st["id"]))
		if not p.is_empty():
			out[String(st["id"])] = p
	return out


## Quick mode: fills everything still empty with sensible defaults (keeps what's chosen).
static func quick_fill(draft: Dictionary) -> void:
	if String(draft.get("background", "")).is_empty():
		var bgs := background_options()
		if not bgs.is_empty():
			draft["background"] = String(bgs[0]["id"])
	var cls := String(draft.get("class", ""))
	if not cls.is_empty() and String(draft.get("subclass", "")).is_empty():
		var sub := first_level_subclass(cls)
		if not sub.is_empty() and not (sub["options"] as Array).is_empty():
			draft["subclass"] = String(((sub["options"] as Array)[0] as Dictionary)["id"])
	var race := RulesAdapter.entry("race", String(draft.get("species", "")))
	var ac: Dictionary = race.get("ability_choices", {}) if race.get("ability_choices") is Dictionary else {}
	var sc: Dictionary = draft.get_or_add("species_choices", {})
	if not ac.is_empty() and (sc.get("abilities", []) as Array).size() != int(ac.get("choose", 0)):
		var picks: Array = []
		var prio := suggested_scores(cls)
		var order: Array = prio.keys()
		order.sort_custom(func(a: Variant, b: Variant) -> bool: return int(prio[a]) > int(prio[b]))
		for ab: Variant in order:
			if picks.size() < int(ac.get("choose", 0)) and not (ac.get("exclude", []) as Array).has(ab):
				picks.append(String(ab))
		sc["abilities"] = picks
	if not ability_problems(draft).is_empty() and not cls.is_empty():
		draft["ability_method"] = "standard_array"
		draft["abilities"] = suggested_scores(cls)
	if not cls.is_empty() and not skill_problems(draft).is_empty():
		var choices := skill_choices(draft)
		var have: Array = (draft.get("skills", []) as Array).duplicate()
		for s: Variant in choices["from"]:
			if skill_problems({"class": cls, "background": draft.get("background", ""), "skills": have}).is_empty():
				break
			if not have.has(s) and not (choices["fixed"] as Array).has(s):
				have.append(s)
		draft["skills"] = have


## The finished character: {"sheet", "meta"} for character.create (or character.reset).
static func to_record(draft: Dictionary) -> Dictionary:
	var sheet := {"schema_version": 1, "name": String(draft.get("name", "")).strip_edges().left(60), "ruleset": "2014"}
	for k: String in ["species", "subspecies", "background"]:
		if not String(draft.get(k, "")).is_empty():
			sheet[k] = String(draft[k])
	var sc: Dictionary = draft.get("species_choices", {})
	if not sc.is_empty():
		sheet["species_choices"] = sc.duplicate(true)
	var scores: Dictionary = {}
	for ab: String in CharacterData.ABILITIES:
		scores[ab] = int((draft.get("abilities", {}) as Dictionary).get(ab, 10))
	sheet["abilities"] = scores
	var classes: Array = []
	if not String(draft.get("class", "")).is_empty():
		var row := {"id": String(draft["class"]), "level": clampi(int(draft.get("level", 1)), 1, 20)}
		if not String(draft.get("subclass", "")).is_empty():
			row["subclass"] = String(draft["subclass"])
		classes.append(row)
	sheet["classes"] = classes
	var skills: Array = []
	var fixed: Array = skill_choices(draft)["fixed"]
	for s: Variant in draft.get("skills", []):
		if not fixed.has(s) and not skills.has(s):
			skills.append(String(s))
	sheet["proficiencies"] = {"skills": skills} if not skills.is_empty() else {}
	var start := starting_inventory(draft)
	sheet["inventory"] = start["inventory"]
	sheet["currency"] = start["currency"]
	var details: Dictionary = {}
	for k: Variant in draft.get("details", {}):
		var v := String((draft["details"] as Dictionary)[k]).strip_edges()
		if not v.is_empty():
			details[String(k)] = v
	sheet["details"] = details
	var meta := {"source": "builder", "status": "draft"}
	if not (draft.get("appearance", {}) as Dictionary).is_empty():
		meta["appearance"] = (draft["appearance"] as Dictionary).duplicate()
	var hints: Dictionary = (draft.get("hints", {}) as Dictionary).duplicate()
	for k: Variant in hints.keys():
		var field := String(k)
		var filled := false
		match field:
			"name":
				filled = draft.get("name_confirmed", false) == true
			"species":
				filled = not String(draft.get("species", "")).is_empty()
			"class":
				filled = not String(draft.get("class", "")).is_empty()
			"level":
				filled = draft.get("level_confirmed", false) == true
		if filled:
			hints.erase(k)
	meta["hints"] = hints
	if String(draft.get("ability_method", "")) == "roll":
		meta["ability_roll"] = (draft.get("rolled", []) as Array).duplicate()
	return _merge_kept(draft, sheet, meta)


## A character opened from a record keeps everything the builder doesn't manage. If the class changed, the old
## class's choices, spells and resources go (they belonged to that class).
static func _merge_kept(draft: Dictionary, sheet: Dictionary, meta: Dictionary) -> Dictionary:
	var kept: Variant = draft.get("keep_sheet")
	if not (kept is Dictionary) or (kept as Dictionary).is_empty():
		return {"sheet": sheet, "meta": meta}
	var out: Dictionary = (kept as Dictionary).duplicate(true)
	var old_classes: Array = out.get("classes", []) if out.get("classes") is Array else []
	var old_class := String((old_classes[0] as Dictionary).get("id", "")) if not old_classes.is_empty() and old_classes[0] is Dictionary else ""
	var new_classes: Array = sheet.get("classes", [])
	if not new_classes.is_empty() and not old_classes.is_empty() and String((new_classes[0] as Dictionary).get("id", "")) == old_class:
		# same class: keep the old row's extras (HP rolls) under the builder's level and subclass
		var row: Dictionary = (old_classes[0] as Dictionary).duplicate(true)
		row.merge(new_classes[0] as Dictionary, true)
		new_classes = [row] + old_classes.slice(1)
	elif old_class != String(draft.get("class", old_class)):
		for k: String in ["choices", "spellcasting", "resources"]:
			out.erase(k)
	for k: Variant in sheet:
		if String(k) == "proficiencies":
			var prof: Dictionary = (out.get("proficiencies", {}) as Dictionary).duplicate(true) if out.get("proficiencies") is Dictionary else {}
			prof["skills"] = ((sheet["proficiencies"] as Dictionary).get("skills", []) as Array).duplicate()
			if (prof["skills"] as Array).is_empty():
				prof.erase("skills")
			out["proficiencies"] = prof
		elif String(k) == "classes":
			out["classes"] = new_classes
		else:
			out[k] = sheet[k]
	var m: Dictionary = (draft.get("keep_meta", {}) as Dictionary).duplicate(true) if draft.get("keep_meta") is Dictionary else {}
	for k: String in ["owner", "audit", "pending", "locks", "status", "source", "version"]:
		m.erase(k)  # the table's, never the builder's
	m.merge(meta, true)
	return {"sheet": out, "meta": m}
