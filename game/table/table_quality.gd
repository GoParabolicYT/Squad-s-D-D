class_name TableQuality
extends RefCounted
## The graphics quality tier the table renders at (Low / Medium / High / Ultra), behind one small adapter.
##
## The tiers' numbers live in game/table/data/quality_tiers.json (from docs/data/art_direction.json). Which
## tier is in use comes from the Graphics service (autoload "Graphics", `tier() -> String`) when it is
## running, so the table follows the player's Graphics settings; otherwise from the data file's default.

const DATA := "res://game/table/data/quality_tiers.json"

static var _data: Dictionary = {}
static var override_tier: String = ""


static func data() -> Dictionary:
	if _data.is_empty():
		var r := JsonUtil.read_file(DATA)
		_data = r.value if r.ok and r.value is Dictionary else {"default": "medium", "tiers": {"medium": {}}}
	return _data


## The tier name in use: an explicit override, else the Graphics service, else the data file's default.
static func current() -> String:
	if not override_tier.is_empty():
		return override_tier
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		var g := (loop as SceneTree).root.get_node_or_null("/root/Graphics")
		var method := "tier" if g != null and g.has_method("tier") else "tier_name"
		if g != null and g.has_method(method):
			var name := String(g.call(method))
			if (data().get("tiers", {}) as Dictionary).has(name):
				return name
	return String(data().get("default", "high"))


static func tier(name: String = "") -> Dictionary:
	var tiers: Dictionary = data().get("tiers", {})
	var key := name if not name.is_empty() else current()
	return tiers.get(key, tiers.get("high", {}))


static func names() -> Array:
	return data().get("order", ["low", "medium", "high", "ultra"])
