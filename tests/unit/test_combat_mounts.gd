extends TestCase
## D7-SYS-09 mounted combat (part): a rider mounts a creature from the DM's panel (combat.combatant.update patch
## rides / controlled). A controlled mount moves on its rider's turn, so its own turn passes; an independent one
## keeps its turn. Moving the mount's token with its rider is the table's. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "riding_horse", "name": "Horse", "init": 15, "ally": true},
		{"monster": "goblin", "name": "Goblin", "init": 10}]))


func _me() -> String:
	return String(CombatState.by_character(s.state, pc)["id"])


func _ride(patch: Dictionary) -> Result:
	return Kit.run(s, CombatModule.UPDATE, {"id": _me(), "patch": patch})


func test_a_controlled_mount_moves_on_its_riders_turn() -> void:
	assert_ok(_ride({"rides": Kit.id_of(s, "Horse")}))
	assert_eq(String(Kit.last_log(s)["text"]), "Test Fighter mounts Horse: it moves on Test Fighter's turn and can only Dash, Disengage or Dodge.")
	assert_eq(String(Kit.named(s, "Horse")["ridden_by"]), _me())
	assert_true(bool(Kit.named(s, "Horse")["controlled"]))
	assert_eq(Kit.current_name(s), "Test Fighter")
	assert_eq(CombatState.movement_left(s.state, Kit.named(s, "Test Fighter")), 15, "mounting costs half its speed")
	assert_ok(Kit.run(s, CombatModule.NEXT, {}))
	assert_eq(Kit.current_name(s), "Goblin", "the horse's turn passes")


func test_an_independent_mount_keeps_its_turn() -> void:
	assert_ok(_ride({"rides": Kit.id_of(s, "Horse"), "controlled": false}))
	assert_has(String(Kit.last_log(s)["text"]), "(it acts on its own turn)")
	assert_ok(Kit.run(s, CombatModule.NEXT, {}))
	assert_eq(Kit.current_name(s), "Horse")
	assert_ok(_ride({"controlled": true}))
	assert_true(bool(Kit.named(s, "Horse")["controlled"]))


func test_getting_down_and_refusals() -> void:
	assert_err(_ride({"rides": _me()}), &"bad_mount")
	assert_ok(_ride({"rides": Kit.id_of(s, "Horse")}))
	assert_err(Kit.run(s, CombatModule.UPDATE, {"id": Kit.id_of(s, "Goblin"), "patch": {"rides": Kit.id_of(s, "Horse")}}), &"mount_taken")
	assert_err(Kit.run(s, CombatModule.UPDATE, {"id": Kit.id_of(s, "Goblin"), "patch": {"rides": _me()}}), &"bad_mount")
	assert_ok(_ride({"rides": ""}))
	assert_eq(String(Kit.last_log(s)["text"]), "Test Fighter gets down from Horse.")
	assert_false(Kit.named(s, "Horse").has("ridden_by"))
	assert_false(Kit.named(s, "Test Fighter").has("rides"))
	assert_ok(Kit.undo(s))
	assert_eq(String(Kit.named(s, "Horse")["ridden_by"]), _me())


func test_players_see_it_and_the_panel_sets_it() -> void:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var panel := CombatantPanel.new(link)
	tree.root.add_child(panel)
	panel.show_combatant(_me())
	var pick := panel.find_child("Rides", true, false) as OptionButton
	assert_not_null(pick)
	var at := -1
	for i in pick.item_count:
		if String(pick.get_item_metadata(i)) == Kit.id_of(s, "Horse"):
			at = i
	assert_true(at > 0)
	pick.item_selected.emit(at)
	assert_eq(String(Kit.named(s, "Test Fighter").get("rides", "")), Kit.id_of(s, "Horse"))
	panel.show_combatant(_me())
	assert_not_null(panel.find_child("ControlledMount", true, false))
	panel.queue_free()
	var seen: Dictionary = CombatView.project(s.state, {"id": "p1", "role": "player"})["combatants"]
	assert_eq(String((seen[Kit.id_of(s, "Horse")] as Dictionary).get("ridden_by", "")), _me())
	var tracker := InitiativeTracker.new(link)
	tree.root.add_child(tracker)
	tracker.refresh()
	var chip := false
	for l: Node in tracker.list.find_child("Row_" + Kit.id_of(s, "Horse"), true, false).find_children("*", "Label", true, false):
		chip = chip or (l as Label).text == "carries Test Fighter"
	assert_true(chip)
	tracker.queue_free()


func test_a_mount_that_leaves_drops_the_pairing() -> void:
	assert_ok(_ride({"rides": Kit.id_of(s, "Horse")}))
	assert_ok(Kit.run(s, CombatModule.REMOVE, {"id": Kit.id_of(s, "Horse")}))
	assert_false(Kit.named(s, "Test Fighter").has("rides"))
