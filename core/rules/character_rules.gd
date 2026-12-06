class_name CharacterRules
extends RefCounted
## Derived stats for a character (Phase 4.5): every number on a sheet, computed from the saved character
## (content/schemas/character.schema.json) and the content packs, each one a Breakdown that explains itself.
##
##   var d := CharacterRules.compute(character, library)        # 2014 rules unless a Ruleset is given
##   d["ac"].explain()   # "AC 18 = 16 chain mail + 2 shield"
##
## The result (a Dictionary):
##   level, proficiency (Breakdown), abilities {str: {"score": Breakdown, "mod": int}}, saves {str: Breakdown},
##   save_proficient {str: bool}, skills {id: Breakdown}, skill_proficiency {id: "none"|"half"|"proficient"|
##   "expertise"}, passive {perception, investigation, insight}, initiative, ac, hp_max, speed (Breakdowns),
##   carrying {capacity, push_drag_lift, weight, status, text...}, attacks [{name, item, attack (Breakdown),
##   damage (formula text), damage_parts (Breakdown of the fixed part), damage_type, versatile, properties,
##   crit_on, range, mode}], attacks_per_action, spellcasting [{class, ability, dc, attack}], spell_slots [9],
##   pact_slots {slots, slot_level}, columns {class_id: {column: value}}, features [ids], effects [all active],
##   rolls {"attack": roll_mode, "save.dex": ..., "check": ...}, resistances, immunities, conditions
##   (reminder texts), warnings (plain English: what couldn't be worked out and why).
##
## Built-in feature rules (by feature id, from the SRD class data): unarmored_defense (barbarian: 10 + Dex + Con,
## monk: 10 + Dex + Wis, no shield), fast_movement, unarmored_movement, jack_of_all_trades, remarkable_athlete,
## improved_critical, superior_critical, extra_attack(_2/_3), rage damage while the "raging" flag is set,
## fighting styles (archery, defense, dueling, great_weapon_fighting and two_weapon_fighting as notes).
## Everything else comes from `effects` in the data, or stays reminder text (Phase 4 risk mitigation).

const SKILL_ABILITY := {
	"acrobatics": "dex", "animal_handling": "wis", "arcana": "int", "athletics": "str", "deception": "cha",
	"history": "int", "insight": "wis", "intimidation": "cha", "investigation": "int", "medicine": "wis",
	"nature": "int", "perception": "wis", "performance": "cha", "persuasion": "cha", "religion": "int",
	"sleight_of_hand": "dex", "stealth": "dex", "survival": "wis",
}
const ABILITY_NAMES := {"str": "Str", "dex": "Dex", "con": "Con", "int": "Int", "wis": "Wis", "cha": "Cha"}


