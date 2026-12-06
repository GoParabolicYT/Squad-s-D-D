extends TestCase
## Fire on the battle map (core/table/fire_module.gd, D2-SYS-43): setting props and squares alight, spreading
## a round at a time on the DM's say, burning out to charred props, putting it out, and fire as a light.

const Kit := preload("res://tests/unit/test_table_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()
	assert_ok(Kit.blank_map(s, "dark"))
	_prop("crate", "crate", [2.5, 2.5])
	_prop("barrel", "barrel", [3.5, 2.5])
	_prop("pillar", "stone_pillar", [2.5, 3.5])
	_prop("far_table", "table", [8.5, 8.5])


func _prop(id: String, def: String, at: Array) -> void:
	assert_ok(Kit.run(s, PropModule.CREATE, {"map": "m", "prop": {"id": id, "def": def, "at": at, "size": [1, 1]}}))


func _fires() -> Dictionary:
	return FireModule.burning(s.state, "m")


func _fire_on(prop: String) -> String:
	for id: Variant in _fires():
		if String((_fires()[id] as Dictionary).get("prop", "")) == prop:
			return String(id)
	return ""


func test_the_dm_sets_a_crate_alight_and_it_lights_the_dark() -> void:
	assert_err(Kit.run(s, FireModule.IGNITE, {"map": "m", "prop": "crate"}, "p1", Kit.PLAYER), &"dm_only")
	assert_ok(Kit.run(s, FireModule.IGNITE, {"map": "m", "prop": "crate"}))
	assert_false(_fire_on("crate").is_empty(), "the crate burns")
	assert_err(Kit.run(s, FireModule.IGNITE, {"map": "m", "prop": "crate"}), &"no_change")
	var lit := false
	for l in VisionQuery.light_sources(Kit.map(s)):
		lit = lit or String(l["id"]).begins_with("fire:")
	assert_true(lit, "a fire is a light source")
	assert_eq(VisionQuery.illumination(Kit.map(s), Vector2(2.5, 4.5)), VisionQuery.LEVEL_BRIGHT, "bright next to it in a dark room")
	assert_ok(Kit.run(s, FireModule.IGNITE, {"map": "m", "at": [6.2, 6.7]}))
	assert_eq(_fires().size(), 2, "and a bare square can burn too")


func test_fire_spreads_to_what_burns_next_to_it_one_round_at_a_time() -> void:
	assert_ok(Kit.run(s, FireModule.IGNITE, {"map": "m", "prop": "crate"}))
	var preview := FireModule.spread_preview(s.state, "m")
	assert_eq(preview.size(), 1, "only the barrel next door catches (stone doesn't burn, the far table is too far)")
	assert_eq(String(preview[0]["id"]), "barrel")
	assert_ok(Kit.run(s, FireModule.SPREAD, {"map": "m"}))
	assert_false(_fire_on("barrel").is_empty(), "the barrel is burning now")
	assert_true(_fire_on("pillar").is_empty(), "the stone pillar never burns")
	assert_eq(int((_fires()[_fire_on("crate")] as Dictionary)["rounds"]), 1)
	assert_ok(Kit.run(s, StateStore.UNDO, {}))
	assert_true(_fire_on("barrel").is_empty(), "undo takes the spread back")


func test_a_prop_burns_out_charred_and_putting_it_out_leaves_it_charred() -> void:
	assert_ok(Kit.run(s, FireModule.IGNITE, {"map": "m", "prop": "far_table"}))
	for i in int(FireModule.rules().get("burn_rounds", 4)):
		assert_ok(Kit.run(s, FireModule.SPREAD, {"map": "m"}))
	assert_true(_fire_on("far_table").is_empty(), "it burned out")
	assert_true(bool(TableData.item(Kit.map(s), "props", "far_table").get("charred", false)), "and is charred")
	assert_false(FireModule.flammable(TableData.item(Kit.map(s), "props", "far_table")), "a charred prop doesn't catch again")
	assert_ok(Kit.run(s, FireModule.IGNITE, {"map": "m", "prop": "crate"}))
	assert_ok(Kit.run(s, FireModule.SPREAD, {"map": "m"}))
	var fid := _fire_on("crate")
	assert_ok(Kit.run(s, FireModule.EXTINGUISH, {"map": "m", "id": fid}, "p1", Kit.PLAYER), "a player can beat out a fire")
	assert_true(_fire_on("crate").is_empty())
	assert_true(bool(TableData.item(Kit.map(s), "props", "crate").get("charred", false)), "after a round of burning it's charred")
	assert_err(Kit.run(s, FireModule.EXTINGUISH, {"map": "m", "all": true}, "p1", Kit.PLAYER), &"dm_only")
	assert_ok(Kit.run(s, FireModule.EXTINGUISH, {"map": "m", "all": true}))
	assert_true(_fires().is_empty())


func test_creatures_in_the_flames_are_found_for_the_dms_fire_damage() -> void:
	assert_ok(Kit.token(s, "brisky", [2.5, 1.5], {"size": "small"}))
	assert_ok(Kit.token(s, "vax", [7.5, 2.5]))
	assert_ok(Kit.run(s, FireModule.IGNITE, {"map": "m", "prop": "crate"}))
	var hurt := FireModule.in_fire(s.state, "m")
	assert_has(hurt, "brisky", "right next to the burning crate")
	assert_false(hurt.has("vax"), "well away from it")
	assert_eq(FireModule.fire_at(s.state, "m", Vector2(2.6, 2.4)), _fire_on("crate"), "clicking the flames finds the fire")


func test_flammability_comes_from_the_kind_and_kegs_of_powder_go_up() -> void:
	assert_true(FireModule.flammable({"def": "wooden_crate"}))
	assert_true(FireModule.flammable({"def": "keg"}))
	assert_false(FireModule.flammable({"def": "stone_pillar"}))
	assert_false(FireModule.flammable({"def": "anvil"}))
	assert_true(FireModule.flammable({"def": "anvil", "flammable": true}), "the prop's own setting wins")
	assert_true(FireModule.explosive({"def": "powder_keg"}))
	_prop("powder", "powder_keg", [5.5, 5.5])
	assert_ok(Kit.run(s, FireModule.IGNITE, {"map": "m", "prop": "powder"}))
	assert_true(bool((_fires()[_fire_on("powder")] as Dictionary)["burst"]), "the board plays the burst")


func test_the_board_draws_each_fire_and_puts_it_out() -> void:
	var fv := FiresView.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(fv)
	assert_ok(Kit.run(s, FireModule.IGNITE, {"map": "m", "prop": "crate"}))
	fv.sync(Kit.map(s), "m", 1.524, true)
	assert_eq(fv.handles.size(), 1, "one fire drawn")
	assert_true(fv.get_child_count() >= 1, "with no effects player, a warm light stands in")
	assert_ok(Kit.run(s, FireModule.EXTINGUISH, {"map": "m", "all": true}))
	fv.sync(Kit.map(s), "m", 1.524, true)
	assert_true(fv.handles.is_empty(), "and it goes out")
	fv.queue_free()
