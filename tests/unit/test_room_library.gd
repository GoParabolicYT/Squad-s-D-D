extends TestCase
## The DM's room library (ui/screens/table/room_library.gd): any map saved to user://rooms with a library
## index, loaded again as a NEW map through the Quick room, and managed (replace or copy, rename, delete,
## duplicate, update with the current map, export and import). Invented rooms and creatures.

const QuickRoom := preload("res://ui/screens/table/quick_room.gd")
const RoomLibrary := preload("res://ui/screens/table/room_library.gd")
const DIR := "user://test_room_library"

var s: StateStore


func before_each() -> void:
	s = StateStore.new(Modules.registry(), Modules.initial_state())
	_wipe(DIR)
	_wipe("user://test_room_library_out")


func after_each() -> void:
	s = null
	_wipe(DIR)
	_wipe("user://test_room_library_out")


func _wipe(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f: String in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(dir.path_join(f)))


func _req() -> Callable:
	return func(type: StringName, payload: Dictionary) -> Result:
		return s.dispatch(Command.create(type, payload, "dm"), CommandContext.new("dm", CommandContext.DM, 1000))


func _run(type: StringName, payload: Dictionary) -> Result:
	return _req().call(type, payload)


## A built room: a dungeon floor, dim light, a wall and a door, a tavern building, a tinted goblin with
## hurt HP, and a hero.
func _built_room() -> String:
	var room := String(QuickRoom.make(_req(), s.state, "large", "flagstone", QuickRoom.HERE, "dm").value)
	assert_ok(_run(TableModule.MAP_UPDATE, {"map": room, "patch": {"ambient": "dim"}}))
	assert_ok(_run(WallModule.CREATE, {"map": room, "walls": [{"a": [0, 0], "b": [10, 0], "kind": "wall"}, {"a": [10, 0], "b": [12, 0], "kind": "door"}]}))
	assert_ok(_run(PropModule.CREATE, {"map": room, "prop": PropBuilder.record("tavern", Vector2(20, 15))}))
	assert_ok(_run(TokenModule.CREATE, {"map": room, "token": {"id": "gob", "name": "Goblin boss", "at": [5.5, 5.5], "variant": {"tint": "#336633"},
		"hp": {"cur": 7, "max": 21}}}))
	assert_ok(_run(TokenModule.CREATE, {"map": room, "token": {"id": "ayla_t", "name": "Ayla", "at": [2.5, 2.5], "owner": "p1", "hero": "ayla"}}))
	return room


func _items(map_id: String, coll: String) -> Array:
	return TableData.items(TableData.map_of(s.state, map_id), coll).values()


func _load(id: String) -> String:
	var r: Result = QuickRoom.make_from(_req(), s.state, RoomLibrary.start_for(id, DIR), QuickRoom.PRIVATE, "dm")
	assert_ok(r)
	return String(r.value)


func test_save_and_load_round_trip_everything() -> void:
	var room := _built_room()
	var r := RoomLibrary.save(s.state, room, "Goblin den", {"note": "boss and a tavern", "tag": "day 7"}, false, false, DIR)
	assert_ok(r)
	var e: Dictionary = r.value
	assert_eq([int(e["cols"]), int(e["rows"]), int(e["walls"]), int(e["props"]), int(e["creatures"])], [40, 30, 2, 1, 1])
	assert_eq(RoomLibrary.list(DIR).size(), 1)
	assert_true(FileAccess.file_exists(DIR.path_join("library.json")))
	var copy := _load(String(e["id"]))
	assert_ne(copy, room, "a new map")
	var m := TableData.map_of(s.state, copy)
	assert_eq(String(m["ambient"]), "dim", "the light level")
	assert_eq(String(m["environment"]), String(TableData.map_of(s.state, room)["environment"]), "the look")
	assert_eq(String((InteriorModule.spaces(s.state).get(copy, {}) as Dictionary).get("kind", "")), "dungeon", "the floor")
	assert_eq(_items(copy, "walls").size(), 2)
	var kinds: Array = []
	for w: Variant in _items(copy, "walls"):
		kinds.append(String((w as Dictionary).get("kind", "")))
	assert_has(kinds, "door")
	var props := _items(copy, "props")
	assert_eq(props.size(), 1)
	assert_eq(String(props[0]["def"]), "tavern", "the building")
	assert_true(bool(props[0]["blocks_sight"]))
	var toks := _items(copy, "tokens")
	assert_eq(toks.size(), 1, "the goblin, not the hero")
	assert_eq(JsonUtil.stringify(toks[0]["variant"]), JsonUtil.stringify({"tint": "#336633"}), "its look")
	assert_eq([int(toks[0]["hp"]["cur"]), int(toks[0]["hp"]["max"])], [7, 21], "its hit points")
	# and bring players into it as with any quick room
	assert_ok(QuickRoom.bring(_req(), s.state, copy, ["ayla"], "dm"))
	assert_eq(TableData.map_for(s.state, "p1"), copy)


