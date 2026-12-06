class_name AutomationConfig
extends RefCounted
## How much Lantern does by itself, per category (Phase 4.8): Off (pure tracker), Assist (pre-filled, a person
## confirms) or Auto. Categories, levels and defaults are data: core/rules/data/automation_defaults.json.
## Pillar 3: the DM is in charge, so every category can be turned off.
##
## API: var a := AutomationConfig.new() (defaults) · a.level(cat) · a.set_level(cat, lvl) -> Result · a.is_auto(cat)
##   · a.is_off(cat) · a.set_all(lvl) · a.to_dict() / a.load_dict(d) · static categories(), level_defs(), level_ids()

const DATA_FILE := "res://core/rules/data/automation_defaults.json"
const OFF := "off"
const ASSIST := "assist"
const AUTO := "auto"

static var _data: Dictionary = {}

var levels: Dictionary[String, String] = {}


func _init() -> void:
	for c: Dictionary in categories():
		levels[String(c["id"])] = String(c.get("default", ASSIST))


func level(category: String) -> String:
	return levels.get(category, ASSIST)


func set_level(category: String, new_level: String) -> Result:
	if not levels.has(category):
		return Result.fail(&"unknown_category", "There's no automation setting called '%s'." % category)
	if not level_ids().has(new_level):
		return Result.fail(&"bad_level", "Automation can be Off, Assist or Auto.")
	levels[category] = new_level
	return Result.success(new_level)


func is_auto(category: String) -> bool:
	return level(category) == AUTO


func is_off(category: String) -> bool:
	return level(category) == OFF


## Every category to one level ("Turn all automation off").
func set_all(new_level: String) -> void:
	for c: String in levels:
		levels[c] = new_level


func to_dict() -> Dictionary:
	var out := {}
	for c: String in levels:
		out[c] = levels[c]
	return out


func load_dict(d: Dictionary) -> void:
	for k: Variant in d:
		set_level(String(k), String(d[k]))


static func categories() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c: Variant in _load().get("categories", []):
		out.append(c)
	return out


static func level_defs() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for l: Variant in _load().get("levels", []):
		out.append(l)
	return out


static func level_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for l: Dictionary in level_defs():
		out.append(String(l["id"]))
	return out


static func _load() -> Dictionary:
	if _data.is_empty():
		var r := JsonUtil.read_file(DATA_FILE)
		_data = r.value if r.ok and r.value is Dictionary else {"categories": [], "levels": []}
	return _data
