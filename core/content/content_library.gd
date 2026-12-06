class_name ContentLibrary
extends RefCounted
## Every loaded content pack, indexed (Phases 2.12 and 4.2): "what is spell X?", search, and what went wrong.
##
## A pack is a folder: `manifest.json` (id, name, version, license, attribution, depends, load_order) plus any
## number of content files `{"type": "spell", "entries": [...]}` (subfolders too). Packs load in dependency
## order, then by `load_order`, then by id. A later pack's entry with the same type and id **replaces** the
## earlier one: that's how a homebrew pack overrides the SRD. Every replacement is listed in `overrides`.
##
## Every entry is checked against content/schemas/<type>.schema.json and ContentChecks. An entry whose shape is
## wrong is left out (so rules code can trust required fields) and the reason goes to `errors`, in plain English
## that names the entry and the field: "Spell 'Firebolt+': damage formula '2d' is missing a die size."
## References to entries no pack defines (x-ref in the schemas) are `warnings`.
##
## Entries returned by lookups are the library's own Dictionaries: duplicate before changing one.
##
## API: load_dirs(dirs) / add_packs(raw) -> Result · get_entry(type, id) · has_entry · entries(type) (sorted)
##   · ids(type) · count(type) · count_all() · search(query, filters, limit) -> [{type, id, name, score, entry}]
##   · check_entry(type, entry) -> sentences · origin(type, id) · pack_info(pack_id) · attributions()
##   · errors / warnings / overrides · error_messages() · warning_messages() · static entry_label(type, entry)
##   search filters: types, level, school, class, concentration, ritual, cr_min, cr_max, creature_type, kind, category

const TYPES: Array[String] = ["ability", "skill", "condition", "damage_type", "language", "item", "spell", "monster", "class", "subclass", "race", "subrace", "background", "feat"]
const TYPE_LABELS := {
	"ability": "Ability", "skill": "Skill", "condition": "Condition", "damage_type": "Damage type", "language": "Language",
	"item": "Item", "spell": "Spell", "monster": "Monster", "class": "Class", "subclass": "Subclass", "race": "Race",
	"subrace": "Subrace", "background": "Background", "feat": "Feat",
}
const TYPE_PLURALS := {
	"ability": "Abilities", "skill": "Skills", "condition": "Conditions", "damage_type": "Damage types", "language": "Languages",
	"item": "Items", "spell": "Spells", "monster": "Monsters", "class": "Classes", "subclass": "Subclasses", "race": "Races",
	"subrace": "Subraces", "background": "Backgrounds", "feat": "Feats",
}
const SRD_DIR := "res://content/srd51"
## Lantern's own small homebrew pack (the avian race, generic loot and keepsake items): every table has it.
const EXTRAS_DIR := "res://content/lantern_extras"
const MANIFEST := "manifest.json"
## The DM's private campaign pack (the story's own homebrew stat blocks), read through
## CampaignFiles: the DM pack in the user folder, else the git-ignored res://campaign/ on a development PC.
## Players' installs never have it, so its creatures stay on the DM's PC.
const CAMPAIGN_PACK := "homebrew"


## The packs that ship with Lantern, in load order (the SRD, then Lantern's extras, then the DM's campaign
## pack when this PC has one). Homebrew comes after.
static func builtin_dirs() -> PackedStringArray:
	var out := PackedStringArray([SRD_DIR])
	if FileAccess.file_exists(EXTRAS_DIR.path_join(MANIFEST)):
		out.append(EXTRAS_DIR)
	var campaign := CampaignFiles.find(CAMPAIGN_PACK.path_join(MANIFEST))
	if not campaign.is_empty():
		out.append(campaign.get_base_dir())
	return out
const MAX_FILE_BYTES := 8 * 1024 * 1024  # a content file bigger than this is refused (homebrew packs come from friends)

var schemas: ContentSchema
var packs: Array[Dictionary] = []  # manifests in load order, each with "dir" and "entry_count" added
var errors: Array[Dictionary] = []  # {"pack", "file", "type", "id", "message"}
var warnings: Array[Dictionary] = []
var overrides: Array[Dictionary] = []  # {"type", "id", "pack", "replaced"}: which pack's entry won
var _by_type: Dictionary[String, Dictionary] = {}  # type -> id -> entry
var _origin: Dictionary[String, String] = {}  # "type/id" -> pack id
var _refs: Array[Dictionary] = []


