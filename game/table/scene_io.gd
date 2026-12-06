class_name TableSceneIO
extends RefCounted
## Saved scenes: a map with its walls and doors, lights, difficult terrain, props and (optionally) the
## creatures on it, as one JSON file (format "lantern.scene", schema game/table/data/scene.schema.json).
##
## Loading turns a file into ordinary table commands, so a loaded scene is checked, undoable and synced
## like anything the DM builds by hand. Files can live anywhere (for example a campaign folder outside the
## repo): `load_file()` takes any path, resolves a relative map image against the file's own folder and
## copies outside images into user://maps/, so the table's state never carries a path from someone's PC.

const FORMAT := "lantern.scene"
const VERSION := 1


## A map from the table state as a scene. Party tokens (those with an owner) stay out unless asked for.
static func to_scene(map: Dictionary, include_party: bool = false) -> Dictionary:
	var scene := {"format": FORMAT, "version": VERSION, "name": String(map.get("name", "Scene")),
		"map": {"cols": map.get("cols", 20), "rows": map.get("rows", 20), "grid": map.get("grid", TableGrid.default_grid()),
			"ambient": map.get("ambient", "bright"), "environment": map.get("environment", ""),
			"image": String(map.get("image", "")), "image_hash": String(map.get("image_hash", "")), "image_size": map.get("image_size", [])},
		"walls": _values(map, "walls"), "lights": _values(map, "lights"), "terrain": _values(map, "terrain"),
		"props": _values(map, PropModule.COLL), "tokens": []}
	var toks: Array = []
	for t: Variant in _values(map, "tokens"):
		var tok: Dictionary = (t as Dictionary).duplicate(true)
		if not include_party and not String(tok.get("owner", "")).is_empty():
			continue
		tok.erase("moved_ft")
		tok["at"] = [tok.get("x", 0.5), tok.get("y", 0.5)]
		toks.append(tok)
	scene["tokens"] = toks
	return scene


static func _values(map: Dictionary, coll: String) -> Array:
	var items := TableData.items(map, coll)
	var ids := items.keys()
	ids.sort()
	var out: Array = []
	for id: Variant in ids:
		out.append((items[id] as Dictionary).duplicate(true))
	return out


## Checks a scene's shape. Returns ok, or a failure with a sentence for the DM.
static func validate(scene: Variant) -> Result:
	if not (scene is Dictionary):
		return Result.fail(&"bad_scene", "That file isn't a Lantern scene.")
	var s: Dictionary = scene
	if String(s.get("format", "")) != FORMAT:
		return Result.fail(&"bad_scene", "That file isn't a Lantern scene (it has no \"format\": \"%s\")." % FORMAT)
	if int(s.get("version", 0)) < 1 or int(s.get("version", 0)) > VERSION:
		return Result.fail(&"bad_version", "That scene was saved by a newer Lantern (version %d)." % int(s.get("version", 0)))
	if not (s.get("map") is Dictionary):
		return Result.fail(&"bad_scene", "The scene has no \"map\" section.")
	for key: String in ["walls", "lights", "terrain", "props", "tokens"]:
		if s.has(key) and not (s[key] is Array):
			return Result.fail(&"bad_scene", "The scene's \"%s\" should be a list." % key)
	return Result.success()


