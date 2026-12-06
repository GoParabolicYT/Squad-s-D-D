extends TestCase
## The table's side of the interiors (game/table/table_interiors.gd and the views): loading a pack through
## the table's commands, "Go through" for portals near a hero, what a mini can pick up, walking routes round
## walls, the loading screen's shown map, thrown props flying, live lighting, scatter props as one
## MultiMesh, and the interiors' 4K floor and wall sets.

const Kit := preload("res://tests/unit/test_table_kit.gd")
const Interiors := preload("res://tests/unit/test_interiors.gd")
const DIR := "user://test_table_interiors_pack"

var holder: Node3D


func before_each() -> void:
	holder = Node3D.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(holder)


func after_each() -> void:
	holder.queue_free()


func _write(file: String, data: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	var f := FileAccess.open(DIR.path_join(file), FileAccess.WRITE)
	f.store_string(JSON.stringify(data, "\t"))
	f.close()


func _world() -> StateStore:
	var s := Interiors.store_with_interiors()
	assert_ok(Kit.blank_map(s))
	assert_ok(Kit.run(s, TableModule.MAP_CREATE, {"id": "inn", "name": "Inn floor", "cols": 8, "rows": 8}))
	assert_ok(Kit.token(s, "ayla_t", [4.5, 4.5], {"owner": "p1", "hero": "ayla"}))
	assert_ok(Kit.run(s, InteriorModule.SPACE_SET, {"map": "inn", "name": "The Copper Kettle", "kind": "tavern"}))
	assert_ok(Kit.run(s, InteriorModule.PORTAL_SET, {"portal": {"id": "front", "name": "the front door", "kind": "door",
		"a": {"space": "m", "at": [5, 4.5]}, "b": {"space": "inn", "at": [4, 7.5]}}}))
	return s


func test_a_pack_loads_through_the_tables_own_commands() -> void:
	_write("shed__ground.scene.json", {"format": "lantern.scene", "version": 1, "name": "Shed",
		"map": {"cols": 5, "rows": 5, "ambient": "dim"}, "walls": [], "props": [{"def": "crate", "at": [1.5, 1.5]}], "tokens": []})
	_write("index.json", {"interiors": [{"id": "shed", "name": "The Shed", "kind": "cottage",
		"maps": [{"floor": "ground", "file": "shed__ground.scene.json"}], "portals": []}]})
	var s := Interiors.store_with_interiors()
	var send := func(t: StringName, p: Dictionary) -> Result: return Kit.run(s, t, p)
	var r := TableInteriors.load_pack(s.state, send, DIR)
	assert_ok(r)
	assert_true(TableData.maps(s.state).has("shed__ground"), "the floor is a map now")
	assert_true((r.value["refused"] as Array).is_empty(), "nothing refused: %s" % str(r.value["refused"]))
	var again := TableInteriors.load_pack(s.state, send, DIR)
	assert_ok(again, "loading twice is safe")
	assert_err(TableInteriors.load_pack(s.state, send, "user://no_such_pack_here"))


func test_go_through_lists_portals_near_the_hero_and_sends_them() -> void:
	var s := _world()
	var tok := TableData.token(s.state, "m", "ayla_t")
	var near := TableInteriors.portals_near(s.state, "m", tok, false)
	assert_eq(near.size(), 1)
	assert_eq(String(near[0]["id"]), "front")
	assert_eq(TableInteriors.portal_label(near[0]), "the front door")
	assert_eq(TableInteriors.portal_destination(s.state, near[0]), "The Copper Kettle")
	assert_eq(TableInteriors.portal_at(s.state, "m", Vector2(5.1, 4.4), false), "front", "clicking the marker finds it")
	assert_eq(TableInteriors.portal_at(s.state, "m", Vector2(1, 1), false), "")
	var send := func(t: StringName, p: Dictionary) -> Result: return Kit.run(s, t, p, "p1", Kit.PLAYER)
	assert_err(TableInteriors.go_through(send, "front", []), &"no_heroes")
	assert_ok(TableInteriors.go_through(send, "front", ["ayla"]))
	assert_eq(String(InteriorModule.location(s.state, "ayla")["space"]), "inn", "the hero went in")
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "inn", "id": "ayla_t", "path": [[1.5, 1.5]]}))
	assert_true(TableInteriors.portals_near(s.state, "inn", TableData.token(s.state, "inn", "ayla_t"), false).is_empty(), "too far from any door")
	assert_eq(TableInteriors.my_hero({"you": {"seat": "ayla"}}, false), "ayla")
	assert_eq(TableInteriors.my_hero({"you": {"seat": "ayla"}}, true), "", "the DM follows no hero")