static func compute(c: Dictionary, lib: ContentLibrary, ruleset: Ruleset = null) -> Dictionary:
	var rs := ruleset if ruleset != null else Ruleset.new()
	var out := {}
	var warnings := PackedStringArray()
	# --- classes, level, proficiency
	var class_rows: Array[Dictionary] = []
	var level := 0
	for cv: Variant in c.get("classes", []):
		var cd: Dictionary = cv
		var def := lib.get_entry("class", String(cd.get("id", "")))
		if def.is_empty():
			warnings.append("The class '%s' isn't in any loaded content pack." % cd.get("id", ""))
			continue
		var lvl := clampi(int(cd.get("level", 1)), 1, 20)
		var sub := lib.get_entry("subclass", String(cd.get("subclass", ""))) if cd.has("subclass") else {}
		class_rows.append({"id": String(def["id"]), "level": lvl, "def": def, "sub": sub, "row": cd})
		level += lvl
	level = maxi(level, 1)
	out["level"] = level
	var prof := RulesMath.proficiency_for_level(level)
	out["proficiency"] = Breakdown.new("Proficiency bonus").add("level %d" % level, prof)
	# --- species
	var race := lib.get_entry("race", String(c.get("species", "")))
	var subrace := lib.get_entry("subrace", String(c.get("subspecies", "")))
	if c.has("species") and race.is_empty():
		warnings.append("The race '%s' isn't in any loaded content pack." % c["species"])
	# --- features (class and subclass, up to each class level) and columns
	var features := PackedStringArray()
	var columns := {}
	for cr: Dictionary in class_rows:
		var def: Dictionary = cr["def"]
		var lvl: int = cr["level"]
		for f: Variant in def.get("features", []):
			var fd: Dictionary = f
			if int(fd.get("level", 99)) <= lvl and not features.has(String(fd["id"])):
				features.append(String(fd["id"]))
		var sub: Dictionary = cr["sub"]
		for f: Variant in sub.get("features", []):
			var fd: Dictionary = f
			if int(fd.get("level", 99)) <= lvl and not features.has(String(fd["id"])):
				features.append(String(fd["id"]))
		var levels: Array = def.get("levels", [])
		if lvl - 1 < levels.size():
			columns[String(def["id"])] = ((levels[lvl - 1] as Dictionary).get("columns", {}) as Dictionary).duplicate()
	for f: Variant in c.get("features", []):
		if not features.has(String(f)):
			features.append(String(f))
	out["features"] = features
	out["columns"] = columns
	# --- equipment flags
	var armor := {}
	var shield := {}
	var weapons: Array[Dictionary] = []
	var carried := 0.0
	var carried_items: Array[Dictionary] = []
	for iv: Variant in c.get("inventory", []):
		var inv: Dictionary = iv
		var item := lib.get_entry("item", String(inv.get("item", "")))
		if item.is_empty():
			warnings.append("The item '%s' isn't in any loaded content pack." % inv.get("item", ""))
			continue
		var qty := int(inv.get("qty", 1))
		var w := float(item.get("weight", 0))
		if String(item.get("kind", "")) == "ammunition":
			w = w / maxf(1.0, float(item.get("bundle", 1)))  # weight is listed per bundle
		carried += w * qty
		if w * qty > 0.0:
			carried_items.append({"name": String(inv.get("name", item.get("name", ""))), "qty": qty, "weight": w * qty})
		if not bool(inv.get("equipped", false)):
			continue
		match String(item.get("kind", "")):
			"armor":
				if String(item.get("armor_category", "")) == "shield":
					shield = item
				else:
					armor = item
			"weapon":
				weapons.append({"item": item, "inv": inv})
	var flags := {}
	for k: Variant in c.get("flags", {}):
		flags[String(k)] = bool((c["flags"] as Dictionary)[k])
	flags["wearing_armor"] = not armor.is_empty()
	flags["wearing_heavy_armor"] = not armor.is_empty() and String(armor.get("armor_category", "")) == "heavy"
	flags["wearing_medium_armor"] = not armor.is_empty() and String(armor.get("armor_category", "")) == "medium"
	flags["wielding_shield"] = not shield.is_empty()
	# --- effects from every layer
	var effects: Array[Dictionary] = []
	effects.append_array(Effects.tag(race.get("effects", []), String(race.get("name", "race")), "species"))
	effects.append_array(Effects.tag(subrace.get("effects", []), String(subrace.get("name", "subrace")), "species"))
	var choices: Dictionary = c.get("choices", {})
	for cr: Dictionary in class_rows:
		for src: Dictionary in [cr["def"], cr["sub"]]:
			for f: Variant in src.get("features", []):
				var fd: Dictionary = f
				if int(fd.get("level", 99)) > int(cr["level"]):
					continue
				effects.append_array(Effects.tag(fd.get("effects", []), String(fd.get("name", "")), "class"))
				var picked: Array = choices.get(String(fd["id"]), [])
				for o: Variant in fd.get("options", []):
					var od: Dictionary = o
					if picked.has(String(od.get("id", ""))):
						effects.append_array(Effects.tag(od.get("effects", []), String(od.get("name", "")), "class"))
	for fv: Variant in c.get("feats", []):
		var feat := lib.get_entry("feat", String(fv))
		effects.append_array(Effects.tag(feat.get("effects", []), String(feat.get("name", fv)), "feats"))
	for item: Dictionary in [armor, shield]:
		effects.append_array(Effects.tag(item.get("effects", []), String(item.get("name", "")), "items"))
	if bool(armor.get("stealth_disadvantage", false)):  # SRD armor table: "Stealth: Disadvantage"
		effects.append({"target": "skill.stealth", "op": "disadvantage", "source": String(armor.get("name", "armor")), "layer": "items",
			"text": "Disadvantage on Dexterity (Stealth) checks in this armor."})
	for iv: Variant in c.get("inventory", []):
		var inv: Dictionary = iv
		if bool(inv.get("equipped", false)) and inv.has("effects"):
			effects.append_array(Effects.tag(inv["effects"], String(inv.get("name", inv.get("item", ""))), "items"))
	var active_conditions: Array = c.get("conditions", [])
	effects.append_array(Conditions.effects_of(active_conditions, lib, rs))
	effects.append_array(Effects.tag(c.get("effects", []), "effect", "temporary"))
	out["effects"] = effects
	var overrides: Dictionary = c.get("overrides", {})
	# --- ability scores
	var base_scores: Dictionary = c.get("abilities", {})
	var increases: Dictionary = c.get("ability_increases", {})
	var species_choices: Dictionary = c.get("species_choices", {})
	var abilities := {}
	var refs := {"prof": prof, "level": level}
	for ab: String in RulesMath.ABILITIES:
		var b := Breakdown.new(String(ABILITY_NAMES[ab]))
		b.add("base", int(base_scores.get(ab, 10)))
		var rb := int((race.get("ability_bonuses", {}) as Dictionary).get(ab, 0))
		if rb != 0:
			b.add(String(race.get("name", "race")), rb)
		var sb := int((subrace.get("ability_bonuses", {}) as Dictionary).get(ab, 0))
		if sb != 0:
			b.add(String(subrace.get("name", "subrace")), sb)
		if (species_choices.get("abilities", []) as Array).has(ab):
			var amount := int((race.get("ability_choices", {}) as Dictionary).get("amount", 1))
			b.add("%s choice" % race.get("name", "race"), amount)
		var inc := int(increases.get(ab, 0))
		if inc != 0:
			b.add("ability score increases", inc)
		if b.total() > 20 and inc > 0:
			b.add("maximum 20", 20 - b.total())  # increases can't take a score above 20
		var score := Effects.compute(b, effects, PackedStringArray(["ability.%s" % ab]), refs, flags, overrides.get("ability.%s" % ab, {}))
		var mod := RulesMath.ability_mod(score.total())
		abilities[ab] = {"score": score, "mod": mod}
		refs[ab] = {"score": score.total(), "mod": mod}
	out["abilities"] = abilities
	for cr: Dictionary in class_rows:
		var entry := {"level": int(cr["level"])}
		var cols: Dictionary = columns.get(String(cr["id"]), {})
		for k: Variant in cols:
			entry[String(k)] = cols[k]
		refs[String(cr["id"])] = entry
	out["refs"] = refs
	var mod_of := func(ab: String) -> int: return int((abilities[ab] as Dictionary)["mod"])
	# --- saving throws
	var save_profs := PackedStringArray()
	if not class_rows.is_empty():
		for s: Variant in (class_rows[0]["def"] as Dictionary).get("saving_throws", []):
			save_profs.append(String(s))
	var extra_profs: Dictionary = c.get("proficiencies", {})
	for s: Variant in extra_profs.get("saves", []):
		if not save_profs.has(String(s)):
			save_profs.append(String(s))
	var saves := {}
	var save_prof_map := {}
	var save_dice := {}  # dice added to the roll (Bless +1d4, Bane -1d4): never part of the number on the sheet
	for ab: String in RulesMath.ABILITIES:
		save_dice[ab] = Effects.dice_bonuses(effects, PackedStringArray(["save.%s" % ab]), flags)
		var b := Breakdown.new("%s save" % ABILITY_NAMES[ab]).add(String(ABILITY_NAMES[ab]), mod_of.call(ab))
		var p := save_profs.has(ab)
		if p:
			b.add("proficiency", prof)
		save_prof_map[ab] = p
		saves[ab] = Effects.compute(b, effects, PackedStringArray(["save.%s" % ab]), refs, flags, overrides.get("save.%s" % ab, {}))
	out["saves"] = saves
	out["save_dice"] = save_dice
	out["save_proficient"] = save_prof_map
	# --- skills
	var skill_profs := PackedStringArray()
	for s: Variant in extra_profs.get("skills", []):
		skill_profs.append(String(s))
	var bg := lib.get_entry("background", String(c.get("background", "")))
	for s: Variant in bg.get("skill_proficiencies", []):
		skill_profs.append(String(s))
	for src: Dictionary in [race, subrace]:
		for s: Variant in ((src.get("proficiencies", {}) as Dictionary).get("skills", []) as Array):
			skill_profs.append(String(s))
	for s: Variant in species_choices.get("skills", []):
		skill_profs.append(String(s))
	var expertise: Array = extra_profs.get("expertise", [])
	var jack := features.has("jack_of_all_trades")
	var athlete := features.has("remarkable_athlete")
	var skills := {}
	var skill_level := {}
	for sk: String in SKILL_ABILITY:
		var ab: String = SKILL_ABILITY[sk]
		var b := Breakdown.new(String(sk).capitalize()).add(String(ABILITY_NAMES[ab]), mod_of.call(ab))
		var kind := _proficiency_kind(sk, ab, skill_profs, expertise, jack, athlete)
		match kind:
			"expertise":
				b.add("expertise (proficiency ×2)", prof * 2)
			"proficient":
				b.add("proficiency", prof)
			"half":
				b.add("Jack of All Trades (half proficiency)", floori(prof / 2.0))
			"half_up":
				b.add("Remarkable Athlete (half proficiency)", ceili(prof / 2.0))
		skill_level[sk] = "half" if kind == "half_up" else kind
		skills[sk] = Effects.compute(b, effects, PackedStringArray(["check.%s" % ab, "skill.%s" % sk]), refs, flags, overrides.get("skill.%s" % sk, {}))
	out["skills"] = skills
	out["skill_proficiency"] = skill_level
	# --- rolls: advantage and disadvantage from conditions and effects
	var rolls := {}
	for stat: String in ["attack", "attack.melee", "attack.ranged", "check", "save", "attacked"]:
		rolls[stat] = Effects.roll_mode(effects, PackedStringArray([stat]), flags)
	# Initiative is a Dexterity check: whatever affects checks (exhaustion 1, poisoned) affects it too.
	rolls["initiative"] = Effects.roll_mode(effects, PackedStringArray(["initiative", "check.dex"]), flags)
	for ab: String in RulesMath.ABILITIES:
		rolls["save.%s" % ab] = Effects.roll_mode(effects, PackedStringArray(["save.%s" % ab]), flags)
		rolls["check.%s" % ab] = Effects.roll_mode(effects, PackedStringArray(["check.%s" % ab]), flags)
	# Each skill check: its ability's check effects plus the skill's own (heavy armor: Stealth at disadvantage).
	for sk: String in SKILL_ABILITY:
		rolls["skill.%s" % sk] = Effects.roll_mode(effects, PackedStringArray(["check.%s" % SKILL_ABILITY[sk], "skill.%s" % sk]), flags)
	out["rolls"] = rolls
	# --- passive scores: 10 + the check, +5 with advantage, -5 with disadvantage
	var passive := {}
	for sk: String in ["perception", "investigation", "insight"]:
		var b := Breakdown.new("Passive %s" % sk.capitalize()).add("base", 10).add(sk.capitalize(), (skills[sk] as Breakdown).total())
		var m: Dictionary = Effects.roll_mode(effects, PackedStringArray(["check.%s" % SKILL_ABILITY[sk], "skill.%s" % sk]), flags)
		if String(m["mode"]) == "advantage":
			b.add("advantage", 5)
		elif String(m["mode"]) == "disadvantage":
			b.add("disadvantage", -5)
		passive[sk] = Effects.compute(b, effects, PackedStringArray(["passive.%s" % sk]), refs, flags, overrides.get("passive.%s" % sk, {}))
	out["passive"] = passive
	# --- initiative: a Dexterity check (Jack of All Trades applies)
	var ini := Breakdown.new("Initiative").add("Dex", mod_of.call("dex"))
	if jack:
		ini.add("Jack of All Trades", floori(prof / 2.0))
	elif athlete:
		ini.add("Remarkable Athlete", ceili(prof / 2.0))
	out["initiative"] = Effects.compute(ini, effects, PackedStringArray(["initiative", "check.dex"]), refs, flags, overrides.get("initiative", {}))
	# --- armor class
	out["ac"] = _armor_class(armor, shield, features, class_rows, effects, refs, flags, overrides.get("ac", {}), mod_of)
	if not armor.is_empty() and int(armor.get("str_requirement", 0)) > int((refs["str"] as Dictionary)["score"]):
		warnings.append("%s needs Strength %d: speed is 10 feet lower." % [armor["name"], int(armor["str_requirement"])])
	# --- hit points
	out["hp_max"] = _hit_points(class_rows, mod_of.call("con"), effects, refs, flags, overrides.get("hp_max", {}), int((c.get("hp", {}) as Dictionary).get("max_reduction", 0)))
	# --- carrying
	var size := String(race.get("size", "medium"))
	var strength := int((refs["str"] as Dictionary)["score"])
	var enc := RulesMath.encumbrance(carried, strength, size, String(rs.value("encumbrance")))
	var carry := RulesMath.carrying(strength, size)
	carry.merge(enc)
	carry["weight"] = carried
	carried_items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["weight"]) > float(b["weight"]))
	carry["items"] = carried_items  # [{"name", "qty", "weight"}], heaviest first: where the weight comes from
	var size_mult: float = RulesMath.SIZE_CARRY_MULTIPLIER.get(size, 1.0)
	var cap := Breakdown.new("Carrying capacity").add("Strength %d × 15 lb" % strength, strength * 15)
	if not is_equal_approx(size_mult, 1.0):
		cap.add("%s size × %s" % [size.capitalize(), str(size_mult)], int(carry["capacity"]) - strength * 15)
	carry["capacity_breakdown"] = cap
	out["carrying"] = carry
	# --- speed
	out["speed"] = _speed(race, subrace, armor, shield, features, columns, effects, refs, flags, overrides.get("speed", {}), strength, enc)
	out["speeds"] = _other_speeds(out["speed"], race, subrace, effects, refs, flags, overrides)
	# --- attacks
	var attacks: Array[Dictionary] = []
	var crit_on := 20
	if features.has("improved_critical"):
		crit_on = 19
	if features.has("superior_critical"):
		crit_on = 18
	var weapon_profs := _weapon_proficiencies(class_rows, race, subrace, extra_profs)
	var held_weapons := weapons.size()
	for w: Dictionary in weapons:
		attacks.append(_weapon_attack(w["item"], w["inv"], held_weapons, not shield.is_empty(), weapon_profs, prof, mod_of, choices, columns, effects, refs, flags, crit_on))
	out["attacks"] = attacks
	var per_action := 1
	if features.has("extra_attack"):
		per_action = 2
	if features.has("extra_attack_2"):
		per_action = 3
	if features.has("extra_attack_3"):
		per_action = 4
	out["attacks_per_action"] = per_action
	# --- spellcasting
	var casting: Array[Dictionary] = []
	var casters: Array[Dictionary] = []
	var pact := {}
	for cr: Dictionary in class_rows:
		var sc: Variant = (cr["def"] as Dictionary).get("spellcasting")
		if not (sc is Dictionary):
			continue
		var scd: Dictionary = sc
		var ab := String(scd["ability"])
		var dc := Breakdown.new("Spell save DC").add("base", 8).add("proficiency", prof).add(String(ABILITY_NAMES[ab]), mod_of.call(ab))
		var atk := Breakdown.new("Spell attack").add("proficiency", prof).add(String(ABILITY_NAMES[ab]), mod_of.call(ab))
		casting.append({"class": cr["id"], "ability": ab,
			"dc": Effects.compute(dc, effects, PackedStringArray(["spell.dc"]), refs, flags, overrides.get("spell.dc", {})),
			"attack": Effects.compute(atk, effects, PackedStringArray(["spell.attack"]), refs, flags, overrides.get("spell.attack", {}))})
		if String(scd["progression"]) == "pact":
			var row: Dictionary = ((cr["def"] as Dictionary)["levels"] as Array)[int(cr["level"]) - 1]
			pact = (row.get("pact_slots", {}) as Dictionary).duplicate()
		else:
			casters.append({"progression": String(scd["progression"]), "level": int(cr["level"]), "def": cr["def"]})
	out["spellcasting"] = casting
	out["spell_slots"] = spell_slots(casters)
	out["pact_slots"] = pact
	# --- defenses and reminders
	var resist: Array = (race.get("damage_resistances", []) as Array).duplicate()
	resist.append_array(Effects.values(effects, "damage", "resist", flags))
	out["resistances"] = resist
	out["immunities"] = Effects.values(effects, "damage", "immune", flags)
	out["conditions"] = Conditions.reminders(active_conditions, lib, rs)
	out["incapacitated"] = Conditions.incapacitated(effects)
	out["exhaustion"] = exhaustion_level(active_conditions)
	out["dies"] = Conditions.dies(effects)  # exhaustion 6 (2014): the DM confirms the death
	out["warnings"] = warnings
	return out


