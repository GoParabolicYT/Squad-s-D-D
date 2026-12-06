class_name CharacterImport
extends RefCounted
## Characters made outside Lantern, from files the user saved (nothing is ever fetched from the internet):
## - D&D Beyond character JSON (what a character's public share link gives from D&D Beyond's character
##   service: {"data": {...}} or the bare character);
## - the official 5e fillable PDF sheet (D&D Beyond's "Export to PDF" or the WotC form): the AcroForm
##   fields' names and values, read straight from the PDF (plain and FlateDecode object streams);
## - Lantern's simple import template (TEMPLATE below), for copying any other sheet by hand;
## - and Lantern's own character files, handed to CharacterIO as before.
##
## Pure functions: bytes, text or a Dictionary in, Result out. Value: {"format", "character" ({"sheet",
## "meta"}, ready for character.import as CharacterIO export data via export_data()), "warnings" (what didn't
## come over, in plain words), "preview" (name, class line, level, scores, HP, AC)}.
##
## Every format becomes one "draft" (final scores, HP, AC, class names...), then build() turns names into
## Lantern's library ids where they exist and fits the numbers: base scores are set so Lantern's own maths
## (race bonuses included) lands on the imported totals, and HP/AC that Lantern works out differently get a
## DM override with the reason, so the sheet, rolls and tokens use the imported numbers and can still
## explain them. Unknown classes, races and backgrounds keep their names; unknown items come over as named
## trinkets (no rules); unknown spells, feats and subclasses go into the sheet's notes.

const MAX_BYTES := 16 * 1024 * 1024
const AB_LONG := {"strength": "str", "dexterity": "dex", "constitution": "con", "intelligence": "int", "wisdom": "wis", "charisma": "cha"}
const DDB_STAT := {1: "str", 2: "dex", 3: "con", 4: "int", 5: "wis", 6: "cha"}
const DDB_ALIGN := {1: "Lawful Good", 2: "Neutral Good", 3: "Chaotic Good", 4: "Lawful Neutral", 5: "Neutral", 6: "Chaotic Neutral", 7: "Lawful Evil", 8: "Neutral Evil", 9: "Chaotic Evil"}
const SKILLS := ["acrobatics", "animal_handling", "arcana", "athletics", "deception", "history", "insight", "intimidation", "investigation", "medicine", "nature", "perception", "performance", "persuasion", "religion", "sleight_of_hand", "stealth", "survival"]
const SKILL_AB := {"acrobatics": "dex", "animal_handling": "wis", "arcana": "int", "athletics": "str", "deception": "cha", "history": "int", "insight": "wis", "intimidation": "cha", "investigation": "int", "medicine": "wis", "nature": "int", "perception": "wis", "performance": "cha", "persuasion": "cha", "religion": "int", "sleight_of_hand": "dex", "stealth": "dex", "survival": "wis"}
## PDF skill field names (lowercased, letters and digits only) -> skill id.
const PDF_SKILL := {"acrobatics": "acrobatics", "animal": "animal_handling", "animalhandling": "animal_handling", "arcana": "arcana", "athletics": "athletics", "deception": "deception", "history": "history", "insight": "insight", "intimidation": "intimidation", "investigation": "investigation", "medicine": "medicine", "nature": "nature", "perception": "perception", "performance": "performance", "persuasion": "persuasion", "religion": "religion", "sleightofhand": "sleight_of_hand", "stealth": "stealth", "survival": "survival"}
const FORMAT_LABELS := {"ddb": "D&D Beyond character data", "pdf": "a 5e PDF character sheet", "template": "Lantern's import template", "lantern": "a Lantern character file"}

## Lantern's simple import template: fill it in from any sheet (Roll20, paper...) and import it. Scores are
## the final ones on your sheet (race bonuses included). Anything left out is simply skipped.
const TEMPLATE := """{
  "lantern_template": 1,
  "name": "Rowan Ashby",
  "race": "Human",
  "subrace": "",
  "background": "Acolyte",
  "alignment": "Neutral Good",
  "classes": [{"name": "Fighter", "level": 3, "subclass": "Champion"}],
  "abilities": {"str": 16, "dex": 14, "con": 14, "int": 10, "wis": 12, "cha": 8},
  "hp_max": 28,
  "hp_current": 28,
  "ac": 16,
  "speed": 30,
  "saves": ["str", "con"],
  "skills": ["athletics", "perception"],
  "expertise": [],
  "languages": ["Common"],
  "inventory": [{"name": "Longsword", "qty": 1, "equipped": true}, "Backpack"],
  "spells": [],
  "feats": [],
  "coins": {"gp": 10},
  "xp": 900,
  "notes": ""
}"""


# ------------------------------------------------------------------------------------------------ entry points

## A saved file's bytes (format from the content; the file name only helps the error message).
static func from_bytes(bytes: PackedByteArray, file_name: String = "") -> Result:
	if bytes.is_empty():
		return Result.fail(&"empty", "That file is empty.")
	if bytes.size() > MAX_BYTES:
		return Result.fail(&"too_big", "That file is too big to be a character sheet (over 16 MB).")
	if bytes.size() >= 5 and bytes.slice(0, 5).get_string_from_ascii() == "%PDF-":
		var f := pdf_fields(bytes)
		if not f.ok:
			return f
		return _finish("pdf", draft_from_pdf(f.value))
	var text := bytes.get_string_from_utf8()
	if text.strip_edges().is_empty():
		return Result.fail(&"not_character", "%s doesn't look like a character sheet." % (file_name.get_file() if not file_name.is_empty() else "That file"))
	return from_text(text)


## JSON text (pasted or read from a file).
static func from_text(text: String) -> Result:
	var t := text.strip_edges()
	if t.begins_with("﻿"):
		t = t.substr(1)
	if not t.begins_with("{"):
		return Result.fail(&"not_character", "That isn't a character file Lantern can read. Use D&D Beyond's character data (.json), a 5e PDF sheet, Lantern's import template or a Lantern character file.")
	var parsed := JsonUtil.parse(t)
	if not parsed.ok or not (parsed.value is Dictionary):
		return Result.fail(&"not_json", "That file couldn't be read as JSON (it may be cut short or not a character file).")
	return from_data(parsed.value)


