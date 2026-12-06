extends TestCase
## The DM's scene builder (props) and saved scenes: placing, turning, copying and deleting props as
## undoable table commands; solid props stopping sight and movement like walls; lit props lighting a dark
## room; scenes saved to JSON and loaded back from any path.

const Kit := preload("res://tests/unit/test_table_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()
	Kit.blank_map(s)


func props() -> Dictionary:
	return TableData.items(Kit.map(s), PropModule.COLL)


func place(def_id: String, at: Vector2, extra: Dictionary = {}) -> Result:
	var rec := PropBuilder.record(def_id, at)
	rec.merge(extra, true)
	return Kit.run(s, PropModule.CREATE, {"map": "m", "prop": rec})


func test_the_catalogue_covers_every_category_and_searches() -> void:
	var cats: Array = []
	for c: Variant in PropBuilder.categories():
		cats.append(String((c as Dictionary)["id"]))
	for want: String in ["dungeon", "tavern", "town", "forest", "cave", "ruins", "camp", "magical", "furniture", "containers", "lights"]:
		assert_has(cats, want)
		assert_true(not PropBuilder.search("", want).is_empty(), "no props in %s" % want)
	assert_has(PropBuilder.search("ale"), "barrel")
	assert_has(PropBuilder.search("TREE", "forest"), "tree_oak")
	assert_eq(PropBuilder.search("tree", "tavern").size(), 0)


func test_every_catalogue_prop_builds() -> void:
	for id: String in PropBuilder.defs():
		var built := PropBuilder.build(id, PropBuilder.record(id, Vector2(1, 1)))
		var n: Node3D = built["node"]
		assert_true(n.get_child_count() > 0, "%s built nothing" % id)
		n.free()


func test_the_interiors_props_are_in_the_catalogue() -> void:
	for id: String in ["forge" if PropBuilder.defs().has("forge") else "anvil", "bunk_bed", "weapon_rack", "trapdoor", "spiral_stairs", "service_counter", "loot_pile"]:
		assert_false(PropBuilder.def(id).is_empty(), "%s is missing" % id)
	assert_has(PropBuilder.search("bunk"), "bunk_bed")
	assert_true(PropBuilder.defs().size() >= 131)


## The grounding rule (docs/data/grounding_rules.json): every prop's lowest solid point sits on the floor,
## within 2 cm above it or 5 cm into it, unless its def says why it floats ("floats": "<reason>").
func test_every_prop_stands_on_the_floor() -> void:
	var bad: Array[String] = []
	for id: String in PropBuilder.defs():
		if PropBuilder.def(id).has("floats"):
			continue
		var built := PropBuilder.build(id, PropBuilder.record(id, Vector2.ZERO))
		var n: Node3D = built["node"]
		var low := PropBuilder.lowest_point(n)
		var env_kind := String(n.get_meta(&"env_kind", ""))
		n.free()
		if low < -0.05 and _self_built(env_kind):
			continue  # env_buildings' stairs and bridges reach below the board on purpose (EnvLibrary "fit": "params")
		if low > 0.02 or low < -0.05:
			bad.append("%s (%.2f m)" % [id, low])
	assert_eq(bad, [] as Array[String], "props off the floor")


## An env_buildings model that builds itself to its footprint (a stairwell going down, a bridge's piers).
static func _self_built(env_kind: String) -> bool:
	if env_kind.is_empty():
		return false
	for v: Variant in (EnvLibrary.def(env_kind).get("variants", []) as Array):
		if v is Dictionary and String((v as Dictionary).get("fit", "")) == "params":
			return true
	return false


func test_placing_turning_copying_and_deleting_props_undo() -> void:
	assert_ok(place("crate", Vector2(2.5, 2.5)))
	assert_eq(props().size(), 1)
	var id := String(props().keys()[0])
	assert_ok(Kit.run(s, PropModule.UPDATE, {"map": "m", "id": id, "patch": {"rot": 90, "scale": 1.5}}))
	assert_almost(float(props()[id]["rot"]), 90.0)
	assert_almost(float(props()[id]["scale"]), 1.5)
	var copy := (props()[id] as Dictionary).duplicate(true)
	copy.erase("id")
	copy["x"] = 3.5
	assert_ok(Kit.run(s, PropModule.CREATE, {"map": "m", "prop": copy}))
	assert_eq(props().size(), 2)
	assert_ok(Kit.run(s, PropModule.DELETE, {"map": "m", "id": id}))
	assert_eq(props().size(), 1)
	assert_ok(Kit.run(s, StateStore.UNDO, {}))
	assert_eq(props().size(), 2)
	assert_ok(Kit.run(s, StateStore.UNDO, {}))
	assert_ok(Kit.run(s, StateStore.UNDO, {}))
	assert_almost(float(props()[id]["rot"]), 0.0)


func test_props_are_checked() -> void:
	assert_err(place("crate", Vector2(40, 40)), &"off_map")
	assert_err(place("crate", Vector2(2, 2), {"def": "../../etc"}), &"bad_prop")
	assert_err(Kit.run(s, PropModule.CREATE, {"map": "m", "prop": PropBuilder.record("crate", Vector2(2, 2))}, "p1", Kit.PLAYER), &"dm_only")
	assert_ok(place("crate", Vector2(2, 2), {"scale": 99}))
	assert_almost(float(props().values()[0]["scale"]), 4.0)


func test_a_solid_prop_blocks_sight_and_a_low_one_does_not() -> void:
	Kit.token(s, "hero", [1.5, 4.5], {"owner": "p1"})
	Kit.token(s, "orc", [8.5, 4.5])
	var seen := func() -> bool: return "orc" in (VisionQuery.visible_ids(s.state, "m", "p1")["tokens"] as Array)
	assert_true(seen.call())
	assert_ok(place("crate", Vector2(5, 4.5)))
	assert_true(seen.call(), "a crate is low: you see over it")
	assert_ok(place("bookshelf", Vector2(5, 4.5), {"rot": 90, "scale": 2.0}))
	assert_false(seen.call(), "a tall bookshelf hides the orc")


func test_a_solid_prop_blocks_movement() -> void:
	Kit.token(s, "hero", [1.5, 4.5], {"owner": "p1"})
	assert_ok(place("boulder", Vector2(3.0, 4.5), {"size": [1, 3]}))
	var plan := TableMovement.plan(Kit.map(s), Kit.tok(s, "hero"), [Vector2(5.5, 4.5)] as Array[Vector2])
	assert_err(plan)
	var around := TableMovement.plan(Kit.map(s), Kit.tok(s, "hero"), [Vector2(1.5, 7.5), Vector2(5.5, 7.5)] as Array[Vector2])
	assert_ok(around)


func test_a_campfire_lights_a_dark_room() -> void:
	var dark := Kit.store()
	Kit.blank_map(dark, "dark")
	Kit.token(dark, "hero", [1.5, 1.5], {"owner": "p1"})
	Kit.token(dark, "orc", [6.5, 6.5])
	var seen := func() -> bool: return "orc" in (VisionQuery.visible_ids(dark.state, "m", "p1")["tokens"] as Array)
	assert_false(seen.call())
	assert_ok(Kit.run(dark, PropModule.CREATE, {"map": "m", "prop": PropBuilder.record("campfire", Vector2(6.5, 5.5))}))
	assert_true(seen.call(), "the campfire lights the orc")


func test_a_scene_saves_and_loads_from_any_path() -> void:
	Kit.wall(s, "door", [5, 0], [5, 1], "door")
	Kit.token(s, "orc", [8.5, 4.5])
	Kit.token(s, "hero", [1.5, 4.5], {"owner": "p1"})
	place("altar", Vector2(4, 6), {"rot": 45})
	Kit.run(s, WallModule.LIGHT_CREATE, {"map": "m", "light": {"x": 2, "y": 2, "preset": "torch"}})
	var path := OS.get_cache_dir().path_join("lantern_test_scene.json") if not OS.get_cache_dir().is_empty() else ProjectSettings.globalize_path("user://lantern_test_scene.json")
	assert_ok(TableSceneIO.save_file(path, Kit.map(s)))
	var r := TableSceneIO.load_file(path)
	assert_ok(r)
	var fresh := Kit.store()
	for c: Dictionary in r.value["commands"]:
		assert_ok(Kit.run(fresh, StringName(c["type"]), c["payload"]))
	var m := TableData.map_of(fresh.state, String(r.value["map_id"]))
	assert_false(m.is_empty())
	assert_eq(TableData.items(m, "walls").keys(), ["door"])
	assert_eq(TableData.items(m, PropModule.COLL).size(), 1)
	assert_eq(TableData.items(m, "lights").size(), 1)
	var names: Array = []
	for t: Variant in TableData.items(m, "tokens").values():
		names.append(String((t as Dictionary)["name"]))
	assert_eq(names, ["Orc"], "party tokens stay out of a saved scene")
	DirAccess.remove_absolute(path)


func test_a_bad_scene_file_is_refused_politely() -> void:
	assert_err(TableSceneIO.validate({"format": "something else"}), &"bad_scene")
	assert_err(TableSceneIO.validate({"format": "lantern.scene", "version": 9, "map": {}}), &"bad_version")
	assert_err(TableSceneIO.validate({"format": "lantern.scene", "version": 1, "map": {}, "props": "x"}), &"bad_scene")
	assert_err(TableSceneIO.load_file("/no/such/scene.json"), &"unreadable")
	assert_eq(TableSceneIO.id_for("C:/x/Old Mill (v2).json"), "scene_old_mill_v2")
