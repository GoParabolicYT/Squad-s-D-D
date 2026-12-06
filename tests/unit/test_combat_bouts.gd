extends TestCase
## D4-SYS-17, bouts (a non-lethal fight): a fighter who yields or is rung out leaves the bout and the turn order
## passes it by; "back" brings it in again; "restore" puts everyone back as the bout found them (hit points,
## no knock-outs, nobody out), ready for the next bout. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func _start(nonlethal: bool = true) -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	var p := {"combatants": [{"character": pc, "init": 20}, {"monster": "thug", "name": "Thug", "init": 10},
		{"monster": "goblin", "name": "Goblin", "init": 5}]}
	if nonlethal:
		p["settings"] = {"nonlethal": true}
	assert_ok(Kit.run(s, CombatModule.START, p))


func after_each() -> void:
	CharacterModule.reset_control()


func _me() -> Dictionary:
	return CombatState.by_character(s.state, pc)


func _bout(op: String, who: String = "", actor: String = "dm", role: StringName = CommandContext.DM) -> Result:
	var p := {"op": op}
	if not who.is_empty():
		p["id"] = Kit.id_of(s, who)
	return Kit.run(s, CombatModule.BOUT, p, actor, role)


func _hit(who: String, amount: int) -> void:
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [Kit.id_of(s, who)], "amount": amount, "type": "bludgeoning"}))


func test_a_yield_takes_it_out_and_its_turns_pass_it_by() -> void:
	_start()
	assert_ok(_bout("yield", "Thug"))
	assert_has(String(Kit.last_log(s)["text"]), "Thug yields.")
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(Kit.current_name(s), "Goblin", "the thug's turn is passed by")
	assert_ok(_bout("back", "Thug"))
	assert_has(String(Kit.last_log(s)["text"]), "Thug is back in the bout.")
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(Kit.current_name(s), "Thug")


func test_a_ring_out_is_the_dms_call() -> void:
	_start()
	assert_ok(_bout("ring_out", "Goblin"))
	assert_has(String(Kit.last_log(s)["text"]), "Goblin is out of the ring.")
	assert_err(_bout("ring_out", "Goblin"), &"already_out")
	assert_err(_bout("ring_out", "Test Fighter", "p1", Kit.PLAYER), &"dm_only")


func test_a_player_can_yield_their_own_hero_only() -> void:
	_start()
	assert_err(_bout("yield", "Thug", "p1", Kit.PLAYER), &"not_yours")
	assert_ok(_bout("yield", "Test Fighter", "p1", Kit.PLAYER))
	assert_true(_me().has("out"))


func test_bouts_need_a_nonlethal_fight() -> void:
	_start(false)
	assert_err(_bout("yield", "Thug"), &"not_a_bout")


func test_restore_puts_everyone_back_as_the_bout_found_them() -> void:
	_start()
	var mx := int(CombatState.hp(s.state, _me())["max"])
	_hit("Test Fighter", mx)
	assert_eq(int(CombatState.hp(s.state, _me())["cur"]), 0)
	_hit("Thug", 100)
	assert_true(CombatState.has_condition(s.state, Kit.named(s, "Thug"), "unconscious"))
	assert_ok(_bout("yield", "Goblin"))
	assert_ok(_bout("restore"))
	assert_eq(int(CombatState.hp(s.state, _me())["cur"]), mx)
	assert_false(CombatState.has_condition(s.state, _me(), "unconscious"), "the hero is up again")
	var thug := Kit.named(s, "Thug")
	assert_eq(int(Kit.hp(s, "Thug")["cur"]), int(Kit.hp(s, "Thug")["max"]))
	assert_false(CombatState.has_condition(s.state, thug, "unconscious"))
	assert_false(Kit.named(s, "Goblin").has("out"))
	assert_has(String(Kit.last_log(s)["text"]), "Next bout:")
	assert_err(_bout("restore"), &"no_change")


func test_turning_it_on_mid_fight_notes_hit_points_then() -> void:
	_start(false)
	var mx := int(CombatState.hp(s.state, _me())["max"])
	_hit("Test Fighter", 5)
	assert_ok(Kit.run(s, CombatModule.SETTINGS, {"key": "nonlethal", "value": true}))
	_hit("Test Fighter", 10)
	assert_ok(_bout("restore"))
	assert_eq(int(CombatState.hp(s.state, _me())["cur"]), mx - 5, "back to what it had when the bout began")


func test_the_dms_panel_offers_yield_and_ring_out() -> void:
	_start()
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var panel := CombatantPanel.new(link)
	tree.root.add_child(panel)
	panel.show_combatant(Kit.id_of(s, "Thug"))
	assert_not_null(panel.find_child("BoutRingOut", true, false))
	(panel.find_child("BoutYield", true, false) as Button).pressed.emit()
	assert_true(Kit.named(s, "Thug").has("out"))
	panel.refresh()
	assert_not_null(panel.find_child("BoutBack", true, false))
	panel.queue_free()
