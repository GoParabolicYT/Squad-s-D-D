extends TestCase
## Vision and light (Phase 7.5) with hand-made rooms: exact line of sight, light sources, darkvision,
## blindsight, magical darkness, one-way walls, secret doors and the spoiler firewall's visible ids.

const Kit := preload("res://tests/unit/test_table_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()


func see(viewer: String, target: String) -> bool:
	var ids: Dictionary = VisionQuery.visible_ids(s.state, "m", String(Kit.tok(s, viewer)["owner"]))
	return target in (ids["tokens"] as Array)


## Two rooms side by side, split by a wall at x = 5 with a doorway (a door) at y 4..5.
func two_rooms(ambient: String = "bright") -> void:
	Kit.blank_map(s, ambient)
	Kit.wall(s, "w1", [5, 0], [5, 4])
	Kit.wall(s, "door", [5, 4], [5, 5], "door")
	Kit.wall(s, "w2", [5, 5], [5, 10])
	Kit.token(s, "hero", [2.5, 4.5], {"owner": "p1"})
	Kit.token(s, "orc", [8.5, 4.5])


func test_the_polygon_of_an_empty_room_is_the_room() -> void:
	var poly := VisibilityPolygon.compute(Vector2(5, 5), PackedVector2Array(), INF, Rect2(0, 0, 10, 10))
	assert_almost(absf(_area(poly)), 100.0, 0.1)


func test_a_wall_casts_an_exact_shadow() -> void:
	# A wall from (4,2) to (4,8) seen from (2,5): everything behind it, inside the room, is hidden.
	var segs := PackedVector2Array([Vector2(4, 2), Vector2(4, 8)])
	var poly := VisibilityPolygon.compute(Vector2(2, 5), segs, INF, Rect2(0, 0, 10, 10))
	assert_false(Geometry2D.is_point_in_polygon(Vector2(6, 5), poly), "right behind the wall")
	assert_true(Geometry2D.is_point_in_polygon(Vector2(4.5, 0.5), poly), "past the wall's end")
	# The shadow lies between the rays through (4,2) and (4,8) (slopes -/+1.5). They leave the room at
	# x = 16/3, so the shadow is a wedge from x=4 to 16/3 (area 96/9) plus the full strip to x=10 (140/3).
	var shadow := 96.0 / 9.0 + 140.0 / 3.0
	assert_almost(absf(_area(poly)), 100.0 - shadow, 0.2)
	assert_true(VisibilityPolygon.blocked(Vector2(2, 5), Vector2(6, 5), segs))
	assert_false(VisibilityPolygon.blocked(Vector2(2, 5), Vector2(4.5, 0.5), segs))


func test_a_closed_door_hides_the_next_room_and_an_open_one_shows_it() -> void:
	two_rooms()
	assert_false(see("hero", "orc"))
	assert_ok(Kit.run(s, WallModule.DOOR_TOGGLE, {"map": "m", "id": "door"}, "p1", Kit.PLAYER))
	assert_true(see("hero", "orc"))


func test_darkness_hides_tokens_unless_lit_or_within_darkvision() -> void:
	two_rooms("dark")
	Kit.run(s, WallModule.DOOR_TOGGLE, {"map": "m", "id": "door"})
	assert_false(see("hero", "orc"), "the orc stands in the dark")
	assert_ok(Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "hero", "patch": {"vision": {"darkvision": 30}}}))
	assert_true(see("hero", "orc"), "30 ft of darkvision reaches 6 squares away")
	assert_ok(Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "hero", "patch": {"vision": {"darkvision": 20}}}))
	assert_false(see("hero", "orc"), "20 ft doesn't")
	assert_ok(Kit.run(s, WallModule.LIGHT_CREATE, {"map": "m", "light": {"id": "l", "x": 8.5, "y": 2.5, "bright": 10, "dim": 20}}))
	assert_true(see("hero", "orc"), "a light near the orc reveals it")
	var m := Kit.map(s)
	assert_eq(VisionQuery.illumination(m, Vector2(8.5, 4.5)), VisionQuery.LEVEL_BRIGHT, "2 squares from the light = bright")
	assert_eq(VisionQuery.illumination(m, Vector2(8.5, 5.5)), VisionQuery.LEVEL_DIM, "3 squares = dim")
	assert_eq(VisionQuery.illumination(m, Vector2(2.5, 2.5)), VisionQuery.LEVEL_DARK, "walls stop light")


func test_a_token_carrying_a_light_is_seen_from_the_dark() -> void:
	two_rooms("dark")
	Kit.run(s, WallModule.DOOR_TOGGLE, {"map": "m", "id": "door"})
	assert_ok(Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "orc", "patch": {"light": {"bright": 5, "dim": 10}}}))
	assert_true(see("hero", "orc"))


func test_magical_darkness_defeats_darkvision_but_not_blindsight() -> void:
	two_rooms("dark")
	Kit.run(s, WallModule.DOOR_TOGGLE, {"map": "m", "id": "door"})
	Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "hero", "patch": {"vision": {"darkvision": 60}}})
	assert_true(see("hero", "orc"))
	assert_ok(Kit.run(s, WallModule.LIGHT_CREATE, {"map": "m", "light": {"id": "dark", "x": 8.5, "y": 4.5, "dim": 15, "darkness": true}}))
	assert_false(see("hero", "orc"), "darkvision can't see through magical darkness")
	Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "hero", "patch": {"vision": {"darkvision": 60, "blindsight": 40}}})
	assert_true(see("hero", "orc"), "blindsight can")


