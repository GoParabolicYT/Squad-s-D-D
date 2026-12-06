extends TestCase
## D3-SYS-13: once the fight is over the DM awards its XP from the summary: the defeated monsters' XP split over
## the heroes who fought, once, and Undo takes it back. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var fighter := ""
var rogue := ""


func before_each() -> void:
	s = Kit.store()
	fighter = Kit.pc(s, "Test Fighter", "p1")
	rogue = Kit.pc(s, "Sample Rogue", "p2")
	assert_ok(Kit.start(s, [{"character": fighter, "init": 20}, {"character": rogue, "init": 15},
		{"monster": "goblin", "name": "Goblin", "init": 10}, {"monster": "goblin", "name": "Goblin 2", "init": 5}]))


func _xp(id: String) -> int:
	return int(CharacterData.read(CharacterModule.record(s.state, id), "sheet/xp", 0))


func test_the_defeated_give_their_xp_split_over_the_party() -> void:
	assert_err(Kit.run(s, CombatModule.AWARD), &"not_over")
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [Kit.id_of(s, "Goblin"), Kit.id_of(s, "Goblin 2")], "amount": 20, "type": "slashing"}))
	assert_ok(Kit.run(s, CombatModule.END))
	var before := [_xp(fighter), _xp(rogue)]
	assert_ok(Kit.run(s, CombatModule.AWARD))
	assert_eq([_xp(fighter) - int(before[0]), _xp(rogue) - int(before[1])], [50, 50], "two goblins: 100 XP over two heroes")
	assert_eq(int(CombatState.root(s.state)["xp_awarded"]), 50)
	assert_has(String(Kit.last_log(s)["text"]), "50 XP each")
	assert_err(Kit.run(s, CombatModule.AWARD), &"already")
	assert_ok(Kit.undo(s))
	assert_eq(_xp(fighter), int(before[0]), "Undo takes it back")
	assert_eq(int(CombatState.root(s.state).get("xp_awarded", 0)), 0)


func test_no_defeated_monsters_no_xp() -> void:
	assert_ok(Kit.run(s, CombatModule.END))
	assert_err(Kit.run(s, CombatModule.AWARD), &"no_xp")


func test_only_the_dm_awards() -> void:
	assert_ok(Kit.run(s, CombatModule.END))
	assert_err(Kit.run(s, CombatModule.AWARD, {}, "p1", Kit.PLAYER), &"dm_only")
