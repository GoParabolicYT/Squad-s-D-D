class_name InteriorSurfaces
extends RefCounted
## Which floor and wall materials an interior map uses (game/interiors/data/interior_surfaces.json): by the
## kind of place (InteriorModule space kind), with overrides by floor name ("<interior>__cellar" gets cellar
## stone whatever the building). The table's board and wall views ask `for_map()`. A set whose files aren't on
## this PC comes back with "available": false, and the view keeps its procedural shader.

const DATA := "res://game/interiors/data/interior_surfaces.json"
const MAPS := {"albedo": "diff", "normal": "nor_gl", "arm": "arm", "height": "disp"}

static var _data: Dictionary = {}


static func data() -> Dictionary:
	if _data.is_empty():
		var r := JsonUtil.read_file(DATA)
		_data = r.value if r.ok and r.value is Dictionary else {"sets": {}, "kinds": {}, "floors": {}}
	return _data


## {"floor": set, "wall": set} for a map, or {} when the map isn't an interior. Each set:
## {id, name, tile_m, files: {albedo, normal, arm, height} (res:// paths), available: bool}.
static func for_map(state: Dictionary, map_id: String) -> Dictionary:
	var space: Dictionary = InteriorModule.spaces(state).get(map_id, {})
	if space.is_empty():
		return {}
	var pick: Dictionary = (data().get("kinds", {}) as Dictionary).get(String(space.get("kind", "interior")), {})
	var level := map_id.get_slice("__", 1) if map_id.contains("__") else ""
	var by_floor: Dictionary = (data().get("floors", {}) as Dictionary).get(level, {})
	if not by_floor.is_empty():
		pick = by_floor
	if pick.is_empty():
		pick = (data().get("kinds", {}) as Dictionary).get("interior", {})
	return {"floor": set_info(String(pick.get("floor", ""))), "wall": set_info(String(pick.get("wall", "")))}


## One set's files and whether they're on this PC.
static func set_info(id: String) -> Dictionary:
	var s: Dictionary = (data().get("sets", {}) as Dictionary).get(id, {})
	if id.is_empty() or s.is_empty():
		return {}
	var res := String(data().get("resolution", "4k"))
	var dir := String(data().get("folder", "res://assets/hq/polyhaven/")).path_join(id)
	var files: Dictionary = {}
	var ok := true
	var prefix := String(s.get("file_prefix", id))  # a shorter file name where the standard one is too long for Windows
	for role: String in MAPS:
		var path := dir.path_join("%s_%s_%s.jpg" % [prefix, String(MAPS[role]), res])
		files[role] = path
		if not FileAccess.file_exists(path):
			ok = false
	return {"id": id, "name": String(s.get("name", id)), "tile_m": float(s.get("tile_m", 2.0)), "files": files, "available": ok}


## Every set id the data names (for the asset manifest and the audit).
static func all_sets() -> Array[String]:
	var out: Array[String] = []
	for id: Variant in (data().get("sets", {}) as Dictionary):
		out.append(String(id))
	out.sort()
	return out
