class_name PowerCatalog
extends RefCounted
## The DM's world powers as data (core/powers/data/powers.json): every spell, blast and world event the DM can
## unleash, the lingering zones, the weather and the light. Read-only; loaded once. Also the geometry the
## palette needs: which tokens stand inside an area.

const PATH := "res://core/powers/data/powers.json"

static var _data: Dictionary = {}


static func data() -> Dictionary:
	if _data.is_empty():
		var f := FileAccess.open(PATH, FileAccess.READ)
		if f != null:
			var parsed: Variant = JSON.parse_string(f.get_as_text())
			if parsed is Dictionary:
				_data = parsed
		if _data.is_empty():
			push_warning("Powers: %s didn't load." % PATH)
			_data = {"groups": [], "powers": {}, "zones": {}, "weather": [], "light": [], "tints": []}
	return _data


static func power(id: String) -> Dictionary:
	var p: Variant = (data().get("powers", {}) as Dictionary).get(id, {})
	return p if p is Dictionary else {}


static func zone(id: String) -> Dictionary:
	var z: Variant = (data().get("zones", {}) as Dictionary).get(id, {})
	return z if z is Dictionary else {}


## [[group id, label], ...] in palette order.
static func groups() -> Array:
	return data().get("groups", [])


## The powers of a group, in the file's order: [{"id", ...power}].
static func powers_in(group: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var all: Dictionary = data().get("powers", {})
	for id: Variant in all:
		var p: Dictionary = all[id]
		if String(p.get("group", "")) == group:
			var e := p.duplicate(true)
			e["id"] = String(id)
			out.append(e)
	return out


static func zone_ids() -> Array[String]:
	var out: Array[String] = []
	for id: Variant in data().get("zones", {}):
		out.append(String(id))
	return out


## [[id, label], ...]
static func weather_kinds() -> Array:
	return data().get("weather", [])


static func light_presets() -> Array:
	return data().get("light", [])


static func tints() -> Array:
	return data().get("tints", [])


## A power's suggested save as a one-line text: "Dex save DC 15: 8d6 fire, half on a success".
static func save_text(save: Dictionary) -> String:
	if save.is_empty():
		return ""
	var t := "%s save DC %d" % [String(save.get("ability", "dex")).capitalize(), int(save.get("dc", 10))]
	var parts: PackedStringArray = []
	if save.has("damage"):
		parts.append("%s %s" % [String(save["damage"]), String(save.get("type", ""))])
	if save.has("condition"):
		parts.append(String(save["condition"]))
	if not parts.is_empty():
		t += ": " + ", ".join(parts)
	if bool(save.get("half", false)):
		t += ", half on a success"
	return t


## The ids of the tokens on `map` whose centre is inside a circle (cells, radius in feet), nearest first.
## `include_hidden`: the DM's hidden tokens too.
static func tokens_in(state: Dictionary, map_id: String, at: Vector2, radius_ft: float, include_hidden: bool = true) -> Array[String]:
	var m: Variant = StateStore.read(state, "table/maps/" + map_id, {})
	if not m is Dictionary:
		return []
	var grid: Dictionary = (m as Dictionary).get("grid", {}) if (m as Dictionary).get("grid") is Dictionary else {}
	var r_cells := radius_ft / TableGrid.feet_per_cell(grid)
	var found: Array = []
	var toks: Variant = (m as Dictionary).get("tokens", {})
	if not toks is Dictionary:
		return []
	for id: Variant in toks:
		var t: Dictionary = (toks as Dictionary)[id]
		if bool(t.get("hidden", false)) and not include_hidden:
			continue
		var p := Vector2(float(t.get("x", 0.0)), float(t.get("y", 0.0)))
		var d := p.distance_to(at)
		if d <= r_cells + 0.01:
			found.append([d, String(id)])
	found.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var out: Array[String] = []
	for f: Array in found:
		out.append(String(f[1]))
	return out
