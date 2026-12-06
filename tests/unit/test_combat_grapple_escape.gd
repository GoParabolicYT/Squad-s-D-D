extends TestCase
## D2-SYS-58, escaping a grapple: the grappled creature uses its action for Athletics or Acrobatics (its better
## one) against the grappler's Athletics (a tie holds), or against the escape DC a monster's grab gives. The
## fight keeps who holds whom, so the Escape button needs no picking. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "goblin", "name": "Goblin", "init": 10},
		{"monster": "crocodile", "name": "Crocodile", "init": 5}]))


func after_each() -> void:
	CharacterModule.reset_control()


func _me() -> String:
	return String(CombatState.by_character(s.state, pc).get("id", ""))


func _grappled(who: String) -> bool:
	return CombatState.has_condition(s.state, Kit.named(s, who), "grappled")


## The fighter's escape bonus: the better of Athletics (+5: Str 16, proficient) and Acrobatics (+1).
func _bonus() -> int:
	var me := Kit.named(s, "Test Fighter")
	return maxi(CombatState.skill_bonus(s.state, me, "athletics").total(), CombatState.skill_bonus(s.state, me, "acrobatics").total())


func _bitten() -> void:
	var bite := MonsterStats.find_action(MonsterStats.entry("crocodile"), "Bite")
	assert_ok(Kit.runner(s, [15, 5]).attack(Kit.id_of(s, "Crocodile"), _me(), bite))
	assert_true(_grappled("Test Fighter"))


func test_a_grab_records_its_escape_dc_and_a_roll_that_meets_it_escapes() -> void:
	_bitten()
	var by: Dictionary = Kit.named(s, "Test Fighter")["grappled_by"]
	assert_eq([String(by["name"]), int(by["dc"])], ["Crocodile", 12])
	assert_eq(_bonus(), 5)
	assert_ok(Kit.runner(s, [7]).escape(_me()))  # 7 + 5 = 12 meets DC 12
	assert_false(_grappled("Test Fighter"), "free")
	assert_false(Kit.named(s, "Test Fighter").has("grappled_by"))
	var line := String(Kit.last_log(s)["text"])
	assert_has(line, "Test Fighter escapes Crocodile's grapple (Athletics 12 vs DC 12)")
	assert_eq(int((Kit.named(s, "Test Fighter")["economy"] as Dictionary)["action"]), 0, "it took the action")


func test_a_roll_under_the_dc_stays_grappled() -> void:
	_bitten()
	assert_ok(Kit.runner(s, [6]).escape(_me()))  # 11 against DC 12
	assert_true(_grappled("Test Fighter"))
	assert_has(String(Kit.last_log(s)["text"]), "fails to escape Crocodile's grapple")


func test_against_a_heros_grapple_it_is_a_contest_and_a_tie_holds() -> void:
	assert_ok(Kit.runner(s, [15, 2]).contest(_me(), Kit.id_of(s, "Goblin"), "grapple"))
	assert_true(_grappled("Goblin"))
	assert_eq(String((Kit.named(s, "Goblin")["grappled_by"] as Dictionary)["id"]), _me())
	# The goblin's better skill is Acrobatics +2 (Dex 14); the fighter holds on with Athletics +5.
	assert_ok(Kit.runner(s, [10, 7]).escape(Kit.id_of(s, "Goblin")))  # 12 vs 12: a tie holds
	assert_true(_grappled("Goblin"), "a tie: the grapple holds")
	assert_has(String(Kit.last_log(s)["text"]), "Acrobatics 12 vs Athletics 12")
	assert_ok(Kit.runner(s, [15, 3]).escape(Kit.id_of(s, "Goblin")))  # 17 vs 8
	assert_false(_grappled("Goblin"))
	assert_has(String(Kit.last_log(s)["text"]), "Goblin escapes Test Fighter's grapple")


func test_the_heros_player_can_escape_but_not_someone_elses() -> void:
	_bitten()
	var as_p := func(actor: String) -> CombatRunner:
		var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload, actor, Kit.PLAYER)
		var read := func() -> Dictionary: return s.state
		return CombatRunner.new(CombatDice.scripted([18]), read, send)
	assert_err((as_p.call("p2") as CombatRunner).escape(_me()), &"not_yours")
	assert_true(_grappled("Test Fighter"))
	assert_ok((as_p.call("p1") as CombatRunner).escape(_me()), "its own player")
	assert_false(_grappled("Test Fighter"))


func test_nothing_to_escape_and_an_unknown_grappler() -> void:
	assert_err(Kit.runner(s, [10]).escape(_me()), &"not_grappled")
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": _me(), "condition": "grappled"}))
	assert_err(Kit.runner(s, [10]).escape(_me()), &"no_grappler", "the DM ticks who holds it")
	assert_ok(Kit.runner(s, [15, 2]).escape(_me(), Kit.id_of(s, "Goblin")), "against the ticked grappler")
	assert_false(_grappled("Test Fighter"))


func test_the_dms_roll_pick_counts_for_a_grapple_check() -> void:
	# Advantage: the higher of 2 and 15, + 5 = 20, against the goblin's 4 + 2 (Acrobatics).
	assert_ok(Kit.runner(s, [2, 15, 4]).contest(_me(), Kit.id_of(s, "Goblin"), "grapple", {"advantage": ["the DM's call"]}))
	assert_true(_grappled("Goblin"))
	assert_has(String(Kit.last_log(s)["text"]), "Athletics 20 vs Acrobatics 6")


func test_players_see_who_holds_their_hero() -> void:
	_bitten()
	var mine: Dictionary = CombatView.project(s.state, {"id": "p1", "role": "player"})["combatants"][_me()]
	assert_eq(int((mine["grappled_by"] as Dictionary)["dc"]), 12)


func test_the_dms_roll_pick_counts_for_an_escape() -> void:
	_bitten()
	# Advantage: the higher of 2 and 9, + 5 = 14, against DC 12.
	assert_ok(Kit.runner(s, [2, 9]).escape(_me(), "", {"advantage": ["the DM's call"]}))
	assert_false(_grappled("Test Fighter"))
