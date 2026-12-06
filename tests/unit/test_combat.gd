extends TestCase
## The battle module (Phase 8): starting a fight, the initiative order, the turn engine (rounds, start and
## end of turn, skipping the defeated, delay and ready), the roster mid-fight, permissions, undo and rewind.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()


func _goblins() -> void:
	var pc := Kit.pc(s)
	assert_ok(Kit.start(s, [
		{"character": pc, "init": 12, "tiebreak": 3},
		{"monster": "goblin", "name": "Goblin 1", "init": 15, "tiebreak": 5},
		{"monster": "goblin", "name": "Goblin 2", "init": 9, "tiebreak": 1},
	]))


func test_start_orders_by_initiative_and_starts_the_first_turn() -> void:
	_goblins()
	var names: Array = []
	for c: Dictionary in CombatState.in_order(s.state):
		names.append(c["name"])
	assert_eq(names, ["Goblin 1", "Test Fighter", "Goblin 2"])
	assert_true(CombatState.is_active(s.state))
	assert_eq(CombatState.round_number(s.state), 1)
	assert_eq(Kit.current_name(s), "Goblin 1")
	var g := Kit.named(s, "Goblin 1")
	assert_eq(int(g["ac"]), 15, "AC from the SRD stat block")
	assert_eq(int(g["hp"]["max"]), 7, "average HP")
	assert_eq(String(g["stat"]["id"]), "goblin", "the stat block is kept with the combatant")
	assert_eq(int((g["economy"] as Dictionary)["action"]), 1)
	var first: Dictionary = CombatState.log_entries(s.state)[0]
	assert_has(String(first["text"]), "Roll for initiative! Goblin 1, Test Fighter 12, Goblin 2.", "monsters' numbers stay hidden while their rolls are")
	assert_has(String(first["dm"]), "Goblin 1 15")


func test_ties_go_to_higher_dex_then_the_roll_off() -> void:
	assert_ok(Kit.start(s, [
		{"name": "Slow", "dex": 8, "init": 14, "tiebreak": 20},
		{"name": "Quick", "dex": 16, "init": 14, "tiebreak": 1},
		{"name": "Lucky", "dex": 8, "init": 14, "tiebreak": 19},
		{"name": "Lucky Too", "dex": 8, "init": 14, "tiebreak": 2},
	]))
	var names: Array = []
	for c: Dictionary in CombatState.in_order(s.state):
		names.append(c["name"])
	assert_eq(names, ["Quick", "Slow", "Lucky", "Lucky Too"])
	assert_has(CombatRules.tie_reason(Kit.named(s, "Quick"), Kit.named(s, "Slow")), "Dexterity")
	assert_has(CombatRules.tie_reason(Kit.named(s, "Slow"), Kit.named(s, "Lucky")), "roll-off")


func test_next_turn_wraps_into_a_new_round_and_resets_the_turn() -> void:
	_goblins()
	var g1 := Kit.id_of(s, "Goblin 1")
	assert_ok(Kit.run(s, CombatModule.ECONOMY, {"id": g1, "what": "action", "value": 0}))
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(Kit.current_name(s), "Test Fighter")
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(Kit.current_name(s), "Goblin 2")
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(Kit.current_name(s), "Goblin 1")
	assert_eq(CombatState.round_number(s.state), 2)
	assert_eq(int((Kit.named(s, "Goblin 1")["economy"] as Dictionary)["action"]), 1, "a fresh action on its new turn")
	assert_has(String(Kit.last_log(s)["text"]), "Round 2. It's Goblin 1's turn.")


func test_the_defeated_are_skipped_and_the_dying_are_not() -> void:
	_goblins()
	var g2 := Kit.id_of(s, "Goblin 2")
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [g2], "amount": 20, "type": "slashing"}))
	assert_true(bool(Kit.named(s, "Goblin 2")["dead"]))
	assert_ok(Kit.run(s, CombatModule.NEXT))  # fighter
	assert_ok(Kit.run(s, CombatModule.NEXT))  # goblin 2 is skipped
	assert_eq(Kit.current_name(s), "Goblin 1")
	assert_eq(CombatState.round_number(s.state), 2)


func test_undo_takes_a_whole_turn_back_and_undoing_the_start_clears_the_fight() -> void:
	_goblins()
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(Kit.current_name(s), "Test Fighter")
	assert_ok(Kit.undo(s))
	assert_eq(Kit.current_name(s), "Goblin 1")
	assert_ok(Kit.undo(s))
	assert_false(CombatState.is_active(s.state))
	assert_true(CombatState.combatants(s.state).is_empty())
	assert_ok(Kit.run(s, StateStore.REDO))
	assert_eq(Kit.current_name(s), "Goblin 1", "redo brings the fight back")


func test_rewind_plans_every_step_since_a_log_line() -> void:
	_goblins()
	assert_ok(Kit.run(s, CombatModule.NEXT))
	var line: Dictionary = Kit.last_log(s)
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [Kit.id_of(s, "Goblin 1")], "amount": 2}))
	var p := CombatRewind.plan(s, String(line["tx"]))
	assert_ok(p)
	assert_eq(int(p.value["count"]), 3)
	assert_has(String(p.value["labels"][0]), "Goblin 1 takes 2 damage")
	assert_has(CombatRewind.message(p.value), "This undoes 3 steps")
	assert_ok(CombatRewind.run(p.value, func() -> Result: return Kit.undo(s)))
	assert_eq(Kit.current_name(s), "Goblin 1")
	assert_eq(int(Kit.hp(s, "Goblin 1")["cur"]), 7)
	assert_err(CombatRewind.plan(s, String(line["tx"])), &"undone")


