extends TestCase
## Fog of war memory (Phase 7.5): explored areas remembered per player, DM reveals, and growth on moves.

const Kit := preload("res://tests/unit/test_table_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()


func explored(actor: String, map_id: String = "m") -> PackedByteArray:
	var m := Kit.map(s, map_id)
	var d := ExploredMemory.dims(TableGrid.bounds(m), ExploredMemory.spc())
	return ExploredMemory.decode(String((m.get("explored", {}) as Dictionary).get(actor, "")), d.x * d.y)


func test_bitsets_round_trip() -> void:
	var mask := PackedByteArray([1, 0, 0, 1, 1, 0, 1, 0, 0, 0, 1])
	assert_eq(ExploredMemory.decode(ExploredMemory.encode(mask), mask.size()), mask)
	assert_eq(ExploredMemory.new_samples(PackedByteArray([1, 1, 0]), PackedByteArray([1, 0, 0])), [1] as Array[int])


func test_scanline_fill_matches_point_in_polygon() -> void:
	var b := Rect2(0, 0, 10, 10)
	var d := ExploredMemory.dims(b, 2)
	var mask := ExploredMemory.empty_mask(d)
	var tri := PackedVector2Array([Vector2(1, 1), Vector2(9, 2), Vector2(4, 8)])
	ExploredMemory.fill_polygon(mask, d, b, 2, tri)
	var wrong := 0
	for i in mask.size():
		var inside := Geometry2D.is_point_in_polygon(ExploredMemory.sample_pos(i, d, b, 2), tri)
		if inside != (mask[i] == 1):
			wrong += 1
	assert_eq(wrong, 0)


func test_placing_a_player_token_explores_what_it_sees() -> void:
	Kit.blank_map(s)
	Kit.wall(s, "w", [5, 0], [5, 10])
	assert_ok(Kit.token(s, "hero", [2.5, 4.5], {"owner": "p1"}))
	var known := explored("p1")
	var b := TableGrid.bounds(Kit.map(s))
	var d := ExploredMemory.dims(b, ExploredMemory.spc())
	var left := 0
	var right := 0
	for i in known.size():
		if known[i] != 0:
			if ExploredMemory.sample_pos(i, d, b, ExploredMemory.spc()).x < 5.0:
				left += 1
			else:
				right += 1
	assert_eq(left, 200, "the whole west half (5 x 10 cells at 2 x 2 samples)")
	assert_eq(right, 0, "nothing past the wall")


func test_opening_a_door_explores_the_next_room_and_closing_keeps_the_memory() -> void:
	Kit.blank_map(s)
	Kit.wall(s, "w1", [5, 0], [5, 4])
	Kit.wall(s, "door", [5, 4], [5, 5], "door")
	Kit.wall(s, "w2", [5, 5], [5, 10])
	Kit.token(s, "hero", [2.5, 4.5], {"owner": "p1"})
	var before := ExploredMemory.count(explored("p1"))
	assert_ok(Kit.run(s, WallModule.DOOR_TOGGLE, {"map": "m", "id": "door"}, "p1", Kit.PLAYER))
	var after := ExploredMemory.count(explored("p1"))
	assert_true(after > before, "the doorway reveals part of the east room")
	assert_ok(Kit.run(s, WallModule.DOOR_TOGGLE, {"map": "m", "id": "door"}, "p1", Kit.PLAYER))
	assert_eq(ExploredMemory.count(explored("p1")), after, "closing the door doesn't make you forget")
	assert_ok(Kit.run(s, StateStore.UNDO, {}, "p1", Kit.PLAYER))
	assert_ok(Kit.run(s, StateStore.UNDO, {}, "p1", Kit.PLAYER))
	assert_eq(ExploredMemory.count(explored("p1")), after, "undoing the door keeps what was seen")


func test_moving_explores_and_each_player_has_their_own_memory() -> void:
	Kit.blank_map(s, "dark")
	Kit.token(s, "a", [1.5, 1.5], {"owner": "p1", "vision": {"darkvision": 10}})
	Kit.token(s, "b", [8.5, 8.5], {"owner": "p2", "vision": {"darkvision": 10}})
	var a0 := ExploredMemory.count(explored("p1"))
	assert_true(a0 > 0 and a0 < 100)
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "a", "path": [[5.5, 1.5]]}, "p1", Kit.PLAYER))
	assert_true(ExploredMemory.count(explored("p1")) > a0)
	var p1 := explored("p1")
	var p2 := explored("p2")
	assert_ne(p1, p2)


func test_shared_vision_lets_the_party_explore_together() -> void:
	Kit.blank_map(s, "dark")
	Kit.run(s, TableModule.SETTINGS_UPDATE, {"patch": {"shared_vision": true}})
	Kit.token(s, "a", [1.5, 1.5], {"owner": "p1", "vision": {"darkvision": 10}})
	Kit.token(s, "b", [8.5, 8.5], {"owner": "p2", "vision": {"darkvision": 10}})
	assert_eq(explored("p1"), explored("p2"))
	var ids: Dictionary = VisionQuery.visible_ids(s.state, "m", "p1")
	assert_has(ids["tokens"], "b")


func test_the_dm_reveals_and_resets_fog_and_can_undo_it() -> void:
	Kit.blank_map(s, "dark")
	Kit.token(s, "a", [0.5, 0.5], {"owner": "p1"})
	var base := ExploredMemory.count(explored("p1"))
	assert_err(Kit.run(s, TableModule.FOG_REVEAL, {"map": "m", "poly": [[5, 5], [9, 5], [9, 9], [5, 9]]}, "p1", Kit.PLAYER), &"dm_only")
	assert_ok(Kit.run(s, TableModule.FOG_REVEAL, {"map": "m", "poly": [[5, 5], [9, 5], [9, 9], [5, 9]]}))
	assert_eq(ExploredMemory.count(explored("p1")), base + 64)
	assert_ok(Kit.run(s, StateStore.UNDO, {}))
	assert_eq(ExploredMemory.count(explored("p1")), base)
	assert_ok(Kit.run(s, TableModule.FOG_REVEAL, {"map": "m", "poly": [[0, 0], [3, 0], [3, 3], [0, 3]]}))
	assert_ok(Kit.run(s, TableModule.FOG_RESET, {"map": "m"}))
	assert_eq(ExploredMemory.count(explored("p1")), 0)


func test_seen_mask_and_view_polygons_agree() -> void:
	Kit.blank_map(s, "dark")
	Kit.token(s, "a", [2.5, 2.5], {"owner": "p1", "vision": {"darkvision": 15}})
	var m := Kit.map(s)
	var eye := Kit.tok(s, "a")
	var mask := VisionQuery.seen_mask(m, [eye])
	var polys := VisionQuery.view_polygons(m, [eye])
	assert_true(polys.size() >= 1)
	var b := TableGrid.bounds(m)
	var d := ExploredMemory.dims(b, ExploredMemory.spc())
	var disagree := 0
	for i in mask.size():
		var p := ExploredMemory.sample_pos(i, d, b, ExploredMemory.spc())
		var in_poly := false
		for poly in polys:
			in_poly = in_poly or Geometry2D.is_point_in_polygon(p, poly)
		if in_poly != (mask[i] == 1):
			disagree += 1
	assert_true(disagree <= 4, "only samples right on the circle's edge may differ (%d)" % disagree)