## The commands that build `scene` as map `map_id` (fresh ids are made for everything but walls, so doors
## keep their ids). `image` replaces the scene's own image path when given. The map gets the picture's
## sha256 as "image_hash", which is how players' PCs receive it.
static func commands(scene: Dictionary, map_id: String, image: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var m: Dictionary = scene.get("map", {})
	var img := image if not image.is_empty() else String(m.get("image", ""))
	# players get the picture by its hash; the file at hand wins over a hash saved in the scene
	var img_hash := TableAssets.hash_file(img) if not img.begins_with("res://") else ""
	if img_hash.is_empty() and TableModule.is_sha256(String(m.get("image_hash", ""))):
		img_hash = String(m["image_hash"])
	var create := {"id": map_id, "name": String(scene.get("name", "Scene")), "image": img, "image_hash": img_hash,
		"grid": m.get("grid", TableGrid.default_grid()), "cols": m.get("cols", 20), "rows": m.get("rows", 20),
		"ambient": m.get("ambient", "bright"), "environment": m.get("environment", ""), "activate": true}
	if m.get("image_size") is Array and (m["image_size"] as Array).size() == 2:
		create["image_size"] = m["image_size"]
	out.append({"type": TableModule.MAP_CREATE, "payload": create})
	var walls: Array = scene.get("walls", [])
	if not walls.is_empty():
		out.append({"type": WallModule.CREATE, "payload": {"map": map_id, "walls": walls}})
	for l: Variant in scene.get("lights", []):
		if l is Dictionary:
			var light := (l as Dictionary).duplicate()
			light.erase("id")
			out.append({"type": WallModule.LIGHT_CREATE, "payload": {"map": map_id, "light": light}})
	for t: Variant in scene.get("terrain", []):
		if t is Dictionary:
			var ter := (t as Dictionary).duplicate()
			ter.erase("id")
			ter["map"] = map_id
			out.append({"type": WallModule.TERRAIN_CREATE, "payload": ter})
	var props: Array = []
	for p: Variant in scene.get("props", []):
		if p is Dictionary:
			var prop := (p as Dictionary).duplicate(true)
			prop.erase("id")
			props.append(prop)
	for i in range(0, props.size(), PropModule.MAX_PER_CALL):
		out.append({"type": PropModule.CREATE, "payload": {"map": map_id, "props": props.slice(i, i + PropModule.MAX_PER_CALL)}})
	for t: Variant in scene.get("tokens", []):
		if t is Dictionary:
			var tok := (t as Dictionary).duplicate(true)
			tok.erase("id")
			out.append({"type": TokenModule.CREATE, "payload": {"map": map_id, "token": tok}})
	return out


## Reads a scene file from any path. On success the value is {"scene", "commands", "map_id"}; the map id
## comes from the file name, so loading the same file twice asks for the same map (the second is refused).
static func load_file(path: String, map_id: String = "") -> Result:
	var r := JsonUtil.read_file(path)
	if not r.ok:
		return Result.fail(&"unreadable", "Lantern couldn't read that scene file.")
	var ok := validate(r.value)
	if not ok.ok:
		return ok
	var scene: Dictionary = r.value
	var id := map_id if not map_id.is_empty() else id_for(path)
	var image := _import_image(String((scene["map"] as Dictionary).get("image", "")), path.get_base_dir())
	return Result.success({"scene": scene, "commands": commands(scene, id, image), "map_id": id})


## A tidy map id from a file name ("Old Mill.json" -> "scene_old_mill").
static func id_for(path: String) -> String:
	var out := "scene_"
	for ch: String in path.get_file().get_basename().to_lower():
		out += ch if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") else "_"
	while out.contains("__"):
		out = out.replace("__", "_")
	return out.trim_suffix("_").left(40)


## Writes `map` as a scene file.
static func save_file(path: String, map: Dictionary, include_party: bool = false) -> Result:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return Result.fail(&"unwritable", "Lantern couldn't save the scene there.")
	f.store_string(JsonUtil.stringify(to_scene(map, include_party), "\t"))
	f.close()
	return Result.success(path)


## A scene's map image as a path every PC can use: res:// and user:// stay; files elsewhere (relative to
## the scene file, or absolute) are copied into user://maps/.
static func _import_image(image: String, base_dir: String) -> String:
	if image.is_empty() or image.begins_with("res://") or image.begins_with("user://"):
		return image
	var src := image if image.is_absolute_path() else base_dir.path_join(image)
	if not FileAccess.file_exists(src):
		return ""
	var dest := "user://maps/" + src.get_file().validate_filename()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://maps"))
	if DirAccess.copy_absolute(src, ProjectSettings.globalize_path(dest)) != OK:
		return ""
	return dest
