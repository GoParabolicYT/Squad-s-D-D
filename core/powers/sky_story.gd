class_name SkyStory
extends RefCounted
## The story's own time of day and weather for each place (the DM's private campaign data, never in the
## public repo): <user>/campaign/encounters/sky.json on the DM's PC, else res://campaign/encounters/sky.json
## on a development PC. The host applies a place's default the first time its map is on the table, and it
## stays until the DM (or a story step) changes it; "Back to the story" puts it back.
##
## A file: {"schema": 1, "places": [{"match": ["map id or part of its name", ...], "label", "chapter",
##   "region", "hour", "weather": {kind, intensity, wind, lightning}, "pattern"?: {kind, period_s}, "note"}]}
## The first place whose match is found in the map's id or name wins.

const FILE := "campaign/encounters/sky.json"

static var _places: Array = []
static var _loaded := false


static func path() -> String:
	var mine := AppPaths.root() + FILE
	if FileAccess.file_exists(mine):
		return mine
	var dev := "res://" + FILE
	return dev if FileAccess.file_exists(dev) else ""


static func places() -> Array:
	if not _loaded:
		_loaded = true
		var p := path()
		if not p.is_empty():
			var r := JsonUtil.read_file(p)
			if r.ok and r.value is Dictionary:
				_places = (r.value as Dictionary).get("places", [])
	return _places


## Forget the cached file (tests, or after the DM edits it).
static func reload() -> void:
	_loaded = false
	_places = []


## The story's sky for a map ({} when the story says nothing about it): {"label", "region", "hour",
## "weather", "pattern"?, "note"}.
static func default_for(map_id: String, map_name: String = "") -> Dictionary:
	var hay := (map_id + " " + map_name).to_lower()
	for p: Variant in places():
		if not p is Dictionary:
			continue
		for m: Variant in (p as Dictionary).get("match", []):
			var needle := String(m).to_lower()
			if not needle.is_empty() and hay.contains(needle):
				return (p as Dictionary).duplicate(true)
	return {}
