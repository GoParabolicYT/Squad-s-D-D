extends TestCase
## env_nature on the table (T1-T3): an outdoor map with no image of its own stands on EnvGround's realistic
## ground instead of the plain board (its own tall grass replaces the old blades), indoor and image maps keep
## the board, and props are real models where env_props (or env_nature) has them on this PC. Without assets/
## everything falls back to today's look, which these tests check too.

var screen: TableScreen


func after_each() -> void:
	if screen != null:
		screen.on_exit()
		screen.queue_free()
		screen = null


func _board(map: Dictionary) -> BoardView:
	var b := BoardView.new()
	tree.root.add_child(b)
	b.build(map, null)
	return b


func _map() -> Dictionary:
	return {"name": "Meadow", "cols": 10, "rows": 8, "grid": TableGrid.default_grid(),
		"terrain": {"t1": {"id": "t1", "kind": "tall_grass", "poly": [[1, 1], [4, 1], [4, 4], [1, 4]]}}}


func test_indoors_keeps_the_plain_board() -> void:
	var b := _board(_map())
	b.set_env_ground(_map(), false, "high")
	assert_null(b.env_ground)
	assert_true(b.board.visible)
	b.queue_free()


func test_an_outdoor_map_stands_on_the_env_ground() -> void:
	var b := _board(_map())
	b.set_env_ground(_map(), true, "low")
	if not EnvGround.available():
		assert_null(b.env_ground, "no ground files here: the plain board stays")
		assert_true(b.board.visible)
		b.queue_free()
		return
	assert_not_null(b.env_ground)
	assert_false(b.board.visible, "the board plane makes way")
	var ground := b.env_ground.get_node_or_null(^"Ground") as MeshInstance3D
	assert_not_null(ground)
	b.set_grid_visible(false)
	var c: Color = (ground.material_override as ShaderMaterial).get_shader_parameter("grid_color")
	assert_almost(c.a, 0.0, 1e-6, "the grid toggle reaches the ground")
	b.set_grid_visible(true)
	c = (ground.material_override as ShaderMaterial).get_shader_parameter("grid_color")
	assert_true(c.a > 0.3)
	# a rebuild (another map) drops it: never a stale reference
	b.build({"cols": 4, "rows": 4, "grid": TableGrid.default_grid()}, null)
	assert_null(b.env_ground)
	b.queue_free()


func test_the_table_picks_the_ground_by_the_space_kind() -> void:
	screen = TableScreen.new()
	tree.root.add_child(screen)
	screen.on_enter()
	var v := screen.view
	assert_ok(v.request(TableModule.MAP_CREATE, {"id": "field", "name": "The field", "cols": 10, "rows": 8}))
	assert_ok(v.request(WallModule.TERRAIN_CREATE, {"map": "field", "kind": "tall_grass", "poly": [[1, 1], [4, 1], [4, 4], [1, 4]]}))
	assert_ok(v.request(InteriorModule.SPACE_SET, {"map": "field", "name": "The field", "kind": "outdoors"}))
	assert_ok(v.request(TableModule.MAP_CREATE, {"id": "inn", "name": "Inn", "cols": 6, "rows": 6}))
	assert_ok(v.request(InteriorModule.SPACE_SET, {"map": "inn", "name": "The inn", "kind": "tavern"}))
	v.map_source = func() -> String: return "field"
	v.rebuild()
	if EnvGround.available():
		assert_not_null(v.board.env_ground, "outdoors, no image: the realistic ground")
		assert_eq(v.grass.areas.size(), 0, "EnvGround's own grass, not the old blades")
	else:
		assert_null(v.board.env_ground, "no ground files: the board")
		assert_eq(v.grass.areas.size(), 1, "and the old blades")
	v.map_source = func() -> String: return "inn"
	v.rebuild()
	assert_null(v.board.env_ground, "indoors: the board")
	assert_true(v.board.board.visible)


func test_props_are_real_models_when_they_can_be() -> void:
	var r := PropBuilder.build("campfire", {"seed": 3})
	var node: Node3D = r["node"]
	assert_not_null(node)
	var fl: Array[Vector3] = r["flames"]
	assert_true(fl.size() >= 1, "a campfire has a fire to light")
	var env := not EnvProps.build_for_table("campfire", {"seed": 3}).is_empty()
	assert_eq(node.has_meta(&"env_kind"), env, "the model when its files are here, else the shapes")
	if env:
		var cards := 0
		for c: Node in node.find_children("*", "MeshInstance3D", true, false):
			if (c as MeshInstance3D).mesh is QuadMesh:
				cards += 1
		assert_true(cards >= fl.size(), "a flame card at every fire")
	node.free()
	# a kind neither library knows keeps the shapes
	var plain := PropBuilder.build("no_such_prop_kind", {})
	assert_false((plain["node"] as Node3D).has_meta(&"env_kind"))
	(plain["node"] as Node3D).free()


func test_an_old_pool_prop_in_the_rivers_water_is_left_out() -> void:
	var pv := PropsView.new()
	tree.root.add_child(pv)
	var map := {"grid": TableGrid.default_grid(), "terrain": {"r": {"id": "r", "kind": "river", "poly": [[0, 0], [4, 0], [4, 2], [0, 2]]}},
		"props": {"wet": PropBuilder.record("pool", Vector2(1.5, 1.0)), "dry": PropBuilder.record("pool", Vector2(6.5, 5.5))}}
	(map["props"]["wet"] as Dictionary)["id"] = "wet"
	(map["props"]["dry"] as Dictionary)["id"] = "dry"
	pv.water_terrain = TableData.items(map, "terrain")
	pv.sync(map, {})
	assert_false(pv.nodes.has("wet"), "the ground's own water is there")
	assert_true(pv.nodes.has("dry"), "a pool on dry ground stays")
	pv.water_terrain = null
	pv.sync(map, {})
	assert_true(pv.nodes.has("wet"), "on the plain board it's drawn again")
	pv.queue_free()


func test_foliage_fades_around_the_tokens_outdoors() -> void:
	screen = TableScreen.new()
	tree.root.add_child(screen)
	screen.on_enter()
	var v := screen.view
	assert_ok(v.request(TableModule.MAP_CREATE, {"id": "wood", "name": "The wood", "cols": 10, "rows": 8}))
	assert_ok(v.request(InteriorModule.SPACE_SET, {"map": "wood", "name": "The wood", "kind": "outdoors"}))
	assert_ok(v.request(TokenModule.CREATE, {"map": "wood", "token": {"id": "t1", "name": "Ayla", "at": [2.5, 3.5]}}))
	v.map_source = func() -> String: return "wood"
	v.rebuild()
	v.reveal_tokens()
	if v.board.env_ground != null:
		assert_ne(v._reveal_sig, "[]", "the token's spot is revealed")
	else:
		assert_eq(v._reveal_sig, "[]", "the plain board: nothing to fade")
