extends TestCase
## Tall grass and other cover (D2-SYS-23): terrain that obscures (lightly, heavily for small creatures),
## DM-run creatures in it unseen by players until spotted or right next to them, and the grass on the board.

const Kit := preload("res://tests/unit/test_table_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()
	assert_ok(Kit.blank_map(s, "bright", 20, 12))
	# a band of tall grass across the middle of the map
	assert_ok(Kit.run(s, WallModule.TERRAIN_CREATE, {"map": "m", "kind": "tall_grass", "poly": [[8, 0], [14, 0], [14, 12], [8, 12]]}))
	assert_ok(Kit.token(s, "avander", [2.5, 5.5], {"owner": "p1"}))
	assert_ok(Kit.token(s, "ghoul", [10.5, 5.5]))


func _grass() -> Dictionary:
	var terr := TableData.items(Kit.map(s), "terrain")
	return terr[terr.keys()[0]]


func _seen(id: String, actor: String = "p1") -> bool:
	return VisionQuery.visible_ids(s.state, "m", actor)["tokens"].has(id)


func test_tall_grass_is_difficult_and_obscures_small_creatures_heavily() -> void:
	var g := _grass()
	assert_eq(String(g["kind"]), "tall_grass")
	assert_almost(float(g["cost"]), 2.0)
	assert_eq(String(g["obscure"]), "light")
	assert_has(g["heavy_for"], "small")
	assert_eq(int(VisionQuery.obscured(Kit.map(s), Kit.tok(s, "ghoul"))["level"]), 1, "a Medium ghoul is lightly obscured")
	assert_ok(Kit.token(s, "brisky", [11.5, 8.5], {"size": "small", "owner": "p2"}))
	assert_eq(int(VisionQuery.obscured(Kit.map(s), Kit.tok(s, "brisky"))["level"]), 2, "a Small gnome heavily")
	assert_eq(int(VisionQuery.obscured(Kit.map(s), Kit.tok(s, "avander"))["level"]), 0, "out in the open: clear")


func test_the_interiors_packs_spelling_is_kept_and_understood() -> void:
	assert_ok(Kit.run(s, WallModule.TERRAIN_CREATE, {"map": "m", "kind": "tall_grass", "obscured": "light", "obscured_small": "heavy",
		"poly": [[0, 10], [4, 10], [4, 12], [0, 12]], "cost": 2, "label": "Tall grass"}))
	var found := {}
	for id: Variant in TableData.items(Kit.map(s), "terrain"):
		var t: Dictionary = TableData.items(Kit.map(s), "terrain")[id]
		if t.has("obscured"):
			found = t
	assert_false(found.is_empty(), "the pack's fields are kept")
	assert_eq(String(found["obscured_small"]), "heavy")
	assert_eq(String(found["obscure"]), "light")
	assert_has(found["heavy_for"], "tiny")
	assert_has(found["heavy_for"], "small")


func test_a_creature_in_the_grass_stays_unseen_until_spotted_or_close() -> void:
	assert_false(_seen("ghoul"), "the ghoul hides in the grass")
	assert_ok(Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "ghoul", "patch": {"spotted": true}}))
	assert_true(_seen("ghoul"), "the DM marks it spotted")
	assert_ok(Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "ghoul", "patch": {"spotted": false}}))
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "avander", "path": [[9.5, 5.5]]}))
	assert_true(_seen("ghoul"), "right next to it, you find it")
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "ghoul", "path": [[16.5, 5.5]]}))
	assert_true(_seen("ghoul"), "out of the grass it's in plain sight")


func test_heroes_in_the_grass_are_still_seen_by_their_friends() -> void:
	assert_ok(Kit.token(s, "brisky", [12.5, 3.5], {"size": "small", "owner": "p2"}))
	assert_true(_seen("brisky", "p1"), "allies know where each other are")
	assert_true(VisionQuery.visible_ids(s.state, "m", "dm", true)["tokens"].has("ghoul"), "the DM sees everything")


func test_the_board_grows_swaying_grass_in_tall_grass_areas_only() -> void:
	var gv := GrassView.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(gv)
	gv.sync(Kit.map(s), 1.524, 0.25)
	assert_eq(gv.areas.size(), 1, "one field for the one area")
	assert_true(gv.clumps() > 50, "full of clumps (%d)" % gv.clumps())
	assert_true(gv.clumps() <= GrassView.MAX_CLUMPS)
	var s2 := Kit.store()
	assert_ok(Kit.blank_map(s2))
	assert_ok(Kit.run(s2, WallModule.TERRAIN_CREATE, {"map": "m", "poly": [[1, 1], [4, 1], [4, 4]]}))
	gv.sync(Kit.map(s2), 1.524, 1.0)
	assert_eq(gv.areas.size(), 0, "plain difficult terrain has no grass")
	gv.queue_free()
