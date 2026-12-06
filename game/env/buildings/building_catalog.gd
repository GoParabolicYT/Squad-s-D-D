class_name BuildingCatalog
extends RefCounted
## Reads game/env/data/buildings.json: "kinds" in the shared EnvLibrary catalog format (category, variants
## with scene, scale, footprint_m, y_offset, collision, lod) and "recipes", the small descriptions
## BuildingNode hands to the generators. Also builds any kind directly, for code that does not go through
## EnvLibrary (the demo, tests): BuildingCatalog.build(kind, params, seed).

const PATH := "res://game/env/data/buildings.json"

static var _data: Dictionary = {}


static func data() -> Dictionary:
	if _data.is_empty():
		var r := JsonUtil.read_file(PATH)
		_data = r.value if r.ok and r.value is Dictionary else {"kinds": {}, "recipes": {}}
	return _data


static func kinds() -> Dictionary:
	return data().get("kinds", {})


static func kind(id: String) -> Dictionary:
	return kinds().get(id, {})


static func has(id: String) -> bool:
	return kinds().has(id)


static func recipes() -> Dictionary:
	return data().get("recipes", {})


static func recipe(id: String) -> Dictionary:
	return recipes().get(id, {})


## The variants of a kind (each names a scene and a recipe).
static func variants(id: String) -> Array:
	return kind(id).get("variants", [])


## The variant a seed picks, the same way EnvLibrary does (seed modulo the variant count).
static func variant_for(id: String, seed_value: int) -> Dictionary:
	var v := variants(id)
	if v.is_empty():
		return {}
	return v[posmod(seed_value, v.size())]


## Builds a kind straight from the catalogue: a BuildingNode with the variant's recipe, built now.
static func build(id: String, params: Dictionary = {}, seed_value: int = 0) -> Node3D:
	var v := variant_for(id, seed_value)
	if v.is_empty():
		return null
	var path := String(v.get("scene", ""))
	var node: Node3D = null
	if not path.is_empty() and ResourceLoader.exists(path):
		var ps := load(path) as PackedScene
		if ps != null:
			node = ps.instantiate() as Node3D
	if node == null:
		return null
	if node.has_method("env_build"):
		node.call("env_build", params, seed_value)
	return node
