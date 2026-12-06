class_name EntryText
extends RefCounted
## Words for content entries: list subtitles, stat chips and the BBCode body of a stat-block or spell card.
## Used by the compendium, the homebrew preview, and (Phase 5) hover cards on sheets.
##
## API: subtitle(type, e) -> String · chips(type, e) -> PackedStringArray · body(type, e, lib) -> BBCode String
##      ordinal(3) -> "3rd" · signed(2) -> "+2" · ability_line(score) -> "16 (+3)"

const ABILITY_ORDER: Array[String] = ["str", "dex", "con", "int", "wis", "cha"]
const ABILITY_ABBR := {"str": "Str", "dex": "Dex", "con": "Con", "int": "Int", "wis": "Wis", "cha": "Cha"}
const ABILITY_FULL := {"str": "Strength", "dex": "Dexterity", "con": "Constitution", "int": "Intelligence", "wis": "Wisdom", "cha": "Charisma"}
const RESIST_WORDS := {
	"bps_nonmagical": "bludgeoning, piercing, and slashing from nonmagical attacks",
	"bps_nonmagical_nonsilvered": "bludgeoning, piercing, and slashing from nonmagical attacks that aren't silvered",
	"bps_nonmagical_nonadamantine": "bludgeoning, piercing, and slashing from nonmagical attacks that aren't adamantine",
}


static func ordinal(n: int) -> String:
	var suffix := "th"
	if n % 100 < 11 or n % 100 > 13:
		match n % 10:
			1:
				suffix = "st"
			2:
				suffix = "nd"
			3:
				suffix = "rd"
	return "%d%s" % [n, suffix]


static func signed(n: int) -> String:
	return ("+%d" % n) if n >= 0 else ("−%d" % absi(n))


static func ability_line(score: int) -> String:
	return "%d (%s)" % [score, signed(RulesMath.ability_mod(score))]


static func cost_text(cost: Variant) -> String:
	if not (cost is Dictionary):
		return "—"
	var c: Dictionary = cost
	var amount := float(c.get("amount", 0))
	if amount == 0.0:
		return "—"
	var a := str(int(amount)) if amount == floorf(amount) else str(amount)
	if amount >= 1000.0 and amount == floorf(amount):
		a = "%d,%03d" % [int(amount) / 1000, int(amount) % 1000]
	return "%s %s" % [a, c.get("unit", "gp")]


static func weight_text(w: Variant) -> String:
	var f := float(w)
	if f == 0.0:
		return "—"
	if f == floorf(f):
		return "%d lb." % int(f)
	return "%s lb." % str(f)


# ------------------------------------------------------------------------------------------------ subtitle

static func subtitle(type: String, e: Dictionary) -> String:
	match type:
		"spell":
			var lvl := int(e.get("level", 0))
			var school := String(e.get("school", "")).capitalize()
			var tags: Array[String] = []
			if bool(e.get("ritual", false)):
				tags.append("ritual")
			if bool(e.get("concentration", false)):
				tags.append("concentration")
			var base := ("%s cantrip" % school) if lvl == 0 else ("%s-level %s" % [ordinal(lvl), school.to_lower()])
			return base + ((" (%s)" % ", ".join(tags)) if not tags.is_empty() else "")
		"monster":
			var sub := String(e.get("subtype", ""))
			return "%s %s%s, %s" % [String(e.get("size", "")).capitalize(), String(e.get("creature_type", "")), (" (%s)" % sub) if not sub.is_empty() else "", e.get("alignment", "")]
		"item":
			match String(e.get("kind", "")):
				"weapon":
					return "%s %s weapon" % [String(e.get("category", "")).capitalize(), e.get("range_type", "")]
				"armor":
					var cat := String(e.get("armor_category", ""))
					return "Shield" if cat == "shield" else "%s armor" % cat.capitalize()
				"tool":
					return String(e.get("tool_category", "tool")).replace("_", " ").replace("artisans", "artisan's").capitalize()
				"pack":
					return "Equipment pack"
				"ammunition":
					return "Ammunition"
			return String(e.get("category", "adventuring gear")).replace("_", " ").capitalize()
		"class":
			return "Hit die d%d · %s" % [int(e.get("hit_die", 8)), "spellcaster" if e.get("spellcasting") is Dictionary else "martial"]
		"subclass":
			return "%s subclass" % String(e.get("class", "")).capitalize()
		"race":
			return "%s · speed %d ft." % [String(e.get("size", "")).capitalize(), int((e.get("speed", {}) as Dictionary).get("walk", 30))]
		"subrace":
			return "%s subrace" % String(e.get("race", "")).replace("_", " ").capitalize()
		"skill":
			return "%s skill" % ABILITY_FULL.get(String(e.get("ability", "")), "")
		"language":
			return "%s language · %s script" % [String(e.get("kind", "")).capitalize(), e.get("script", "")]
	return String(ContentLibrary.TYPE_LABELS.get(type, type))