## The exhaustion level in a list of active conditions (0 when not exhausted).
static func exhaustion_level(active: Array) -> int:
	for a: Variant in active:
		if a is Dictionary and String((a as Dictionary).get("id", "")) == "exhaustion":
			return clampi(int((a as Dictionary).get("level", 1)), 1, 6)
	return 0


## Every speed the creature has, as Breakdowns: {"walk": (the speed above), "fly", "swim", "climb", "burrow"}
## (only the ones it has). Effects on "speed" (exhaustion, conditions) reach all of them; "speed.fly" only flying
## (an avian's wings fold in medium or heavy armor). Overrides: "speed.fly" and so on.
static func _other_speeds(walk: Breakdown, race: Dictionary, subrace: Dictionary, effects: Array[Dictionary], refs: Dictionary, flags: Dictionary, overrides: Dictionary) -> Dictionary:
	var out := {"walk": walk}
	var base: Dictionary = (race.get("speed", {}) as Dictionary).duplicate()
	base.merge(subrace.get("speed", {}) as Dictionary, true)
	for mode: String in ["fly", "swim", "climb", "burrow"]:
		var feet := int(base.get(mode, 0))
		var granted := Effects.for_stats(effects, PackedStringArray(["speed.%s" % mode]), flags, ["add", "set", "max"])
		if feet <= 0 and granted.is_empty() and not overrides.has("speed.%s" % mode):
			continue
		var b := Breakdown.new("%s speed" % mode.capitalize())
		if feet > 0:
			b.add(String(race.get("name", "base")), feet)
		var sp := Effects.compute(b, effects, PackedStringArray(["speed.%s" % mode, "speed"]), refs, flags, overrides.get("speed.%s" % mode, {}))
		if sp.total() < 0:
			sp.add("can't go below 0", -sp.total())
		out[mode] = sp
	return out


