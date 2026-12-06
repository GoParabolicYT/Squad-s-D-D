class_name MonsterModels
extends RefCounted
## Which 3D model a monster's token uses (D2-SYS-03). Monsters added in a fight's setup get a token on the
## map; this picks its figure from the table's private model set, and "" means the plain pawn.
##
##   MonsterModels.model_for("ghoul")   # -> "res://campaign/monsters/monster_01/monster_01.glb" or ""
##
## Where the answer comes from, first match wins:
##   1. a mapping file, MAPPING ({"models": {"<srd id>": "path.glb" | {"glb": "path.glb"}}}), when it exists;
##   2. the model index, INDEX: every finished entry ("status": "done", with a "glb") whose "srd" line names
##      monsters ("Ghoul (CR 1); Ghast for a leader") stands for each monster it names.
## A path whose file isn't there gives "" (the pawn), never an error. Paths may be given with or without "res://".

const MAPPING := "res://campaign/monsters/token_models.json"
const INDEX := "res://campaign/monsters/index.json"

static var _table: Dictionary = {}
static var _loaded := false


## The model path for an SRD monster id, or "" for the pawn.
static func model_for(monster_id: String) -> String:
	if monster_id.is_empty():
		return ""
	var path := String(table().get(monster_id, ""))
	if path.is_empty() or not _exists(path):
		return ""
	return path


## The whole mapping: SRD id -> res:// path (unchecked). Loaded once; reload() after the files change.
static func table() -> Dictionary:
	if not _loaded:
		_loaded = true
		_table = build(_read(CampaignFiles.path("monsters/index.json")), _read(CampaignFiles.path("monsters/token_models.json")))
	return _table


static func reload() -> void:
	_loaded = false
	_table = {}


## Pure: the mapping from the index and the mapping file's contents (either may be {}). The mapping file
## wins over the index.
static func build(index: Dictionary, mapping: Dictionary) -> Dictionary:
	var out := {}
	var list: Variant = index.get("monsters", [])
	if list is Array:
		for m: Variant in list:
			if not (m is Dictionary):
				continue
			var md: Dictionary = m
			if String(md.get("status", "")) != "done" or String(md.get("glb", "")).is_empty():
				continue
			for id: String in srd_ids(String(md.get("srd", ""))):
				if not out.has(id):
					out[id] = _res(String(md["glb"]))
	var models: Variant = mapping.get("models", {})
	if models is Dictionary:
		for k: Variant in models:
			var v: Variant = (models as Dictionary)[k]
			var p := String((v as Dictionary).get("glb", "")) if v is Dictionary else str(v)
			if not p.is_empty():
				out[String(k)] = _res(p)
	return out


## The SRD monster ids an index "srd" line names: "Ghoul (CR 1); Ghast for a leader" -> ["ghoul", "ghast"].
## Unknown names are skipped.
static func srd_ids(line: String) -> PackedStringArray:
	var out := PackedStringArray()
	var re := RegEx.create_from_string("([A-Z][A-Za-z'\\-]*(?: [A-Za-z'\\-]+)*?)\\s*(?:\\(CR|\\bfor a\\b|\\bas a\\b)")
	for m: RegExMatch in re.search_all(line):
		var id := CombatRunner.guess_monster(m.get_string(1).strip_edges())
		if not id.is_empty() and not out.has(id):
			out.append(id)
	return out


static func _res(p: String) -> String:
	return p if p.begins_with("res://") else "res://" + p.trim_prefix("/")


static func _exists(path: String) -> bool:
	return ResourceLoader.exists(path) or FileAccess.file_exists(path) or CampaignAssets.exists(path)


static func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return v if v is Dictionary else {}
