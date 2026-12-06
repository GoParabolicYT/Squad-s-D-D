extends TestCase
## D3-SYS-05, objects in a fight: a door, a crate or a wall joins the order with an AC and hit points but never
## takes a turn; poison and psychic damage do nothing to it, nor does a blow under its damage threshold; at 0 HP
## it breaks, and the door or prop it stands for leaves the map (the way is open). Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	Kit.map(s)
	assert_ok(Kit.run(s, WallModule.CREATE, {"map": "m", "walls": [{"id": "dw", "a": [5, 5], "b": [5, 6], "kind": "door"},
		{"id": "ww", "a": [6, 0], "b": [6, 4], "kind": "wall"}]}))
	assert_ok(Kit.run(s, PropModule.CREATE, {"map": "m", "prop": {"id": "crate", "def": "crate", "label": "Crate", "at": [8.5, 2.5],
		"size": [1, 1], "blocks_move": true}}))


func _start(objects: Array) -> void:
	var specs: Array = [{"character": pc, "init": 20}, {"monster": "goblin", "name": "Goblin", "init": 10}]
	specs.append_array(objects)
	assert_ok(Kit.start(s, specs))


func _door() -> Dictionary:
	return CombatObjects.spec(CombatObjects.preset("door_wood"), {"map": "m", "coll": "walls", "id": "dw"})


func _hit(who: String, amount: int, type: String = "bludgeoning") -> void:
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [Kit.id_of(s, who)], "amount": amount, "type": type}))


func _map_has(coll: String, id: String) -> bool:
	return not TableData.item(TableData.map_of(s.state, "m"), coll, id).is_empty()


func test_an_object_joins_the_order_but_never_takes_a_turn() -> void:
	_start([_door()])
	var door := Kit.named(s, "Wooden door")
	assert_true(bool(door.get("object", false)))
	assert_eq([int(door["ac"]), int(Kit.hp(s, "Wooden door")["max"])], [15, 18])
	assert_eq(Kit.current_name(s), "Test Fighter")
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(Kit.current_name(s), "Goblin")
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(Kit.current_name(s), "Test Fighter", "the door's row is passed over")
	assert_eq(CombatState.round_number(s.state), 2)


func test_poison_and_psychic_damage_do_nothing_to_it() -> void:
	_start([_door()])
	_hit("Wooden door", 10, "poison")
	_hit("Wooden door", 10, "psychic")
	assert_eq(int(Kit.hp(s, "Wooden door")["cur"]), 18)
	_hit("Wooden door", 5)
	assert_eq(int(Kit.hp(s, "Wooden door")["cur"]), 13)


func test_a_blow_under_the_damage_threshold_does_nothing() -> void:
	_start([CombatObjects.spec(CombatObjects.preset("wall_stone"))])
	_hit("Stone wall (a 10-foot section)", 9)
	assert_eq(int(Kit.hp(s, "Stone wall (a 10-foot section)")["cur"]), 27)
	assert_has(JSON.stringify(CombatState.log_entries(s.state)), "under its damage threshold of 10")
	_hit("Stone wall (a 10-foot section)", 12)
	assert_eq(int(Kit.hp(s, "Stone wall (a 10-foot section)")["cur"]), 15)


func test_breaking_a_door_opens_the_way_and_undo_puts_it_back() -> void:
	_start([_door()])
	_hit("Wooden door", 20)
	assert_true(bool(Kit.named(s, "Wooden door").get("dead", false)))
	assert_has(JSON.stringify(CombatState.log_entries(s.state)), "Wooden door breaks: the way is open.")
	assert_false(_map_has("walls", "dw"), "the door is gone from the map")
	assert_true(_map_has("walls", "ww"), "the other walls stay")
	assert_ok(Kit.undo(s))
	assert_true(_map_has("walls", "dw"))


func test_breaking_a_crate_takes_the_prop_off_the_map() -> void:
	_start([CombatObjects.spec(CombatObjects.preset("crate"), {"map": "m", "coll": "props", "id": "crate"}, "The crate")])
	_hit("The crate", 9)
	assert_false(_map_has("props", "crate"))


func test_an_unlinked_object_just_breaks() -> void:
	_start([CombatObjects.spec(CombatObjects.preset("statue"))])
	_hit("Statue", 30)
	assert_has(JSON.stringify(CombatState.log_entries(s.state)), "Statue breaks.")


func test_a_link_must_be_a_door_or_a_prop_on_the_map() -> void:
	assert_err(Kit.start(s, [{"character": pc, "init": 20}, CombatObjects.spec(CombatObjects.preset("door_wood"), {"map": "m", "coll": "walls", "id": "ww"})]), &"no_link")
	assert_err(Kit.start(s, [{"character": pc, "init": 20}, CombatObjects.spec(CombatObjects.preset("crate"), {"map": "m", "coll": "props", "id": "gone"})]), &"no_link")


func test_the_map_lists_its_doors_then_its_props() -> void:
	var labels: Array = CombatObjects.breakables(s.state, "m").map(func(b: Dictionary) -> String: return String(b["label"]))
	assert_eq(labels, ["Door at 5, 6", "Crate at 8, 2"])


func test_the_setup_adds_an_object_on_the_map() -> void:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	link.map_id = "m"
	var setup := CombatSetupView.new(link)
	tree.root.add_child(setup)
	var where := setup.find_child("ObjectLink", true, false) as OptionButton
	assert_not_null(where)
	assert_true(where.visible)
	assert_true((where.get_parent() as Control).get_combined_minimum_size().x <= 360.0, "the row wraps on a narrow window")
	where.select(1)  # the door
	(setup.find_child("AddObject", true, false) as Button).pressed.emit()
	var objs := setup.specs().filter(func(sp: Dictionary) -> bool: return bool(sp.get("object", false)))
	assert_eq(objs.size(), 1)
	assert_eq(String(((objs[0] as Dictionary)["link"] as Dictionary)["id"]), "dw")
	assert_false((objs[0] as Dictionary).has("where"))
	setup.queue_free()