## Spell slots of levels 1-9. One spellcasting class uses its own table; several use the multiclass table.
## `casters`: [{"progression", "level", "def" (the class entry)}]. Pact Magic is never in here.
static func spell_slots(casters: Array) -> Array[int]:
	if casters.is_empty():
		return [0, 0, 0, 0, 0, 0, 0, 0, 0]
	if casters.size() == 1:
		var only: Dictionary = casters[0]
		var levels: Array = (only["def"] as Dictionary).get("levels", [])
		var lvl := int(only["level"])
		if lvl - 1 < levels.size():
			var row: Dictionary = levels[lvl - 1]
			if row.has("spell_slots"):
				var out: Array[int] = []
				for n: Variant in row["spell_slots"]:
					out.append(int(n))
				return out
	return RulesMath.multiclass_slots(RulesMath.caster_level(casters))


static func _proficiency_kind(skill: String, ability: String, profs: PackedStringArray, expertise: Array, jack: bool, athlete: bool) -> String:
	if expertise.has(skill) and profs.has(skill):
		return "expertise"
	if profs.has(skill):
		return "proficient"
	if jack:
		return "half"
	if athlete and ability in ["str", "dex", "con"]:
		return "half_up"
	return "none"


static func _armor_class(armor: Dictionary, shield: Dictionary, features: PackedStringArray, class_rows: Array[Dictionary], effects: Array[Dictionary], refs: Dictionary, flags: Dictionary, override: Dictionary, mod_of: Callable) -> Breakdown:
	# Every way to work out base AC; the best one counts (5e: you choose).
	var candidates: Array[Breakdown] = []
	var dex: int = mod_of.call("dex")
	if not armor.is_empty():
		var ac: Dictionary = armor.get("ac", {})
		var b := Breakdown.new("AC").add(String(armor.get("name", "armor")), int(ac.get("base", 10)))
		if bool(ac.get("dex", false)):
			var cap: Variant = ac.get("dex_max")
			var d := dex if cap == null else mini(dex, int(cap))
			b.add("Dex" + (" (max %d)" % int(cap) if cap != null and dex > int(cap) else ""), d)
		candidates.append(b)
	else:
		candidates.append(Breakdown.new("AC").add("unarmored", 10).add("Dex", dex))
		if features.has("unarmored_defense"):
			for cr: Dictionary in class_rows:
				match String(cr["id"]):
					"barbarian":
						candidates.append(Breakdown.new("AC").add("Unarmored Defense", 10).add("Dex", dex).add("Con", mod_of.call("con")))
					"monk":
						if shield.is_empty():
							candidates.append(Breakdown.new("AC").add("Unarmored Defense", 10).add("Dex", dex).add("Wis", mod_of.call("wis")))
	for e: Dictionary in Effects.for_stats(effects, PackedStringArray(["ac"]), flags, ["set"]):
		var b := Breakdown.new("AC")
		for p: Dictionary in Effects.value_parts(e, refs):
			b.add(String(p["label"]), int(p["value"]))
		candidates.append(b)
	var best: Breakdown = candidates[0]
	for b: Breakdown in candidates:
		if b.total() > best.total():
			best = b
	if not shield.is_empty():
		best.add(String(shield.get("name", "shield")), int((shield.get("ac", {}) as Dictionary).get("bonus", 2)))
	# Base AC choices are done; the rest are bonuses ("set" effects were the candidates above).
	var adds: Array[Dictionary] = []
	for e: Dictionary in effects:
		if String(e.get("op", "")) != "set":
			adds.append(e)
	return Effects.compute(best, adds, PackedStringArray(["ac"]), refs, flags, override)


