extends RefCounted
## The DM's own room library: any map on the table saved as a lantern.scene file (TableSceneIO) in
## user://rooms/<slug>.scene.json, listed in user://rooms/library.json ({"rooms": [entry]}). An entry:
## {id (the slug), name, note, tag, cols, rows, walls, props, creatures, saved (date), enemies, party}.
## A saved room also keeps what TableSceneIO leaves out, under "lantern_room": the interiors' kind of place
## (its floor and wall materials) and its name. The Quick room dialog loads a room as a NEW map
## (QuickRoom.commands with "path"), so the saved file never changes by being used.
##
## Every function takes the folder (`dir`) so tests use their own.

const DIR := "user://rooms"
const INDEX := "library.json"
const SUFFIX := ".scene.json"
const EXTRA := "lantern_room"


static func slug(name: String) -> String:
	var out := ""
	for ch: String in name.strip_edges().to_lower():
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9"):
			out += ch
		elif not out.ends_with("_"):
			out += "_"
	out = out.strip_edges().trim_prefix("_").trim_suffix("_").left(40)
	return out if not out.is_empty() else "room"


static func path_of(id: String, dir: String = DIR) -> String:
	return dir.path_join(id + SUFFIX)


## Every saved room, newest first.
static func list(dir: String = DIR) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var r := JsonUtil.read_file(dir.path_join(INDEX))
	if r.ok and r.value is Dictionary and (r.value as Dictionary).get("rooms") is Array:
		for v: Variant in (r.value as Dictionary)["rooms"]:
			if v is Dictionary and FileAccess.file_exists(path_of(String((v as Dictionary).get("id", "")), dir)):
				out.append(v)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a.get("saved", "")) > String(b.get("saved", "")))
	return out


static func find(name_or_id: String, dir: String = DIR) -> Dictionary:
	for e in list(dir):
		if String(e["id"]) == name_or_id or String(e.get("name", "")).to_lower() == name_or_id.strip_edges().to_lower():
			return e
	return {}


static func _write_index(rooms: Array[Dictionary], dir: String) -> Result:
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(dir.path_join(INDEX), FileAccess.WRITE)
	if f == null:
		return Result.fail(&"unwritable", "Lantern couldn't write the room library.")
	f.store_string(JsonUtil.stringify({"rooms": rooms}, "\t"))
	f.close()
	return Result.success()


static func _put(entry: Dictionary, dir: String) -> Result:
	var rooms := list(dir)
	var kept: Array[Dictionary] = []
	for e in rooms:
		if String(e["id"]) != String(entry["id"]):
			kept.append(e)
	kept.append(entry)
	return _write_index(kept, dir)


## A name not used yet: "Name", else "Name (2)", "Name (3)"...
static func free_name(name: String, dir: String = DIR) -> String:
	var n := name.strip_edges() if not name.strip_edges().is_empty() else "Room"
	var k := 2
	var out := n
	while not find(out, dir).is_empty() or FileAccess.file_exists(path_of(slug(out), dir)):
		out = "%s (%d)" % [n, k]
		k += 1
	return out


## The scene for `map_id` with its extras. opts: {enemies (true), party (false), note, tag}.
static func scene_of(state: Dictionary, map_id: String, name: String, opts: Dictionary = {}) -> Dictionary:
	var m := TableData.map_of(state, map_id)
	var scene := TableSceneIO.to_scene(m, bool(opts.get("party", false)))
	scene["name"] = name
	if not bool(opts.get("enemies", true)):
		var keep: Array = []
		for t: Variant in scene.get("tokens", []):
			if not String((t as Dictionary).get("owner", "")).is_empty():
				keep.append(t)
		scene["tokens"] = keep
	var space: Dictionary = InteriorModule.spaces(state).get(map_id, {}) if state.has(InteriorModule.ROOT) else {}
	scene[EXTRA] = {"kind": String(space.get("kind", "")), "note": String(opts.get("note", "")), "tag": String(opts.get("tag", ""))}
	return scene


static func _entry(id: String, scene: Dictionary, opts: Dictionary) -> Dictionary:
	var creatures := 0
	for t: Variant in scene.get("tokens", []):
		if String((t as Dictionary).get("owner", "")).is_empty():
			creatures += 1
	var mp: Dictionary = scene.get("map", {})
	return {"id": id, "name": String(scene.get("name", id)), "note": String(opts.get("note", "")), "tag": String(opts.get("tag", "")),
		"cols": int(mp.get("cols", 0)), "rows": int(mp.get("rows", 0)), "walls": (scene.get("walls", []) as Array).size(),
		"props": (scene.get("props", []) as Array).size(), "creatures": creatures, "saved": Time.get_datetime_string_from_system(false, true),
		"enemies": bool(opts.get("enemies", true)), "party": bool(opts.get("party", false))}


static func _write_scene(path: String, scene: Dictionary) -> Result:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return Result.fail(&"unwritable", "Lantern couldn't save the room there.")
	f.store_string(JsonUtil.stringify(scene, "\t"))
	f.close()
	return Result.success(path)


