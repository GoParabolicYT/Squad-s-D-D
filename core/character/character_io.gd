class_name CharacterIO
extends RefCounted
## Characters in and out of Lantern (Phase 5.13): Lantern JSON export/import, the party's starter
## characters (content/characters/party/*.json, the "save files" the lobby's hero picker offers), and a
## print-friendly sheet (an HTML page any browser prints cleanly).
##
## Export format: {"kind": "lantern.character.export", "format": 1, "record": {"sheet": {...}, "meta": {...}}}.
## Who owns it, its audit trail, pending requests and DM locks belong to a table, so they are never exported.

const KIND := "lantern.character.export"
const FORMAT := 1
const STARTER_DIR := "res://content/characters/party/"
const SAMPLE_DIR := "res://content/characters/samples/"
## Inside the DM's campaign folder (CampaignFiles): fuller drafts of the party's heroes.
const CAMPAIGN_DIR := "characters/"
const MAX_BYTES := 512 * 1024
const TABLE_ONLY := ["owner", "audit", "pending", "locks", "review_note"]


## A record as export data (ready for JsonUtil.stringify).
static func to_export(record: Dictionary) -> Dictionary:
	var meta: Dictionary = (record.get("meta", {}) as Dictionary).duplicate(true)
	for k: String in TABLE_ONLY:
		meta.erase(k)
	var sheet: Dictionary = (record.get("sheet", {}) as Dictionary).duplicate(true)
	sheet.erase("id")
	return {"kind": KIND, "format": FORMAT, "record": {"sheet": sheet, "meta": meta}}


static func to_json(record: Dictionary) -> String:
	return JsonUtil.stringify(to_export(record), "\t")


## Reads export data (a Dictionary or JSON text), or a bare character sheet. Value: {"sheet", "meta"}, with
## nothing table-only in it and no id (the table gives it one).
static func from_export(raw: Variant) -> Result:
	var data: Variant = raw
	if raw is String:
		if (raw as String).length() > MAX_BYTES:
			return Result.fail(&"too_big", "That file is too big to be a character (over 512 KB).")
		var parsed := JsonUtil.parse(raw)
		if not parsed.ok:
			return Result.fail(&"not_json", "That isn't a Lantern character file (it couldn't be read as JSON).")
		data = parsed.value
	if not (data is Dictionary):
		return Result.fail(&"not_character", "That isn't a Lantern character file.")
	var d: Dictionary = JsonUtil.round_trip(data)
	var rec: Dictionary = {}
	if String(d.get("kind", "")) == KIND:
		if int(d.get("format", 0)) > FORMAT:
			return Result.fail(&"too_new", "That character was saved by a newer Lantern. Update Lantern to open it.")
		if not (d.get("record") is Dictionary):
			return Result.fail(&"damaged", "That character file is damaged (it has no character in it).")
		rec = d["record"]
	elif d.has("abilities") or d.has("classes"):
		rec = {"sheet": d, "meta": {}}
	else:
		return Result.fail(&"not_character", "That isn't a Lantern character file.")
	if not (rec.get("sheet") is Dictionary):
		return Result.fail(&"damaged", "That character file is damaged (no sheet).")
	var meta: Dictionary = rec.get("meta", {}) if rec.get("meta") is Dictionary else {}
	for k: String in TABLE_ONLY:
		meta.erase(k)
	var sheet: Dictionary = rec["sheet"]
	sheet.erase("id")
	if String(sheet.get("name", "")).length() > 60:
		sheet["name"] = String(sheet["name"]).left(60)
	return Result.success({"sheet": sheet, "meta": meta})


# ------------------------------------------------------------------------------------------------ starters

## The party's starter characters: [{"id", "name", "file"}], sorted by name.
static func starters() -> Array[Dictionary]:
	return _list(STARTER_DIR)


static func samples() -> Array[Dictionary]:
	return _list(SAMPLE_DIR)


static func _list(dir: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(dir):
		return out
	for f: String in DirAccess.get_files_at(dir):
		if not f.ends_with(".json"):
			continue
		var r := JsonUtil.read_file(dir + f)
		if not r.ok or not (r.value is Dictionary):
			continue
		var d: Dictionary = r.value
		var name := String(CharacterData.read(d, "record/sheet/name", f.get_basename()))
		out.append({"id": f.get_basename(), "name": name, "file": dir + f})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a["name"]) < String(b["name"]))
	return out


## A starter character as a record to create ({"sheet", "meta"}), with "source": "starter:<id>".
## The DM's campaign may hold a fuller draft of the same hero (campaign/characters/<id>.json: the DM's PC only,
## never in the public repo or the players' installs, CampaignFiles); it wins over the public starter, so the
## lobby gives each seat the best sheet the DM has. Values the DM guessed carry meta "unconfirmed" marks.
static func load_starter(starter_id: String) -> Result:
	var draft := load_campaign_draft(starter_id)
	if draft.ok:
		return draft
	return _load(STARTER_DIR, starter_id, "starter")


