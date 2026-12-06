extends TestCase
## D2-SYS-85 / D3-SYS-02, sleepers and alarms: a creature can join a fight asleep (unconscious); damage wakes it,
## the DM can wake one (a noise, a shake), and raising the alarm in a group wakes its sleepers and brings its
## hidden members in openly. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	assert_ok(Kit.start(s, [{"character": pc, "init": 20},
		{"monster": "goblin", "name": "Goblin", "init": 10, "group": "camp", "asleep": true},
		{"monster": "goblin", "name": "Goblin 2", "init": 8, "group": "camp", "hidden": true},
		{"monster": "goblin", "name": "Goblin 3", "init": 6, "group": "camp", "asleep": true},
		{"monster": "wolf", "name": "Wolf", "init": 5, "asleep": true}]))


func _asleep(who: String) -> bool:
	return CombatState.has_condition(s.state, Kit.named(s, who), "unconscious")


func _woke_lines() -> Array[String]:
	var out: Array[String] = []
	for e: Dictionary in Kit.log_of(s, "condition"):
		if String(e.get("text", "")).contains("wakes up"):
			out.append(String(e["text"]))
	return out


func test_sleepers_join_unconscious() -> void:
	assert_true(_asleep("Goblin"))
	assert_true(bool(Kit.named(s, "Goblin")["asleep"]))
	assert_false(_asleep("Goblin 2"), "hidden, not asleep")
	assert_eq(CombatState.alarm_targets(s.state, "camp").size(), 3, "two sleepers and a hidden one")


func test_damage_wakes_a_sleeper_and_only_that_one() -> void:
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [Kit.id_of(s, "Goblin")], "amount": 2, "type": "slashing"}))
	assert_false(_asleep("Goblin"))
	assert_false(Kit.named(s, "Goblin").has("asleep"))
	assert_eq(_woke_lines().size(), 1)
	assert_has(_woke_lines()[0], "Goblin wakes up (taking damage).")
	assert_true(_asleep("Goblin 3"), "the others sleep on")


func test_a_blow_that_drops_it_leaves_it_down() -> void:
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [Kit.id_of(s, "Goblin")], "amount": 20, "type": "slashing"}))
	assert_true(CombatState.is_defeated(s.state, Kit.named(s, "Goblin")))
	assert_true(_woke_lines().is_empty())


func test_the_alarm_wakes_and_reveals_its_group_only() -> void:
	assert_ok(Kit.run(s, CombatModule.WAKE, {"group": "camp", "reveal": true, "why": "the alarm"}))
	assert_false(_asleep("Goblin"))
	assert_false(_asleep("Goblin 3"))
	assert_false(bool(Kit.named(s, "Goblin 2")["hidden"]), "joins openly")
	assert_true(_asleep("Wolf"), "not in the camp")
	assert_has(JSON.stringify(Kit.log_of(s, "reveal")), "Goblin 2 joins the fight (the alarm)!")
	assert_true(CombatState.alarm_targets(s.state, "camp").is_empty())
	assert_err(Kit.run(s, CombatModule.WAKE, {"group": "camp", "reveal": true}), &"no_change")
	assert_ok(Kit.undo(s))
	assert_true(_asleep("Goblin"), "Undo puts them back to sleep")
	assert_true(bool(Kit.named(s, "Goblin 2")["hidden"]))


func test_the_dm_wakes_one_and_players_cant() -> void:
	var wolf := Kit.id_of(s, "Wolf")
	assert_err(Kit.run(s, CombatModule.WAKE, {"ids": [wolf]}, "p1", Kit.PLAYER), &"dm_only")
	assert_ok(Kit.run(s, CombatModule.WAKE, {"ids": [wolf], "why": "woken"}))
	assert_false(_asleep("Wolf"))
	assert_has(_woke_lines()[0], "Wolf wakes up (woken)")


func test_the_setup_can_add_monsters_asleep() -> void:
	var s2 := Kit.store()
	Kit.pc(s2, "A")
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s2, type, payload)
	var link := CombatLink.new(s2, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var setup := CombatSetupView.new(link)
	tree.root.add_child(setup)
	setup.pending.append({"monster": "goblin", "count": 2, "grouped": true, "hidden": false, "asleep": true})
	var specs := setup.specs()
	var sleepers := 0
	for sp: Variant in specs:
		if bool((sp as Dictionary).get("asleep", false)):
			sleepers += 1
	assert_eq(sleepers, 2, "both goblins start asleep")
	setup.queue_free()
