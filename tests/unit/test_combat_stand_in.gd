extends TestCase
## D2-SYS-79: in a fight a hero is played by whoever controls it right now (the lobby's rule, through the
## host's CharacterModule.control hook): a stand-in the DM named can end its turn and act for it, while its own
## player, away from the table, can't until they're back. Without a lobby the owner plays it, as before.
## Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "goblin", "name": "Goblin", "init": 10}]))


func after_each() -> void:
	CharacterModule.reset_control()


func _me() -> String:
	return String(CombatState.by_character(s.state, pc).get("id", ""))


## The lobby says: p2 stands in for the fighter's player, who has dropped.
func _p2_stands_in() -> void:
	CharacterModule.control = func(actor: String, _rec: Dictionary) -> int:
		return CharacterModule.CONTROL_YES if actor == "p2" else CharacterModule.CONTROL_NO


func test_without_a_lobby_the_owner_plays_the_hero() -> void:
	assert_err(Kit.run(s, CombatModule.NEXT, {}, "p2", Kit.PLAYER), &"not_your_turn")
	assert_ok(Kit.run(s, CombatModule.NEXT, {}, "p1", Kit.PLAYER), "the owner ends their turn")
	assert_eq(Kit.current_name(s), "Goblin")


func test_a_stand_in_acts_and_ends_the_turn() -> void:
	_p2_stands_in()
	assert_ok(Kit.run(s, CombatModule.ECONOMY, {"id": _me(), "what": "action", "value": 0}, "p2", Kit.PLAYER), "the stand-in marks the action used")
	assert_ok(Kit.run(s, CombatModule.NEXT, {}, "p2", Kit.PLAYER), "and ends the hero's turn, so the order doesn't stall")
	assert_eq(Kit.current_name(s), "Goblin")


func test_the_absent_player_cant_act_until_they_are_back() -> void:
	_p2_stands_in()
	assert_err(Kit.run(s, CombatModule.ECONOMY, {"id": _me(), "what": "action", "value": 0}, "p1", Kit.PLAYER), &"not_controlling")
	assert_err(Kit.run(s, CombatModule.NEXT, {}, "p1", Kit.PLAYER), &"not_your_turn")
	assert_eq(Kit.current_name(s), "Test Fighter")
	assert_ok(Kit.run(s, CombatModule.NEXT, {}, "dm", Kit.DM), "the DM can always skip the turn")
	assert_eq(Kit.current_name(s), "Goblin")
