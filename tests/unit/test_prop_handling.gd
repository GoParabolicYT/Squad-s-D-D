extends TestCase
## PropHandling (core/interiors/prop_handling.gd): lifting, carrying, dropping, throwing and dragging the
## scenery by the 5e Strength rules, alone or together, and the DM flinging anything.

const Kit := preload("res://tests/unit/test_table_kit.gd")
const Interiors := preload("res://tests/unit/test_interiors.gd")

var s: StateStore


func before_each() -> void:
	# Ayla: STR 8 (carry 120 lb, push 240 lb). Bren: STR 10 (carry 150 lb, push 300 lb).
	s = Interiors.store_with_interiors({"heroes": {"characters": {
		"c_ayla": {"sheet": {"name": "Ayla", "abilities": {"str": 8}}, "meta": {"seat": "ayla", "owner": "p1"}},
		"c_kel": {"sheet": {"name": "Bren", "abilities": {"str": 10}}, "meta": {"seat": "bren", "owner": "p2"}}}}})
	assert_ok(Kit.blank_map(s))
	assert_ok(Kit.token(s, "ayla", [1.5, 1.5], {"owner": "p1", "hero": "ayla"}))


func _prop(id: String, def: String, at: Array, blocks: bool = false) -> void:
	assert_ok(Kit.run(s, PropModule.CREATE, {"map": "m", "prop": {"id": id, "def": def, "at": at, "blocks_move": blocks}}))


func _as(type: StringName, payload: Dictionary, actor: String = "p1") -> Result:
	var p := {"map": "m", "token": "ayla"}
	p.merge(payload, true)
	return Kit.run(s, type, p, actor, Kit.PLAYER)


func _prop_at(id: String) -> Dictionary:
	return TableData.item(Kit.map(s), "props", id)


func test_a_hero_picks_up_a_chair_carries_it_and_puts_it_down() -> void:
	_prop("chair1", "chair", [2.5, 1.5])
	assert_ok(_as(PropHandling.LIFT, {"prop": "chair1"}))
	assert_true(_prop_at("chair1").is_empty(), "it left the floor")
	assert_eq(String((PropHandling.held_by(s.state, "ayla")["prop"] as Dictionary)["def"]), "chair")
	assert_eq(s.registry.describe(s.history.back()), "Ayla picked up the chair")
	_prop("stool1", "stool", [1.5, 2.5])
	assert_err(_as(PropHandling.LIFT, {"prop": "stool1"}), &"hands_full", "one thing at a time")
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "ayla", "path": [[5.5, 5.5]]}))
	assert_ok(_as(PropHandling.DROP, {"at": [6.5, 5.5]}))
	assert_almost(float(_prop_at("chair1")["x"]), 6.5, 0.01, "set down where they reached")
	assert_true(PropHandling.held_by(s.state, "ayla").is_empty())
	assert_ok(Kit.run(s, StateStore.UNDO, {}, "p1", Kit.PLAYER))
	assert_false(PropHandling.held_by(s.state, "ayla").is_empty(), "undo puts it back in their hands")


func test_you_must_be_next_to_it_and_fixed_things_never_move() -> void:
	_prop("chair1", "chair", [3.5, 1.5])
	assert_err(_as(PropHandling.LIFT, {"prop": "chair1"}), &"too_far")
	_prop("well1", "well", [1.5, 2.5])
	assert_err(_as(PropHandling.LIFT, {"prop": "well1"}), &"fixed")
	assert_err(_as(PropHandling.DRAG, {"prop": "well1", "to": [1.5, 6.5]}), &"fixed")
	assert_ok(Kit.run(s, PropHandling.WEIGH, {"map": "m", "prop": "well1", "fixed": false, "lb": 20}))
	assert_ok(_as(PropHandling.LIFT, {"prop": "well1"}), "the DM decides it's only a prop well")


