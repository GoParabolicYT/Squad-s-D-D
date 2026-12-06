extends RefCounted
## "Places by day": the DM's interiors pack grouped by story day, from the pack's days.json
## ({"days": [{"day", "title", "areas": [{"interior", "name", "description", "maps"}]}]}, day 0 = other places).
## Pure helpers for the table screen's dialog (ui/screens/table/places_by_day.gd) and the map picker. An older
## pack without days.json simply has no days: the panel then offers the plain "Load interiors" only.

const FILE := "days.json"

static var _cache := {}  # path -> {"stamp": int, "days": Array}


## The pack's days (sorted, "Other places" last), [] when the pack has no days.json or it can't be read.
static func days_in(dir: String) -> Array:
	if dir.is_empty():
		return []
	var path := dir.path_join(FILE)
	if not FileAccess.file_exists(path):
		return []
	var stamp := FileAccess.get_modified_time(path)
	var hit: Dictionary = _cache.get(path, {})
	if not hit.is_empty() and int(hit["stamp"]) == stamp:
		return hit["days"]
	var r := JsonUtil.read_file(path)
	var out := clean(r.value) if r.ok else []
	_cache[path] = {"stamp": stamp, "days": out}
	return out


## Keeps the well-formed days and areas of a parsed days.json, numbered days first, "Other places" (0) last.
static func clean(data: Variant) -> Array:
	var out: Array = []
	var raw: Variant = (data as Dictionary).get("days") if data is Dictionary else null
	if not (raw is Array):
		return out
	for v: Variant in raw:
		if not (v is Dictionary):
			continue
		var dd: Dictionary = v
		var areas: Array = []
		var list: Array = dd["areas"] if dd.get("areas") is Array else []
		for a: Variant in list:
			if not (a is Dictionary):
				continue
			var ad: Dictionary = a
			var iid := String(ad.get("interior", ""))
			if iid.is_empty():
				continue
			var maps: Array = []
			var ml: Array = ad["maps"] if ad.get("maps") is Array else []
			for m: Variant in ml:
				maps.append(String(m))
			areas.append({"interior": iid, "name": String(ad.get("name", iid)),
				"description": String(ad.get("description", "")), "maps": maps})
		out.append({"day": int(dd.get("day", 0)), "title": String(dd.get("title", "")), "areas": areas})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var da := int(a["day"]) if int(a["day"]) > 0 else 1000
		var db := int(b["day"]) if int(b["day"]) > 0 else 1000
		return da < db)
	return out


## "Day 2" or "Other places".
static func day_name(day: int) -> String:
	return "Day %d" % day if day > 0 else "Other places"


## The interior ids of one day entry.
static func interiors_of(day: Dictionary) -> Array:
	var ids: Array = []
	for a: Dictionary in day.get("areas", []):
		if not a["interior"] in ids:
			ids.append(a["interior"])
	return ids


## Map id -> the first story day it's used on (other places left out), for the map picker.
static func day_of_maps(days: Array) -> Dictionary:
	var out := {}
	for d: Dictionary in days:
		if int(d["day"]) <= 0:
			continue
		for a: Dictionary in d["areas"]:
			for m: String in a["maps"]:
				if not out.has(m):
					out[m] = int(d["day"])
	return out


## The map picker's text for a map: "D2 · name" when the map has a day.
static func picker_text(name: String, day: int) -> String:
	return "D%d · %s" % [day, name] if day > 0 else name


## Loads only these interiors from the pack through `send` (TableInteriors.load_pack with `only`).
static func load_some(state: Dictionary, send: Callable, dir: String, ids: Array) -> Result:
	if ids.is_empty():
		return Result.fail(&"nothing_picked", "Tick at least one place first.")
	return TableInteriors.load_pack(state, send, dir, ids)