static func from_data(raw: Dictionary) -> Result:
	var d := raw
	if d.get("data") is Dictionary and _looks_ddb(d["data"]):
		d = d["data"]
	if _looks_ddb(d):
		return _finish("ddb", draft_from_ddb(d))
	if d.has("lantern_template") or (d.get("abilities") is Dictionary and (d.get("class") is String or _classes_by_name(d))):
		return _finish("template", draft_from_template(d))
	if String(d.get("kind", "")) == CharacterIO.KIND or d.has("abilities") or d.has("classes"):
		var r := CharacterIO.from_export(d)
		if not r.ok:
			return r
		var rec: Dictionary = r.value
		return Result.success({"format": "lantern", "character": rec, "warnings": [], "preview": preview(rec)})
	if d.get("success") == false or (d.has("message") and not d.has("data")):
		return Result.fail(&"ddb_error", "That file is D&D Beyond's answer without a character in it. Check the character's privacy is set to Public, then save the character data again.")
	return Result.fail(&"not_character", "That JSON isn't a character Lantern recognises (D&D Beyond character data, Lantern's import template or a Lantern character file).")


## The import as CharacterIO export data, for character.import {"data": ...}.
static func export_data(value: Dictionary) -> Dictionary:
	var rec: Dictionary = value.get("character", {})
	return {"kind": CharacterIO.KIND, "format": CharacterIO.FORMAT, "record": {"sheet": (rec.get("sheet", {}) as Dictionary).duplicate(true), "meta": (rec.get("meta", {}) as Dictionary).duplicate(true)}}


## What the preview card shows: {"name", "class_line", "level", "scores" {ab: int}, "hp", "ac"}.
static func preview(rec: Dictionary) -> Dictionary:
	var sheet: Dictionary = rec.get("sheet", {})
	var derived := RulesAdapter.derive(sheet)
	var scores := {}
	for ab: String in CharacterData.ABILITIES:
		var row: Variant = (derived.get("abilities", {}) as Dictionary).get(ab)
		scores[ab] = (row["score"] as Breakdown).total() if row is Dictionary and row.get("score") is Breakdown else int((sheet.get("abilities", {}) as Dictionary).get(ab, 10))
	var bits: Array[String] = []
	for cv: Variant in sheet.get("classes", []):
		var c: Dictionary = cv
		bits.append("%s %d" % [RulesAdapter.name_of("class", String(c.get("id", ""))), int(c.get("level", 1))])
	var ac: Variant = derived.get("ac")
	return {"name": String(sheet.get("name", "")), "class_line": " / ".join(bits) if not bits.is_empty() else "no class",
		"level": CharacterData.total_level(sheet), "scores": scores, "hp": CharacterOps.hp_max(derived),
		"ac": (ac as Breakdown).total() if ac is Breakdown else 10}


static func _finish(format: String, draft: Dictionary) -> Result:
	var built := build(draft, String(FORMAT_LABELS.get(format, format)))
	if not built.ok:
		return built
	var v: Dictionary = built.value
	var rec := {"sheet": v["sheet"], "meta": v["meta"]}
	return Result.success({"format": format, "character": rec, "warnings": v["warnings"], "preview": preview(rec)})


static func _looks_ddb(d: Variant) -> bool:
	if not (d is Dictionary):
		return false
	var dd: Dictionary = d
	return dd.get("stats") is Array and (dd.has("baseHitPoints") or dd.get("classes") is Array and not _classes_by_name(dd) and dd.has("modifiers"))


static func _classes_by_name(d: Dictionary) -> bool:
	var cs: Variant = d.get("classes")
	if not (cs is Array) or (cs as Array).is_empty() or not ((cs as Array)[0] is Dictionary):
		return false
	var c0: Dictionary = (cs as Array)[0]
	return c0.has("name") and not c0.has("id") and not c0.has("definition")


# ------------------------------------------------------------------------------------------------ D&D Beyond JSON

