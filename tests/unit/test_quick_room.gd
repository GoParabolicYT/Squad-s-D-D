extends TestCase
## The DM's Quick room (ui/screens/table/quick_room.gd): a blank room to build on behind the scene veil or
## privately, "Bring everyone here" as the teleport, and the "just tell it" safety net on a room with no walls
## (fog, compendium monsters, props, a fight). Invented heroes, SRD monsters.

const QuickRoom := preload("res://ui/screens/table/quick_room.gd")

var s: StateStore
var scene_notes: Array[String] = []


func before_each() -> void:
	s = StateStore.new(Modules.registry(), Modules.initial_state())
	scene_notes.clear()


func after_each() -> void:
	s = null


func _req() -> Callable:
	return func(type: StringName, payload: Dictionary) -> Result:
		return s.dispatch(Command.create(type, payload, "dm"), CommandContext.new("dm", CommandContext.DM, 1000))


func _run(type: StringName, payload: Dictionary) -> Result:
	return _req().call(type, payload)


func _street_with_party() -> void:
	assert_ok(_run(TableModule.MAP_CREATE, {"id": "m", "name": "Street", "cols": 12, "rows": 12, "ambient": "bright"}))
	assert_ok(_run(TokenModule.CREATE, {"map": "m", "token": {"id": "ayla_t", "name": "Ayla", "at": [2.5, 2.5], "owner": "p1", "hero": "ayla"}}))
	assert_ok(_run(TokenModule.CREATE, {"map": "m", "token": {"id": "bren_t", "name": "Bren", "at": [3.5, 2.5], "owner": "p2", "hero": "bren"}}))


func _hero_tok(map_id: String, hero: String) -> Dictionary:
	var toks := TableData.items(TableData.map_of(s.state, map_id), "tokens")
	for id: Variant in toks:
		if TokenModule.hero_of(toks[id]) == hero:
			return toks[id]
	return {}


func test_the_payload_is_a_valid_blank_bright_room() -> void:
	var p := QuickRoom.payload(s.state, "small", "grass")
	assert_eq(int(p["cols"]), 20)
	assert_eq(int(p["rows"]), 15)
	assert_eq(String(p["ambient"]), "bright")
	assert_eq(String(p["name"]), "Quick room 1")
	assert_false(p.has("image"), "no picture needed")
	assert_true((TableEnvironment.presets().get("presets", {}) as Dictionary).has(String(p["environment"])), "a real look preset")
	for f: String in QuickRoom.FLOOR_ORDER:
		assert_true((TableEnvironment.presets().get("presets", {}) as Dictionary).has(String(QuickRoom.FLOORS[f]["environment"])), f)
		assert_true(String(QuickRoom.FLOORS[f]["kind"]) in InteriorModule.SPACE_KINDS, f)
		assert_false(InteriorSurfaces.set_info(String((InteriorSurfaces.data()["kinds"] as Dictionary)[QuickRoom.FLOORS[f]["kind"]]["floor"])).is_empty(), "%s has a floor material" % f)
	var big := QuickRoom.payload(s.state, "large", "cave")
	assert_eq([int(big["cols"]), int(big["rows"])], [40, 30])
	assert_eq([int(QuickRoom.payload(s.state, "medium")["cols"]), int(QuickRoom.payload(s.state, "nonsense")["rows"])], [30, 20])
	assert_ok(_run(TableModule.MAP_CREATE, p))
	var m := TableData.map_of(s.state, String(p["id"]))
	assert_false(m.is_empty())
	assert_eq(String(m["environment"]), "day_clear")
	assert_eq(String(QuickRoom.payload(s.state)["name"]), "Quick room 2", "numbers go on")


func test_build_here_sets_the_scene_and_moves_the_table() -> void:
	_street_with_party()
	var scene := func(note: String) -> void: scene_notes.append(note)
	var r: Result = QuickRoom.make(_req(), s.state, "medium", "stone", QuickRoom.HERE, "dm", scene)
	assert_ok(r)
	assert_eq(scene_notes.size(), 1, "the scene veil goes up")
	assert_eq(String(TableData.root(s.state)["active_map"]), String(r.value), "the room is everyone's map")
	assert_eq(TableData.map_for(s.state, "p1"), String(r.value))
	assert_false(QuickRoom.away_from_party(s.state, String(r.value)))