func _init(schema_dir: String = ContentSchema.SCHEMA_DIR) -> void:
	schemas = ContentSchema.new(schema_dir)
	for t: String in TYPES:
		_by_type[t] = {}


# ------------------------------------------------------------------------------------------------ loading

## Reads the packs in `dirs`, orders them and indexes every entry. Fails only when nothing could be loaded;
## problems with single entries are in `errors` and `warnings`.
func load_dirs(dirs: PackedStringArray) -> Result:
	var raw: Array[Dictionary] = []
	for dir: String in dirs:
		var r := read_pack_dir(dir)
		if r.ok:
			raw.append(r.value)
		else:
			errors.append({"pack": dir.get_file(), "file": "", "type": "", "id": "", "message": r.message})
	return add_packs(raw)


## A pack folder as data: {"dir", "manifest", "files": [{"name", "data"}], "problems": [String]}.
static func read_pack_dir(dir: String) -> Result:
	var mpath := dir.path_join(MANIFEST)
	if not FileAccess.file_exists(mpath):
		return Result.fail(&"no_manifest", "The folder %s isn't a content pack: it has no manifest.json." % dir.get_file())
	var m := JsonUtil.read_file(mpath)
	if not m.ok:
		return Result.fail(&"bad_manifest", "The manifest of pack %s can't be read: %s" % [dir.get_file(), m.message])
	if not (m.value is Dictionary):
		return Result.fail(&"bad_manifest", "The manifest of pack %s should be a JSON object ({...})." % dir.get_file())
	var files: Array[Dictionary] = []
	var problems: PackedStringArray = PackedStringArray()
	_read_files(dir, "", files, problems, 0)
	return Result.success({"dir": dir, "manifest": m.value, "files": files, "problems": problems})


static func _read_files(root: String, rel: String, files: Array[Dictionary], problems: PackedStringArray, depth: int) -> void:
	if depth > 6:
		return
	var here := root.path_join(rel) if not rel.is_empty() else root
	var names := Array(DirAccess.get_files_at(here))
	names.sort()
	for f: String in names:
		if not f.ends_with(".json") or (rel.is_empty() and f == MANIFEST):
			continue
		var path := here.path_join(f)
		var name := rel.path_join(f) if not rel.is_empty() else f
		var fa := FileAccess.open(path, FileAccess.READ)
		var size := fa.get_length() if fa != null else 0
		fa = null
		if size > MAX_FILE_BYTES:
			problems.append("%s is too big to load (over 8 MB)." % name)
			continue
		var r := JsonUtil.read_file(path)
		if not r.ok:
			problems.append("%s: %s" % [name, r.message])
			continue
		files.append({"name": name, "data": r.value})
	var subdirs := Array(DirAccess.get_directories_at(here))
	subdirs.sort()
	for d: String in subdirs:
		if not d.begins_with("."):
			_read_files(root, rel.path_join(d) if not rel.is_empty() else d, files, problems, depth + 1)


## Adds packs given as data (see read_pack_dir; "dir" may be empty for packs built in memory).
func add_packs(raw: Array[Dictionary]) -> Result:
	var valid: Array[Dictionary] = []
	var loaded_ids := {}
	for p: Dictionary in packs:
		loaded_ids[String(p["id"])] = true
	for p: Dictionary in raw:
		var manifest: Variant = p.get("manifest", {})
		var label := "Pack '%s'" % String((manifest as Dictionary).get("name", (manifest as Dictionary).get("id", String(p.get("dir", "")).get_file()))) if manifest is Dictionary else "A pack"
		var issues := schemas.validate(manifest, "manifest.schema.json")
		if not issues.is_empty():
			for issue: Dictionary in issues:
				_error(String(p.get("dir", "")).get_file(), MANIFEST, "", "", "%s: %s." % [label, issue["message"]])
			continue
		for problem: String in p.get("problems", PackedStringArray()):
			_error(String((manifest as Dictionary)["id"]), "", "", "", "%s: %s" % [label, problem])
		if loaded_ids.has(String((manifest as Dictionary)["id"])):
			_error(String((manifest as Dictionary)["id"]), MANIFEST, "", "", "%s: another pack already uses the id '%s', so this one was skipped." % [label, (manifest as Dictionary)["id"]])
			continue
		loaded_ids[String((manifest as Dictionary)["id"])] = true
		valid.append(p)
	var ordered := _order(valid)
	var before := count_all()
	for p: Dictionary in ordered:
		_index_pack(p)
	_check_references()
	return Result.success({"packs": ordered.size(), "entries": count_all() - before})