static func draft_from_ddb(d: Dictionary) -> Dictionary:
	var dr := _empty_draft()
	dr["name"] = _s(d.get("name"))
	var race: Dictionary = _dict(d.get("race"))
	dr["race"] = _first([race.get("baseRaceName"), race.get("baseName"), race.get("fullName")])
	if bool(race.get("isSubRace", false)):
		dr["subrace"] = _s(race.get("fullName"))
	var bg: Dictionary = _dict(d.get("background"))
	dr["background"] = _first([_dict(bg.get("definition")).get("name"), _dict(bg.get("customBackground")).get("name")])
	var align: Variant = d.get("alignmentId")
	if align is int or align is float:
		dr["alignment"] = String(DDB_ALIGN.get(int(align), ""))
	# classes, starting class first
	var rows: Array = []
	for cv: Variant in _arr(d.get("classes")):
		var c: Dictionary = _dict(cv)
		var row := {"name": _s(_dict(c.get("definition")).get("name")), "level": int(_num(c.get("level"), 1)),
			"subclass": _s(_dict(c.get("subclassDefinition")).get("name"))}
		if bool(c.get("isStartingClass", false)):
			rows.push_front(row)
		else:
			rows.append(row)
	dr["classes"] = rows
	var total := 0
	for r: Dictionary in rows:
		total += int(r["level"])
	# equipped item ids (item modifiers only count for equipped items)
	var equipped_ids := {}
	for iv: Variant in _arr(d.get("inventory")):
		var it: Dictionary = _dict(iv)
		if bool(it.get("equipped", false)):
			equipped_ids[str(_dict(it.get("definition")).get("id", ""))] = true
	# modifiers
	var bonus := {}
	var floor_set := {}
	var hp_per_level := 0
	for bucket: Variant in _dict(d.get("modifiers")):
		for mv: Variant in _arr(_dict(d.get("modifiers"))[bucket]):
			var m: Dictionary = _dict(mv)
			if String(bucket) == "item" and m.has("componentId") and not equipped_ids.has(str(m.get("componentId"))):
				continue
			var type := _s(m.get("type"))
			var sub := _s(m.get("subType"))
			var val := int(_num(m.get("value"), _num(m.get("fixedValue"), 0)))
			if sub.ends_with("-score") and AB_LONG.has(sub.trim_suffix("-score")):
				var ab: String = AB_LONG[sub.trim_suffix("-score")]
				if type == "bonus":
					bonus[ab] = int(bonus.get(ab, 0)) + val
				elif type == "set":
					floor_set[ab] = maxi(int(floor_set.get(ab, 0)), val)
			elif type == "bonus" and sub == "hit-points-per-level":
				hp_per_level += val
			elif type == "proficiency" and sub.ends_with("-saving-throws") and AB_LONG.has(sub.trim_suffix("-saving-throws")):
				_add_unique(dr["saves"], AB_LONG[sub.trim_suffix("-saving-throws")])
			elif (type == "proficiency" or type == "expertise") and SKILLS.has(sub.replace("-", "_")):
				_add_unique(dr["skills"], sub.replace("-", "_"))
				if type == "expertise":
					_add_unique(dr["expertise"], sub.replace("-", "_"))
			elif type == "language":
				_add_unique(dr["languages"], _first([m.get("friendlySubtypeName"), sub]))
	# scores: override, else base + bonus + modifiers (a "set" is a floor)
	for id: Variant in DDB_STAT:
		var ab: String = DDB_STAT[id]
		var over := _stat(d.get("overrideStats"), int(id))
		var score: int
		if over > 0:
			score = over
		else:
			score = maxi(_stat(d.get("stats"), int(id)), 1) + maxi(_stat(d.get("bonusStats"), int(id)), 0) + int(bonus.get(ab, 0))
			score = maxi(score, int(floor_set.get(ab, 0)))
		dr["scores"][ab] = score
	var con_mod := floori((int(dr["scores"]["con"]) - 10) / 2.0)
	var over_hp: Variant = d.get("overrideHitPoints")
	if over_hp is int or over_hp is float:
		dr["hp_max"] = int(over_hp)
	elif d.has("baseHitPoints"):
		dr["hp_max"] = int(_num(d.get("baseHitPoints"), 0)) + int(_num(d.get("bonusHitPoints"), 0)) + (con_mod + hp_per_level) * maxi(total, 1)
	if int(dr["hp_max"]) > 0:
		dr["hp_current"] = int(dr["hp_max"]) - int(_num(d.get("removedHitPoints"), 0))
	dr["hp_temp"] = int(_num(d.get("temporaryHitPoints"), 0))
	# inventory
	for iv: Variant in _arr(d.get("inventory")):
		var it: Dictionary = _dict(iv)
		var n := _s(_dict(it.get("definition")).get("name"))
		if not n.is_empty():
			dr["items"].append({"name": n, "qty": int(_num(it.get("quantity"), 1)), "equipped": bool(it.get("equipped", false))})
	# spells: class lists, then race/class/feat/background grants; item spells stay with their item
	for cs: Variant in _arr(d.get("classSpells")):
		for sv: Variant in _arr(_dict(cs).get("spells")):
			_ddb_spell(dr, _dict(sv))
	var granted: Dictionary = _dict(d.get("spells"))
	for k: String in ["race", "class", "feat", "background"]:
		for sv: Variant in _arr(granted.get(k)):
			_ddb_spell(dr, _dict(sv))
	if not _arr(granted.get("item")).is_empty():
		dr["unmapped"].append("Spells cast from items (they stay with the item: use them from its description).")
	for fv: Variant in _arr(d.get("feats")):
		_add_unique(dr["feats"], _s(_dict(_dict(fv).get("definition")).get("name")))
	var cur: Dictionary = _dict(d.get("currencies"))
	for k: String in ["cp", "sp", "ep", "gp", "pp"]:
		dr["coins"][k] = maxi(int(_num(cur.get(k), 0)), 0)
	dr["xp"] = int(_num(d.get("currentXp"), 0))
	dr["inspiration"] = bool(d.get("inspiration", false))
	var traits: Dictionary = _dict(d.get("traits"))
	var notes: Dictionary = _dict(d.get("notes"))
	dr["details"] = {"personality_traits": _s(traits.get("personalityTraits")), "ideals": _s(traits.get("ideals")),
		"bonds": _s(traits.get("bonds")), "flaws": _s(traits.get("flaws")), "appearance": _s(traits.get("appearance")),
		"backstory": _s(notes.get("backstory")), "age": _s(d.get("age")), "height": _s(d.get("height")), "weight": _s(d.get("weight"))}
	dr["bio"] = {"allies": _s(notes.get("allies")), "organizations": _s(notes.get("organizations"))}
	var extra: Array[String] = []
	for k: String in ["personalPossessions", "otherHoldings", "enemies", "otherNotes"]:
		if not _s(notes.get(k)).is_empty():
			extra.append("%s: %s" % [k.capitalize(), _s(notes.get(k))])
	for k: String in ["hair", "eyes", "skin", "gender", "faith"]:
		if not _s(d.get(k)).is_empty():
			extra.append("%s: %s" % [k.capitalize(), _s(d.get(k))])
	dr["notes"] = "\n".join(extra)
	if not _s(_dict(d.get("decorations")).get("avatarUrl")).is_empty():
		dr["unmapped"].append("The portrait (it's a web link, and Lantern never downloads from the internet: pick a look on the sheet).")
	if not _arr(_dict(d.get("actions")).get("class")).is_empty() or not _arr(d.get("customActions")).is_empty() or not _dict(d.get("options")).is_empty():
		dr["unmapped"].append("Feature choices (fighting style and the like) and custom actions: set them on the sheet.")
	dr["unmapped"].append("Armor class isn't in D&D Beyond's file: Lantern worked it out from the armor it recognises, so check it.")
	return dr


static func _ddb_spell(dr: Dictionary, s: Dictionary) -> void:
	var def: Dictionary = _dict(s.get("definition"))
	var n := _s(def.get("name"))
	if n.is_empty():
		return
	var prepared := bool(s.get("prepared", false)) or bool(s.get("alwaysPrepared", false)) or int(_num(def.get("level"), 1)) == 0
	for e: Dictionary in dr["spells"]:
		if String(e["name"]).to_lower() == n.to_lower():
			e["prepared"] = bool(e["prepared"]) or prepared
			return
	dr["spells"].append({"name": n, "prepared": prepared})