func test_build_privately_moves_only_the_dms_view() -> void:
	_street_with_party()
	var r: Result = QuickRoom.make(_req(), s.state, "small", "wood", QuickRoom.PRIVATE, "dm")
	assert_ok(r)
	var room := String(r.value)
	assert_eq(String(TableData.root(s.state)["active_map"]), "m", "the players' map stays")
	assert_eq(TableData.map_for(s.state, "dm"), room, "the DM looks at the room")
	assert_eq(TableData.map_for(s.state, "p1"), "m")
	assert_eq(TableData.map_for(s.state, "p2"), "m")
	assert_true(QuickRoom.away_from_party(s.state, room), "so Bring everyone here shows")


func test_bring_everyone_is_the_teleport() -> void:
	_street_with_party()
	var room := String(QuickRoom.make(_req(), s.state, "small", "stone", QuickRoom.PRIVATE, "dm").value)
	assert_ok(QuickRoom.bring_everyone(_req(), room, "dm", s.state))
	assert_eq(String(TableData.root(s.state)["active_map"]), room, "the room is everyone's map")
	assert_false(_hero_tok(room, "ayla").is_empty(), "Ayla's mini is in the room")
	assert_false(_hero_tok(room, "bren").is_empty(), "and Bren's")
	assert_true(_hero_tok("m", "ayla").is_empty() and _hero_tok("m", "bren").is_empty(), "nobody left behind")
	var mid := TableGrid.bounds(TableData.map_of(s.state, room)).get_center()
	assert_true(TableData.token_pos(_hero_tok(room, "ayla")).distance_to(mid) < 3.0, "round the middle (no door)")
	assert_false((TableData.root(s.state).get("views", {}) as Dictionary).has("dm"), "the DM's private view is cleared")
	assert_eq(TableData.map_for(s.state, "dm"), room)
	assert_eq(TableData.map_for(s.state, "p1"), room)


func test_bring_everyone_with_nobody_on_the_table_still_moves_the_table() -> void:
	assert_ok(_run(TableModule.MAP_CREATE, {"id": "m", "name": "Street"}))
	var room := String(QuickRoom.make(_req(), s.state, "small", "stone", QuickRoom.PRIVATE, "dm").value)
	assert_ok(QuickRoom.bring_everyone(_req(), room, "dm", s.state))
	assert_eq(String(TableData.root(s.state)["active_map"]), room)


func test_just_tell_it_on_an_empty_room() -> void:
	var room := String(QuickRoom.make(_req(), s.state, "medium", "cave", QuickRoom.HERE, "dm").value)
	assert_ok(_run(TokenModule.CREATE, {"map": room, "token": {"id": "ayla_t", "name": "Ayla", "at": [2.5, 2.5], "owner": "p1", "hero": "ayla"}}))
	# fog with no walls: the hero sees across the bright room, and nothing breaks
	var m := TableData.map_of(s.state, room)
	assert_eq(VisionQuery.segments(m, "sight", Vector2(2.5, 2.5)).size(), 0, "no walls to block sight")
	var lights := VisionQuery.light_sources(m)
	assert_true(VisionQuery.can_see(m, TableData.token(s.state, room, "ayla_t"), Vector2(27.5, 17.5), lights), "the far corner is in view")
	# props, compendium monsters, a fight
	assert_ok(_run(PropModule.CREATE, {"map": room, "prop": {"id": "crate", "def": "crate", "label": "Crate", "at": [10.5, 10.5], "size": [1, 1]}}))
	var cmds := EnemySpawner.spawn_commands(s.state, room, [{"monster": "goblin", "name": "Goblin", "count": 2}], Vector2(20, 10))
	assert_eq(cmds.size(), 2)
	for c: Command in cmds:
		assert_ok(s.dispatch(c, CommandContext.new("dm", CommandContext.DM, 1000)))
	var gob := ""
	for id: Variant in TableData.items(TableData.map_of(s.state, room), "tokens"):
		if String((TableData.token(s.state, room, String(id))).get("name", "")).begins_with("Goblin"):
			gob = String(id)
	assert_false(gob.is_empty(), "goblins on the room")
	assert_ok(_run(CombatModule.START, {"combatants": [CombatRunner.token_spec(s.state, room, gob).merged({"init": 15}, true),
		CombatRunner.token_spec(s.state, room, "ayla_t").merged({"init": 10}, true)]}))
	assert_true(CombatState.is_active(s.state), "the fight starts")