# ------------------------------------------------------------------------------------------------ chips

static func chips(type: String, e: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	match type:
		"monster":
			var acs: Array[String] = []
			for a: Variant in e.get("ac", []):
				var ad: Dictionary = a
				var src := String(ad.get("source", ""))
				acs.append("%d%s" % [int(ad.get("value", 10)), (" (%s)" % src) if not src.is_empty() else ""])
			out.append("AC " + ", ".join(acs))
			var hp: Dictionary = e.get("hp", {})
			out.append("HP %d (%s)" % [int(hp.get("average", 0)), hp.get("formula", "")])
			out.append("Speed " + speed_text(e.get("speed", {})))
			out.append("CR %s (%s XP)" % [e.get("cr", "?"), _thousands(int(e.get("xp", 0)))])
		"spell":
			out.append(casting_time_text(e))
			out.append(range_text(e))
			out.append(components_short(e))
			out.append(duration_text(e))
		"item":
			out.append(cost_text(e.get("cost")))
			out.append(weight_text(e.get("weight", 0)))
			if String(e.get("kind", "")) == "weapon" and e.get("damage") is Dictionary:
				var d: Dictionary = e["damage"]
				out.append("%s %s" % [d.get("formula", ""), d.get("type", "")])
			if String(e.get("kind", "")) == "armor":
				out.append(armor_ac_text(e))
		"class":
			out.append("Hit die d%d" % int(e.get("hit_die", 8)))
			var saves: Array[String] = []
			for s: Variant in e.get("saving_throws", []):
				saves.append(String(ABILITY_ABBR.get(String(s), s)))
			out.append("Saves " + " & ".join(saves))
			var sc: Variant = e.get("spellcasting")
			if sc is Dictionary:
				out.append("Casts with %s" % ABILITY_FULL.get(String((sc as Dictionary).get("ability", "")), ""))
		"race":
			out.append(String(e.get("size", "")).capitalize())
			out.append("Speed %d ft." % int((e.get("speed", {}) as Dictionary).get("walk", 30)))
			var bonus := ability_bonus_text(e.get("ability_bonuses", {}))
			if not bonus.is_empty():
				out.append(bonus)
	return out


static func speed_text(speed: Variant) -> String:
	if not (speed is Dictionary):
		return "—"
	var s: Dictionary = speed
	var bits: Array[String] = ["%d ft." % int(s.get("walk", 0))]
	for k: String in ["burrow", "climb", "fly", "swim"]:
		if int(s.get(k, 0)) > 0:
			bits.append("%s %d ft.%s" % [k, int(s[k]), " (hover)" if k == "fly" and bool(s.get("hover", false)) else ""])
	return ", ".join(bits)


static func casting_time_text(e: Dictionary) -> String:
	var ct: Dictionary = e.get("casting_time", {})
	var n := int(ct.get("amount", 1))
	var unit := String(ct.get("unit", "action")).replace("_", " ")
	return "%d %s%s" % [n, unit, "s" if n != 1 else ""]


static func range_text(e: Dictionary) -> String:
	var r: Dictionary = e.get("range", {})
	var area: Variant = e.get("area")
	var area_text := ""
	if area is Dictionary:
		var ad: Dictionary = area
		var shape := String(ad.get("shape", ""))
		area_text = "%d-foot %s" % [int(ad.get("size", 0)), "radius" if shape == "sphere" or shape == "cylinder" else shape]
	match String(r.get("kind", "")):
		"self":
			return "Self" + ((" (%s)" % area_text) if not area_text.is_empty() else "")
		"touch":
			return "Touch"
		"ranged":
			var feet := int(r.get("feet", 0))
			var dist := ("%d feet" % feet) if feet < 5280 else ("%d mile%s" % [feet / 5280, "" if feet == 5280 else "s"])
			return dist + ((" (%s)" % area_text) if not area_text.is_empty() else "")
	return String(r.get("kind", "")).capitalize()


static func components_short(e: Dictionary) -> String:
	var c: Dictionary = e.get("components", {})
	var bits: Array[String] = []
	for k: String in ["v", "s", "m"]:
		if bool(c.get(k, false)):
			bits.append(k.to_upper())
	return ", ".join(bits) if not bits.is_empty() else "—"


static func duration_text(e: Dictionary) -> String:
	var d: Dictionary = e.get("duration", {})
	var text := ""
	match String(d.get("kind", "")):
		"instantaneous":
			text = "Instantaneous"
		"until_dispelled":
			text = "Until dispelled" + (" or triggered" if bool(d.get("until_triggered", false)) else "")
		"special":
			text = "Special"
		_:
			var n := int(d.get("amount", 1))
			text = "%d %s%s" % [n, d.get("unit", "round"), "s" if n != 1 else ""]
	if bool(e.get("concentration", false)):
		text = "Concentration, up to " + text.to_lower()
	return text


static func armor_ac_text(e: Dictionary) -> String:
	var ac: Dictionary = e.get("ac", {})
	if ac.has("bonus"):
		return "AC %s" % signed(int(ac["bonus"]))
	var t := "AC %d" % int(ac.get("base", 10))
	if bool(ac.get("dex", false)):
		t += " + Dex" + ((" (max %d)" % int(ac["dex_max"])) if ac.get("dex_max") != null else "")
	return t


static func ability_bonus_text(bonuses: Variant) -> String:
	if not (bonuses is Dictionary):
		return ""
	var b: Dictionary = bonuses
	if b.size() == 6:
		return "+1 to every ability"
	var bits: Array[String] = []
	for ab: String in ABILITY_ORDER:
		if b.has(ab):
			bits.append("%s %s" % [ABILITY_ABBR[ab], signed(int(b[ab]))])
	return ", ".join(bits)


# ------------------------------------------------------------------------------------------------ body

## The card body as BBCode. `accent` colours the section headings.
static func body(type: String, e: Dictionary, lib: ContentLibrary = null, accent: Color = UiTokens.ACCENT) -> String:
	var h := accent.to_html(false)
	match type:
		"monster":
			return _monster(e, h)
		"spell":
			return _spell(e, h)
		"item":
			return _item(e, h, lib)
		"class":
			return _class(e, h, lib)
		"subclass", "race", "subrace":
			return _origin(type, e, h)
		"condition":
			var lines: Array[String] = []
			for r: Variant in e.get("rules", []):
				lines.append("• " + _esc(String(r)))
			if e.has("levels"):
				lines.append("")
				lines.append(_heading("Levels", h))
				for row: Variant in e["levels"]:
					lines.append("[b]%d[/b]  %s" % [int((row as Dictionary)["level"]), _esc(String((row as Dictionary)["text"]))])
			return "\n".join(lines)
		"background":
			return _background(e, h)
		"feat":
			var lines: Array[String] = []
			for p: Variant in e.get("prerequisites", []):
				var pd: Dictionary = p
				if pd.has("ability"):
					lines.append("[i]Prerequisite: %s %d or higher[/i]" % [ABILITY_FULL.get(String(pd["ability"]), ""), int(pd.get("min", 13))])
			lines.append(_esc(String(e.get("summary", ""))))
			for b: Variant in e.get("benefits", []):
				lines.append("• " + _esc(String(b)))
			return "\n".join(lines)
	return _esc(String(e.get("summary", "")))


static func _monster(e: Dictionary, h: String) -> String:
	var lines: Array[String] = []
	var props: Array[String] = []
	var saves: Array[String] = []
	for ab: String in ABILITY_ORDER:
		if (e.get("saves", {}) as Dictionary).has(ab):
			saves.append("%s %s" % [ABILITY_ABBR[ab], signed(int((e["saves"] as Dictionary)[ab]))])
	if not saves.is_empty():
		props.append(_prop("Saving Throws", ", ".join(saves)))
	var skills: Array[String] = []
	var sk: Dictionary = e.get("skills", {})
	var names := sk.keys()
	names.sort()
	for k: Variant in names:
		skills.append("%s %s" % [String(k).replace("_", " ").capitalize(), signed(int(sk[k]))])
	if not skills.is_empty():
		props.append(_prop("Skills", ", ".join(skills)))
	for pair: Array in [["damage_vulnerabilities", "Damage Vulnerabilities"], ["damage_resistances", "Damage Resistances"], ["damage_immunities", "Damage Immunities"], ["condition_immunities", "Condition Immunities"]]:
		var list: Array = e.get(pair[0], [])
		if not list.is_empty():
			var words: Array[String] = []
			for x: Variant in list:
				words.append(String(RESIST_WORDS.get(String(x), String(x))))
			props.append(_prop(pair[1], "; ".join(words) if words.size() > 1 and words.any(func(w: String) -> bool: return w.contains(",")) else ", ".join(words)))
	if not String(e.get("damage_notes", "")).is_empty():
		props.append(_prop("Damage Notes", String(e["damage_notes"])))
	var senses: Dictionary = e.get("senses", {})
	var sense_bits: Array[String] = []
	for k: String in ["blindsight", "darkvision", "tremorsense", "truesight"]:
		if int(senses.get(k, 0)) > 0:
			sense_bits.append("%s %d ft.%s" % [k, int(senses[k]), " (blind beyond this radius)" if k == "blindsight" and bool(senses.get("blind_beyond", false)) else ""])
	sense_bits.append("passive Perception %d" % int(senses.get("passive_perception", 10)))
	props.append(_prop("Senses", ", ".join(sense_bits)))
	props.append(_prop("Languages", String(e.get("languages", "—"))))
	props.append(_prop("Challenge", "%s (%s XP)" % [e.get("cr", "?"), _thousands(int(e.get("xp", 0)))]))
	lines.append("\n".join(props))
	if not (e.get("traits", []) as Array).is_empty():
		lines.append("")
		for t: Variant in e["traits"]:
			lines.append(_named(t))
	for group: Array in [["actions", "Actions"], ["bonus_actions", "Bonus Actions"], ["reactions", "Reactions"]]:
		var acts: Array = e.get(group[0], [])
		if acts.is_empty():
			continue
		lines.append("")
		lines.append(_heading(group[1], h))
		for a: Variant in acts:
			lines.append(_action(a))
	var legendary: Variant = e.get("legendary_actions")
	if legendary is Dictionary:
		var ld: Dictionary = legendary
		lines.append("")
		lines.append(_heading("Legendary Actions", h))
		if not String(ld.get("text", "")).is_empty():
			lines.append(_esc(String(ld["text"])))
		for a: Variant in ld.get("actions", []):
			var ad: Dictionary = a
			var cost := int(ad.get("cost", 1))
			lines.append("[b]%s%s.[/b] %s" % [_esc(String(ad.get("name", ""))), (" (Costs %d Actions)" % cost) if cost > 1 else "", _esc(String(ad.get("text", "")))])
	return "\n".join(lines)


static func _action(a: Variant) -> String:
	var ad: Dictionary = a
	var name := String(ad.get("name", ""))
	if ad.has("recharge"):
		var r := String(ad["recharge"])
		name += " (Recharge %s)" % r if r.contains("-") or r.is_valid_int() else " (Recharges after a %s)" % r.replace("_", " ").capitalize()
	elif ad.has("uses"):
		var u: Dictionary = ad["uses"]
		name += " (%d/%s)" % [int(u.get("count", 1)), "Day" if String(u.get("per", "day")) == "day" else String(u["per"]).replace("_", " ").capitalize()]
	return "[b][i]%s.[/i][/b] %s" % [_esc(name), _esc(String(ad.get("text", "")))]


static func _spell(e: Dictionary, h: String) -> String:
	var lines: Array[String] = []
	lines.append(_prop("Casting Time", casting_time_text(e) + ((", " + String(e["reaction_trigger"])) if e.has("reaction_trigger") else "")))
	lines.append(_prop("Range", range_text(e)))
	var comp := components_short(e)
	var c: Dictionary = e.get("components", {})
	if bool(c.get("m", false)) and not String(c.get("material", "")).is_empty():
		comp += " (%s)" % String(c["material"])
	lines.append(_prop("Components", comp))
	lines.append(_prop("Duration", duration_text(e)))
	lines.append("")
	lines.append(_esc(String(e.get("summary", ""))))
	var mech: Array[String] = []
	if e.get("attack") is String:
		mech.append("%s spell attack" % String(e["attack"]).replace("_spell", "").capitalize())
	if e.get("save") is Dictionary:
		var s: Dictionary = e["save"]
		var ability_name := String(ABILITY_FULL.get(String(s.get("ability", "")), ""))
		var on_success := String(s.get("on_success", "none")).replace("none", "no effect")
		mech.append("%s save (%s on a success)" % [ability_name, on_success])
	for d: Variant in e.get("damage", []):
		var dd: Dictionary = d
		var n := int(dd.get("instances", 1))
		mech.append("%s%s %s damage" % [("%d × " % n) if n > 1 else "", dd.get("formula", ""), dd.get("type", "")])
	if e.get("healing") is String:
		mech.append("heals %s" % String(e["healing"]).replace("@mod", "your spellcasting modifier"))
	if not mech.is_empty():
		lines.append("")
		lines.append(_prop("Effect", "; ".join(mech)))
	var sc: Variant = e.get("scaling")
	if sc is Dictionary:
		var sd: Dictionary = sc
		match String(sd.get("kind", "")):
			"cantrip":
				lines.append(_prop("Cantrip Upgrade", "+%s at 5th, 11th and 17th level" % sd.get("formula", "")))
			"slot":
				lines.append(_prop("At Higher Levels", "+%s per slot level above %s" % [sd.get("formula", ""), ordinal(int(e.get("level", 1)))]))
	if not String(e.get("higher_levels", "")).is_empty():
		lines.append(_prop("At Higher Levels" if not (sc is Dictionary and String((sc as Dictionary).get("kind", "")) == "slot") else "Note", String(e["higher_levels"])))
	var classes: Array[String] = []
	for cl: Variant in e.get("classes", []):
		classes.append(String(cl).capitalize())
	lines.append("")
	lines.append("[color=#%s]Classes: %s[/color]" % [UiTokens.TEXT_MUTED.to_html(false), ", ".join(classes)])
	return "\n".join(lines)


static func _item(e: Dictionary, h: String, lib: ContentLibrary) -> String:
	var lines: Array[String] = []
	lines.append(_prop("Cost", cost_text(e.get("cost"))) + "     " + _prop("Weight", weight_text(e.get("weight", 0))))
	match String(e.get("kind", "")):
		"weapon":
			if e.get("damage") is Dictionary:
				var d: Dictionary = e["damage"]
				lines.append(_prop("Damage", "%s %s" % [d.get("formula", ""), d.get("type", "")]))
			var props: Array[String] = []
			for p: Variant in e.get("properties", []):
				var t := String(p).replace("_", "-")
				if String(p) == "versatile":
					t += " (%s)" % e.get("versatile", "")
				if (String(p) == "thrown" or String(p) == "ammunition") and e.has("range"):
					t += " (range %d/%d)" % [int((e["range"] as Dictionary)["normal"]), int((e["range"] as Dictionary)["long"])]
				props.append(t)
			lines.append(_prop("Properties", ", ".join(props) if not props.is_empty() else "—"))
			if e.has("special"):
				lines.append(_prop("Special", String(e["special"])))
		"armor":
			lines.append(_prop("Armor Class", armor_ac_text(e)))
			if int(e.get("str_requirement", 0)) > 0:
				lines.append(_prop("Strength", "%d" % int(e["str_requirement"])))
			lines.append(_prop("Stealth", "Disadvantage" if bool(e.get("stealth_disadvantage", false)) else "—"))
			if e.has("don"):
				lines.append(_prop("Don / Doff", "%s / %s" % [e["don"], e.get("doff", "")]))
		"pack":
			lines.append("")
			lines.append(_heading("Contents", h))
			for p: Variant in e.get("contents", []):
				var pd: Dictionary = p
				var item := lib.get_entry("item", String(pd["item"])) if lib != null else {}
				var nm := String(item.get("name", String(pd["item"]).replace("_", " ")))
				lines.append("• %s%s" % [("%d × " % int(pd.get("qty", 1))) if int(pd.get("qty", 1)) > 1 else "", _esc(nm)])
		"ammunition":
			lines.append(_prop("Sold in bundles of", str(int(e.get("bundle", 1)))))
	var blurb := String(e.get("summary", ""))
	# Weapon and armor summaries often just restate the stat lines above; skip those.
	if not blurb.is_empty() and not blurb.to_lower().begins_with(subtitle("item", e).to_lower()):
		lines.append("")
		lines.append(_esc(blurb))
	return "\n".join(lines)


static func _class(e: Dictionary, h: String, lib: ContentLibrary) -> String:
	var lines: Array[String] = [_esc(String(e.get("summary", ""))), ""]
	var saves: Array[String] = []
	for s: Variant in e.get("saving_throws", []):
		saves.append(String(ABILITY_FULL.get(String(s), s)))
	lines.append(_prop("Hit Points", "d%d per level; %d + Con at 1st level" % [int(e.get("hit_die", 8)), int(e.get("hit_die", 8))]))
	lines.append(_prop("Saving Throws", ", ".join(saves)))
	lines.append(_prop("Armor", ", ".join(PackedStringArray(e.get("armor_proficiencies", []))) if not (e.get("armor_proficiencies", []) as Array).is_empty() else "none"))
	lines.append(_prop("Weapons", ", ".join(PackedStringArray(e.get("weapon_proficiencies", []))).replace("_", " ")))
	var sk: Dictionary = e.get("skill_choices", {})
	lines.append(_prop("Skills", "choose %d from %s" % [int(sk.get("choose", 2)), ", ".join(PackedStringArray(sk.get("from", []))).replace("_", " ")]))
	var sc: Variant = e.get("spellcasting")
	if sc is Dictionary:
		var scd: Dictionary = sc
		var cast_ability := String(ABILITY_FULL.get(String(scd["ability"]), ""))
		lines.append(_prop("Spellcasting", "%s, %s caster (%s)" % [cast_ability, scd.get("progression", ""), scd.get("preparation", "")]))
	lines.append("")
	lines.append(_heading("Features", h))
	var by_level := {}
	for f: Variant in e.get("features", []):
		var fd: Dictionary = f
		var lvl := int(fd.get("level", 1))
		if not by_level.has(lvl):
			by_level[lvl] = []
		(by_level[lvl] as Array).append(fd)
	var levels := by_level.keys()
	levels.sort()
	for lvl: Variant in levels:
		for fd: Variant in by_level[lvl]:
			var f: Dictionary = fd
			var detail := "" if int(lvl) > 5 else " " + _esc(String(f.get("summary", "")))
			lines.append("[b]%s[/b]  [b][i]%s.[/i][/b]%s" % [ordinal(int(lvl)), _esc(String(f.get("name", ""))), detail])
	return "\n".join(lines)


static func _origin(type: String, e: Dictionary, h: String) -> String:
	var lines: Array[String] = [_esc(String(e.get("summary", "")))]
	if type == "race" or type == "subrace":
		lines.append("")
		var bonus := ability_bonus_text(e.get("ability_bonuses", {}))
		if e.get("ability_choices") is Dictionary:
			var ch: Dictionary = e["ability_choices"]
			bonus += ("; " if not bonus.is_empty() else "") + "+%d to %d other abilities of your choice" % [int(ch.get("amount", 1)), int(ch.get("choose", 1))]
		if not bonus.is_empty():
			lines.append(_prop("Ability Score Increase", bonus))
		if e.has("speed"):
			lines.append(_prop("Speed", speed_text(e["speed"])))
		if e.has("languages"):
			var langs: Array[String] = []
			for l: Variant in e["languages"]:
				langs.append(String(l).replace("_", " ").capitalize())
			var extra := int(e.get("language_choices", 0))
			lines.append(_prop("Languages", ", ".join(langs) + ((" + %d of your choice" % extra) if extra > 0 else "")))
	var traits: Array = e.get("traits", e.get("features", []))
	if not traits.is_empty():
		lines.append("")
		lines.append(_heading("Features" if type == "subclass" else "Traits", h))
		for t: Variant in traits:
			var td: Dictionary = t
			var prefix := ("[b]%s[/b]  " % ordinal(int(td["level"]))) if td.has("level") else ""
			lines.append(prefix + "[b][i]%s.[/i][/b] %s" % [_esc(String(td.get("name", ""))), _esc(String(td.get("summary", td.get("text", ""))))])
	return "\n".join(lines)


static func _background(e: Dictionary, h: String) -> String:
	var lines: Array[String] = [_esc(String(e.get("summary", ""))), ""]
	var sk: Array[String] = []
	for s: Variant in e.get("skill_proficiencies", []):
		sk.append(String(s).replace("_", " ").capitalize())
	lines.append(_prop("Skill Proficiencies", ", ".join(sk)))
	if int(e.get("language_choices", 0)) > 0:
		lines.append(_prop("Languages", "%d of your choice" % int(e["language_choices"])))
	if e.get("feature") is Dictionary:
		lines.append("")
		lines.append(_heading("Feature", h))
		lines.append(_named(e["feature"]))
	return "\n".join(lines)


static func _named(t: Variant) -> String:
	var td: Dictionary = t
	return "[b][i]%s.[/i][/b] %s" % [_esc(String(td.get("name", ""))), _esc(String(td.get("text", td.get("summary", ""))))]


static func _prop(label: String, value: String) -> String:
	return "[b]%s[/b] %s" % [label, _esc(value)]


static func _heading(text: String, hex: String) -> String:
	return "[font_size=%d][color=#%s]%s[/color][/font_size]" % [UiTokens.SIZE_LARGE, hex, text]


static func _esc(text: String) -> String:
	return text.replace("[", "[lb]")


static func _thousands(n: int) -> String:
	if n < 1000:
		return str(n)
	return "%d,%03d" % [n / 1000, n % 1000]
