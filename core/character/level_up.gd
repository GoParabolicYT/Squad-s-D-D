class_name LevelUp
extends RefCounted
## The level-up wizard's rules (Phase 5.8): what's new at the next level of a class, and the ops that apply
## the player's choices (hit points by the DM's rule, subclass, Ability Score Improvement or feat, feature
## options, multiclass prerequisites).
##
##   var p := LevelUp.plan(record, "rogue")          # what the wizard shows
##   var r := LevelUp.apply(record, {"class": "rogue", "hp_mode": "average", "asi": {"dex": 2}})


## What levelling `class_id` gives. {"allowed", "why", "class", "class_name", "class_level", "total_level",
## "hp": {"die", "average", "con", "first"}, "features": [{"id", "name", "summary"}], "asi": bool,
## "subclass": {"label", "options": [{"id", "name", "summary"}]} or {}, "options": [{"feature", "name", "choose",
## "options": [{"id", "name", "summary"}]}], "slots_before", "slots_after", "hp_rule", "multiclass": bool}.
static func plan(record: Dictionary, class_id: String) -> Dictionary:
	var sheet: Dictionary = record.get("sheet", {})
	var def := RulesAdapter.entry("class", class_id)
	var out := {"allowed": false, "why": "", "class": class_id}
	if def.is_empty():
		out["why"] = "There's no class '%s' in the loaded content." % class_id
		return out
	var total := CharacterData.total_level(sheet)
	if total >= 20:
		out["why"] = "%s is already level 20, the highest level." % CharacterOps.name_of(record)
		return out
	var current := CharacterData.class_level(sheet, class_id)
	var multiclass := current == 0 and total > 0
	if multiclass and bool(RulesAdapter.rule("multiclass_prerequisites", true)):
		var why := _prerequisites(record, class_id)
		if not why.is_empty():
			out["why"] = why
			return out
	var lvl := current + 1
	var derived := RulesAdapter.derive(sheet)
	var con := int(((derived.get("abilities", {}) as Dictionary).get("con", {}) as Dictionary).get("mod", 0))
	var die := int(def.get("hit_die", 8))
	out["allowed"] = true
	out["multiclass"] = multiclass
	out["class_name"] = String(def.get("name", class_id))
	out["class_level"] = lvl
	out["total_level"] = total + 1
	out["hp"] = {"die": die, "average": RulesMath.hit_die_average(die), "con": con, "first": total == 0}
	out["hp_rule"] = String(RulesAdapter.rule("level_up_hp", "player_choice"))
	var feats: Array[Dictionary] = []
	var options: Array[Dictionary] = []
	var asi := false
	var sub_id := ""
	for cv: Variant in sheet.get("classes", []):
		if String((cv as Dictionary).get("id", "")) == class_id:
			sub_id = String((cv as Dictionary).get("subclass", ""))
	var sources: Array = [def]
	if not sub_id.is_empty():
		sources.append(RulesAdapter.entry("subclass", sub_id))
	for src: Variant in sources:
		for fv: Variant in (src as Dictionary).get("features", []):
			var f: Dictionary = fv
			if int(f.get("level", 0)) != lvl:
				continue
			if String(f.get("id", "")) == "ability_score_improvement":
				asi = true
			feats.append({"id": String(f.get("id", "")), "name": String(f.get("name", "")), "summary": String(f.get("summary", ""))})
			if f.has("options"):
				var opts: Array[Dictionary] = []
				for ov: Variant in f["options"]:
					var o: Dictionary = ov
					opts.append({"id": String(o.get("id", "")), "name": String(o.get("name", "")), "summary": String(o.get("summary", ""))})
				options.append({"feature": String(f["id"]), "name": String(f.get("name", "")), "choose": int(f.get("choose", 1)), "options": opts})
	out["features"] = feats
	out["asi"] = asi
	out["options"] = options
	var sc: Dictionary = def.get("subclass", {}) if def.get("subclass") is Dictionary else {}
	out["subclass"] = {}
	if sub_id.is_empty() and not sc.is_empty() and int(sc.get("level", 99)) == lvl:
		var subs: Array[Dictionary] = []
		for sv: Variant in sc.get("options", []):
			var se := RulesAdapter.entry("subclass", String(sv))
			subs.append({"id": String(sv), "name": String(se.get("name", String(sv).capitalize())), "summary": String(se.get("summary", ""))})
		out["subclass"] = {"label": String(sc.get("label", "Subclass")), "options": subs}
	out["slots_before"] = derived.get("spell_slots", [])
	var after := _levelled_sheet(sheet, class_id)
	out["slots_after"] = RulesAdapter.derive(after).get("spell_slots", [])
	return out