static func _hit_points(class_rows: Array[Dictionary], con: int, effects: Array[Dictionary], refs: Dictionary, flags: Dictionary, override: Dictionary, reduction: int) -> Breakdown:
	var b := Breakdown.new("Hit point maximum")
	var total_levels := 0
	var first := true
	for cr: Dictionary in class_rows:
		var die := int((cr["def"] as Dictionary).get("hit_die", 8))
		var rolls: Array = (cr["row"] as Dictionary).get("hp_rolls", [])
		var lvl := int(cr["level"])
		var name := String((cr["def"] as Dictionary).get("name", cr["id"]))
		var start := 0
		if first:
			b.add("%s level 1 (d%d maximum)" % [name, die], die)
			start = 1
			first = false
		var fixed_count := 0
		var rolled := 0
		var rolled_count := 0
		for i in range(start, lvl):
			var ri := i - start
			if ri < rolls.size():
				rolled += clampi(int(rolls[ri]), 1, die)
				rolled_count += 1
			else:
				fixed_count += 1
		if rolled_count > 0:
			b.add("%s rolled (%d level%s)" % [name, rolled_count, "" if rolled_count == 1 else "s"], rolled)
		if fixed_count > 0:
			var avg := RulesMath.hit_die_average(die)
			b.add("%s average %d × %d" % [name, avg, fixed_count], avg * fixed_count)
		total_levels += lvl
	if con != 0:
		b.add("Con %+d × %d levels" % [con, total_levels], con * total_levels)
	var out := Effects.compute(b, effects, PackedStringArray(["hp_max"]), refs, flags, override)
	if reduction > 0:
		out.add("maximum reduced", -reduction)
	if out.total() < total_levels:
		out.add("at least 1 per level", total_levels - out.total())
	return out