## Packs sorted so every pack comes after the packs it depends on; ties by load_order, then id.
func _order(raw: Array[Dictionary]) -> Array[Dictionary]:
	var by_id: Dictionary[String, Dictionary] = {}
	for p: Dictionary in raw:
		by_id[String((p["manifest"] as Dictionary)["id"])] = p
	var available := {}
	for p: Dictionary in packs:
		available[String(p["id"])] = true
	var pending := raw.duplicate()
	pending.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ma: Dictionary = a["manifest"]
		var mb: Dictionary = b["manifest"]
		if int(ma["load_order"]) != int(mb["load_order"]):
			return int(ma["load_order"]) < int(mb["load_order"])
		return String(ma["id"]) < String(mb["id"]))
	var out: Array[Dictionary] = []
	var progress := true
	while progress and not pending.is_empty():
		progress = false
		for p: Dictionary in pending.duplicate():
			var m: Dictionary = p["manifest"]
			var ready := true
			for dep: Variant in m.get("depends", []):
				if not available.has(String(dep)):
					ready = false
			if ready:
				out.append(p)
				available[String(m["id"])] = true
				pending.erase(p)
				progress = true
				break  # restart, so load_order is respected among packs that just became ready
	for p: Dictionary in pending:
		var m: Dictionary = p["manifest"]
		var missing: Array[String] = []
		for dep: Variant in m.get("depends", []):
			if not available.has(String(dep)):
				missing.append(String(dep))
		var why := "needs %s, which isn't loaded" % ", ".join(missing)
		for dep: String in missing:
			if by_id.has(dep):
				why = "and %s depend on each other, so neither can load first" % dep
		_error(String(m["id"]), MANIFEST, "", "", "Pack '%s' %s. Load that pack first or remove it from depends." % [m.get("name", m["id"]), why])
	return out


func _index_pack(p: Dictionary) -> void:
	var manifest: Dictionary = p["manifest"]
	var pack_id := String(manifest["id"])
	var seen := {}
	var count := 0
	for f: Dictionary in p.get("files", []):
		var fname := String(f["name"])
		var data: Variant = f["data"]
		var file_issues := schemas.validate(data, "content_file.schema.json")
		if not file_issues.is_empty():
			_error(pack_id, fname, "", "", "%s in pack '%s': %s." % [fname, manifest.get("name", pack_id), file_issues[0]["message"]])
			continue
		var type := String((data as Dictionary)["type"])
		var entries: Array = (data as Dictionary)["entries"]
		for i in range(entries.size()):
			var entry: Variant = entries[i]
			if not (entry is Dictionary):
				_error(pack_id, fname, type, "", "%s entry %d in %s should be a group of fields ({...})." % [TYPE_LABELS.get(type, type), i + 1, fname])
				continue
			var e: Dictionary = entry
			var found := _validate(type, e, true)
			for msg: String in found["shape"] + found["logic"]:
				_error(pack_id, fname, type, String(e.get("id", "")), msg)
			if not (found["shape"] as PackedStringArray).is_empty():
				continue  # a wrong shape would trip the rules code: leave the entry out
			var id := String(e["id"])
			var key := "%s/%s" % [type, id]
			if seen.has(key):
				_error(pack_id, fname, type, id, "%s: the id '%s' is used twice in pack '%s' (also in %s). Give one of them another id." % [entry_label(type, e), id, manifest.get("name", pack_id), seen[key]])
				continue
			seen[key] = fname
			if _origin.has(key):
				overrides.append({"type": type, "id": id, "pack": pack_id, "replaced": _origin[key]})
			_by_type[type][id] = e
			_origin[key] = pack_id
			count += 1
	var info := manifest.duplicate(true)
	info["dir"] = String(p.get("dir", ""))
	info["entry_count"] = count
	packs.append(info)