func test_a_blank_rooms_floor_is_a_real_floor() -> void:
	var room := String(QuickRoom.make(_req(), s.state, "small", "flagstone", QuickRoom.HERE, "dm").value)
	assert_eq(String((InteriorModule.spaces(s.state).get(room, {}) as Dictionary).get("kind", "")), "dungeon")
	assert_eq(String((InteriorSurfaces.for_map(s.state, room).get("floor", {}) as Dictionary).get("id", "")), "cobblestone_floor_04", "flagstones")
	var grass := String(QuickRoom.make(_req(), s.state, "small", "grass", QuickRoom.PRIVATE, "dm").value)
	assert_true(InteriorModule.is_outside(s.state, grass), "a grass room is outdoors (the world's ground)")
	assert_eq(String(TableData.map_of(s.state, grass)["ambient"]), "bright")


## A one-map pack in user:// (index.json + a scene with a wall, a door, a prop, a light and a story token).
func _fixture_pack() -> String:
	var dir := "user://test_quick_room_pack"
	DirAccess.make_dir_recursive_absolute(dir)
	var src := StateStore.new(Modules.registry(), Modules.initial_state())
	var run := func(type: StringName, p: Dictionary) -> Result:
		return src.dispatch(Command.create(type, p, "dm"), CommandContext.new("dm", CommandContext.DM, 1000))
	assert_ok(run.call(TableModule.MAP_CREATE, {"id": "hall", "name": "Hall", "cols": 14, "rows": 10, "ambient": "dim"}))
	assert_ok(run.call(WallModule.CREATE, {"map": "hall", "walls": [{"a": [0, 0], "b": [14, 0], "kind": "wall"}, {"a": [6, 10], "b": [8, 10], "kind": "door"}]}))
	assert_ok(run.call(PropModule.CREATE, {"map": "hall", "prop": PropBuilder.record("crate", Vector2(3.5, 3.5))}))
	assert_ok(run.call(WallModule.LIGHT_CREATE, {"map": "hall", "light": {"x": 5, "y": 5, "preset": "torch"}}))
	assert_ok(run.call(TokenModule.CREATE, {"map": "hall", "token": {"id": "innkeep", "name": "Innkeeper", "at": [7.5, 4.5]}}))
	assert_ok(TableSceneIO.save_file(dir.path_join("hall__ground.scene.json"), TableData.map_of(src.state, "hall")))
	var index := {"interiors": [{"id": "hall", "name": "The test hall", "kind": "hall", "maps": [{"floor": "ground", "file": "hall__ground.scene.json"}]}]}
	var f := FileAccess.open(dir.path_join("index.json"), FileAccess.WRITE)
	f.store_string(JsonUtil.stringify(index))
	f.close()
	return dir


func _count(map_id: String, coll: String) -> int:
	return TableData.items(TableData.map_of(s.state, map_id), coll).size()


