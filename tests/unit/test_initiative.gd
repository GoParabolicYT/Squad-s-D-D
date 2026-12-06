extends TestCase
## Initiative (Phase 8): rolled through the dice host, monsters grouped or one by one, the roll-off for ties,
## numbered monsters, and combatants from the map's tokens.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()


func test_monster_specs_are_numbered_and_grouped() -> void:
	var three := CombatRunner.monster_specs("goblin", 3, true)
	assert_eq(three.size(), 3)
	assert_eq(String(three[0]["name"]), "Goblin 1")
	assert_eq(String(three[2]["name"]), "Goblin 3")
	assert_eq(String(three[0]["group"]), String(three[2]["group"]), "one initiative for the group")
	assert_false((CombatRunner.monster_specs("goblin", 2, false)[0] as Dictionary).has("group"))
	assert_eq(String(CombatRunner.monster_specs("ogre", 1, true)[0]["name"]), "Ogre")


func test_grouped_monsters_share_one_roll_and_others_roll_their_own() -> void:
	var pc := Kit.pc(s)
	# Faces in order: fighter init 11 + tie 5; goblin group init 14 + tie 9; wolf init 3 + tie 2.
	var runner := Kit.runner(s, [11, 5, 14, 9, 3, 2])
	var specs: Array = [CombatRunner.character_spec(pc)]
	specs.append_array(CombatRunner.monster_specs("goblin", 3, true))
	specs.append_array(CombatRunner.monster_specs("wolf", 1, true))
	assert_ok(runner.start(specs))
	assert_eq(runner.dice.count, 6, "three rolls and three roll-offs: the group rolled once")
	assert_eq(int(Kit.named(s, "Test Fighter")["init"]), 12, "11 + Dex 1 (Dex 13 with the human bonus)")
	for n: String in ["Goblin 1", "Goblin 2", "Goblin 3"]:
		assert_eq(int(Kit.named(s, n)["init"]), 16, "14 + Dex 2, shared")
	assert_eq(int(Kit.named(s, "Wolf")["init"]), 5)
	assert_eq(Kit.current_name(s), "Goblin 1")
	assert_has(String(Kit.named(s, "Goblin 2")["init_text"]), "14")


func test_individual_rolls_and_adding_mid_fight_continues_the_numbers() -> void:
	var runner := Kit.runner(s, [10, 1, 18, 2, 5, 3])
	assert_ok(runner.start(CombatRunner.monster_specs("goblin", 2, false) + CombatRunner.monster_specs("kobold", 1, false)))
	assert_eq(int(Kit.named(s, "Goblin 1")["init"]), 12)
	assert_eq(int(Kit.named(s, "Goblin 2")["init"]), 20)
	assert_eq(Kit.current_name(s), "Goblin 2")
	var more := Kit.runner(s, [7, 7])
	assert_ok(more.add(CombatRunner.monster_specs("goblin", 1, false, s.state)))
	assert_false(Kit.named(s, "Goblin 3").is_empty(), "numbering continues: Goblin 3")


func test_monster_initiative_rolls_are_hidden_from_the_tray_on_players_screens() -> void:
	var runner := Kit.runner(s, [10, 1])
	var seen: Array = []
	runner.dice.rolled.connect(func(_r: RollResult, hidden: bool) -> void: seen.append(hidden))
	assert_ok(runner.start(CombatRunner.monster_specs("goblin", 1, false)))
	assert_eq(seen, [true, true], "monster rolls are hidden while 'hide monster rolls' is on")


func test_tokens_on_the_map_become_combatants() -> void:
	var pc := Kit.pc(s)
	Kit.map(s)
	Kit.token(s, "hero", [1.5, 1.5], {"name": "Hero token", "owner": "p1"})
	Kit.token(s, "g2", [4.5, 4.5], {"name": "Goblin 2"})
	Kit.token(s, "stat", [6.5, 6.5], {"name": "Statue"})
	var hero := CombatRunner.token_spec(s.state, "m", "hero")
	assert_eq(String(hero["character"]), pc, "the player's token is their character")
	assert_eq(String(CombatRunner.token_spec(s.state, "m", "g2")["monster"]), "goblin")
	assert_false(CombatRunner.token_spec(s.state, "m", "stat").has("monster"))
	assert_eq(CombatRunner.guess_monster("Young Red Dragon"), "young_red_dragon")
	assert_eq(CombatRunner.guess_monster("Bob"), "")


func test_lair_actions_come_on_initiative_20_losing_ties() -> void:
	var pc := Kit.pc(s)
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "goblin", "name": "Goblin", "init": 21},
		CombatRunner.lair_spec(), {"monster": "wolf", "name": "Wolf", "init": 20}, {"monster": "kobold", "name": "Kobold", "init": 5}]))
	var names: Array = []
	for c: Dictionary in CombatState.in_order(s.state):
		names.append(c["name"])
	assert_eq(names, ["Goblin", "Wolf", "Test Fighter", "Lair actions", "Kobold"], "the lair loses every tie on 20")
	var lair := Kit.named(s, "Lair actions")
	assert_true(bool(lair["lair"]))
	assert_false(CombatState.is_defeated(s.state, lair), "no HP, but it still gets its turn")
	for i in 3:
		assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(Kit.current_name(s), "Lair actions")