## The campaign's draft of a hero (campaign/characters/<id>.json), with "source": "campaign:<id>"; fails when
## there's none.
static func load_campaign_draft(hero_id: String) -> Result:
	if not hero_id.is_valid_filename() or hero_id.contains("/") or hero_id.contains(".."):
		return Result.fail(&"bad_id", "There's no starter character '%s'." % hero_id)
	var path := CampaignFiles.find(CAMPAIGN_DIR + hero_id + ".json")
	if path.is_empty():
		return Result.fail(&"missing", "The campaign has no draft of '%s'." % hero_id)
	var r := JsonUtil.read_file(path)
	if not r.ok:
		return Result.fail(&"missing", "The campaign's draft of '%s' couldn't be read." % hero_id)
	var rec := from_export(r.value)
	if not rec.ok:
		return rec
	((rec.value as Dictionary)["meta"] as Dictionary)["source"] = "campaign:%s" % hero_id
	return rec


## True when a seat's character at the table is still a bare starter (no ability scores: nobody filled it in)
## while the starter it would get now has them (the DM's campaign draft, or the filled-in public starter).
## Hosting can then give the seat the new starter with character.reset: the bare one goes to the archive.
static func should_refresh(rec: Dictionary, starter: Dictionary) -> bool:
	var sheet: Dictionary = rec.get("sheet", {}) if rec.get("sheet") is Dictionary else {}
	var have: Variant = sheet.get("abilities")
	if have is Dictionary and not (have as Dictionary).is_empty():
		return false
	var meta: Dictionary = rec.get("meta", {}) if rec.get("meta") is Dictionary else {}
	if not String(meta.get("source", "")).begins_with("starter:"):
		return false
	var fresh: Dictionary = starter.get("sheet", {}) if starter.get("sheet") is Dictionary else {}
	var want: Variant = fresh.get("abilities")
	return want is Dictionary and not (want as Dictionary).is_empty()


## The public starter only (content/characters/party), never the campaign's draft.
static func load_public_starter(starter_id: String) -> Result:
	return _load(STARTER_DIR, starter_id, "starter")


static func load_sample(sample_id: String) -> Result:
	return _load(SAMPLE_DIR, sample_id, "sample")


static func _load(dir: String, id: String, kind: String) -> Result:
	if not id.is_valid_filename() or id.contains("/") or id.contains(".."):
		return Result.fail(&"bad_id", "There's no %s character '%s'." % [kind, id])
	var r := JsonUtil.read_file(dir + id + ".json")
	if not r.ok:
		return Result.fail(&"missing", "There's no %s character '%s'." % [kind, id])
	var rec := from_export(r.value)
	if not rec.ok:
		return rec
	((rec.value as Dictionary)["meta"] as Dictionary)["source"] = "%s:%s" % [kind, id]
	return rec


# ------------------------------------------------------------------------------------------------ print view

