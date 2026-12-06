extends TestCase
## Movement in a fight (ui_table #19): what a creature has left this turn is its budget (speed, plus Dash) less
## what its token walked since the turn began, so the HUD and the panel count down as it moves; a new turn
## gives it all back. The table's move check can ask for the same number (token_movement_left).
## Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	Kit.map(s)
	Kit.token(s, "fig", [2.5, 2.5], {"name": "Test Fighter", "owner": "p1"})
	Kit.token(s, "g1", [9.5, 9.5], {"name": "Goblin"})
	var specs: Array = []
	var n := 20
	for t: String in ["fig", "g1"]:
		specs.append(CombatRunner.token_spec(s.state, "m", t).merged({"init": n}))
		n -= 1
	assert_ok(Kit.start(s, specs))


func _left() -> int:
	return CombatState.movement_left(s.state, Kit.named(s, "Test Fighter"))


func test_walking_spends_movement_and_a_new_turn_gives_it_back() -> void:
	assert_eq(Kit.current_name(s), "Test Fighter")
	assert_eq(_left(), 30)
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "fig", "path": [[5.5, 2.5]]}))
	assert_eq(_left(), 15, "three squares: 15 feet")
	assert_eq(CombatState.token_movement_left(s.state, "m", "fig"), 15.0, "what the table's move check reads")
	assert_eq(CombatState.token_movement_left(s.state, "m", "g1"), -1.0, "not the goblin's turn: the table's own rule")
	var r := Kit.runner(s)
	assert_ok(r.next_turn())
	assert_ok(r.next_turn())
	assert_eq(Kit.current_name(s), "Test Fighter")
	assert_eq(_left(), 30, "a new turn, the full speed again")


func test_dash_adds_to_what_is_left() -> void:
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "fig", "path": [[8.5, 2.5]]}))
	assert_eq(_left(), 0, "30 feet walked")
	assert_ok(Kit.run(s, CombatModule.STANDARD, {"id": Kit.id_of(s, "Test Fighter"), "action": "dash"}))
	assert_eq(_left(), 30, "Dash: 30 more")


func test_a_players_view_counts_down_too() -> void:
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "fig", "path": [[4.5, 2.5]]}))
	var view := s.state.duplicate()
	view["combat"] = CombatView.project(s.state, {"id": "p1", "role": "player"})
	var mine := CombatState.by_character(view, pc)
	assert_eq(CombatState.movement_left(view, mine), 20, "the player's projected economy and the token they see")