func test_leaving_out_the_enemies_or_taking_the_party() -> void:
	var room := _built_room()
	var r := RoomLibrary.save(s.state, room, "Empty den", {"enemies": false}, false, false, DIR)
	assert_ok(r)
	assert_eq(int((r.value as Dictionary)["creatures"]), 0)
	assert_eq(_items(_load(String((r.value as Dictionary)["id"])), "tokens").size(), 0)
	var p := RoomLibrary.save(s.state, room, "With party", {"party": true}, false, false, DIR)
	var with_party := _load(String((p.value as Dictionary)["id"]))
	assert_eq(_items(with_party, "tokens").size(), 2)


func test_a_taken_name_asks_replace_or_copy() -> void:
	var room := _built_room()
	assert_ok(RoomLibrary.save(s.state, room, "Den", {}, false, false, DIR))
	assert_err(RoomLibrary.save(s.state, room, "den", {}, false, false, DIR), &"exists")
	var rep := RoomLibrary.save(s.state, room, "Den", {"note": "v2"}, true, false, DIR)
	assert_ok(rep)
	assert_eq(RoomLibrary.list(DIR).size(), 1, "replaced")
	assert_eq(String(RoomLibrary.find("Den", DIR)["note"]), "v2")
	var cp := RoomLibrary.save(s.state, room, "Den", {}, false, true, DIR)
	assert_ok(cp)
	assert_eq(String((cp.value as Dictionary)["name"]), "Den (2)")
	assert_eq(RoomLibrary.list(DIR).size(), 2)


func test_rename_delete_duplicate() -> void:
	var room := _built_room()
	var id := String((RoomLibrary.save(s.state, room, "Den", {}, false, false, DIR).value as Dictionary)["id"])
	assert_ok(RoomLibrary.rename(id, "Cult hideout", DIR))
	assert_eq(String(RoomLibrary.find(id, DIR)["name"]), "Cult hideout")
	var dup := RoomLibrary.duplicate_room(id, DIR)
	assert_ok(dup)
	assert_eq(String((dup.value as Dictionary)["name"]), "Cult hideout (2)")
	assert_err(RoomLibrary.rename(String((dup.value as Dictionary)["id"]), "cult hideout", DIR), &"exists")
	assert_ok(RoomLibrary.remove(id, DIR))
	assert_eq(RoomLibrary.list(DIR).size(), 1)
	assert_false(FileAccess.file_exists(RoomLibrary.path_of(id, DIR)))
	assert_err(RoomLibrary.remove(id, DIR), &"no_room")


func test_update_with_the_current_map() -> void:
	var room := _built_room()
	var id := String((RoomLibrary.save(s.state, room, "Den", {"note": "keep me"}, false, false, DIR).value as Dictionary)["id"])
	assert_ok(_run(PropModule.CREATE, {"map": room, "prop": PropBuilder.record("crate", Vector2(3.5, 8.5))}))
	assert_ok(RoomLibrary.update(id, s.state, room, DIR))
	var e := RoomLibrary.find(id, DIR)
	assert_eq(int(e["props"]), 2, "the improved room")
	assert_eq(String(e["note"]), "keep me")
	assert_eq(RoomLibrary.list(DIR).size(), 1)
	assert_eq(_items(_load(id), "props").size(), 2)


func test_export_and_import() -> void:
	var room := _built_room()
	var id := String((RoomLibrary.save(s.state, room, "Den", {"note": "share me"}, false, false, DIR).value as Dictionary)["id"])
	DirAccess.make_dir_recursive_absolute("user://test_room_library_out")
	var out := "user://test_room_library_out/den.scene.json"
	assert_ok(RoomLibrary.export_file(id, out, DIR))
	assert_ok(TableSceneIO.validate(JsonUtil.read_file(out).value), "a plain lantern.scene file")
	var imp := RoomLibrary.import_file(out, DIR)
	assert_ok(imp)
	assert_eq(String((imp.value as Dictionary)["name"]), "Den (2)")
	assert_eq(String((imp.value as Dictionary)["note"]), "share me")
	assert_eq(_items(_load(String((imp.value as Dictionary)["id"])), "walls").size(), 2)
	var bad := "user://test_room_library_out/bad.json"
	var f := FileAccess.open(bad, FileAccess.WRITE)
	f.store_string("{\"hello\": 1}")
	f.close()
	assert_err(RoomLibrary.import_file(bad, DIR), &"bad_scene")