## A print-friendly sheet: plain black-on-white HTML with every number and its breakdown.
static func to_html(record: Dictionary) -> String:
	var sheet: Dictionary = record.get("sheet", {})
	var d := RulesAdapter.derive(sheet)
	var esc := func(t: Variant) -> String: return String(t).xml_escape()
	var h := PackedStringArray()
	h.append("<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>%s</title>" % esc.call(CharacterOps.name_of(record)))
	h.append("<style>body{font:13px Georgia,serif;color:#111;margin:24px;max-width:780px}h1{margin:0;font-size:28px}h2{font-size:15px;border-bottom:1px solid #444;margin:18px 0 6px;text-transform:uppercase;letter-spacing:2px}"
		+ "table{border-collapse:collapse;width:100%}td,th{border:1px solid #bbb;padding:3px 6px;text-align:left;vertical-align:top}.n{text-align:center;font-weight:bold}.sub{color:#555}.grid{display:flex;gap:8px;flex-wrap:wrap}.box{border:1px solid #444;padding:6px 10px;min-width:70px;text-align:center}.box b{display:block;font-size:20px}@media print{body{margin:0}}</style></head><body>")
	h.append("<h1>%s</h1>" % esc.call(CharacterOps.name_of(record)))
	h.append("<div class=\"sub\">%s</div>" % esc.call(summary_line(record)))
	h.append("<h2>Abilities</h2><div class=\"grid\">")
	var abilities: Dictionary = d.get("abilities", {})
	for ab: String in CharacterData.ABILITIES:
		var row: Dictionary = abilities.get(ab, {})
		var score: Variant = row.get("score")
		h.append("<div class=\"box\">%s<b>%+d</b>%s</div>" % [CharacterData.ABILITY_SHORT[ab], int(row.get("mod", 0)), str((score as Breakdown).total()) if score is Breakdown else "10"])
	h.append("</div><h2>Defences</h2><div class=\"grid\">")
	for pair: Array in [["AC", d.get("ac")], ["Max HP", d.get("hp_max")], ["Initiative", d.get("initiative")], ["Speed", d.get("speed")], ["Proficiency", d.get("proficiency")]]:
		var b: Variant = pair[1]
		h.append("<div class=\"box\" title=\"%s\">%s<b>%s</b></div>" % [esc.call((b as Breakdown).explain() if b is Breakdown else ""), pair[0], str((b as Breakdown).total()) if b is Breakdown else "-"])
	h.append("</div><h2>Saving throws and skills</h2><table><tr><th>Save</th><th>Bonus</th><th>Skill</th><th>Bonus</th></tr>")
	var saves: Dictionary = d.get("saves", {})
	var skills: Dictionary = d.get("skills", {})
	var skill_ids: Array = skills.keys()
	skill_ids.sort()
	for i in range(maxi(6, skill_ids.size())):
		var left := ""
		if i < 6:
			var sb: Variant = saves.get(CharacterData.ABILITIES[i])
			left = "<td>%s</td><td class=\"n\">%+d</td>" % [CharacterData.ABILITY_LABELS[CharacterData.ABILITIES[i]], (sb as Breakdown).total() if sb is Breakdown else 0]
		else:
			left = "<td></td><td></td>"
		var right := "<td></td><td></td>"
		if i < skill_ids.size():
			var kb: Variant = skills[skill_ids[i]]
			right = "<td>%s</td><td class=\"n\">%+d</td>" % [String(skill_ids[i]).capitalize(), (kb as Breakdown).total() if kb is Breakdown else 0]
		h.append("<tr>%s%s</tr>" % [left, right])
	h.append("</table><h2>Attacks</h2><table><tr><th>Weapon</th><th>Attack</th><th>Damage</th></tr>")
	for av: Variant in d.get("attacks", []):
		var a: Dictionary = av
		var ab: Variant = a.get("attack")
		h.append("<tr><td>%s</td><td class=\"n\">%+d</td><td>%s %s</td></tr>" % [esc.call(a.get("name", "")), (ab as Breakdown).total() if ab is Breakdown else 0, esc.call(a.get("damage", "")), esc.call(a.get("damage_type", ""))])
	h.append("</table><h2>Inventory</h2><p>%s</p><ul>" % esc.call(CharacterData.purse_text(sheet.get("currency", {}))))
	for iv: Variant in sheet.get("inventory", []):
		var inst: Dictionary = iv
		h.append("<li>%s%s%s</li>" % [("%d × " % int(inst.get("qty", 1))) if int(inst.get("qty", 1)) > 1 else "", esc.call(CharacterOps.item_label(inst)), " (equipped)" if bool(inst.get("equipped", false)) else ""])
	h.append("</ul><h2>Features</h2><ul>")
	for f: String in d.get("features", PackedStringArray()):
		h.append("<li>%s</li>" % esc.call(f.replace("_", " ").capitalize()))
	h.append("</ul><h2>Details</h2><table>")
	var details: Dictionary = sheet.get("details", {})
	for k: String in ["alignment", "age", "height", "weight", "personality_traits", "ideals", "bonds", "flaws", "appearance", "backstory"]:
		if not String(details.get(k, "")).is_empty():
			h.append("<tr><th>%s</th><td>%s</td></tr>" % [k.capitalize(), esc.call(details[k]).replace("\n", "<br>")])
	h.append("</table><p class=\"sub\">Printed from Lantern. Rules content: SRD 5.1, CC-BY-4.0.</p></body></html>")
	return "\n".join(h)


## "Level 3 Gnome Rogue · Acolyte" (with what's known so far).
static func summary_line(record: Dictionary) -> String:
	var sheet: Dictionary = record.get("sheet", {})
	var bits: Array[String] = []
	var lvl := CharacterData.total_level(sheet)
	var classes: Array[String] = []
	for cv: Variant in sheet.get("classes", []):
		var cd: Dictionary = cv
		var nm := RulesAdapter.name_of("class", String(cd.get("id", "")))
		classes.append(nm + ((" %d" % int(cd.get("level", 1))) if (sheet.get("classes", []) as Array).size() > 1 else ""))
	var species := RulesAdapter.name_of("race", String(sheet.get("species", ""))) if not String(sheet.get("species", "")).is_empty() else ""
	if not String(sheet.get("subspecies", "")).is_empty():
		species = RulesAdapter.name_of("subrace", String(sheet["subspecies"]))
	var head := ("Level %d " % lvl) if lvl > 0 else ""
	head += species + (" " if not species.is_empty() else "") + " / ".join(classes)
	bits.append(head.strip_edges() if not head.strip_edges().is_empty() else "New character")
	if not String(sheet.get("background", "")).is_empty():
		bits.append(RulesAdapter.name_of("background", String(sheet["background"])))
	return " · ".join(bits)
