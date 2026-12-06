extends TestCase
## "Places by day" (game/table/table_places.gd and ui/screens/table/places_by_day.gd): the interiors pack's
## days.json groups places by story day; the DM loads one day, the ticked places or all of them, and an older
## pack without days.json falls back to plain "load everything".

const Kit := preload("res://tests/unit/test_table_kit.gd")
const Interiors := preload("res://tests/unit/test_interiors.gd")
const Places := preload("res://game/table/table_places.gd")
const PlacesByDay := preload("res://ui/screens/table/places_by_day.gd")
const DIR := "user://test_places_by_day_pack"
const OLD_DIR := "user://test_places_by_day_old_pack"


func _write(dir: String, file: String, data: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(dir.path_join(file), FileAccess.WRITE)
	f.store_string(JSON.stringify(data, "\t"))
	f.close()


func _scene(dir: String, id: String) -> Dictionary:
	_write(dir, id + "__ground.scene.json", {"format": "lantern.scene", "version": 1, "name": id.capitalize(),
		"map": {"cols": 5, "rows": 5, "ambient": "dim"}, "walls": [], "props": [], "tokens": []})
	return {"id": id, "name": "The " + id.capitalize(), "kind": "cottage",
		"maps": [{"floor": "ground", "file": id + "__ground.scene.json"}], "portals": []}


func _pack(dir: String, with_days: bool) -> void:
	_write(dir, "index.json", {"interiors": [_scene(dir, "shed"), _scene(dir, "barn"), _scene(dir, "hut")]})
	if with_days:
		_write(dir, Places.FILE, {"days": [
			{"day": 0, "title": "Other places", "areas": [{"interior": "hut", "name": "The Hut", "description": "", "maps": ["hut__ground"]}]},
			{"day": 2, "title": "Second", "areas": [
				{"interior": "barn", "name": "The Barn", "description": "Hay and trouble.", "maps": ["barn__ground"]},
				{"interior": "shed", "name": "The Shed", "description": "Back again.", "maps": ["shed__ground"]}]},
			{"day": 1, "title": "First", "areas": [{"interior": "shed", "name": "The Shed", "description": "Tools.", "maps": ["shed__ground"]}]},
			{"day": 3, "bad": true}, "junk"]})


func _store() -> Array:
	var s := Interiors.store_with_interiors()
	var send := func(t: StringName, p: Dictionary) -> Result: return Kit.run(s, t, p)
	return [s, send]


func test_days_group_and_sort_with_other_places_last() -> void:
	_pack(DIR, true)
	var days := Places.days_in(DIR)
	assert_eq(days.size(), 4, "three days with places, the malformed one kept empty, junk dropped: %s" % str(days))
	assert_eq(int(days[0]["day"]), 1)
	assert_eq(int(days[1]["day"]), 2)
	assert_eq(int(days[days.size() - 1]["day"]), 0, "other places last")
	assert_eq(Places.interiors_of(days[1]), ["barn", "shed"])
	assert_eq(Places.day_name(0), "Other places")
	var by_map := Places.day_of_maps(days)
	assert_eq(int(by_map["shed__ground"]), 1, "a place used on two days is grouped under its first")
	assert_eq(int(by_map["barn__ground"]), 2)
	assert_false(by_map.has("hut__ground"), "other places get no day prefix")
	assert_eq(Places.picker_text("The Barn", 2), "D2 · The Barn")
	assert_eq(Places.picker_text("The Hut", 0), "The Hut")


func test_loading_one_day_loads_only_its_places() -> void:
	_pack(DIR, true)
	var w := _store()
	var s: StateStore = w[0]
	var days := Places.days_in(DIR)
	assert_ok(Places.load_some(s.state, w[1], DIR, Places.interiors_of(days[0])))
	var maps := TableData.maps(s.state)
	assert_true(maps.has("shed__ground"), "day 1's place is on the table")
	assert_false(maps.has("barn__ground"), "day 2's barn is not")
	assert_false(maps.has("hut__ground"), "other places are not")
	assert_err(Places.load_some(s.state, w[1], DIR, []), &"nothing_picked", "nothing ticked loads nothing")


func test_dialog_loads_a_day_ticked_places_and_goes_there() -> void:
	_pack(DIR, true)
	var w := _store()
	var s: StateStore = w[0]
	var send: Callable = w[1]
	var dlg: Modal = PlacesByDay.new()
	dlg.call(&"setup", Places.days_in(DIR), func(ids: Array) -> Result: return TableInteriors.load_pack(s.state, send, DIR, ids),
		func(map_id: String) -> Result: return Kit.run(s, TableModule.MAP_ACTIVATE, {"map": map_id}),
		func(map_id: String) -> bool: return TableData.maps(s.state).has(map_id))
	dlg.open()
	assert_eq((dlg.get("day_list") as ItemList).item_count, 4)
	(dlg.get("day_list") as ItemList).select(1)
	dlg.call(&"show_day", 1)
	assert_eq((dlg.get("checks") as Dictionary).size(), 2, "day 2 shows its two places")
	((dlg.get("checks") as Dictionary)["barn"] as CheckBox).button_pressed = true
	assert_ok(dlg.call(&"load_selected"))
	assert_true(TableData.maps(s.state).has("barn__ground"))
	assert_false(TableData.maps(s.state).has("shed__ground"), "only the ticked place")
	assert_ok(dlg.call(&"load_day"))
	assert_true(TableData.maps(s.state).has("shed__ground"), "Load this day adds the rest of day 2")
	dlg.call(&"show_day", 3)
	var hut := {"interior": "hut", "name": "The Hut", "description": "", "maps": ["hut__ground"]}
	assert_ok(dlg.call(&"go_there", hut), "Go there loads the place first")
	assert_eq(String(TableData.root(s.state).get("active_map", "")), "hut__ground", "and makes it the table's map")
	if is_instance_valid(dlg):
		dlg.queue_free()


func test_load_all_loads_every_place() -> void:
	_pack(DIR, true)
	var w := _store()
	var s: StateStore = w[0]
	var r := TableInteriors.load_pack(s.state, w[1], DIR, [])
	assert_ok(r)
	for m: String in ["shed__ground", "barn__ground", "hut__ground"]:
		assert_true(TableData.maps(s.state).has(m), "%s loaded" % m)


func test_a_pack_without_days_json_falls_back_to_load_all() -> void:
	_pack(OLD_DIR, false)
	assert_true(Places.days_in(OLD_DIR).is_empty(), "no days.json: no days, the panel shows plain Load interiors")
	assert_true(Places.days_in("").is_empty())
	assert_true(Places.day_of_maps(Places.days_in(OLD_DIR)).is_empty(), "the map picker stays ungrouped")
	var w := _store()
	var s: StateStore = w[0]
	assert_ok(TableInteriors.load_pack(s.state, w[1], OLD_DIR))
	for m: String in ["shed__ground", "barn__ground", "hut__ground"]:
		assert_true(TableData.maps(s.state).has(m), "the old button still loads everything: %s" % m)