func test_what_a_mini_can_reach_lift_and_drag() -> void:
	var s := _world()
	assert_ok(Kit.run(s, PropModule.CREATE, {"map": "m", "prop": {"id": "box", "def": "crate", "at": [5.5, 4.5]}}))
	assert_ok(Kit.run(s, PropModule.CREATE, {"map": "m", "prop": {"id": "far", "def": "crate", "at": [9.5, 9.5]}}))
	var h := TableInteriors.handling(s.state, Kit.map(s), TableData.token(s.state, "m", "ayla_t"))
	assert_true((h["held"] as Dictionary).is_empty(), "carrying nothing")
	var ids: Array = (h["reach"] as Array).map(func(p: Dictionary) -> String: return String(p["id"]))
	assert_has(ids, "box", "the crate next to it")
	assert_false(ids.has("far"), "not the one across the room")
	assert_eq(TableInteriors.prop_label({"def": "crate"}), "crate")


func test_routes_go_round_walls_and_through_doors() -> void:
	var s := Kit.store()
	assert_ok(Kit.blank_map(s))
	assert_ok(Kit.wall(s, "w1", [4, 0], [4, 6]))
	assert_ok(Kit.token(s, "t", [2.5, 2.5]))
	var wps: Array[Vector2] = [Vector2(6.5, 2.5)]
	var r := TableInteriors.route(Kit.map(s), Kit.tok(s, "t"), wps, "dm", true)
	assert_ok(r)
	var path: Array = r.value["waypoints"]
	assert_true(bool(r.value["reached"]))
	assert_true(path.size() > 4, "round the end of the wall, not through it (%d steps)" % path.size())
	for p: Variant in path:
		assert_false((p as Vector2).x > 3.9 and (p as Vector2).x < 4.1 and (p as Vector2).y < 6.0, "never on the wall line")
	assert_ok(Kit.wall(s, "door", [4, 6], [4, 7], "door"))
	assert_ok(Kit.wall(s, "w2", [4, 7], [4, 10]))
	var r2 := TableInteriors.route(Kit.map(s), Kit.tok(s, "t"), wps, "dm", true)
	assert_ok(r2)
	assert_has(r2.value["doors"], "door", "the closed door is opened on the way")
	var opened := TableInteriors.with_door_open(Kit.map(s), "door")
	assert_true(bool((TableData.item(opened, "walls", "door")["door"] as Dictionary)["open"]))


func test_the_view_builds_the_map_the_loading_screen_shows() -> void:
	var s := _world()
	var view := TableView.new()
	holder.add_child(view)
	var shown := ["inn"]
	view.map_source = func() -> String: return String(shown[0])
	view.bind(TableLink.local(s, "dm", CommandContext.DM))
	assert_eq(view.map_id, "inn", "the director's map, not the link's")
	shown[0] = "m"
	view.rebuild()
	assert_eq(view.map_id, "m")
	assert_true(view.portals.markers.size() >= 1, "the front door's marker")
	assert_not_null(view.vfx, "the board hosts the effects player")
	view.unbind()


func test_a_thrown_prop_flies_along_an_arc() -> void:
	var s := Kit.store()
	assert_ok(Kit.blank_map(s))
	assert_ok(Kit.run(s, PropModule.CREATE, {"map": "m", "prop": {"id": "mug", "def": "crate", "at": [2.5, 2.5]}}))
	var pv := PropsView.new()
	holder.add_child(pv)
	pv.sync(Kit.map(s), {})
	pv.fly("mug", Vector2(6.5, 2.5), Vector2(2.5, 2.5))
	assert_true(pv.flying(), "in the air")


