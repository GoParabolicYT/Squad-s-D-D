class_name OverlandPlaces
extends RefCounted
## The public overland map as the travel rules need it: the map's scale, the places on the players' map
## (world/iknoxia.json) in world metres (where a place is built in 3D, world/data/sites.json, the spot of
## its settlement rather than of its painted label), and travel time by pace. Read-only, loaded once. Without the world
## folder (a checkout that leaves it out) it quietly falls back to the same built-in scale and paces, and
## knows no places.
##
## World metres: x east, z south, origin at the map's top-left corner, like WorldData.

const MAP_JSON := "res://world/iknoxia.json"
const SITES_JSON := "res://world/data/sites.json"
const METRES_PER_MILE := 1609.344
const PACES: Array[String] = ["slow", "normal", "fast"]
const DEFAULT_PACE := "normal"
## Used only when world/iknoxia.json is missing.
const FALLBACK := {"size": [1536, 1024], "scale": {"px_per_mile": 1.517}, "travel_miles_per_day": {"slow": 18, "normal": 24, "fast": 30}}

static var _info: Dictionary = {}
static var _places: Dictionary = {}  # id -> {"id", "name", "kind", "x_m", "z_m"}


static func info() -> Dictionary:
	if _info.is_empty():
		_info = FALLBACK.duplicate(true)
		if FileAccess.file_exists(MAP_JSON):
			var r := JsonUtil.read_file(MAP_JSON)
			if r.ok and r.value is Dictionary:
				_info = r.value
		var per := m_per_px()
		for e: Variant in _info.get("places", []):
			if not (e is Dictionary):
				continue
			var d: Dictionary = e
			var pos: Variant = d.get("pos")
			if not (pos is Array) or (pos as Array).size() < 2:
				continue
			var id := String(d.get("id", ""))
			_places[id] = {"id": id, "name": String(d.get("name", id)), "kind": String(d.get("kind", "")), "x_m": float((pos as Array)[0]) * per, "z_m": float((pos as Array)[1]) * per}
		if FileAccess.file_exists(SITES_JSON):
			var r := JsonUtil.read_file(SITES_JSON)
			if r.ok and r.value is Dictionary:
				for e: Variant in (r.value as Dictionary).get("sites", []):
					if not (e is Dictionary) or not _places.has(String((e as Dictionary).get("id", ""))):
						continue
					var at: Variant = (e as Dictionary).get("pos_px")
					if at is Array and (at as Array).size() >= 2:
						var pl: Dictionary = _places[String((e as Dictionary)["id"])]
						pl["x_m"] = float((at as Array)[0]) * per
						pl["z_m"] = float((at as Array)[1]) * per
	return _info


static func m_per_px() -> float:
	var scale: Dictionary = (_info if not _info.is_empty() else FALLBACK).get("scale", {})
	return METRES_PER_MILE / maxf(0.001, float(scale.get("px_per_mile", 1.517)))


static func width_m() -> float:
	var size: Array = info().get("size", [1536, 1024])
	return float(size[0]) * m_per_px()


static func depth_m() -> float:
	var size: Array = info().get("size", [1536, 1024])
	return float(size[1]) * m_per_px()


## A place on the players' map: {"id", "name", "kind", "x_m", "z_m"}, or {} if there is none by that id.
static func place(id: String) -> Dictionary:
	info()
	return _places.get(id, {})


static func is_public(id: String) -> bool:
	info()
	return _places.has(id)


static func place_ids() -> Array[String]:
	info()
	var out: Array[String] = []
	for id: String in _places:
		out.append(id)
	return out


static func inside(x_m: float, z_m: float) -> bool:
	return is_finite(x_m) and is_finite(z_m) and x_m >= 0.0 and z_m >= 0.0 and x_m <= width_m() and z_m <= depth_m()


static func miles(metres: float) -> float:
	return metres / METRES_PER_MILE


static func miles_per_day(pace: String) -> float:
	var t: Dictionary = info().get("travel_miles_per_day", {})
	return float(t.get(pace, t.get(DEFAULT_PACE, 24)))


## Days on the road for a distance at a pace: the same rule as WorldData.travel_days.
static func travel_days(metres: float, pace: String = DEFAULT_PACE) -> float:
	return miles(metres) / maxf(0.001, miles_per_day(pace))


static func is_pace(pace: String) -> bool:
	return PACES.has(pace)


## "12 miles / 0.5 days" for HUDs and history (travel time at `pace`).
static func describe_trip(metres: float, pace: String) -> String:
	return describe(miles(metres), travel_days(metres, pace))


static func describe(mi: float, days: float) -> String:
	var mi_text := ("%.1f" % mi) if mi < 10.0 else ("%d" % roundi(mi))
	var day_text := ("%.1f" % days) if days < 10.0 else ("%d" % roundi(days))
	return "%s %s / %s %s" % [mi_text, "mile" if mi_text == "1.0" else "miles", day_text, "day" if day_text == "1.0" else "days"]