static func _stat(list: Variant, id: int) -> int:
	for v: Variant in _arr(list):
		var e: Dictionary = _dict(v)
		if int(_num(e.get("id"), -1)) == id:
			return int(_num(e.get("value"), 0))
	return 0


# ------------------------------------------------------------------------------------------------ the import template

static func draft_from_template(d: Dictionary) -> Dictionary:
	var dr := _empty_draft()
	dr["name"] = _s(d.get("name"))
	dr["race"] = _s(d.get("race", d.get("species")))
	dr["subrace"] = _s(d.get("subrace"))
	dr["background"] = _s(d.get("background"))
	dr["alignment"] = _s(d.get("alignment"))
	if d.get("class") is String:
		dr["classes"] = [{"name": _s(d["class"]), "level": int(_num(d.get("level"), 1)), "subclass": _s(d.get("subclass"))}]
	else:
		for cv: Variant in _arr(d.get("classes")):
			var c: Dictionary = _dict(cv)
			dr["classes"].append({"name": _s(c.get("name")), "level": int(_num(c.get("level"), 1)), "subclass": _s(c.get("subclass"))})
	var ab_in: Dictionary = _dict(d.get("abilities"))
	for k: Variant in ab_in:
		var key := String(k).to_lower()
		var ab: String = AB_LONG.get(key, key.left(3))
		if CharacterData.ABILITIES.has(ab):
			dr["scores"][ab] = int(_num(ab_in[k], 10))
	dr["hp_max"] = int(_num(d.get("hp_max"), -1))
	dr["hp_current"] = int(_num(d.get("hp_current"), -1))
	dr["ac"] = int(_num(d.get("ac"), -1))
	dr["speed"] = int(_num(d.get("speed"), -1))
	for sv: Variant in _arr(d.get("saves")):
		var key := _s(sv).to_lower()
		var ab: String = AB_LONG.get(key, key.left(3))
		if CharacterData.ABILITIES.has(ab):
			_add_unique(dr["saves"], ab)
	for k: String in ["skills", "expertise"]:
		for sv: Variant in _arr(d.get(k)):
			var sk := _slug(_s(sv))
			if SKILLS.has(sk):
				_add_unique(dr[k], sk)
				if k == "expertise":
					_add_unique(dr["skills"], sk)
	for lv: Variant in _arr(d.get("languages")):
		_add_unique(dr["languages"], _s(lv))
	for iv: Variant in _arr(d.get("inventory")):
		if iv is Dictionary:
			dr["items"].append({"name": _s((iv as Dictionary).get("name")), "qty": int(_num((iv as Dictionary).get("qty"), 1)), "equipped": bool((iv as Dictionary).get("equipped", false))})
		elif iv is String:
			dr["items"].append({"name": iv, "qty": 1, "equipped": false})
	for sv: Variant in _arr(d.get("spells")):
		dr["spells"].append({"name": _s(sv), "prepared": true})
	for fv: Variant in _arr(d.get("feats")):
		_add_unique(dr["feats"], _s(fv))
	var coins: Dictionary = _dict(d.get("coins", d.get("currency")))
	for k: String in ["cp", "sp", "ep", "gp", "pp"]:
		dr["coins"][k] = maxi(int(_num(coins.get(k), 0)), 0)
	dr["xp"] = int(_num(d.get("xp"), 0))
	dr["notes"] = _s(d.get("notes"))
	return dr


# ------------------------------------------------------------------------------------------------ PDF sheet

static func draft_from_pdf(raw_fields: Dictionary) -> Dictionary:
	var f := {}
	for k: Variant in raw_fields:
		f[_key(String(k))] = String(raw_fields[k]).strip_edges()
	var dr := _empty_draft()
	dr["name"] = String(f.get("charactername", ""))
	var race := String(f.get("race", ""))
	dr["race"] = race
	if race.contains(" ") and not RulesAdapter.entry("subrace", _resolve("subrace", race)).is_empty():
		dr["subrace"] = race
		dr["race"] = String(RulesAdapter.entry("subrace", _resolve("subrace", race)).get("race", race))
	dr["background"] = String(f.get("background", ""))
	dr["alignment"] = String(f.get("alignment", ""))
	var re := RegEx.create_from_string("([A-Za-z][A-Za-z' -]*?)\\s*(?:\\(([^)]*)\\))?\\s+(\\d{1,2})")
	for m: RegExMatch in re.search_all(String(f.get("classlevel", ""))):
		dr["classes"].append({"name": m.get_string(1).strip_edges(), "level": m.get_string(3).to_int(), "subclass": m.get_string(2).strip_edges()})
	var level := 0
	for c: Dictionary in dr["classes"]:
		level += int(c["level"])
	for ab: String in CharacterData.ABILITIES:
		if _int_in(String(f.get(ab, ""))) != null:
			dr["scores"][ab] = int(_int_in(String(f[ab])))
	for k: String in ["hpmax", "hpcurrent", "hptemp", "ac", "speed", "xp", "experiencepoints"]:
		var v: Variant = _int_in(String(f.get(k, "")))
		if v == null:
			continue
		match k:
			"hpmax": dr["hp_max"] = v
			"hpcurrent": dr["hp_current"] = v
			"hptemp": dr["hp_temp"] = maxi(int(v), 0)
			"ac": dr["ac"] = v
			"speed": dr["speed"] = v
			_: dr["xp"] = maxi(int(v), 0)
	var pb: Variant = _int_in(String(f.get("profbonus", "")))
	var prof: int = int(pb) if pb != null and int(pb) > 0 else 2 + floori((maxi(level, 1) - 1) / 4.0)
	var mod := func(ab: String) -> int: return floori((int(dr["scores"][ab]) - 10) / 2.0)
	# proficiency from the printed bonuses (the checkbox names differ between sheets; the numbers don't)
	for long: String in AB_LONG:
		var v: Variant = _int_in(String(f.get("st" + long, "")))
		if v != null and int(v) - int(mod.call(AB_LONG[long])) >= prof:
			_add_unique(dr["saves"], AB_LONG[long])
	for k: String in PDF_SKILL:
		var v: Variant = _int_in(String(f.get(k, "")))
		if v == null:
			continue
		var sk: String = PDF_SKILL[k]
		var extra := int(v) - int(mod.call(SKILL_AB[sk]))
		if extra >= prof:
			_add_unique(dr["skills"], sk)
		if extra >= prof * 2:
			_add_unique(dr["expertise"], sk)
	for k: String in ["cp", "sp", "ep", "gp", "pp"]:
		var v: Variant = _int_in(String(f.get(k, "")))
		dr["coins"][k] = maxi(int(v), 0) if v != null else 0
	for k: String in ["wpnname", "wpnname2", "wpnname3"]:
		if not String(f.get(k, "")).is_empty():
			dr["items"].append({"name": String(f[k]), "qty": 1, "equipped": true, "loose": true})
	for line: String in String(f.get("equipment", "")).replace(",", "\n").split("\n", false):
		var n := line.strip_edges()
		if not n.is_empty():
			dr["items"].append({"name": n, "qty": 1, "equipped": false, "loose": true})
	var spells: Array[String] = []
	for k: Variant in f:
		if String(k).begins_with("spells") and not String(f[k]).is_empty():
			spells.append(String(f[k]))
	spells.sort()
	for s: String in spells:
		dr["spells"].append({"name": s, "prepared": true, "loose": true})
	dr["details"] = {"personality_traits": String(f.get("personalitytraits", "")), "ideals": String(f.get("ideals", "")),
		"bonds": String(f.get("bonds", "")), "flaws": String(f.get("flaws", "")), "backstory": String(f.get("backstory", "")),
		"age": String(f.get("age", "")), "height": String(f.get("height", "")), "weight": String(f.get("weight", ""))}
	dr["bio"] = {"allies": String(f.get("allies", "")), "organizations": ""}
	var extra_notes: Array[String] = []
	for k: String in ["featuresandtraits", "features", "featurestraits", "proficiencieslang", "treasure"]:
		if not String(f.get(k, "")).is_empty():
			extra_notes.append(String(f[k]))
	dr["notes"] = "\n\n".join(extra_notes)
	dr["unmapped"].append("Features, traits and other proficiencies from the PDF are in the sheet's notes (a PDF only holds them as text).")
	return dr


