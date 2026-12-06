class_name AppearanceCatalog
extends RefCounted
## The figures a character can wear (Phase 5.6): the neutral figure (always there, built from primitives) and
## the party's models from assets/characters/party_roster.json when the assets are present.
## Data: game/character/data/models.json. A model: {"id", "name", "file" (res:// or ""), "height_m", "fused_gear"}.

const DATA := "res://game/character/data/models.json"

static var _data: Dictionary = {}
static var _models: Array[Dictionary] = []


static func data() -> Dictionary:
	if _data.is_empty():
		var f := FileAccess.open(DATA, FileAccess.READ)
		if f != null:
			var v: Variant = JSON.parse_string(f.get_as_text())
			if v is Dictionary:
				_data = v
	return _data


## Every model, the neutral figure first.
static func models() -> Array[Dictionary]:
	if not _models.is_empty():
		return _models
	var out: Array[Dictionary] = [(data().get("neutral", {"id": "neutral", "name": "Neutral figure", "file": "", "height_m": 1.75}) as Dictionary).duplicate()]
	var roster_path := String(data().get("roster", ""))
	if not roster_path.is_empty() and FileAccess.file_exists(roster_path):
		var f := FileAccess.open(roster_path, FileAccess.READ)
		var v: Variant = JSON.parse_string(f.get_as_text()) if f != null else null
		if v is Dictionary:
			for cv: Variant in (v as Dictionary).get("characters", []):
				var c: Dictionary = cv
				if c.get("model_file") == null or String(c.get("model_file", "")).is_empty():
					continue
				out.append({"id": String(c.get("id", "")), "name": String(c.get("name", "")), "file": "res://" + String(c["model_file"]),
					"height_m": float(c.get("suggested_height_m", 1.8)), "size": String(c.get("size", "Medium")).to_lower(),
					"fused_gear": bool(data().get("roster_fused_gear", true))})
	_models = out
	return _models


## One model by id; an unknown id (or a model whose file is missing) gives the neutral figure.
static func model(id: String) -> Dictionary:
	for m: Dictionary in models():
		if String(m["id"]) == id:
			return m
	return models()[0]


## Whether the model's file can be loaded here (the assets folder is optional).
static func has_file(m: Dictionary) -> bool:
	var file := String(m.get("file", ""))
	return not file.is_empty() and ResourceLoader.exists(file)


## The figure's height in metres: the appearance's own, else the model's, else by size category.
static func height_for(appearance: Dictionary, m: Dictionary, size_category: String = "") -> float:
	var h := float(appearance.get("height_m", 0.0))
	if h > 0.0:
		return h
	if not size_category.is_empty() and (data().get("size_heights_m", {}) as Dictionary).has(size_category):
		if String(m.get("id", "")) == "neutral":
			return float((data()["size_heights_m"] as Dictionary)[size_category])
	return float(m.get("height_m", 1.75))


## The portrait PNG path for a character (user://portraits/<id>.png).
static func portrait_path(character_id: String) -> String:
	return String((data().get("portrait", {}) as Dictionary).get("dir", "user://portraits/")) + character_id.validate_filename() + ".png"


## Forgets cached data (tests).
static func reset() -> void:
	_data = {}
	_models = []