static func _speed(race: Dictionary, subrace: Dictionary, armor: Dictionary, shield: Dictionary, features: PackedStringArray, columns: Dictionary, effects: Array[Dictionary], refs: Dictionary, flags: Dictionary, override: Dictionary, strength: int, enc: Dictionary) -> Breakdown:
	var walk := int((race.get("speed", {"walk": 30}) as Dictionary).get("walk", 30))
	if subrace.has("speed"):
		walk = int((subrace["speed"] as Dictionary).get("walk", walk))
	var b := Breakdown.new("Speed").add(String(race.get("name", "base")), walk)
	var heavy := String(armor.get("armor_category", "")) == "heavy"
	if features.has("fast_movement") and not heavy:
		b.add("Fast Movement", 10)
	if features.has("unarmored_movement") and armor.is_empty() and shield.is_empty():
		var bonus := int((columns.get("monk", {}) as Dictionary).get("unarmored_movement", 10))
		if bonus > 0:
			b.add("Unarmored Movement", bonus)
	if not armor.is_empty() and int(armor.get("str_requirement", 0)) > strength and String(race.get("id", "")) != "dwarf":
		b.add("%s too heavy (needs Str %d)" % [armor["name"], int(armor["str_requirement"])], -10)
	if int(enc.get("speed_penalty", 0)) > 0:
		b.add(String(enc["status"]).replace("_", " "), -int(enc["speed_penalty"]))
	var out := Effects.compute(b, effects, PackedStringArray(["speed"]), refs, flags, override)
	if bool(enc.get("speed_zero", false)) and out.total() != 0:
		out.add("carrying too much", -out.total())
	elif bool(enc.get("speed_5", false)) and out.total() > 5:
		out.add("over carrying capacity", 5 - out.total())
	if out.total() < 0:
		out.add("can't go below 0", -out.total())
	return out