## Every problem with one entry, as full sentences ("Spell 'Fire Bolt+': damage formula '2d' is missing a die
## size."). Empty when the entry is fine. The homebrew editor calls this on every change.
func check_entry(type: String, e: Dictionary) -> PackedStringArray:
	var found := _validate(type, e, false)
	return (found["shape"] as PackedStringArray) + (found["logic"] as PackedStringArray)


## {"shape": [...], "logic": [...]}: schema problems (the entry can't be used) and arithmetic problems.
func _validate(type: String, e: Dictionary, collect_refs: bool) -> Dictionary:
	var shape := PackedStringArray()
	var logic := PackedStringArray()
	var label := entry_label(type, e)
	if not TYPES.has(type):
		shape.append("'%s' isn't a content type Lantern knows (use one of %s)." % [type, ", ".join(TYPES)])
		return {"shape": shape, "logic": logic}
	var refs: Array[Dictionary] = []
	var issues := schemas.validate(e, "%s.schema.json" % type, refs)
	for issue: Dictionary in issues:
		shape.append("%s: %s." % [label, issue["message"]])
	if issues.is_empty():
		for problem: String in ContentChecks.check(type, e):
			logic.append("%s: %s." % [label, problem])
		if collect_refs:
			for r: Dictionary in refs:
				_refs.append({"type": type, "id": String(e.get("id", "")), "label": label, "ref_type": r["type"], "ref_id": r["id"]})
	return {"shape": shape, "logic": logic}


func _check_references() -> void:
	var still: Array[Dictionary] = []
	for r: Dictionary in _refs:
		if has_entry(String(r["ref_type"]), String(r["ref_id"])):
			continue
		if not has_entry(String(r["type"]), String(r["id"])):
			continue  # the entry itself was dropped
		still.append(r)
		warnings.append({"pack": _origin.get("%s/%s" % [r["type"], r["id"]], ""), "type": r["type"], "id": r["id"],
			"message": "%s: refers to %s '%s', which isn't in any loaded pack." % [r["label"], String(TYPE_LABELS.get(String(r["ref_type"]), r["ref_type"])).to_lower(), r["ref_id"]]})
	_refs = []


func _error(pack: String, file: String, type: String, id: String, message: String) -> void:
	errors.append({"pack": pack, "file": file, "type": type, "id": id, "message": message})


# ------------------------------------------------------------------------------------------------ lookups

func has_entry(type: String, id: String) -> bool:
	return _by_type.has(type) and (_by_type[type] as Dictionary).has(id)


## The entry, or {} when no pack has it.
func get_entry(type: String, id: String) -> Dictionary:
	if not has_entry(type, id):
		return {}
	return (_by_type[type] as Dictionary)[id]


## Every entry of a type, sorted by name.
func entries(type: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not _by_type.has(type):
		return out
	for id: Variant in _by_type[type]:
		out.append((_by_type[type] as Dictionary)[id])
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a.get("name", "")).naturalnocasecmp_to(String(b.get("name", ""))) < 0)
	return out


func ids(type: String) -> PackedStringArray:
	var out := PackedStringArray()
	if _by_type.has(type):
		for id: Variant in _by_type[type]:
			out.append(String(id))
	out.sort()
	return out


func count(type: String) -> int:
	return (_by_type[type] as Dictionary).size() if _by_type.has(type) else 0


func count_all() -> int:
	var n := 0
	for t: String in _by_type:
		n += (_by_type[t] as Dictionary).size()
	return n


## The id of the pack whose entry is in use.
func origin(type: String, id: String) -> String:
	return _origin.get("%s/%s" % [type, id], "")


func pack_info(pack_id: String) -> Dictionary:
	for p: Dictionary in packs:
		if String(p["id"]) == pack_id:
			return p
	return {}


## The attribution text of every loaded pack that has one (for the Credits page).
func attributions() -> PackedStringArray:
	var out := PackedStringArray()
	for p: Dictionary in packs:
		var a := String(p.get("attribution", ""))
		if not a.is_empty():
			out.append(a)
	return out