func test_copy_a_built_map_as_a_new_private_room() -> void:
	_street_with_party()
	var dir := _fixture_pack()
	var maps := QuickRoom.pack_maps(dir)
	assert_eq(maps.size(), 1)
	var start := maps[0].duplicate()
	start["dir"] = dir
	start["keep_tokens"] = true
	var r: Result = QuickRoom.make_from(_req(), s.state, start, QuickRoom.PRIVATE, "dm")
	assert_ok(r)
	var room := String(r.value)
	assert_ne(room, "hall__ground", "a NEW map: the pack's own id stays free")
	assert_true(TableData.map_of(s.state, "hall__ground").is_empty())
	assert_has(String(TableData.map_of(s.state, room)["name"]), "The test hall")
	assert_eq(_count(room, "walls"), 2, "walls and the door come along")
	assert_eq(_count(room, "props"), 1)
	assert_eq(_count(room, "lights"), 1)
	assert_eq(_count(room, "tokens"), 1, "story tokens too (the DM hides or removes them)")
	assert_eq(String(TableData.root(s.state)["active_map"]), "m", "privately: the players stay")
	assert_eq(TableData.map_for(s.state, "dm"), room)
	assert_ok(QuickRoom.bring_everyone(_req(), room, "dm", s.state))
	assert_eq(String(TableData.root(s.state)["active_map"]), room)
	assert_false(_hero_tok(room, "ayla").is_empty(), "the party lands in the copy")
	assert_ok(QuickRoom.make_from(_req(), s.state, start, QuickRoom.PRIVATE, "dm"), "copy the same map twice")


func test_start_from_a_ready_made_place_behind_the_veil() -> void:
	_street_with_party()
	var dir := _fixture_pack()
	var t := QuickRoom.template_map(QuickRoom.pack_maps(dir), "tavern")
	assert_false(t.is_empty(), "a hall stands for the tavern")
	assert_true(QuickRoom.template_map(QuickRoom.pack_maps(dir), "cave").is_empty(), "no cave in this pack")
	var start := t.duplicate()
	start["dir"] = dir
	start["keep_tokens"] = false
	var scene := func(note: String) -> void: scene_notes.append(note)
	var r: Result = QuickRoom.make_from(_req(), s.state, start, QuickRoom.HERE, "dm", scene)
	assert_ok(r)
	assert_eq(scene_notes.size(), 1)
	assert_eq(String(TableData.root(s.state)["active_map"]), String(r.value))
	assert_eq(_count(String(r.value), "tokens"), 0, "a template comes without its story tokens")
	assert_eq(_count(String(r.value), "walls"), 2)
	assert_eq(String((InteriorModule.spaces(s.state).get(String(r.value), {}) as Dictionary).get("kind", "")), "hall")


func test_buildings_and_nature_are_in_the_prop_palette() -> void:
	var cats: Array = []
	for c: Variant in PropBuilder.categories():
		cats.append(String((c as Dictionary)["id"]))
	assert_has(cats, "buildings")
	assert_has(cats, "nature")
	var tav := PropBuilder.def("tavern")
	assert_eq(String(tav.get("category", "")), "buildings")
	assert_true(bool(tav["blocks_move"]) and bool(tav["blocks_sight"]), "a building shell is solid")
	assert_eq(PropBuilder.def("well"), PropBuilder.defs()["well"], "props.json's own entries win")
	assert_eq(String(PropBuilder.def("fern").get("category", "")), "nature")
	assert_false(bool(PropBuilder.def("fern").get("blocks_sight", true)))
	if EnvLibrary.has("tavern"):
		assert_has(PropBuilder.search("", "buildings"), "tavern")
		assert_has(PropBuilder.search("inn"), "tavern")
	# placed on a quick room it's an ordinary prop that blocks sight like a wall
	var room := String(QuickRoom.make(_req(), s.state, "large", "grass", QuickRoom.HERE, "dm").value)
	assert_ok(_run(PropModule.CREATE, {"map": room, "prop": PropBuilder.record("tavern", Vector2(20, 15))}))
	assert_ok(_run(TokenModule.CREATE, {"map": room, "token": {"id": "ayla_t", "name": "Ayla", "at": [10.5, 15.5], "owner": "p1", "hero": "ayla"}}))
	var m := TableData.map_of(s.state, room)
	var lights := VisionQuery.light_sources(m)
	assert_false(VisionQuery.can_see(m, TableData.token(s.state, room, "ayla_t"), Vector2(30.5, 15.5), lights), "can't see through the tavern")
	assert_true(VisionQuery.can_see(m, TableData.token(s.state, room, "ayla_t"), Vector2(10.5, 25.5), lights), "but round it")
	var built := PropBuilder.build("tavern", TableData.items(m, "props").values()[0] as Dictionary)
	assert_true(built.get("node") is Node3D, "every PC can draw it")
	(built["node"] as Node).free()


