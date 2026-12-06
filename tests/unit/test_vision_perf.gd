extends TestCase
## What a token move costs the explored-area memory (QA perf ticket: 22-40 ms per move with six players).
## A move only works out the sight of the players whose eyes moved; the room's lit and dark samples are
## worked out once per change to walls, lights or ambient light; and the faster mask is sample-for-sample
## the same as the straightforward one.

const Kit := preload("res://tests/unit/test_table_kit.gd")
const PLAYERS := ["p1", "p2", "p3", "p4", "p5", "p6"]

var s: StateStore


func before_each() -> void:
	s = Kit.store()
	assert_ok(Kit.blank_map(s, "dark", 40, 30))
	var walls: Array = []
	for k in 8:
		walls.append({"id": "w%d" % k, "a": [4 + k * 4, 3], "b": [4 + k * 4, 12], "kind": "wall"})
		walls.append({"id": "h%d" % k, "a": [2 + k * 4, 18], "b": [5 + k * 4, 18], "kind": "wall"})
	assert_ok(Kit.run(s, WallModule.CREATE, {"map": "m", "walls": walls}))
	for k in 4:
		assert_ok(Kit.run(s, WallModule.LIGHT_CREATE, {"map": "m", "light": {"id": "l%d" % k, "x": 6.5 + k * 9, "y": 8.5, "bright": 20, "dim": 40}}))
	assert_ok(Kit.run(s, WallModule.LIGHT_CREATE, {"map": "m", "light": {"id": "gloom", "x": 30.5, "y": 22.5, "dim": 15, "darkness": true}}))
	for k in PLAYERS.size():
		var extra := {"owner": PLAYERS[k], "vision": {"darkvision": 60 if k % 2 == 0 else 0}}
		if k == 5:
			extra["light"] = {"bright": 20, "dim": 40}
		assert_ok(Kit.token(s, "t%d" % k, [3.5 + k * 6, 15.5], extra))


func test_a_move_only_works_out_the_movers_sight() -> void:
	TableModule.explored_growth(s.state, Kit.map(s))
	var masks := VisionQuery.masks_built
	var rooms := VisionQuery.env_built
	var t := Time.get_ticks_usec()
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "t0", "path": [[4.5, 15.5], [5.5, 16.5]]}, "p1", Kit.PLAYER))
	var ms := (Time.get_ticks_usec() - t) / 1000.0
	assert_eq(VisionQuery.masks_built - masks, 1, "only Ayla's player looks again")
	assert_eq(VisionQuery.env_built - rooms, 0, "the room's light hasn't changed")
	print("    a move with six players: %.2f ms" % ms)
	assert_true(ms < 40.0, "a move stays well inside a frame even in a debug build (%.2f ms)" % ms)


func test_a_torch_bearer_moving_relights_the_room_once() -> void:
	TableModule.explored_growth(s.state, Kit.map(s))
	var masks := VisionQuery.masks_built
	var rooms := VisionQuery.env_built
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "t5", "path": [[34.5, 15.5]]}, "p6", Kit.PLAYER))
	assert_eq(VisionQuery.env_built - rooms, 1, "the lit samples are worked out once for everyone")
	assert_eq(VisionQuery.masks_built - masks, PLAYERS.size(), "then each player's sight")


func test_nothing_changed_costs_nothing() -> void:
	TableModule.explored_growth(s.state, Kit.map(s))
	var masks := VisionQuery.masks_built
	TableModule.explored_growth(s.state, Kit.map(s))
	assert_eq(VisionQuery.masks_built - masks, 0)


func test_the_fast_mask_matches_the_plain_one() -> void:
	var m := Kit.map(s)
	var toks := TableData.items(m, "tokens")
	for id: String in ["t0", "t1", "t4", "t5"]:
		var eyes: Array[Dictionary] = [toks[id]]
		assert_eq(VisionQuery.seen_mask(m, eyes), _plain(m, eyes), id)
	var blind := (toks["t3"] as Dictionary).duplicate(true)
	blind["vision"] = {"sight": false, "blindsight": 30}
	blind["at"] = [30.5, 21.5]
	var eyes2: Array[Dictionary] = [blind, toks["t2"]]
	assert_eq(VisionQuery.seen_mask(m, eyes2), _plain(m, eyes2), "blindsight in magical darkness")
	m["ambient"] = "dim"
	assert_eq(VisionQuery.seen_mask(m, eyes2), _plain(m, eyes2), "dim ambient light")


func test_growth_still_follows_the_memory() -> void:
	var m := Kit.map(s)
	var before := TableModule.explored_growth(s.state, m)
	assert_true(before.is_empty(), "everyone's view is already remembered")
	var wiped := m.duplicate(true)
	wiped["explored"] = {}
	assert_eq(TableModule.explored_growth(s.state, wiped).size(), PLAYERS.size(), "a wiped memory fills in again")


## The straightforward version (whole-map masks per eye), kept as the reference.
func _plain(map: Dictionary, eyes: Array[Dictionary]) -> PackedByteArray:
	var per_cell := ExploredMemory.spc()
	var bounds := TableGrid.bounds(map)
	var d := ExploredMemory.dims(bounds, per_cell)
	var seen := ExploredMemory.empty_mask(d)
	var lights := VisionQuery.light_sources(map)
	var lit := ExploredMemory.empty_mask(d)
	if VisionQuery.ambient_level(map) >= VisionQuery.LEVEL_DIM:
		lit.fill(1)
	else:
		for l in lights:
			if not bool(l["darkness"]):
				ExploredMemory.fill_polygon(lit, d, bounds, per_cell, VisionQuery.light_polygon(map, l))
	var dark := ExploredMemory.empty_mask(d)
	for l in lights:
		if bool(l["darkness"]):
			ExploredMemory.fill_circle(dark, d, bounds, per_cell, l["pos"], float(l["dim"]))
	for eye in eyes:
		var sn := VisionQuery.senses(map, eye)
		var o := TableData.token_pos(eye)
		var los := ExploredMemory.empty_mask(d)
		ExploredMemory.fill_polygon(los, d, bounds, per_cell, VisionQuery.los_polygon(map, eye))
		var by_light := lit.duplicate()
		ExploredMemory.fill_circle(by_light, d, bounds, per_cell, o, float(sn["darkvision"]))
		var see := ExploredMemory.and_mask(los, by_light) if bool(sn["sees"]) else ExploredMemory.empty_mask(d)
		for i in see.size():
			if dark[i] != 0:
				see[i] = 0
		var special := ExploredMemory.empty_mask(d)
		ExploredMemory.fill_circle(special, d, bounds, per_cell, o, maxf(float(sn["blindsight"]), float(sn["truesight"])))
		ExploredMemory.or_into(see, ExploredMemory.and_mask(special, los))
		ExploredMemory.or_into(seen, see)
	return seen