func error_messages() -> PackedStringArray:
	var out := PackedStringArray()
	for e: Dictionary in errors:
		out.append(String(e["message"]))
	return out


func warning_messages() -> PackedStringArray:
	var out := PackedStringArray()
	for e: Dictionary in warnings:
		out.append(String(e["message"]))
	return out


static func entry_label(type: String, e: Dictionary) -> String:
	var name := String(e.get("name", e.get("id", "(no name)")))
	if type == "item" and e.has("kind"):
		return "%s '%s'" % [String(e["kind"]).capitalize(), name]
	return "%s '%s'" % [TYPE_LABELS.get(type, type.capitalize()), name]


# ------------------------------------------------------------------------------------------------ search

## Entries matching `query` (every word must appear in the name, summary, tags or key fields), best first.
## `filters`: "types" (Array of type ids), "level" (spell level), "school", "class" (on a spell's list),
## "concentration", "ritual", "cr_min", "cr_max", "creature_type", "kind" (item kind), "category".
## Each result: {"type", "id", "name", "score", "entry"}.
func search(query: String, filters: Dictionary = {}, limit: int = 300) -> Array[Dictionary]:
	var words := query.strip_edges().to_lower().split(" ", false)
	var types: Array = filters.get("types", TYPES)
	var out: Array[Dictionary] = []
	for t: Variant in types:
		var type := String(t)
		if not _by_type.has(type):
			continue
		var table: Dictionary = _by_type[type]
		for id: Variant in table:
			var e: Dictionary = table[id]
			if not _passes(type, e, filters):
				continue
			var score := _score(e, words, query.strip_edges().to_lower())
			if score <= 0:
				continue
			out.append({"type": type, "id": String(id), "name": String(e.get("name", id)), "score": score, "entry": e})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["score"]) != int(b["score"]):
			return int(a["score"]) > int(b["score"])
		return String(a["name"]).naturalnocasecmp_to(String(b["name"])) < 0)
	if out.size() > limit:
		out.resize(limit)
	return out


func _score(e: Dictionary, words: PackedStringArray, whole: String) -> int:
	if words.is_empty():
		return 1
	var name := String(e.get("name", "")).to_lower()
	var hay := " ".join([String(e.get("summary", "")), " ".join(PackedStringArray(e.get("tags", []))), String(e.get("school", "")),
		String(e.get("creature_type", "")), String(e.get("subtype", "")), String(e.get("kind", "")), String(e.get("category", ""))]).to_lower()
	var score := 0
	for w: String in words:
		if name.begins_with(w) or name.contains(" " + w) or name.contains("-" + w):
			score += 4
		elif name.contains(w):
			score += 2
		elif hay.contains(w):
			score += 1
		else:
			return 0
	if name == whole:
		score += 100
	elif name.begins_with(whole):
		score += 20
	return score


func _passes(type: String, e: Dictionary, f: Dictionary) -> bool:
	if f.has("level") and (type != "spell" or int(e.get("level", -1)) != int(f["level"])):
		return false
	if f.has("school") and String(e.get("school", "")) != String(f["school"]):
		return false
	if f.has("class") and not (e.get("classes", []) as Array).has(String(f["class"])):
		return false
	if f.has("concentration") and bool(e.get("concentration", false)) != bool(f["concentration"]):
		return false
	if f.has("ritual") and bool(e.get("ritual", false)) != bool(f["ritual"]):
		return false
	if f.has("cr_min") or f.has("cr_max"):
		if type != "monster":
			return false
		var cr := ContentChecks.cr_value(String(e.get("cr", "0")))
		if f.has("cr_min") and cr < float(f["cr_min"]):
			return false
		if f.has("cr_max") and cr > float(f["cr_max"]):
			return false
	if f.has("creature_type") and String(e.get("creature_type", "")) != String(f["creature_type"]):
		return false
	if f.has("kind") and String(e.get("kind", "")) != String(f["kind"]):
		return false
	if f.has("category") and String(e.get("category", e.get("armor_category", ""))) != String(f["category"]):
		return false
	return true