func test_too_heavy_is_too_heavy_and_just_over_asks_for_a_check() -> void:
	_prop("barrel1", "barrel", [2.5, 1.5])
	var r := _as(PropHandling.LIFT, {"prop": "barrel1"})
	assert_err(r, &"too_heavy")
	assert_true(r.message.contains("250"), "says how heavy it is")
	_prop("crate1", "crate", [1.5, 2.5])
	assert_ok(Kit.run(s, PropHandling.WEIGH, {"map": "m", "prop": "crate1", "lb": 140}))
	assert_err(_as(PropHandling.LIFT, {"prop": "crate1"}), &"needs_check")
	assert_ok(Kit.run(s, PropHandling.LIFT, {"map": "m", "token": "ayla", "prop": "crate1", "force": true}), "the DM lets the check succeed")


func test_heroes_lift_together_what_one_cannot() -> void:
	_prop("crate1", "crate", [2.5, 1.5], true)
	assert_ok(Kit.run(s, PropHandling.WEIGH, {"map": "m", "prop": "crate1", "lb": 220}))
	assert_err(_as(PropHandling.LIFT, {"prop": "crate1"}), &"too_heavy")
	assert_ok(Kit.token(s, "kel", [2.5, 2.5], {"owner": "p2", "hero": "bren"}))
	assert_err(_as(PropHandling.HELP, {"token": "kel", "prop": "crate1"}, "p1"), &"not_yours")
	assert_ok(_as(PropHandling.HELP, {"token": "kel", "prop": "crate1"}, "p2"))
	assert_ok(_as(PropHandling.LIFT, {"prop": "crate1"}), "120 + 150 lb between them")
	assert_eq(Array((PropHandling.held_by(s.state, "ayla") as Dictionary)["with"]), ["bren"])
	assert_true((InteriorModule.root(s.state)["helping"] as Dictionary).is_empty(), "the helpers are free again")
	assert_err(_as(PropHandling.THROW, {"at": [6.5, 1.5]}), &"too_heavy")


func test_a_thrown_bucket_hits_the_first_creature_in_its_way() -> void:
	_prop("bucket1", "bucket", [2.5, 4.5])
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "ayla", "path": [[1.5, 4.5]]}))
	assert_ok(Kit.token(s, "gob", [5.5, 4.5], {"name": "Goblin"}))
	assert_ok(_as(PropHandling.LIFT, {"prop": "bucket1"}))
	assert_ok(_as(PropHandling.THROW, {"at": [8.5, 4.5]}))
	var t: Dictionary = InteriorModule.root(s.state)["last_throw"]
	assert_eq(String(t["struck"]), "gob")
	assert_true(String(t["hint"]).contains("1d4 -1"), "improvised weapon: 1d4 + STR modifier")
	assert_almost(float(_prop_at("bucket1")["x"]), 5.5, 0.01, "it lands at the goblin's feet")
	assert_eq(s.registry.describe(s.history.back()), "Ayla sent the bucket flying into Goblin")


func test_a_throw_stops_at_a_wall_and_heavy_things_cannot_be_thrown() -> void:
	_prop("bucket1", "bucket", [2.5, 1.5])
	assert_ok(Kit.wall(s, "w", [4, 0], [4, 10]))
	assert_ok(_as(PropHandling.LIFT, {"prop": "bucket1"}))
	assert_ok(_as(PropHandling.THROW, {"at": [8.5, 1.5]}))
	var x := float(_prop_at("bucket1")["x"])
	assert_true(x < 4.0 and x > 3.0, "bounced off the wall, on this side of it")
	_prop("chest1", "chest", [1.5, 2.5])
	assert_ok(Kit.run(s, PropHandling.WEIGH, {"map": "m", "prop": "chest1", "lb": 100}))
	assert_ok(_as(PropHandling.LIFT, {"prop": "chest1"}))
	assert_err(_as(PropHandling.THROW, {"at": [3.5, 2.5]}), &"too_heavy")
	assert_almost(PropHandling.throw_range_ft(s.state, Kit.tok(s, "ayla"), 2.0), 60.0, 0.01, "a bucket flies up to 60 ft")