static func _prerequisites(record: Dictionary, class_id: String) -> String:
	var sheet: Dictionary = record.get("sheet", {})
	var derived := RulesAdapter.derive(sheet)
	var abilities: Dictionary = derived.get("abilities", {})
	var need: Array[String] = []
	var ids: Array[String] = [class_id]
	for cv: Variant in sheet.get("classes", []):
		ids.append(String((cv as Dictionary).get("id", "")))
	var score_of := func(ab: String) -> int:
		var ab_row: Dictionary = abilities.get(ab, {})
		var sb: Variant = ab_row.get("score")
		return (sb as Breakdown).total() if sb is Breakdown else 10
	for id: String in ids:
		var mc: Dictionary = RulesAdapter.entry("class", id).get("multiclass", {})
		var pre: Dictionary = mc.get("prerequisites", {})
		for ab: Variant in pre:
			if int(score_of.call(String(ab))) < int(pre[ab]):
				need.append("%s %d (%s)" % [CharacterData.ABILITY_LABELS.get(String(ab), ab), int(pre[ab]), RulesAdapter.name_of("class", id)])
		var any: Dictionary = mc.get("prerequisites_any", {})
		if not any.is_empty():
			var met := false
			var words: Array[String] = []
			for ab: Variant in any:
				met = met or int(score_of.call(String(ab))) >= int(any[ab])
				words.append("%s %d" % [CharacterData.ABILITY_LABELS.get(String(ab), ab), int(any[ab])])
			if not met:
				need.append("%s (%s)" % [" or ".join(words), RulesAdapter.name_of("class", id)])
	if need.is_empty():
		return ""
	return "Multiclassing into %s needs %s. The DM can turn this rule off." % [RulesAdapter.name_of("class", class_id), ", ".join(need)]


static func _levelled_sheet(sheet: Dictionary, class_id: String) -> Dictionary:
	var s := sheet.duplicate(true)
	var classes: Array = s.get("classes", [])
	var found := false
	for cv: Variant in classes:
		var cd: Dictionary = cv
		if String(cd.get("id", "")) == class_id:
			cd["level"] = int(cd.get("level", 0)) + 1
			found = true
	if not found:
		classes.append({"id": class_id, "level": 1})
	s["classes"] = classes
	return s