func test_adding_and_removing_mid_fight_keeps_the_turn() -> void:
	_goblins()
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_ok(Kit.run(s, CombatModule.ADD, {"combatants": [{"monster": "wolf", "name": "Wolf", "init": 20}]}))
	assert_eq(Kit.current_name(s), "Test Fighter", "still the fighter's turn")
	assert_eq(String(CombatState.order(s.state)[0]), Kit.id_of(s, "Wolf"))
	assert_err(Kit.run(s, CombatModule.ADD, {"combatants": [{"character": Kit.named(s, "Test Fighter")["character"], "init": 3}]}), &"twice")
	assert_ok(Kit.run(s, CombatModule.REMOVE, {"id": Kit.id_of(s, "Test Fighter")}))
	assert_eq(Kit.current_name(s), "Goblin 2", "removing whoever's turn it is passes the turn on")


func test_delay_and_step_back_in() -> void:
	_goblins()
	var g1 := Kit.id_of(s, "Goblin 1")
	assert_ok(Kit.run(s, CombatModule.DELAY))
	assert_eq(Kit.current_name(s), "Test Fighter")
	assert_true(bool(Kit.named(s, "Goblin 1")["delayed"]))
	assert_ok(Kit.run(s, CombatModule.UNDELAY, {"id": g1}))
	var order := CombatState.order(s.state)
	assert_eq(order.find(g1), order.find(Kit.id_of(s, "Test Fighter")) + 1, "acts right after the current turn")
	assert_eq(int(Kit.named(s, "Goblin 1")["init"]), 12)
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(Kit.current_name(s), "Goblin 1")


func test_ready_spends_the_action_and_clears_on_the_next_turn() -> void:
	_goblins()
	var g1 := Kit.id_of(s, "Goblin 1")
	assert_ok(Kit.run(s, CombatModule.READY, {"id": g1, "trigger": "when someone opens the door, shoot"}))
	assert_eq(int((Kit.named(s, "Goblin 1")["economy"] as Dictionary)["action"]), 0)
	assert_eq(String(Kit.named(s, "Goblin 1")["ready"]), "when someone opens the door, shoot")
	for i in 3:
		assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(String(Kit.named(s, "Goblin 1")["ready"]), "")


func test_players_end_their_own_turn_and_toggle_their_own_pips_only() -> void:
	_goblins()
	var me := Kit.id_of(s, "Test Fighter")
	assert_err(Kit.run(s, CombatModule.NEXT, {}, "p1", Kit.PLAYER), &"not_your_turn")
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_ok(Kit.run(s, CombatModule.ECONOMY, {"id": me, "what": "bonus_action", "value": 0}, "p1", Kit.PLAYER))
	assert_err(Kit.run(s, CombatModule.ECONOMY, {"id": Kit.id_of(s, "Goblin 1"), "what": "action", "value": 0}, "p1", Kit.PLAYER), &"not_yours")
	assert_ok(Kit.run(s, CombatModule.NEXT, {}, "p1", Kit.PLAYER))
	assert_eq(Kit.current_name(s), "Goblin 2")
	assert_err(Kit.run(s, CombatModule.START, {"combatants": []}, "p1", Kit.PLAYER), &"dm_only")
	assert_err(Kit.run(s, CombatModule.DAMAGE, {"targets": [me], "amount": 3}, "p1", Kit.PLAYER), &"dm_only")


func test_edit_initiative_resorts_and_move_swaps() -> void:
	_goblins()
	var g2 := Kit.id_of(s, "Goblin 2")
	assert_ok(Kit.run(s, CombatModule.UPDATE, {"id": g2, "patch": {"init": 30}}))
	assert_eq(String(CombatState.order(s.state)[0]), g2)
	assert_eq(Kit.current_name(s), "Goblin 1", "the turn stays with Goblin 1")
	assert_ok(Kit.run(s, CombatModule.MOVE, {"id": g2, "delta": 1}))
	assert_eq(String(CombatState.order(s.state)[1]), g2)
	assert_err(Kit.run(s, CombatModule.UPDATE, {"id": g2, "patch": {"wings": true}}), &"bad_field")


func test_end_keeps_a_summary() -> void:
	_goblins()
	var pc_id := Kit.id_of(s, "Test Fighter")
	var g1 := Kit.id_of(s, "Goblin 1")
	assert_ok(Kit.run(s, CombatModule.ATTACK, {"attacker": pc_id, "target": g1, "action": {"name": "Longsword"},
		"roll": Kit.d20(20, 5), "damage": [Kit.damage("1d8 + 3", [6, 5], "slashing", true)]}))
	assert_ok(Kit.run(s, CombatModule.END))
	assert_false(CombatState.is_active(s.state))
	var sum := CombatView.summary(s.state)
	assert_eq(int(sum["xp"]), 50, "one goblin beaten")
	assert_eq(int(sum["party_size"]), 1)
	var row: Dictionary = {}
	for r: Dictionary in sum["rows"]:
		if String(r["id"]) == pc_id:
			row = r
	assert_eq(int(row["crits"]), 1)
	assert_eq(int(row["dealt"]), 14)
	assert_eq(int(row["downed"]), 1)
	assert_has(String(Kit.last_log(s)["text"]), "The fight is over after 1 round.")
	assert_err(Kit.run(s, CombatModule.NEXT), &"no_combat")


func test_desk_link_moves_the_declaration_spotlight() -> void:
	var desk := TurnDesk.new()
	var link := CombatDeskLink.new(s, desk)
	_goblins()
	assert_eq(desk.spotlight, "", "a monster's turn: nobody's spotlight")
	assert_true(desk.in_combat)
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(desk.spotlight, "p1", "the fighter's player")
	assert_ok(Kit.run(s, CombatModule.END))
	assert_false(desk.in_combat)
	assert_not_null(link)