## The AcroForm field values of a PDF: {field name: text}. Reads plain objects and FlateDecode object
## streams; encrypted PDFs are refused (their text can't be read without decrypting).
static func pdf_fields(bytes: PackedByteArray) -> Result:
	var hex := bytes.hex_encode()
	if _hex_find(hex, "/Encrypt", 0) >= 0:
		return Result.fail(&"pdf_locked", "That PDF is locked (encrypted), so its fields can't be read. Print it to a new PDF without a password, or use D&D Beyond's character data instead.")
	var plain := PackedByteArray()
	var streams: Array[PackedByteArray] = []
	var at := 0
	while true:
		var s := _hex_find(hex, "stream", at)
		if s < 0:
			plain.append_array(bytes.slice(at))
			break
		if s >= 3 and bytes.slice(s - 3, s).get_string_from_ascii() == "end":
			plain.append_array(bytes.slice(at, s + 6))
			at = s + 6
			continue
		plain.append_array(bytes.slice(at, s))
		var data_start := s + 6
		if data_start < bytes.size() and bytes[data_start] == 13:
			data_start += 1
		if data_start < bytes.size() and bytes[data_start] == 10:
			data_start += 1
		var e := _hex_find(hex, "endstream", data_start)
		if e < 0:
			break
		var head := bytes.slice(maxi(at, s - 600), s).get_string_from_ascii()
		var dict_start := head.rfind("obj")
		var dict := head.substr(dict_start) if dict_start >= 0 else head
		var data := bytes.slice(data_start, e)
		var lm := RegEx.create_from_string("/Length\\s+(\\d+)(\\s+\\d+\\s+R)?").search(dict)
		if lm != null and lm.get_string(2).is_empty() and lm.get_string(1).to_int() <= data.size():
			data = data.slice(0, lm.get_string(1).to_int())
		if dict.contains("/ObjStm") or dict.contains("/XRef") == false and dict.contains("/T"):
			if dict.contains("/FlateDecode"):
				var out := data.decompress_dynamic(64 * 1024 * 1024, FileAccess.COMPRESSION_DEFLATE)
				if not out.is_empty():
					streams.append(out)
			elif not dict.contains("/Filter"):
				streams.append(data)
		at = e + 9
	var fields := {}
	_scan_fields(plain, fields)
	for st: PackedByteArray in streams:
		_scan_fields(st, fields)
	if fields.is_empty():
		return Result.fail(&"pdf_no_fields", "That PDF has no fillable fields Lantern can read. It needs to be a fillable 5e character sheet (D&D Beyond's Export to PDF or the official form), not a scan or a flattened print.")
	return Result.success(fields)


## Byte index of `needle` (ASCII) in the bytes whose hex_encode() is `hex`, from byte `from`; -1 if none.
static func _hex_find(hex: String, needle: String, from: int) -> int:
	var h := needle.to_ascii_buffer().hex_encode()
	var i := hex.find(h, from * 2)
	while i >= 0 and i % 2 == 1:
		i = hex.find(h, i + 1)
	return i / 2 if i >= 0 else -1


## Every dictionary in `buf` with a /T (field name) and a text /V (value) goes into `fields`.
static func _scan_fields(buf: PackedByteArray, fields: Dictionary) -> void:
	var i := 0
	var n := buf.size()
	while i < n:
		var c := buf[i]
		if c == 60 and i + 1 < n and buf[i + 1] == 60:  # <<
			var r: Array = _parse(buf, i)
			_collect(r[0], fields)
			i = maxi(int(r[1]), i + 2)
		elif c == 40:  # a string outside a dictionary: skip it whole
			i = int(_parse(buf, i)[1])
		elif c == 37:  # comment
			while i < n and buf[i] != 10 and buf[i] != 13:
				i += 1
		else:
			i += 1


static func _collect(v: Variant, fields: Dictionary) -> void:
	if v is Dictionary:
		var d: Dictionary = v
		if d.get("T") is String and d.get("V") is String and not String(d["V"]).begins_with("/"):
			fields[String(d["T"])] = String(d["V"])
		for k: Variant in d:
			if d[k] is Dictionary or d[k] is Array:
				_collect(d[k], fields)
	elif v is Array:
		for x: Variant in v:
			_collect(x, fields)


