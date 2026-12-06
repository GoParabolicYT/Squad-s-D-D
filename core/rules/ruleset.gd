class_name Ruleset
extends RefCounted
## Which rules a campaign plays by (Phase 4.1): a base (2014 or 2024) plus a toggle for every rule that
## differs. The toggles and both bases are data (core/rules/data/ruleset_*.json), so a new toggle needs no code
## in this class. A campaign stores `to_dict()`: the base and only the toggles it changed.
##
##   var rules := Ruleset.new("2014")          # SRD 5.1, the default
##   rules.set_value("encumbrance", "variant")  # a house rule
##   rules.value("concentration_dc_cap")        # 0: no cap

const DATA_DIR := "res://core/rules/data"
const DEFAULT_BASE := "2014"
const BASES: Array[String] = ["2014", "2024"]

static var _toggles: Array[Dictionary] = []
static var _bases: Dictionary[String, Dictionary] = {}

var base: String = DEFAULT_BASE
var changed: Dictionary = {}  # toggle id -> value, only where the campaign differs from the base


func _init(base_id: String = DEFAULT_BASE, overrides: Dictionary = {}) -> void:
	base = base_id if BASES.has(base_id) else DEFAULT_BASE
	for k: Variant in overrides:
		set_value(String(k), overrides[k])


## The value of a toggle: the campaign's own choice, else the base's.
func value(toggle: String) -> Variant:
	if changed.has(toggle):
		return changed[toggle]
	return (base_values(base) as Dictionary).get(toggle)


## Sets a toggle. Refuses unknown toggles and values that aren't one of its options.
func set_value(toggle: String, v: Variant) -> Result:
	var def := toggle_def(toggle)
	if def.is_empty():
		return Result.fail(&"unknown_toggle", "There's no rule called '%s'." % toggle)
	var allowed := false
	var labels: Array[String] = []
	for o: Variant in def.get("options", []):
		var opt: Dictionary = o
		labels.append(String(opt.get("label", "")))
		if _same(opt.get("id"), v):
			allowed = true
	if not allowed:
		return Result.fail(&"bad_value", "'%s' can be: %s." % [def.get("label", toggle), ", ".join(labels)])
	if _same((base_values(base) as Dictionary).get(toggle), v):
		changed.erase(toggle)
	else:
		changed[toggle] = v
	return Result.success(v)


## Back to the base's value.
func reset(toggle: String) -> void:
	changed.erase(toggle)


func is_house_rule(toggle: String) -> bool:
	return changed.has(toggle)


func display_name() -> String:
	return String((_base_file(base) as Dictionary).get("name", base))


## What a campaign saves: {"base": "2014", "changed": {...}}.
func to_dict() -> Dictionary:
	return {"base": base, "changed": changed.duplicate(true)}


## Loads what to_dict() made. Unknown toggles or values are skipped and listed in the Result's message.
func load_dict(d: Dictionary) -> Result:
	base = String(d.get("base", DEFAULT_BASE))
	if not BASES.has(base):
		base = DEFAULT_BASE
	changed = {}
	var skipped: Array[String] = []
	var ch: Variant = d.get("changed", {})
	if ch is Dictionary:
		for k: Variant in ch:
			var v: Variant = (ch as Dictionary)[k]
			if typeof(v) == TYPE_FLOAT and float(v) == floorf(float(v)):
				v = int(v)
			if not set_value(String(k), v).ok:
				skipped.append(String(k))
	if skipped.is_empty():
		return Result.success()
	return Result.fail(&"skipped", "Some house rules weren't recognised and were left at their defaults: %s." % ", ".join(skipped))


# ------------------------------------------------------------------------------------------------ data

## Every toggle: {"id", "label", "description", "options": [{"id", "label"}]}.
static func toggles() -> Array[Dictionary]:
	if _toggles.is_empty():
		var r := JsonUtil.read_file(DATA_DIR.path_join("ruleset_toggles.json"))
		if r.ok and r.value is Dictionary:
			for t: Variant in (r.value as Dictionary).get("toggles", []):
				_toggles.append(t)
	return _toggles


static func toggle_def(toggle: String) -> Dictionary:
	for t: Dictionary in toggles():
		if String(t["id"]) == toggle:
			return t
	return {}


## The values a base sets for every toggle.
static func base_values(base_id: String) -> Dictionary:
	return (_base_file(base_id) as Dictionary).get("values", {})


static func _base_file(base_id: String) -> Dictionary:
	if not _bases.has(base_id):
		var r := JsonUtil.read_file(DATA_DIR.path_join("ruleset_%s.json" % base_id))
		_bases[base_id] = r.value if r.ok and r.value is Dictionary else {}
	return _bases[base_id]


static func _same(a: Variant, b: Variant) -> bool:
	if (typeof(a) == TYPE_INT or typeof(a) == TYPE_FLOAT) and (typeof(b) == TYPE_INT or typeof(b) == TYPE_FLOAT):
		return float(a) == float(b)
	return typeof(a) == typeof(b) and a == b
