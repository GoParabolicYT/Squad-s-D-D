extends TestCase
## D2-SYS-80, Redirect Attack: a goblin boss that is targeted can use its reaction to swap places with a goblin
## within 5 feet, who becomes the target. The battle screen offers it to the DM before the attack is rolled.
## Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()
	Kit.pc(s, "Test Fighter", "p1")
	Kit.map(s)
	Kit.token(s, "fig", [2.5, 2.5], {"name": "Test Fighter", "owner": "p1"})
	Kit.token(s, "gb", [3.5, 2.5], {"name": "Goblin Boss"})
	Kit.token(s, "g1", [4.5, 2.5], {"name": "Goblin"})
	Kit.token(s, "g2", [9.5, 9.5], {"name": "Goblin 2"})
	assert_ok(Kit.start(s, [CombatRunner.token_spec(s.state, "m", "fig").merged({"init": 20}),
		{"token": {"map": "m", "id": "gb"}, "monster": "goblin_boss", "name": "Goblin Boss", "init": 15},
		{"token": {"map": "m", "id": "g1"}, "monster": "goblin", "name": "Goblin", "init": 10},
		{"token": {"map": "m", "id": "g2"}, "monster": "goblin", "name": "Goblin 2", "init": 5}]))


func _at(token_id: String) -> String:
	return JSON.stringify(TableData.token(s.state, "m", token_id).get("at"))


func test_only_the_goblin_next_to_the_boss_can_take_its_place() -> void:
	var allies := CombatFeatures.redirect_allies(s.state, Kit.named(s, "Goblin Boss"))
	assert_eq(allies.size(), 1, "Goblin 2 is too far away")
	assert_eq(String(allies[0]["name"]), "Goblin")
	assert_true(CombatFeatures.redirect_allies(s.state, Kit.named(s, "Goblin")).is_empty(), "a plain goblin has no such reaction")


func test_redirect_swaps_places_spends_the_reaction_and_the_goblin_takes_the_hit() -> void:
	var boss := Kit.id_of(s, "Goblin Boss")
	var gob := Kit.id_of(s, "Goblin")
	var boss_at := _at("gb")
	var gob_at := _at("g1")
	assert_ok(Kit.runner(s).redirect(boss, gob))
	assert_eq([_at("gb"), _at("g1")], [gob_at, boss_at], "they swapped places")
	assert_eq(int((Kit.named(s, "Goblin Boss")["economy"] as Dictionary)["reaction"]), 0, "its reaction")
	assert_has(String(Kit.last_log(s)["text"]), "Goblin Boss uses Redirect Attack: Goblin swaps places with it")
	assert_true(CombatFeatures.redirect_allies(s.state, Kit.named(s, "Goblin Boss")).is_empty(), "no second redirect this round")
	var sword := CombatRunner.actions_for(s.state, Kit.named(s, "Test Fighter"))[0]
	var hp := int(Kit.hp(s, "Goblin")["cur"])
	assert_ok(Kit.runner(s, [15, 5]).attack(Kit.id_of(s, "Test Fighter"), gob, sword))
	assert_true(int(Kit.hp(s, "Goblin")["cur"]) < hp, "the goblin takes the hit")


func test_undo_puts_them_back() -> void:
	var boss_at := _at("gb")
	assert_ok(Kit.runner(s).redirect(Kit.id_of(s, "Goblin Boss"), Kit.id_of(s, "Goblin")))
	assert_ok(Kit.undo(s))
	assert_eq(_at("gb"), boss_at)
	assert_eq(int((Kit.named(s, "Goblin Boss")["economy"] as Dictionary)["reaction"]), 1)


func test_no_redirect_to_a_goblin_out_of_reach() -> void:
	assert_err(Kit.runner(s).redirect(Kit.id_of(s, "Goblin Boss"), Kit.id_of(s, "Goblin 2")), &"no_redirect")