## Applies a level. `choices`: {"class", "hp_mode": "average" | "roll", "hp_roll": int, "subclass": id,
## "asi": {"str": 2} or {"str": 1, "dex": 1}, "feat": id, "options": {feature_id: [option ids]}}.
static func apply(record: Dictionary, choices: Dictionary) -> Result:
	var class_id := String(choices.get("class", ""))
	var p := plan(record, class_id)
	if not bool(p.get("allowed", false)):
		return Result.fail(&"not_allowed", String(p.get("why", "That level can't be taken.")))
	var sheet: Dictionary = record.get("sheet", {})
	var next := _levelled_sheet(sheet, class_id)
	var hp: Dictionary = p["hp"]
	var mode := String(choices.get("hp_mode", "average"))
	var rule := String(p.get("hp_rule", "player_choice"))
	if rule == "average":
		mode = "average"
	elif rule == "roll" and mode != "roll":
		return Result.fail(&"must_roll", "The DM has hit points rolled on level up: roll your hit die.")
	var classes: Array = next["classes"]
	var row: Dictionary = {}
	for cv: Variant in classes:
		if String((cv as Dictionary).get("id", "")) == class_id:
			row = cv
	var first_overall := bool(hp.get("first", false))
	if not first_overall:
		var rolls: Array = (row.get("hp_rolls", []) as Array).duplicate()
		var levels_with_rolls := int(row.get("level", 1)) - (1 if classes.find(row) == 0 else 0)
		if mode == "roll":
			var roll := int(choices.get("hp_roll", 0))
			if roll < 1 or roll > int(hp["die"]):
				return Result.fail(&"bad_roll", "A d%d roll is between 1 and %d." % [int(hp["die"]), int(hp["die"])])
			while rolls.size() < levels_with_rolls - 1:
				rolls.append(int(hp["average"]))  # earlier levels took the average
			rolls.append(roll)
			row["hp_rolls"] = rolls
		elif not rolls.is_empty():
			while rolls.size() < levels_with_rolls:
				rolls.append(int(hp["average"]))
			row["hp_rolls"] = rolls
	var bits: Array[String] = []
	var sub := String(choices.get("subclass", ""))
	if not (p["subclass"] as Dictionary).is_empty():
		var ok := false
		for o: Variant in ((p["subclass"] as Dictionary).get("options", []) as Array):
			ok = ok or String((o as Dictionary)["id"]) == sub
		if not ok:
			return Result.fail(&"need_subclass", "Choose your %s." % String((p["subclass"] as Dictionary).get("label", "subclass")).to_lower())
		row["subclass"] = sub
		bits.append(RulesAdapter.name_of("subclass", sub))
	if bool(p.get("asi", false)):
		var asi: Dictionary = choices.get("asi", {})
		var feat := String(choices.get("feat", ""))
		if not feat.is_empty():
			if RulesAdapter.entry("feat", feat).is_empty():
				return Result.fail(&"unknown_feat", "There's no feat '%s' in the loaded content." % feat)
			var feats: Array = (next.get("feats", []) as Array).duplicate()
			feats.append(feat)
			next["feats"] = feats
			bits.append("the %s feat" % RulesAdapter.name_of("feat", feat))
		else:
			var sum := 0
			for ab: Variant in asi:
				if not CharacterData.ABILITIES.has(String(ab)) or int(asi[ab]) < 0:
					return Result.fail(&"bad_asi", "Ability Score Improvement: +2 to one ability or +1 to two.")
				sum += int(asi[ab])
			if sum != 2 or asi.size() > 2:
				return Result.fail(&"bad_asi", "Ability Score Improvement: +2 to one ability or +1 to two (or take a feat).")
			var inc: Dictionary = (next.get("ability_increases", {}) as Dictionary).duplicate()
			var parts: Array[String] = []
			for ab: Variant in asi:
				inc[String(ab)] = int(inc.get(String(ab), 0)) + int(asi[ab])
				parts.append("+%d %s" % [int(asi[ab]), CharacterData.ABILITY_SHORT[String(ab)]])
			next["ability_increases"] = inc
			bits.append(" ".join(parts))
	var picks: Dictionary = choices.get("options", {})
	var chosen: Dictionary = (next.get("choices", {}) as Dictionary).duplicate(true)
	for ov: Variant in p["options"]:
		var o: Dictionary = ov
		var feature := String(o["feature"])
		var got: Array = picks.get(feature, [])
		if got.size() != int(o["choose"]):
			return Result.fail(&"need_option", "Choose %d for %s." % [int(o["choose"]), o["name"]])
		chosen[feature] = got.duplicate()
		bits.append(", ".join(PackedStringArray(got.map(func(x: Variant) -> String: return String(x).replace("_", " ")))))
	if not picks.is_empty() or not (p["options"] as Array).is_empty():
		next["choices"] = chosen
	# hit points: the new maximum minus the old, added to current
	var before := RulesAdapter.derive(sheet)
	var after := RulesAdapter.derive(next)
	var gained := CharacterOps.hp_max(after) - CharacterOps.hp_max(before)
	var cur := CharacterOps.hp_current(record, before)
	var ops: Array = []
	for key: String in ["classes", "ability_increases", "feats", "choices"]:
		if not CharacterData.same(next.get(key), sheet.get(key)):
			ops.append(CharacterData.set_op(record, "sheet/" + key, next.get(key)))
	if cur > 0:
		ops.append(CharacterData.set_op(record, "sheet/hp/current", cur + gained))
	var sim := record.duplicate(true)
	CharacterData.apply_ops(sim, ops)
	ops.append_array(CharacterOps.sync_resources(sim, after))
	var what := "%s reached level %d (%s %d, +%d max HP)" % [CharacterOps.name_of(record), int(p["total_level"]), p["class_name"], int(p["class_level"]), gained]
	if not bits.is_empty():
		what += ": " + "; ".join(bits)
	return CharacterOps.done(ops, what + ".", {"gained_hp": gained})
