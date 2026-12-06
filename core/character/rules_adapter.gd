class_name RulesAdapter
extends RefCounted
## The one place the character code talks to the rules stream (core/rules, core/content). If their API
## moves, only this file changes.
##
## Real calls (the rules stream's code): CharacterRules.compute (every derived number, as Breakdowns),
## ContentLibrary (the SRD 5.1 pack), Ruleset (2014 by default), RulesMath.apply_defenses, ActionModel
## (limited uses and standard actions), Conditions.ALL, RulesMath.concentration_dc / hit_dice_regained.
## Provisional: nothing at the moment; the dice still go through RollHook's provisional roller.
##
## The library loads the SRD on first use and is shared (loading it takes a moment). A table that has
## its own packs or ruleset hands them over with use_library() / use_ruleset().

static var _lib: ContentLibrary = null
static var _ruleset: Ruleset = null


static func library() -> ContentLibrary:
	if _lib == null:
		_lib = ContentLibrary.new()
		var r := _lib.load_dirs(ContentLibrary.builtin_dirs())  # the SRD and Lantern's extras (the avian race...)
		if not r.ok:
			push_warning("Character rules: the SRD pack didn't load (%s)." % r.message)
	return _lib


static func use_library(lib: ContentLibrary) -> void:
	_lib = lib


static func ruleset() -> Ruleset:
	if _ruleset == null:
		_ruleset = Ruleset.new()
	return _ruleset


static func use_ruleset(rs: Ruleset) -> void:
	_ruleset = rs


static func rule(toggle: String, fallback: Variant = null) -> Variant:
	var v: Variant = ruleset().value(toggle)
	return fallback if v == null else v


## Every derived number for a sheet (see CharacterRules.compute for the shape).
static func derive(sheet: Dictionary) -> Dictionary:
	return CharacterRules.compute(sheet, library(), ruleset())


static func entry(type: String, id: String) -> Dictionary:
	if id.is_empty():
		return {}
	return library().get_entry(type, id)


static func entries(type: String) -> Array[Dictionary]:
	return library().entries(type)


static func name_of(type: String, id: String, fallback: String = "") -> String:
	var e := entry(type, id)
	if e.is_empty():
		return fallback if not fallback.is_empty() else id.replace("_", " ").capitalize()
	return String(e.get("name", id))


## Class entries by id, for the classes a sheet has.
static func class_defs(sheet: Dictionary) -> Dictionary:
	var out := {}
	for cv: Variant in sheet.get("classes", []):
		var id := String((cv as Dictionary).get("id", ""))
		var e := entry("class", id)
		if not e.is_empty():
			out[id] = e
	return out


## Damage after immunity, resistance and vulnerability: {"amount", "explain"}.
static func apply_defenses(amount: int, damage_type: String, resist: Array, immune: Array, vulnerable: Array, magical: bool = false) -> Dictionary:
	if damage_type.is_empty():
		return {"amount": amount, "explain": "%d damage" % amount}
	return RulesMath.apply_defenses(amount, damage_type, resist, immune, vulnerable, magical)


static func concentration_dc(damage: int) -> int:
	return RulesMath.concentration_dc(damage, int(rule("concentration_dc_cap", 0)))


static func hit_dice_regained(total: int) -> int:
	return RulesMath.hit_dice_regained(total, String(rule("hit_dice_recovery", "half")))


static func make_uses(max_uses: int, recharge: String) -> Dictionary:
	return ActionModel.make_uses(max_uses, recharge)


static func rest_uses(res: Dictionary, kind: String) -> Dictionary:
	return ActionModel.rest(res, kind)


static func standard_actions() -> Array[Dictionary]:
	return ActionModel.standard_actions(ruleset())


static func condition_ids() -> Array[String]:
	return Conditions.ALL


## Limited-use resources a sheet's class features give, at its current levels: {feature_id: {"max",
## "recharge", "label"}}. Counts like "@cha.mod" come from the derived refs.
static func feature_uses(sheet: Dictionary, derived: Dictionary) -> Dictionary:
	var out := {}
	var refs: Dictionary = derived.get("refs", {})
	for cv: Variant in sheet.get("classes", []):
		var cd: Dictionary = cv
		var lvl := int(cd.get("level", 1))
		var sources: Array = []
		sources.append(entry("class", String(cd.get("id", ""))))
		if cd.has("subclass"):
			sources.append(entry("subclass", String(cd["subclass"])))
		for src: Variant in sources:
			for fv: Variant in (src as Dictionary).get("features", []):
				var f: Dictionary = fv
				if int(f.get("level", 99)) > lvl or not f.has("uses"):
					continue
				var u := ActionModel.uses_for_feature(f, refs)
				if u.is_empty() or String(u.get("recharge", "")) in ["turn", "round"]:
					continue  # once-per-turn features (Sneak Attack) aren't tracked as a pool
				out[String(f["id"])] = {"max": int(u["max"]), "recharge": String(u["recharge"]), "label": String(f.get("name", f["id"]))}
	return out


## Copies a derived roll mode (CharacterRules "rolls": {"advantage": [sources], "disadvantage": [sources]...}) onto a
## dice request, so a roll made outside the sheet still gets them:
##   RulesAdapter.apply_roll_mode(req, derived["rolls"]["initiative"])   # exhaustion 1: disadvantage
static func apply_roll_mode(req: RollRequest, mode: Variant) -> RollRequest:
	if req == null or not (mode is Dictionary):
		return req
	for s: Variant in (mode as Dictionary).get("advantage", []):
		req.add_advantage(String(s))
	for s: Variant in (mode as Dictionary).get("disadvantage", []):
		req.add_disadvantage(String(s))
	return req


## Where a character stands on the XP track (2014 table, core/character/data/progression.json):
## {"xp", "level", "this_level_xp", "next_level_xp" (0 at 20), "to_next", "progress" (0..1), "ready" (enough XP
## for the next level and the table levels by XP), "levelling", "grants" (milestone levels the DM has granted)}.
## `levelling`: the table's policy ("xp" or "milestone"); `grants`: meta/level_grants.
static func xp_progress(sheet: Dictionary, levelling: String = "xp", grants: int = 0) -> Dictionary:
	var xp := int(sheet.get("xp", 0))
	var lvl := maxi(1, CharacterData.total_level(sheet))
	var this_xp := CharacterData.xp_for_level(lvl)
	var next_xp := CharacterData.xp_for_level(lvl + 1) if lvl < 20 else 0
	var span := maxi(1, next_xp - this_xp)
	var ready := false
	if lvl < 20:
		ready = grants > 0 if levelling == "milestone" else CharacterData.level_for_xp(xp) > lvl
	return {"xp": xp, "level": lvl, "this_level_xp": this_xp, "next_level_xp": next_xp, "to_next": maxi(0, next_xp - xp) if lvl < 20 else 0,
		"progress": clampf(float(xp - this_xp) / span, 0.0, 1.0) if lvl < 20 else 1.0, "ready": ready, "levelling": levelling, "grants": grants}
