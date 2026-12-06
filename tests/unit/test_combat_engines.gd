extends TestCase
## D6-SYS-08 siege engines (part): a ballista or catapult joins as an object (it never takes a turn, it can be
## broken) with a shot the DM fires for its crew: "Fire" on its panel sends an ordinary attack at the ticked
## target. A wooden gate has a damage threshold. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "goblin", "name": "Goblin", "init": 10},
		CombatObjects.spec(CombatObjects.preset("ballista"), {}, "Ballista")]))


func test_an_engine_is_an_object_with_a_shot() -> void:
	var b := Kit.named(s, "Ballista")
	assert_true(bool(b["object"]))
	assert_eq(int((b["engine"] as Dictionary)["bonus"]), 6)
	var shot := CombatObjects.engine_action(b)
	assert_eq(String(shot["name"]), "Ballista bolt")
	assert_eq(String(((shot["damage"] as Array)[0] as Dictionary)["formula"]), "3d10")
	assert_true(CombatObjects.engine_action(Kit.named(s, "Goblin")).is_empty())
	assert_eq(int(CombatObjects.preset("gate_wood")["threshold"]), 5)


func test_firing_it_is_an_attack() -> void:
	var b := Kit.named(s, "Ballista")
	var run := Kit.runner(s, [15, 5, 5, 5])
	var planned := run.plan_attack(String(b["id"]), Kit.id_of(s, "Goblin"), CombatObjects.engine_action(b), {})
	assert_ok(planned)
	assert_true(bool((planned.value as Dictionary).get("hit", false)), "15 + 6 against the goblin's AC 15")
	assert_ok(run.send_plan(planned.value))
	assert_true(CombatState.is_defeated(s.state, Kit.named(s, "Goblin")), "15 piercing")


func test_a_bad_engine_is_dropped() -> void:
	assert_true(CombatObjects.clean_engine({"name": "Odd", "damage": "1d6", "type": "psychic"}).is_empty())
	assert_true(CombatObjects.clean_engine("nope").is_empty())


func test_the_dm_fires_it_from_its_panel() -> void:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var panel := CombatantPanel.new(link)
	tree.root.add_child(panel)
	var chosen: Array = []
	panel.action_chosen.connect(func(actor: String, action: Dictionary) -> void: chosen.append([actor, action]))
	panel.show_combatant(Kit.id_of(s, "Ballista"))
	var fire := panel.find_child("EngineFire", true, false) as Button
	assert_not_null(fire)
	fire.pressed.emit()
	assert_eq(chosen.size(), 1)
	assert_eq(String(chosen[0][0]), Kit.id_of(s, "Ballista"))
	assert_true((chosen[0][1] as Dictionary).has("attack"))
	panel.queue_free()