func test_blindsight_still_needs_a_clear_line() -> void:
	two_rooms("dark")
	Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "hero", "patch": {"vision": {"blindsight": 60}}})
	assert_false(see("hero", "orc"), "the closed door is total cover")


func test_one_way_walls_block_from_one_side_only() -> void:
	Kit.blank_map(s)
	Kit.wall(s, "mirror", [5, 0], [5, 10], "one_way", {"blocks_from": "left"})
	Kit.token(s, "west", [2.5, 4.5], {"owner": "pw"})
	Kit.token(s, "east", [8.5, 4.5], {"owner": "pe"})
	# Walking the wall from (5,0) down to (5,10), the left-hand side is east (x > 5).
	assert_true(see("west", "east"), "from the west the wall is see-through")
	assert_false(see("east", "west"), "from the east it blocks")


func test_windows_let_sight_through() -> void:
	Kit.blank_map(s)
	Kit.wall(s, "glass", [5, 0], [5, 10], "window")
	Kit.token(s, "hero", [2.5, 4.5], {"owner": "p1"})
	Kit.token(s, "orc", [8.5, 4.5])
	assert_true(see("hero", "orc"))


func test_hidden_tokens_are_never_shown_to_players_and_owners_always_see_their_own() -> void:
	two_rooms()
	Kit.run(s, WallModule.DOOR_TOGGLE, {"map": "m", "id": "door"})
	Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "orc", "patch": {"hidden": true}})
	assert_false(see("hero", "orc"))
	var dm: Dictionary = VisionQuery.visible_ids(s.state, "m", "dm", true)
	assert_eq(dm["tokens"], ["hero", "orc"])
	Kit.token(s, "elsewhere", [0.5, 9.5], {"owner": "p1", "vision": {"sight": false}})
	var mine: Dictionary = VisionQuery.visible_ids(s.state, "m", "p1")
	assert_has(mine["tokens"], "elsewhere")


func test_visible_walls_are_the_ones_in_view() -> void:
	two_rooms()
	Kit.wall(s, "far", [8, 8], [9, 8])
	var ids: Dictionary = VisionQuery.visible_ids(s.state, "m", "p1")
	assert_has(ids["walls"], "door")
	assert_has(ids["walls"], "w1")
	assert_false("far" in (ids["walls"] as Array), "a wall in the next room isn't seen")


func test_unfound_secret_doors_reach_players_as_plain_walls() -> void:
	Kit.blank_map(s)
	Kit.wall(s, "secret", [5, 4], [5, 5], "secret")
	var w := TableData.item(Kit.map(s), "walls", "secret")
	var shown := WallModule.projected_for(w, "p1")
	assert_eq(shown["kind"], "wall")
	assert_false(shown.has("door"), "no door data at all")
	assert_err(Kit.run(s, WallModule.DOOR_TOGGLE, {"map": "m", "id": "secret"}, "p1", Kit.PLAYER), &"not_a_door")
	assert_ok(Kit.run(s, WallModule.SECRET_REVEAL, {"map": "m", "id": "secret", "actors": ["p1"]}))
	w = TableData.item(Kit.map(s), "walls", "secret")
	assert_eq(WallModule.projected_for(w, "p1")["kind"], "secret")
	assert_eq(WallModule.projected_for(w, "p2")["kind"], "wall", "only the player who found it")
	assert_ok(Kit.run(s, WallModule.DOOR_TOGGLE, {"map": "m", "id": "secret"}, "p1", Kit.PLAYER))


func test_locked_doors_need_the_dm() -> void:
	two_rooms()
	assert_ok(Kit.run(s, WallModule.DOOR_LOCK, {"map": "m", "id": "door", "locked": true}))
	var r := Kit.run(s, WallModule.DOOR_TOGGLE, {"map": "m", "id": "door"}, "p1", Kit.PLAYER)
	assert_err(r, &"locked")
	assert_has(r.message, "Ask to open")
	assert_ok(Kit.run(s, WallModule.DOOR_REQUEST, {"map": "m", "id": "door"}, "p1", Kit.PLAYER))
	assert_err(Kit.run(s, WallModule.DOOR_REQUEST, {"map": "m", "id": "door"}, "p1", Kit.PLAYER), &"already_asked")
	var rid: String = (TableData.root(s.state)["requests"] as Dictionary).keys()[0]
	assert_ok(Kit.run(s, TableModule.REQUEST_ANSWER, {"id": rid, "allow": true}))
	var door: Dictionary = TableData.item(Kit.map(s), "walls", "door")["door"]
	assert_eq(door, {"open": true, "locked": false})
	assert_true(see("hero", "orc"))


func test_the_vision_answer_is_deterministic() -> void:
	var d := Kit.dungeon()
	var a := VisionQuery.visible_ids(d.state, SampleDungeon.MAP_ID, "p_brisky")
	var b := VisionQuery.visible_ids(d.state.duplicate(true), SampleDungeon.MAP_ID, "p_brisky")
	assert_eq(JsonUtil.stringify(a), JsonUtil.stringify(b))
	assert_has(a["tokens"], "brisky")
	assert_false("skeleton" in (a["tokens"] as Array), "the skeleton is behind a locked door")


func _area(poly: PackedVector2Array) -> float:
	var sum := 0.0
	for i in poly.size():
		sum += poly[i].cross(poly[(i + 1) % poly.size()])
	return sum * 0.5