func test_dragging_moves_light_things_far_heavy_things_one_square_and_stops_at_walls() -> void:
	_prop("crate1", "crate", [2.5, 1.5], true)
	assert_ok(Kit.wall(s, "w", [5, 0], [5, 10]))
	assert_ok(_as(PropHandling.DRAG, {"prop": "crate1", "to": [8.5, 1.5]}))
	var x := float(_prop_at("crate1")["x"])
	assert_true(x > 4.0 and x <= 4.5, "slid up to the wall and stopped (x = %.2f)" % x)
	_prop("barrel1", "barrel", [1.5, 2.5], true)
	assert_ok(Kit.token(s, "kel", [1.5, 3.5], {"owner": "p2", "hero": "bren"}))
	assert_err(_as(PropHandling.DRAG, {"prop": "barrel1", "to": [1.5, 8.5]}), &"needs_check")
	assert_ok(_as(PropHandling.DRAG, {"token": "kel", "prop": "barrel1", "to": [3.5, 2.5]}, "p2"))
	assert_almost(float(_prop_at("barrel1")["x"]), 2.5, 0.01, "250 lb is over her carry, so 5 ft at a time")


func test_a_crate_never_lands_on_top_of_anyone() -> void:
	_prop("crate1", "crate", [2.5, 1.5], true)
	assert_ok(_as(PropHandling.LIFT, {"prop": "crate1"}))
	assert_ok(_as(PropHandling.DROP, {}))
	var p := _prop_at("crate1")
	assert_ne(Vector2(float(p["x"]), float(p["y"])), Vector2(1.5, 1.5), "not on Ayla's own square")


func test_nothing_floats_a_bucket_thrown_onto_a_table_falls_off_beside_it() -> void:
	_prop("bucket1", "bucket", [2.5, 1.5])
	_prop("table1", "table", [5.5, 1.5], true)
	_prop("rug1", "rug", [2.5, 6.5])
	assert_ok(_as(PropHandling.LIFT, {"prop": "bucket1"}))
	assert_ok(_as(PropHandling.THROW, {"at": [5.5, 1.5]}))
	var p := _prop_at("bucket1")
	assert_true(PropHandling.gap(_prop_at("table1"), Vector2(float(p["x"]), float(p["y"]))) >= 0.4, "it rests on the floor, not inside the table")
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "ayla", "path": [[float(p["x"]) - 1.0, float(p["y"]) + 1.0]]}))
	assert_ok(_as(PropHandling.LIFT, {"prop": "bucket1"}))
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "ayla", "path": [[2.5, 5.5]]}))
	assert_ok(_as(PropHandling.DROP, {"at": [2.5, 6.5]}))
	assert_almost(float(_prop_at("bucket1")["y"]), 6.5, 0.01, "a rug is floor: it can rest on that")


func test_the_dm_flings_anything_and_it_still_hits_walls_and_people() -> void:
	_prop("statue1", "statue", [2.5, 6.5], true)
	assert_ok(Kit.token(s, "ogre", [6.5, 6.5], {"name": "Ogre", "size": "large"}))
	assert_err(Kit.run(s, PropHandling.FLING, {"map": "m", "prop": "statue1", "to": [9.5, 6.5]}, "p1", Kit.PLAYER), &"dm_only")
	assert_ok(Kit.run(s, PropHandling.FLING, {"map": "m", "prop": "statue1", "to": [9.5, 6.5]}))
	assert_eq(String((InteriorModule.root(s.state)["last_throw"] as Dictionary)["struck"]), "ogre")
	assert_false(PropHandling._covers_creature(Kit.map(s), _prop_at("statue1")), "the statue ends up beside the ogre, not inside it")


func test_weights_follow_the_catalogue_and_grow_with_scale() -> void:
	assert_ok(Kit.run(s, PropModule.CREATE, {"map": "m", "prop": {"id": "big", "def": "crate", "at": [5.5, 5.5], "scale": 2.0}}))
	assert_almost(float(PropHandling.weight_of(s.state, "m", _prop_at("big"))["lb"]), 400.0, 0.1, "twice the size, eight times the weight")
	assert_ok(Kit.run(s, PropModule.CREATE, {"map": "m", "prop": {"id": "odd", "def": "mystery_thing", "at": [7.5, 7.5], "size": [2, 1]}}))
	assert_almost(float(PropHandling.weight_of(s.state, "m", _prop_at("odd"))["lb"]), 160.0, 0.1, "unknown props weigh by their footprint")
