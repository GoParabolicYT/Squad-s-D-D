extends TestCase
## D7-SYS-23 shapechanging: the DM gives a monster or NPC another stat block at that form's full HP (combat.shape
## swap) and puts its own back (revert, at the HP it had). At 0 HP in another form it drops back into its own and
## the rest of the blow carries over. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "goblin", "name": "Goblin", "init": 10}]))


func _gob() -> String:
	return Kit.id_of(s, "Goblin")


func _swap(into: String) -> Result:
	return Kit.run(s, CombatModule.SHAPE, {"op": "swap", "id": _gob(), "monster": into})


func _hit(amount: int) -> void:
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [_gob()], "amount": amount, "type": "slashing"}))


func test_swap_and_revert() -> void:
	var own_hp := Kit.hp(s, "Goblin")
	assert_ok(_swap("wolf"))
	var g := Kit.named(s, "Goblin")
	assert_eq(String(g["monster"]), "wolf")
	assert_eq(String(g["form"]), "Wolf")
	assert_eq(int(g["ac"]), 13)
	assert_eq(int(Kit.hp(s, "Goblin")["cur"]), 11, "the wolf's full HP")
	assert_eq(String(Kit.last_log(s)["text"]), "Goblin turns into a wolf!")
	_hit(5)
	assert_ok(Kit.run(s, CombatModule.SHAPE, {"op": "revert", "id": _gob()}))
	g = Kit.named(s, "Goblin")
	assert_eq(String(g["monster"]), "goblin")
	assert_eq(int(g["ac"]), 15)
	assert_false(g.has("form"))
	assert_false(g.has("shape_from"))
	assert_eq(int(Kit.hp(s, "Goblin")["cur"]), int(own_hp["cur"]), "back at the HP it had")


func test_at_zero_it_drops_back_and_the_rest_carries_over() -> void:
	var own := int(Kit.hp(s, "Goblin")["cur"])
	assert_ok(_swap("wolf"))
	_hit(14)  # the wolf's 11, and 3 more
	var g := Kit.named(s, "Goblin")
	assert_eq(String(g["monster"]), "goblin")
	assert_false(CombatState.is_defeated(s.state, g))
	assert_eq(int(Kit.hp(s, "Goblin")["cur"]), own - 3)
	assert_eq(Kit.log_of(s, "shape").size(), 2)
	assert_has(String(Kit.log_of(s, "shape")[0]["text"]) + String(Kit.log_of(s, "shape")[1]["text"]), "drops back into its own form (3 damage carries over)")


func test_a_big_enough_blow_drops_it_in_its_own_form() -> void:
	assert_ok(_swap("wolf"))
	_hit(40)
	var g := Kit.named(s, "Goblin")
	assert_eq(String(g["monster"]), "goblin")
	assert_true(CombatState.is_defeated(s.state, g))


func test_refusals() -> void:
	var me := String(CombatState.by_character(s.state, pc)["id"])
	assert_err(Kit.run(s, CombatModule.SHAPE, {"op": "swap", "id": me, "monster": "wolf"}), &"pc_shape")
	assert_err(Kit.run(s, CombatModule.SHAPE, {"op": "revert", "id": _gob()}), &"not_shaped")
	assert_err(_swap("no_such_beast"), &"no_monster")
	assert_err(Kit.run(s, CombatModule.SHAPE, {"op": "swap", "id": _gob(), "monster": "wolf"}, "p1", Kit.PLAYER), &"dm_only")


func test_players_see_the_form_and_undo_puts_it_back() -> void:
	assert_ok(_swap("wolf"))
	var seen: Dictionary = CombatView.project(s.state, {"id": "p1", "role": "player"})["combatants"]
	var row: Dictionary = seen[_gob()]
	assert_eq(String(row.get("form", "")), "Wolf")
	assert_false(row.has("shape_from"))
	assert_false(row.has("stat"), "the stat block stays the DM's")
	assert_ok(Kit.undo(s))
	assert_eq(String(Kit.named(s, "Goblin")["monster"]), "goblin")
	assert_false(Kit.named(s, "Goblin").has("form"))


func test_the_panel_and_the_tracker() -> void:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var panel := CombatantPanel.new(link)
	tree.root.add_child(panel)
	panel.show_combatant(_gob())
	assert_null(panel.find_child("ShapeRevert", true, false), "in its own form")
	(panel.find_child("ShapeInto", true, false) as LineEdit).text = "Brown Bear"
	(panel.find_child("ShapeSwap", true, false) as Button).pressed.emit()
	assert_eq(String(Kit.named(s, "Goblin")["monster"]), "brown_bear", "found by its name")
	panel.show_combatant(_gob())
	var back := panel.find_child("ShapeRevert", true, false) as Button
	assert_not_null(back)
	var tracker := InitiativeTracker.new(link)
	tree.root.add_child(tracker)
	tracker.refresh()
	var chip := false
	for l: Node in tracker.list.find_child("Row_" + _gob(), true, false).find_children("*", "Label", true, false):
		chip = chip or (l as Label).text == "as brown bear"
	assert_true(chip)
	back.pressed.emit()
	assert_eq(String(Kit.named(s, "Goblin")["monster"]), "goblin")
	tracker.queue_free()
	panel.queue_free()
