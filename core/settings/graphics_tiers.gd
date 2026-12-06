class_name GraphicsTiers
extends RefCounted
## The graphics ladder: High (the owner's defaults), Medium, Low. When the live table runs slowly,
## GraphicsService offers "Lower graphics" once, and this works out what that step changes. The ladder is
## data (core/settings/data/graphics_tiers.json). Pure: setting values in, setting values out
## (tests/unit/test_graphics_tiers.gd).

const DATA_PATH := "res://core/settings/data/graphics_tiers.json"

static var _data: Dictionary = {}


## The settings the ladder moves.
static func keys() -> PackedStringArray:
	return PackedStringArray((_load().get("cheaper", {}) as Dictionary).keys())


## The tier `values` stand on, read from the base quality ("high" when it isn't on the ladder).
static func current(values: Dictionary) -> String:
	var ladder: Array = _load().get("ladder", [])
	var quality := String(values.get("graphics/quality", "high"))
	return quality if ladder.has(quality) else "high"


## The tier one step below `values` (the lowest tier stays the lowest).
static func below(values: Dictionary) -> String:
	var ladder: Array = _load().get("ladder", [])
	if ladder.is_empty():
		return ""
	return String(ladder[mini(ladder.find(current(values)) + 1, ladder.size() - 1)])


## What "Lower graphics" changes: the next tier's values, keeping only the ones that are cheaper than now.
## Empty when nothing can go lower.
static func next_down(values: Dictionary) -> Dictionary:
	var data := _load()
	var target: Dictionary = (data.get("tiers", {}) as Dictionary).get(below(values), {})
	var cheaper: Dictionary = data.get("cheaper", {})
	var out := {}
	for key: String in target:
		var order: Array = cheaper.get(key, [])
		if order.find(target[key]) > order.find(values.get(key)):
			out[key] = target[key]
	return out


## The tier's values as the data file gives them.
static func values_for(tier: String) -> Dictionary:
	return ((_load().get("tiers", {}) as Dictionary).get(tier, {}) as Dictionary).duplicate()


## "High", "Medium" or "Low".
static func label(tier: String) -> String:
	return String((_load().get("labels", {}) as Dictionary).get(tier, tier.capitalize()))


static func _load() -> Dictionary:
	if _data.is_empty():
		var read := JsonUtil.read_file(DATA_PATH)
		if read.ok and read.value is Dictionary:
			_data = read.value
		else:
			push_warning("The graphics ladder couldn't be read (%s), so Lantern can't offer to lower graphics." % DATA_PATH)
			_data = {"ladder": [], "labels": {}, "tiers": {}, "cheaper": {}}
	return _data