## Saves map `map_id` as a room called `name`. A name already in the library fails with &"exists" unless
## `replace` (overwrite it) or `copy` (save under a free name). Value: the entry.
static func save(state: Dictionary, map_id: String, name: String, opts: Dictionary = {}, replace: bool = false, copy: bool = false,
		dir: String = DIR) -> Result:
	if TableData.map_of(state, map_id).is_empty():
		return Result.fail(&"no_map", "There's no map to save.")
	var nm := name.strip_edges() if not name.strip_edges().is_empty() else String(TableData.map_of(state, map_id).get("name", "Room"))
	var old := find(nm, dir)
	if not old.is_empty() and not replace and not copy:
		return Result.fail(&"exists", "There's already a room called \"%s\"." % nm)
	if copy:
		nm = free_name(nm, dir)
		old = {}
	var id := String(old["id"]) if not old.is_empty() else slug(nm)
	if old.is_empty():
		var k := 2
		while FileAccess.file_exists(path_of(id, dir)):
			id = "%s_%d" % [slug(nm), k]
			k += 1
	DirAccess.make_dir_recursive_absolute(dir)
	var scene := scene_of(state, map_id, nm, opts)
	var w := _write_scene(path_of(id, dir), scene)
	if not w.ok:
		return w
	var e := _entry(id, scene, opts)
	var put := _put(e, dir)
	return Result.success(e) if put.ok else put


## Overwrites a saved room with the map on the table (its options and note stay).
static func update(id: String, state: Dictionary, map_id: String, dir: String = DIR) -> Result:
	var e := find(id, dir)
	if e.is_empty():
		return Result.fail(&"no_room", "That room isn't in your library any more.")
	return save(state, map_id, String(e["name"]), {"enemies": bool(e.get("enemies", true)), "party": bool(e.get("party", false)),
		"note": String(e.get("note", "")), "tag": String(e.get("tag", ""))}, true, false, dir)


static func rename(id: String, new_name: String, dir: String = DIR) -> Result:
	var e := find(id, dir)
	var nm := new_name.strip_edges()
	if e.is_empty():
		return Result.fail(&"no_room", "That room isn't in your library any more.")
	if nm.is_empty():
		return Result.fail(&"no_name", "Give the room a name.")
	var other := find(nm, dir)
	if not other.is_empty() and String(other["id"]) != id:
		return Result.fail(&"exists", "There's already a room called \"%s\"." % nm)
	var r := JsonUtil.read_file(path_of(id, dir))
	if r.ok and r.value is Dictionary:
		(r.value as Dictionary)["name"] = nm
		_write_scene(path_of(id, dir), r.value)
	e["name"] = nm
	return _put(e, dir)


static func remove(id: String, dir: String = DIR) -> Result:
	var e := find(id, dir)
	if e.is_empty():
		return Result.fail(&"no_room", "That room isn't in your library any more.")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path_of(id, dir)))
	var kept: Array[Dictionary] = []
	for x in list(dir):
		if String(x["id"]) != id:
			kept.append(x)
	return _write_index(kept, dir)


## A copy of a saved room under a free name ("Name (2)"). Value: the new entry.
static func duplicate_room(id: String, dir: String = DIR) -> Result:
	var e := find(id, dir)
	if e.is_empty():
		return Result.fail(&"no_room", "That room isn't in your library any more.")
	return import_file(path_of(id, dir), dir, String(e.get("note", "")))


## Copies a saved room to `path` (any folder), to share or back up.
static func export_file(id: String, path: String, dir: String = DIR) -> Result:
	var r := JsonUtil.read_file(path_of(id, dir))
	if not r.ok:
		return Result.fail(&"no_room", "That room isn't in your library any more.")
	return _write_scene(path, r.value)


## Adds a scene file from anywhere to the library (under a free name). Value: the new entry.
static func import_file(path: String, dir: String = DIR, note: String = "") -> Result:
	var r := JsonUtil.read_file(path)
	if not r.ok:
		return Result.fail(&"unreadable", "Lantern couldn't read that file.")
	var ok := TableSceneIO.validate(r.value)
	if not ok.ok:
		return ok
	var scene: Dictionary = (r.value as Dictionary).duplicate(true)
	var nm := free_name(String(scene.get("name", path.get_file().get_basename())), dir)
	scene["name"] = nm
	var extra: Dictionary = scene.get(EXTRA, {}) if scene.get(EXTRA) is Dictionary else {}
	var id := slug(nm)
	var k := 2
	while FileAccess.file_exists(path_of(id, dir)):
		id = "%s_%d" % [slug(nm), k]
		k += 1
	DirAccess.make_dir_recursive_absolute(dir)
	var w := _write_scene(path_of(id, dir), scene)
	if not w.ok:
		return w
	var e := _entry(id, scene, {"note": note if not note.is_empty() else String(extra.get("note", "")), "tag": String(extra.get("tag", ""))})
	var put := _put(e, dir)
	return Result.success(e) if put.ok else put


## A QuickRoom start for a saved room: loads it as a new map, with its floor kind.
static func start_for(id: String, dir: String = DIR) -> Dictionary:
	var e := find(id, dir)
	var r := JsonUtil.read_file(path_of(id, dir))
	var extra: Dictionary = {}
	if r.ok and r.value is Dictionary and (r.value as Dictionary).get(EXTRA) is Dictionary:
		extra = (r.value as Dictionary)[EXTRA]
	return {"path": path_of(id, dir), "name": String(e.get("name", id)), "kind": String(extra.get("kind", "")), "keep_tokens": true}