## One PDF object from `i`: [value, next index]. Dictionaries (keys without "/"), arrays, strings (decoded),
## names ("/Name"), numbers; anything else (true, R, obj...) becomes null.
static func _parse(buf: PackedByteArray, i: int, depth: int = 0) -> Array:
	var n := buf.size()
	while i < n and (buf[i] <= 32 or buf[i] == 37):
		if buf[i] == 37:
			while i < n and buf[i] != 10 and buf[i] != 13:
				i += 1
		else:
			i += 1
	if i >= n or depth > 40:
		return [null, n]
	var c := buf[i]
	if c == 60 and i + 1 < n and buf[i + 1] == 60:
		var d := {}
		i += 2
		while i < n:
			while i < n and buf[i] <= 32:
				i += 1
			if i + 1 < n and buf[i] == 62 and buf[i + 1] == 62:
				return [d, i + 2]
			var k: Array = _parse(buf, i, depth + 1)
			if not (k[0] is String) or not String(k[0]).begins_with("/"):
				i = maxi(int(k[1]), i + 1)
				continue
			var v: Array = _parse(buf, int(k[1]), depth + 1)
			d[String(k[0]).substr(1)] = v[0]
			i = int(v[1])
			# skip "0 R" after an indirect reference's first number
			var j := i
			while j < n and buf[j] <= 32:
				j += 1
			if v[0] is int and j < n and buf[j] >= 48 and buf[j] <= 57:
				var save := j
				while j < n and buf[j] >= 48 and buf[j] <= 57:
					j += 1
				while j < n and buf[j] <= 32:
					j += 1
				i = j + 1 if j < n and buf[j] == 82 else save
		return [d, n]
	if c == 91:  # [
		var a: Array = []
		i += 1
		while i < n:
			while i < n and buf[i] <= 32:
				i += 1
			if i < n and buf[i] == 93:
				return [a, i + 1]
			var v: Array = _parse(buf, i, depth + 1)
			a.append(v[0])
			i = maxi(int(v[1]), i + 1)
		return [a, n]
	if c == 40:  # (literal string)
		var out := PackedByteArray()
		var level := 1
		i += 1
		while i < n:
			var b := buf[i]
			if b == 92 and i + 1 < n:
				i += 1
				var e := buf[i]
				match e:
					110: out.append(10)
					114: out.append(13)
					116: out.append(9)
					98: out.append(8)
					102: out.append(12)
					10: pass
					13:
						if i + 1 < n and buf[i + 1] == 10:
							i += 1
					_:
						if e >= 48 and e <= 55:
							var val := 0
							var cnt := 0
							while cnt < 3 and i < n and buf[i] >= 48 and buf[i] <= 55:
								val = val * 8 + (buf[i] - 48)
								i += 1
								cnt += 1
							out.append(val & 255)
							continue
						out.append(e)
				i += 1
				continue
			if b == 40:
				level += 1
			elif b == 41:
				level -= 1
				if level == 0:
					return [_pdf_text(out), i + 1]
			out.append(b)
			i += 1
		return [_pdf_text(out), n]
	if c == 60:  # <hex string>
		var e2 := i + 1
		while e2 < n and buf[e2] != 62:
			e2 += 1
		var hx := buf.slice(i + 1, e2).get_string_from_ascii().replace(" ", "").replace("\n", "").replace("\r", "")
		if hx.length() % 2 == 1:
			hx += "0"
		return [_pdf_text(hx.hex_decode()), e2 + 1]
	if c == 47:  # /Name
		var e3 := i + 1
		while e3 < n and buf[e3] > 32 and not [47, 40, 41, 60, 62, 91, 93, 123, 125, 37].has(buf[e3]):
			e3 += 1
		return ["/" + buf.slice(i + 1, e3).get_string_from_ascii(), e3]
	var e4 := i
	while e4 < n and buf[e4] > 32 and not [47, 40, 41, 60, 62, 91, 93, 123, 125, 37].has(buf[e4]):
		e4 += 1
	if e4 == i:
		return [null, i + 1]
	var word := buf.slice(i, e4).get_string_from_ascii()
	if word.is_valid_int():
		return [word.to_int(), e4]
	if word.is_valid_float():
		return [word.to_float(), e4]
	return [null, e4]


## PDF text: UTF-16BE with a byte-order mark, else (near enough) Latin-1.
static func _pdf_text(b: PackedByteArray) -> String:
	if b.size() >= 2 and b[0] == 0xFE and b[1] == 0xFF:
		var le := PackedByteArray()
		var k := 2
		while k + 1 < b.size():
			le.append(b[k + 1])
			le.append(b[k])
			k += 2
		return le.get_string_from_utf16()
	var s := ""
	for x: int in b:
		s += String.chr(x)
	return s


# ------------------------------------------------------------------------------------------------ draft -> sheet

static func _empty_draft() -> Dictionary:
	return {"name": "", "race": "", "subrace": "", "background": "", "alignment": "", "classes": [],
		"scores": {"str": 10, "dex": 10, "con": 10, "int": 10, "wis": 10, "cha": 10},
		"hp_max": -1, "hp_current": -1, "hp_temp": 0, "ac": -1, "speed": -1,
		"saves": [], "skills": [], "expertise": [], "languages": [], "items": [], "spells": [], "feats": [],
		"coins": {}, "xp": 0, "inspiration": false, "details": {}, "bio": {}, "notes": "", "unmapped": []}