func test_lighting_changes_live_and_lights_go_out_and_on() -> void:
	var s := Kit.store()
	assert_ok(Kit.blank_map(s, "bright"))
	assert_ok(Kit.run(s, TableModule.MAP_UPDATE, {"map": "m", "patch": {"environment": "night_moon", "ambient": "dark"}}))
	assert_eq(String(Kit.map(s)["environment"]), "night_moon")
	assert_eq(VisionQuery.ambient_level(Kit.map(s)), VisionQuery.LEVEL_DARK)
	assert_ok(Kit.run(s, StateStore.UNDO, {}))
	assert_eq(String(Kit.map(s)["ambient"]), "bright", "undo restores")
	assert_ok(Kit.run(s, WallModule.LIGHT_CREATE, {"map": "m", "light": {"id": "fire", "at": [5.5, 5.5], "preset": "campfire", "label": "campfire", "enabled": false}}))
	var l := TableData.item(Kit.map(s), "lights", "fire")
	assert_almost(float(l["dim"]), 40.0)
	assert_almost(float(l["bright"]), 20.0)
	assert_eq(VisionQuery.light_sources(Kit.map(s)).size(), 0, "saved unlit")
	assert_ok(Kit.run(s, WallModule.LIGHT_UPDATE, {"map": "m", "id": "fire", "patch": {"enabled": true}}))
	assert_eq(VisionQuery.light_sources(Kit.map(s)).size(), 1, "lit live")
	var lv := LightsView.new()
	holder.add_child(lv)
	lv.sync(Kit.map(s), {})
	assert_true(lv.get_child_count() >= 1, "a campfire on the board")


func test_scatter_props_draw_as_one_multimesh_and_stand_on_the_floor() -> void:
	var def_id := ""
	for id: Variant in PropBuilder.defs():
		if JsonUtil.stringify(PropBuilder.def(String(id))).contains("\"scatter\""):
			def_id = String(id)
			break
	if def_id.is_empty():
		return
	var built := PropBuilder.build(def_id, {"id": "x", "def": def_id, "seed": 3})
	var node: Node3D = built["node"]
	holder.add_child(node)
	assert_true(node.find_children("*", "MultiMeshInstance3D", true, false).size() >= 1, "%s's clumps are a MultiMesh" % def_id)
	assert_almost(PropBuilder.lowest_point(node), -PropBuilder.GROUND_SINK, 0.02, "and it stands on the floor")


func test_interior_floors_and_walls_get_their_pbr_sets_when_present() -> void:
	assert_true(TableSurfaces.textures({}).is_empty(), "no set: the plain board")
	assert_null(TableSurfaces.material({}))
	var info := InteriorSurfaces.set_info("dark_wooden_planks")
	if not bool(info.get("available", false)):
		return
	for role: String in ["albedo", "normal", "arm"]:
		if not TableSurfaces.loadable(String((info["files"] as Dictionary)[role])):
			return  # not imported on this PC yet
	assert_eq(TableSurfaces.textures(info).size(), 3)
	var m := TableSurfaces.material(info)
	assert_not_null(m)
	assert_true(m.uv1_triplanar)
	var board := BoardView.new()
	holder.add_child(board)
	board.build({"cols": 6, "rows": 6, "grid": TableGrid.default_grid()}, null, info)
	assert_true(bool(board.board_mat.get_shader_parameter("has_floor")), "planks on the board")
	board.build({"cols": 6, "rows": 6, "grid": TableGrid.default_grid()}, null, {})
	assert_false(bool(board.board_mat.get_shader_parameter("has_floor")), "procedural fallback")


func test_doors_and_portals_light_up_under_the_pointer() -> void:
	var s := _world()
	assert_ok(Kit.wall(s, "d1", [2, 2], [3, 2], "door", {"door": {"open": false, "locked": true}}))
	var walls := WallsView.new()
	holder.add_child(walls)
	walls.sync(Kit.map(s), "dm", true)
	assert_eq(WallsView.door_near(Kit.map(s), Vector2(2.5, 2.1), "dm", true), "d1")
	walls.hover_door("d1", Kit.map(s), false)
	var lit := 0
	for c: Node in walls.find_children("*", "MeshInstance3D", true, false):
		if (c as MeshInstance3D).material_overlay != null:
			lit += 1
	assert_true(lit > 0, "the door glows")
	var labels := walls.find_children("*", "Label3D", true, false)
	assert_eq(labels.size(), 1)
	assert_true((labels[0] as Label3D).text.contains("locked"), (labels[0] as Label3D).text)
	walls.hover_door("", Kit.map(s), false)
	for c: Node in walls.find_children("*", "MeshInstance3D", true, false):
		assert_null((c as MeshInstance3D).material_overlay, "lit no more")
	var portals := PortalsView.new()
	holder.add_child(portals)
	portals.sync(s.state, "m", true, TableGrid.FEET_TO_M * 5.0)
	portals.hover("front")
	assert_eq(portals.hovered, "front")