static func _weapon_proficiencies(class_rows: Array[Dictionary], race: Dictionary, subrace: Dictionary, extra: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	for i in range(class_rows.size()):
		var def: Dictionary = class_rows[i]["def"]
		if i == 0:
			for w: Variant in def.get("weapon_proficiencies", []):
				out.append(String(w))
		else:
			# Multiclassing grants only the listed proficiencies ("simple weapons", "martial weapons").
			for p: Variant in (def.get("multiclass", {}) as Dictionary).get("proficiencies", []):
				var text := String(p).to_lower()
				if text.contains("martial weapon"):
					out.append("martial")
				if text.contains("simple weapon"):
					out.append("simple")
	for src: Dictionary in [race, subrace]:
		for w: Variant in ((src.get("proficiencies", {}) as Dictionary).get("weapons", []) as Array):
			out.append(String(w))
	for w: Variant in extra.get("weapons", []):
		out.append(String(w))
	return out


static func _weapon_attack(item: Dictionary, inv: Dictionary, held: int, has_shield: bool, profs: PackedStringArray, prof: int, mod_of: Callable, choices: Dictionary, columns: Dictionary, effects: Array[Dictionary], refs: Dictionary, flags: Dictionary, crit_on: int) -> Dictionary:
	var props: Array = item.get("properties", [])
	var ranged := String(item.get("range_type", "melee")) == "ranged"
	var str_mod: int = mod_of.call("str")
	var dex_mod: int = mod_of.call("dex")
	var ab := "dex" if ranged else "str"
	if props.has("finesse"):
		ab = "dex" if dex_mod > str_mod else "str"
	var mod: int = mod_of.call(ab)
	var name := String(inv.get("name", item.get("name", "weapon")))
	var styles: Array = choices.get("fighting_style", [])
	var kind := "ranged" if ranged else "melee"
	var stat_flags := flags.duplicate()
	stat_flags["ranged_attack"] = ranged
	# attack roll
	var atk := Breakdown.new("%s attack" % name).add(String(ABILITY_NAMES[ab]), mod)
	var proficient := profs.has(String(item.get("category", ""))) or profs.has(String(item.get("id", "")))
	if proficient:
		atk.add("proficiency", prof)
	atk = Effects.compute(atk, effects, PackedStringArray(["attack.%s" % kind, "attack.weapon"]), refs, stat_flags, {})
	# damage
	var dmg: Variant = item.get("damage")
	var dice := ""
	var dtype := ""
	if dmg is Dictionary:
		dice = String((dmg as Dictionary).get("formula", ""))
		dtype = String((dmg as Dictionary).get("type", ""))
	var two_handed := bool(inv.get("two_handed", false)) and not has_shield  # a versatile weapon held in both hands
	if props.has("versatile") and two_handed and item.has("versatile"):
		dice = String(item["versatile"])
	var parts := Breakdown.new("%s damage" % name).add(String(ABILITY_NAMES[ab]), mod)
	var notes: Array[String] = []
	if not ranged and styles.has("dueling") and held == 1 and not props.has("two_handed") and not two_handed:
		parts.add("Dueling", 2)
	if not ranged and bool(flags.get("raging", false)) and not bool(flags.get("wearing_heavy_armor", false)) and ab == "str" and columns.has("barbarian"):
		parts.add("Rage", int((columns["barbarian"] as Dictionary).get("rage_damage", 2)))
	if styles.has("great_weapon_fighting") and not ranged and (props.has("two_handed") or two_handed):
		notes.append("Great Weapon Fighting: reroll 1s and 2s on the damage dice once.")
	if props.has("light") and held >= 2:
		notes.append("Off-hand attack (bonus action): no ability modifier to damage%s." % (" (Two-Weapon Fighting adds it)" if styles.has("two_weapon_fighting") else ""))
	parts = Effects.compute(parts, effects, PackedStringArray(["damage.%s" % kind, "damage.weapon"]), refs, stat_flags, {})
	var formula := dice
	if parts.total() != 0 or dice.is_empty():
		formula = ("%s %s %d" % [dice, "+" if parts.total() >= 0 else "-", absi(parts.total())]) if not dice.is_empty() else str(parts.total())
	var versatile := ""
	if props.has("versatile") and item.has("versatile") and not two_handed and not has_shield and held == 1:
		var vparts := parts.total()
		for p: Dictionary in parts.parts:
			if String(p["label"]) == "Dueling":
				vparts -= int(p["value"])  # Dueling needs the weapon in one hand
		versatile = "%s %s %d" % [item["versatile"], "+" if vparts >= 0 else "-", absi(vparts)]
	var rng: Dictionary = item.get("range", {})
	return {
		"name": name, "item": String(item.get("id", "")), "ability": ab, "proficient": proficient,
		"attack": atk, "damage": formula, "damage_dice": dice, "damage_parts": parts, "damage_type": dtype,
		"versatile": versatile, "properties": props, "range": rng, "reach": 10 if props.has("reach") else 5,
		"crit_on": crit_on, "mode": Effects.roll_mode(effects, PackedStringArray(["attack", "attack.%s" % kind]), stat_flags),
		"dice_bonuses": Effects.dice_bonuses(effects, PackedStringArray(["attack", "attack.%s" % kind]), stat_flags),
		"notes": notes,
	}