## A draft (see _empty_draft) as a Lantern sheet and meta: {"sheet", "meta", "warnings"}.
static func build(dr: Dictionary, source_label: String) -> Result:
	var warnings: Array[String] = []
	var note_lines: Array[String] = []
	var sheet := {"schema_version": 1, "ruleset": "2014"}
	var name := String(dr.get("name", "")).strip_edges()
	if name.is_empty():
		name = "Imported hero"
		warnings.append("The file had no name: the hero is called \"Imported hero\" until you rename them.")
	sheet["name"] = name.left(60)
	# classes
	var classes: Array = []
	var total := 0
	for cv: Variant in dr.get("classes", []):
		var c: Dictionary = cv
		var cname := String(c.get("name", "")).strip_edges()
		if cname.is_empty():
			continue
		var lvl := clampi(int(c.get("level", 1)), 1, 20)
		if total + lvl > 20:
			warnings.append("%s %d: the levels added up to more than 20, so it was left out." % [cname, lvl])
			continue
		total += lvl
		var row := {"id": _resolve("class", cname), "level": lvl}
		if not RulesAdapter.library().has_entry("class", String(row["id"])):
			warnings.append("%s isn't in Lantern's rules yet: its level is kept, but its features, saves and spell slots aren't worked out." % cname)
		var sub := String(c.get("subclass", "")).strip_edges()
		if not sub.is_empty():
			var sid := _resolve("subclass", sub)
			if RulesAdapter.library().has_entry("subclass", sid):
				row["subclass"] = sid
			else:
				warnings.append("The %s subclass isn't in Lantern's library: it's written in the notes." % sub)
				note_lines.append("Subclass: %s (%s)" % [sub, cname])
		classes.append(row)
	sheet["classes"] = classes
	if classes.is_empty():
		warnings.append("No class came over: pick one on the sheet.")
	# race and background (names Lantern doesn't know are kept, as words)
	for pair: Array in [["race", "species", "race"], ["subrace", "subspecies", "subrace"], ["background", "background", "background"]]:
		var v := String(dr.get(pair[0], "")).strip_edges()
		if v.is_empty():
			continue
		var id := _resolve(String(pair[2]), v)
		if not RulesAdapter.library().has_entry(String(pair[2]), id):
			if pair[0] == "subrace":
				note_lines.append("Subrace: %s" % v)
				continue
			warnings.append("The %s %s isn't in Lantern's library: its name is kept, but its traits aren't worked out." % [v, pair[0]])
		sheet[pair[1]] = id
	# proficiencies
	var profs := {}
	for k: String in ["saves", "skills", "expertise"]:
		if not (dr.get(k, []) as Array).is_empty():
			profs[k] = (dr[k] as Array).duplicate()
	var langs: Array = []
	for lv: Variant in dr.get("languages", []):
		var l := String(lv).strip_edges()
		if not l.is_empty():
			var lid := _resolve("language", l)
			if not langs.has(lid):
				langs.append(lid)
	if not langs.is_empty():
		profs["languages"] = langs
	sheet["proficiencies"] = profs
	# inventory
	var inv: Array = []
	var odd_items: Array[String] = []
	var loose: Array[String] = []
	var has_trinket := RulesAdapter.library().has_entry("item", "trinket")
	for iv: Variant in dr.get("items", []):
		var it: Dictionary = iv
		var iname := String(it.get("name", "")).strip_edges().left(80)
		if iname.is_empty():
			continue
		var qty := maxi(int(it.get("qty", 1)), 0)
		var iid := _resolve_item(iname)
		var inst := {"uid": "itm_imp_%02d" % inv.size(), "qty": qty}
		if not iid.is_empty():
			inst["item"] = iid
			if bool(it.get("equipped", false)):
				inst["equipped"] = true
		elif bool(it.get("loose", false)) or not has_trinket:
			loose.append(iname)
			continue
		else:
			inst["item"] = "trinket"
			inst["name"] = iname
			inst["note"] = "Imported: not in Lantern's item list, so it has no rules here."
			odd_items.append(iname)
		inv.append(inst)
	sheet["inventory"] = inv
	if not odd_items.is_empty():
		warnings.append("Items Lantern doesn't know came over as named trinkets with no rules: %s." % _list_text(odd_items))
	if not loose.is_empty():
		note_lines.append("Equipment: %s" % ", ".join(loose))
		warnings.append("Equipment Lantern didn't recognise is listed in the notes: %s." % _list_text(loose))
	# spells and feats
	var known: Array = []
	var prepared: Array = []
	var odd_spells: Array[String] = []
	for sv: Variant in dr.get("spells", []):
		var s: Dictionary = sv
		var sid := _resolve("spell", String(s.get("name", "")))
		if RulesAdapter.library().has_entry("spell", sid):
			if not known.has(sid):
				known.append(sid)
			if bool(s.get("prepared", false)) and not prepared.has(sid):
				prepared.append(sid)
		elif not String(s.get("name", "")).strip_edges().is_empty():
			odd_spells.append(String(s["name"]).strip_edges())
	sheet["spellcasting"] = {"known": known, "prepared": prepared}
	if not odd_spells.is_empty():
		note_lines.append("Spells: %s" % ", ".join(odd_spells))
		warnings.append("Spells not in Lantern's library are listed in the notes: %s." % _list_text(odd_spells))
	var feats: Array = []
	var odd_feats: Array[String] = []
	for fv: Variant in dr.get("feats", []):
		var fid := _resolve("feat", String(fv))
		if RulesAdapter.library().has_entry("feat", fid):
			feats.append(fid)
		elif not String(fv).is_empty():
			odd_feats.append(String(fv))
	if not feats.is_empty():
		sheet["feats"] = feats
	if not odd_feats.is_empty():
		note_lines.append("Feats: %s" % ", ".join(odd_feats))
		warnings.append("Feats not in Lantern's library are listed in the notes (their effects aren't worked out): %s." % _list_text(odd_feats))
	# coins, XP, details
	var coins := {"cp": 0, "sp": 0, "ep": 0, "gp": 0, "pp": 0}
	for k: Variant in dr.get("coins", {}):
		if coins.has(k):
			coins[k] = maxi(int(dr["coins"][k]), 0)
	sheet["currency"] = coins
	sheet["xp"] = maxi(int(dr.get("xp", 0)), 0)
	sheet["inspiration"] = bool(dr.get("inspiration", false))
	var details := {}
	if not String(dr.get("alignment", "")).is_empty():
		details["alignment"] = String(dr["alignment"]).left(40)
	for k: Variant in dr.get("details", {}):
		var v := String(dr["details"][k]).strip_edges()
		if not v.is_empty():
			details[String(k)] = v.left(4000)
	sheet["details"] = details
	# fit the numbers: base scores so Lantern's maths (race bonuses...) lands on the imported totals
	var target: Dictionary = dr.get("scores", {})
	var abilities := {}
	for ab: String in CharacterData.ABILITIES:
		abilities[ab] = clampi(int(target.get(ab, 10)), 1, 30)
	sheet["abilities"] = abilities
	for _pass in range(2):
		var derived := RulesAdapter.derive(sheet)
		for ab: String in CharacterData.ABILITIES:
			var row: Variant = (derived.get("abilities", {}) as Dictionary).get(ab)
			if row is Dictionary and row.get("score") is Breakdown:
				var diff := clampi(int(target.get(ab, 10)), 1, 30) - (row["score"] as Breakdown).total()
				abilities[ab] = clampi(int(abilities[ab]) + diff, 1, 30)
	var derived2 := RulesAdapter.derive(sheet)
	var overrides := {}
	var why := "From the imported sheet (%s)." % source_label
	var hp_target := int(dr.get("hp_max", -1))
	var hp_max := CharacterOps.hp_max(derived2)
	if hp_target > 0 and hp_target != hp_max and not classes.is_empty():
		overrides["hp_max"] = {"value": hp_target, "reason": why, "by": "import"}
		hp_max = hp_target
	for pair: Array in [["ac", "ac"], ["speed", "speed"]]:
		var t := int(dr.get(pair[0], -1))
		var have: Variant = derived2.get(pair[1])
		if t > 0 and have is Breakdown and (have as Breakdown).total() != t:
			overrides[pair[1]] = {"value": t, "reason": why, "by": "import"}
	if not overrides.is_empty():
		sheet["overrides"] = overrides
	var hp := {"temp": maxi(int(dr.get("hp_temp", 0)), 0)}
	if int(dr.get("hp_current", -1)) >= 0 and not classes.is_empty():
		hp["current"] = clampi(int(dr["hp_current"]), 0, hp_max)
	sheet["hp"] = hp
	# notes
	var notes := String(dr.get("notes", "")).strip_edges()
	if not note_lines.is_empty():
		notes = ("Imported from %s. Not in Lantern's library:\n%s" % [source_label, "\n".join(note_lines)]) + ("\n\n" + notes if not notes.is_empty() else "")
	if not notes.is_empty():
		sheet["notes"] = notes.left(20000)
	for u: Variant in dr.get("unmapped", []):
		warnings.append(String(u))
	var meta := {"source": "import"}
	var bio: Dictionary = dr.get("bio", {})
	if not String(bio.get("allies", "")).is_empty() or not String(bio.get("organizations", "")).is_empty():
		meta["bio"] = {"allies": String(bio.get("allies", "")).left(4000), "organizations": String(bio.get("organizations", "")).left(4000)}
	return Result.success({"sheet": sheet, "meta": meta, "warnings": warnings})