# ------------------------------------------------------------------------------------------------ bring players

func _three_heroes_and_a_private_room() -> String:
	_street_with_party()
	assert_ok(_run(TokenModule.CREATE, {"map": "m", "token": {"id": "cass_t", "name": "Cass", "at": [4.5, 2.5], "owner": "p3", "hero": "cass"}}))
	return String(QuickRoom.make(_req(), s.state, "small", "stone", QuickRoom.PRIVATE, "dm").value)


func _views() -> Dictionary:
	return TableData.root(s.state).get("views", {})


func test_bring_one_of_three_players() -> void:
	var room := _three_heroes_and_a_private_room()
	assert_eq(QuickRoom.heroes_where(s.state).size(), 3)
	assert_ok(QuickRoom.bring(_req(), s.state, room, ["bren"], "dm"))
	assert_false(_hero_tok(room, "bren").is_empty(), "Bren's mini is in the room")
	assert_eq(TableData.map_for(s.state, "p2"), room, "and Bren's player sees it")
	assert_eq(String(TableData.root(s.state)["active_map"]), "m", "the party's map stays")
	for pair: Array in [["p1", "ayla"], ["p3", "cass"]]:
		assert_eq(TableData.map_for(s.state, String(pair[0])), "m", "%s keeps their map" % pair[0])
		assert_false(_views().has(String(pair[0])), "and their own view")
		assert_false(_hero_tok("m", String(pair[1])).is_empty())
	assert_eq(TableData.map_for(s.state, "dm"), room, "the DM stays in the room")
	# the teleported player's own client follows: its link and its projected copy of the table
	var p2 := TableLink.local(s, "p2", CommandContext.PLAYER)
	assert_eq(p2.map_id(), room)
	assert_eq(TableLink.local(s, "p1", CommandContext.PLAYER).map_id(), "m")
	var seen := {TableModule.PATH: Visibility.project_table(s.state, {"role": "player", "id": "p2"})}
	assert_eq(TableData.map_for(seen, "p2"), room, "the room reaches Bren's PC")
	assert_false(TableData.map_of(seen, room).is_empty())


func test_bring_two_of_three_then_everyone_then_send_back() -> void:
	var room := _three_heroes_and_a_private_room()
	assert_ok(QuickRoom.bring(_req(), s.state, room, ["ayla", "cass"], "dm"))
	assert_eq(TableData.map_for(s.state, "p1"), room)
	assert_eq(TableData.map_for(s.state, "p3"), room)
	assert_eq(TableData.map_for(s.state, "p2"), "m", "Bren plays on")
	assert_false(_hero_tok("m", "bren").is_empty())
	# fog, tokens and turns keep working on both maps at once
	assert_ok(s.dispatch(Command.create(TokenModule.MOVE, {"map": "m", "id": "bren_t", "path": [[5.5, 5.5]]}, "p2"), CommandContext.new("p2", CommandContext.PLAYER, 1000)), "Bren moves on his own map")
	var ayla := _hero_tok(room, "ayla")
	assert_true(VisionQuery.can_see(TableData.map_of(s.state, room), ayla, TableData.token_pos(ayla) + Vector2(3, 0), []), "sight in the room")
	# send one back
	assert_ok(QuickRoom.bring(_req(), s.state, "m", ["cass"], "dm"))
	assert_eq(TableData.map_for(s.state, "p3"), "m", "Cass is back with Bren")
	assert_false(_views().has("p3"), "on the party's map: no view of her own")
	assert_eq(TableData.map_for(s.state, "p1"), room, "Ayla is still in the room")
	# then everyone
	assert_ok(QuickRoom.bring(_req(), s.state, room, ["ayla", "bren", "cass"], "dm"))
	assert_eq(String(TableData.root(s.state)["active_map"]), room, "everyone: the room is the party's map")
	for p: String in ["p1", "p2", "p3", "dm"]:
		assert_eq(TableData.map_for(s.state, p), room, p)
	assert_true(_views().is_empty(), "no stale views left")
	assert_err(QuickRoom.bring(_req(), s.state, room, [], "dm"), &"no_heroes")
