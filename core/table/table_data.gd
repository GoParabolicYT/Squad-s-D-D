class_name TableData
extends RefCounted
## The table's JSON definitions (core/table/data/*.json) and small readers for the table state.
##
## State layout (all JSON-shaped, under state["table"]):
##   maps: {map_id: map}        several per campaign; the party can be split across them
##   active_map: String         the map the DM is showing everyone by default
##   views: {actor: map_id}     a player shown a different map (a split party)
##   settings: {...}            the DM's table rules (data/table_defaults.json)
##   requests: {id: request}    moves and door openings waiting for the DM
##   look: {...}                the DM's latest "Look here"
## A map: {id, name, image, image_size, grid, cols, rows, ambient, environment,
##         tokens, walls, lights, terrain, drawings, markers, notes, templates, pings: {id: item},
##         explored: {actor: base64 bitset}}

const DATA_DIR := "res://core/table/data/"
const ROOT := "table"
const COLLECTIONS := ["tokens", "walls", "lights", "terrain", "drawings", "markers", "notes", "templates", "pings", "props", "fires", "traps"]

static var _cache: Dictionary = {}


## A data file from core/table/data, parsed once ({} when missing or broken).
static func load_json(file: String) -> Dictionary:
	if _cache.has(file):
		return _cache[file]
	var r := JsonUtil.read_file(DATA_DIR + file)
	var d: Dictionary = r.value if r.ok and r.value is Dictionary else {}
	_cache[file] = d
	return d


static func sizes() -> Dictionary:
	return load_json("token_sizes.json").get("sizes", {})


static func size_info(size: String) -> Dictionary:
	var all := sizes()
	return all.get(size, all.get("medium", {"footprint": 1, "base_cells": 0.84, "height_m": 1.8}))


static func footprint(size: String) -> int:
	return int(size_info(size).get("footprint", 1))


static func defaults() -> Dictionary:
	return load_json("table_defaults.json")


static func default_settings() -> Dictionary:
	return (defaults().get("settings", {}) as Dictionary).duplicate(true)


static func limit(key: String, fallback: int) -> int:
	return int((defaults().get("limits", {}) as Dictionary).get(key, fallback))


static func vision_rules() -> Dictionary:
	return load_json("vision_rules.json")


static func light_preset(id: String) -> Dictionary:
	return ((vision_rules().get("light_presets", {}) as Dictionary).get(id, {}) as Dictionary).duplicate()


# ------------------------------------------------------------------------------------------------ state

static func root(state: Dictionary) -> Dictionary:
	var t: Variant = state.get(ROOT, {})
	return t if t is Dictionary else {}


static func maps(state: Dictionary) -> Dictionary:
	return root(state).get("maps", {})


static func map_of(state: Dictionary, map_id: String) -> Dictionary:
	return maps(state).get(map_id, {})


static func settings(state: Dictionary) -> Dictionary:
	var s: Dictionary = default_settings()
	s.merge(root(state).get("settings", {}), true)
	return s


static func setting(state: Dictionary, key: String, fallback: Variant = null) -> Variant:
	return settings(state).get(key, fallback)


static func items(map: Dictionary, coll: String) -> Dictionary:
	var d: Variant = map.get(coll, {})
	return d if d is Dictionary else {}


static func item(map: Dictionary, coll: String, id: String) -> Dictionary:
	return items(map, coll).get(id, {})


static func token(state: Dictionary, map_id: String, id: String) -> Dictionary:
	return item(map_of(state, map_id), "tokens", id)


## The map `actor` is looking at: their own assignment when the party is split, else the active map.
static func map_for(state: Dictionary, actor: String) -> String:
	var t := root(state)
	var views: Dictionary = t.get("views", {})
	var mine := String(views.get(actor, ""))
	if not mine.is_empty() and maps(state).has(mine):
		return mine
	return String(t.get("active_map", ""))


static func vec(v: Variant, fallback: Vector2 = Vector2.ZERO) -> Vector2:
	if v is Array and (v as Array).size() >= 2:
		return Vector2(float((v as Array)[0]), float((v as Array)[1]))
	return fallback


static func arr(p: Vector2) -> Array:
	return [p.x, p.y]


static func token_pos(tok: Dictionary) -> Vector2:
	return Vector2(float(tok.get("x", 0.0)), float(tok.get("y", 0.0)))


## Tokens `actor` controls on a map (their own; the DM controls all).
static func owned_tokens(map: Dictionary, actor: String) -> Array[String]:
	var out: Array[String] = []
	var toks := items(map, "tokens")
	for id: String in toks:
		if String((toks[id] as Dictionary).get("owner", "")) == actor:
			out.append(id)
	out.sort()
	return out


## Every player who owns a token on this map, sorted.
static func players_on(map: Dictionary) -> Array[String]:
	var seen: Dictionary = {}
	var toks := items(map, "tokens")
	for id: String in toks:
		var owner := String((toks[id] as Dictionary).get("owner", ""))
		if not owner.is_empty():
			seen[owner] = true
	var out: Array[String] = []
	for k: String in seen:
		out.append(k)
	out.sort()
	return out