# ------------------------------------------------------------------------------------------------ names -> ids

static var _index: Dictionary = {}  # "type" -> {slug of name or id: id}
static var _index_lib: ContentLibrary = null


## The library id for a name ("Hill Dwarf" -> "hill_dwarf"), or the name as an id when the library hasn't it.
static func _resolve(type: String, name: String) -> String:
	var slug := _slug(name)
	var idx := _names(type)
	return String(idx.get(slug, slug))


static func _resolve_item(name: String) -> String:
	var idx := _names("item")
	var base := name
	var paren := base.find("(")
	if paren > 0:
		base = base.left(paren)
	var tries: Array[String] = [_slug(name), _slug(base)]
	var comma := base.split(",", false)
	if comma.size() == 2:
		tries.append(_slug(comma[1] + " " + comma[0]))  # "Crossbow, Light" -> light_crossbow
	for t: String in tries.duplicate():
		tries.append(t + "_armor")
		if t.ends_with("s"):
			tries.append(t.trim_suffix("s"))
		if t.ends_with("es"):
			tries.append(t.trim_suffix("es"))
	for t: String in tries:
		if idx.has(t):
			return String(idx[t])
	return ""


static func _names(type: String) -> Dictionary:
	var lib := RulesAdapter.library()
	if lib != _index_lib:
		_index = {}
		_index_lib = lib
	if _index.has(type):
		return _index[type]
	var idx := {}
	for e: Dictionary in lib.entries(type):
		var id := String(e.get("id", ""))
		idx[_slug(String(e.get("name", id)))] = id
	for e: Dictionary in lib.entries(type):
		idx[String(e.get("id", ""))] = String(e.get("id", ""))  # ids win over names
	_index[type] = idx
	return idx


static func _slug(s: String) -> String:
	var out := ""
	var gap := false
	for ch: String in s.strip_edges().to_lower().replace("'", "").replace("’", ""):
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9"):
			if gap and not out.is_empty():
				out += "_"
			out += ch
			gap = false
		else:
			gap = true
	return out


static func _key(s: String) -> String:
	return _slug(s).replace("_", "")


# ------------------------------------------------------------------------------------------------ small helpers

static func _s(v: Variant) -> String:
	if v == null:
		return ""
	if v is float and float(v) == floorf(float(v)):
		return str(int(v))
	return String(v).strip_edges() if v is String else str(v)


static func _first(list: Array) -> String:
	for v: Variant in list:
		if not _s(v).is_empty():
			return _s(v)
	return ""


static func _num(v: Variant, fallback: Variant) -> float:
	if v is int or v is float:
		return float(v)
	if v is String and (v as String).is_valid_float():
		return (v as String).to_float()
	return float(fallback)


static func _dict(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}


static func _arr(v: Variant) -> Array:
	return v if v is Array else []


static func _add_unique(list: Array, v: String) -> void:
	if not v.is_empty() and not list.has(v):
		list.append(v)


## The first whole number in a field's text ("+5" -> 5, "30 ft." -> 30), or null.
static func _int_in(s: String) -> Variant:
	var m := RegEx.create_from_string("[+-]?\\d+").search(s)
	return m.get_string().to_int() if m != null else null


static func _list_text(names: Array[String]) -> String:
	if names.size() <= 6:
		return ", ".join(names)
	return "%s and %d more" % [", ".join(names.slice(0, 6)), names.size() - 6]
