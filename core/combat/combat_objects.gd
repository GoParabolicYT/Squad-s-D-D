class_name CombatObjects
extends RefCounted
## Objects in a fight (D3-SYS-05): a door, a crate, a statue or a stretch of wall someone means to break. An
## object joins the order as a combatant that never takes a turn ({"object": true} in its spec) with an AC, hit
## points and an optional damage threshold (a single blow under it does nothing). Objects are immune to poison
## and psychic damage. At 0 HP it breaks, and the door or prop it stands for ("link") leaves the map, which
## opens the way (and shows the players what lies behind). The presets follow the 5e rules for objects: AC by
## material, hit points by size and how sturdy it is.

const PRESETS: Array[Dictionary] = [
	{"id": "door_wood", "name": "Wooden door", "ac": 15, "hp": 18, "threshold": 0},
	{"id": "door_iron", "name": "Iron door", "ac": 19, "hp": 27, "threshold": 0},
	{"id": "crate", "name": "Crate or barrel", "ac": 15, "hp": 9, "threshold": 0},
	{"id": "window", "name": "Window", "ac": 13, "hp": 9, "threshold": 0},
	{"id": "statue", "name": "Statue", "ac": 17, "hp": 27, "threshold": 0},
	{"id": "wall_stone", "name": "Stone wall (a 10-foot section)", "ac": 17, "hp": 27, "threshold": 10},
]
const IMMUNE: Array[String] = ["poison", "psychic"]
const LINK_COLLS: Array[String] = ["props", "walls"]


static func preset(preset_id: String) -> Dictionary:
	for p: Dictionary in PRESETS:
		if String(p["id"]) == preset_id:
			return p
	return {}


## The doors and props on `map_id` an object can stand for, doors first: [{coll, id, label}].
static func breakables(state: Dictionary, map_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var m := TableData.map_of(state, map_id)
	if m.is_empty():
		return out
	var doors: Array[Dictionary] = []
	for wv: Variant in TableData.items(m, "walls").values():
		var w: Dictionary = wv
		if not WallModule.is_door(w):
			continue
		var a := TableModule.point(w.get("a"))
		var b := TableModule.point(w.get("b"))
		var mid := (a + b) / 2.0
		var what := "Secret door" if String(w.get("kind", "")) == "secret" else "Door"
		doors.append({"coll": "walls", "id": String(w.get("id", "")), "label": "%s at %d, %d" % [what, roundi(mid.x), roundi(mid.y)]})
	var props: Array[Dictionary] = []
	for pv: Variant in TableData.items(m, "props").values():
		var p: Dictionary = pv
		var label := String(p.get("label", ""))
		if label.is_empty():
			label = String(p.get("def", "prop")).replace("_", " ").capitalize()
		props.append({"coll": "props", "id": String(p.get("id", "")), "label": "%s at %d, %d" % [label, floori(float(p.get("x", 0.0))), floori(float(p.get("y", 0.0)))]})
	var by_label := func(x: Dictionary, y: Dictionary) -> bool: return String(x["label"]) < String(y["label"])
	doors.sort_custom(by_label)
	props.sort_custom(by_label)
	out.append_array(doors)
	out.append_array(props)
	return out


## A combatant spec for an object from a preset (or {ac, hp, threshold, name}); `link`: {map, coll, id} of the
## door or prop it stands for, or {}.
static func spec(p: Dictionary, link: Dictionary = {}, object_name: String = "") -> Dictionary:
	var out := {"object": true, "name": object_name if not object_name.is_empty() else String(p.get("name", "Object")),
		"ac": int(p.get("ac", 15)), "hp": maxi(1, int(p.get("hp", 1))), "threshold": maxi(0, int(p.get("threshold", 0))), "init": 0}
	if not link.is_empty():
		out["link"] = {"map": String(link.get("map", "")), "coll": String(link.get("coll", "")), "id": String(link.get("id", ""))}
	return out


## A clean link ({} for none), or a failure when it names something that isn't a door or prop on that map.
static func check_link(state: Dictionary, raw: Variant) -> Result:
	if not (raw is Dictionary) or (raw as Dictionary).is_empty():
		return Result.success({})
	var r: Dictionary = raw
	var map_id := String(r.get("map", ""))
	var coll := String(r.get("coll", ""))
	var item_id := String(r.get("id", ""))
	var it := TableData.item(TableData.map_of(state, map_id), coll, item_id) if coll in LINK_COLLS else {}
	if it.is_empty() or (coll == "walls" and not WallModule.is_door(it)):
		return Result.fail(&"no_link", "That door or prop isn't on the map any more.")
	return Result.success({"map": map_id, "coll": coll, "id": item_id})


## The events that take a broken object's door or prop off the map, with what the players newly see.
static func break_specs(state: Dictionary, c: Dictionary) -> Array:
	var lk: Variant = c.get("link")
	if not (lk is Dictionary):
		return []
	var map_id := String((lk as Dictionary).get("map", ""))
	var coll := String((lk as Dictionary).get("coll", ""))
	var m := TableData.map_of(state, map_id)
	var it := TableData.item(m, coll, String((lk as Dictionary).get("id", "")))
	if it.is_empty():
		return []
	return WallModule._with_growth(state, m, [TableModule.removed(map_id, coll, it)])
