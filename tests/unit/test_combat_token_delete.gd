extends TestCase
## Deleting a token in the middle of a fight (ui_shell's Delete key and "Remove from the map"): a monster's
## token takes its combatant out of the initiative order in the same action, so one Undo brings both back;
## a hero's token goes alone and the hero stays in the fight; outside a fight it's a plain token delete.
## Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()
	Kit.pc(s, "Test Fighter", "p1")
	Kit.map(s)
	Kit.token(s, "hero", [2.5, 2.5], {"name": "Test Fighter", "owner": "p1"})
	Kit.token(s, "g1", [4.5, 2.5], {"name": "Goblin"})
	Kit.token(s, "g2", [5.5, 2.5], {"name": "Goblin 2"})


func _start() -> void:
	var specs: Array = []
	var n := 20
	for t: String in ["hero", "g1", "g2"]:
		specs.append(CombatRunner.token_spec(s.state, "m", t).merged({"init": n}))
		n -= 1
	assert_ok(Kit.start(s, specs))


func _send(token_id: String) -> Result:
	var del := CombatModule.token_delete(s.state, "m", token_id)
	return Kit.run(s, StringName(del["type"]), del["payload"] as Dictionary)


func _names() -> Array[String]:
	var out: Array[String] = []
	for id: Variant in CombatState.order(s.state):
		out.append(CombatState.name_of(s.state, String(id)))
	return out


func test_a_monsters_token_takes_its_combatant_and_one_undo_brings_both_back() -> void:
	_start()
	assert_eq(JSON.stringify(_names()), JSON.stringify(["Test Fighter", "Goblin", "Goblin 2"]))
	assert_ok(_send("g1"))
	assert_true(TableData.token(s.state, "m", "g1").is_empty(), "the token is gone")
	assert_eq(JSON.stringify(_names()), JSON.stringify(["Test Fighter", "Goblin 2"]), "and so is its place in the order")
	assert_ok(Kit.undo(s))
	assert_false(TableData.token(s.state, "m", "g1").is_empty(), "one Undo: the token is back")
	assert_eq(JSON.stringify(_names()), JSON.stringify(["Test Fighter", "Goblin", "Goblin 2"]), "and the goblin is in the fight again")


func test_deleting_the_current_monsters_token_passes_the_turn() -> void:
	_start()
	assert_ok(Kit.runner(s).next_turn())
	assert_eq(Kit.current_name(s), "Goblin")
	assert_ok(_send("g1"))
	assert_eq(Kit.current_name(s), "Goblin 2", "the turn goes to whoever was next")


func test_a_heros_token_goes_alone() -> void:
	_start()
	var del := CombatModule.token_delete(s.state, "m", "hero")
	assert_eq(String(del["type"]), String(TokenModule.DELETE))
	assert_ok(_send("hero"))
	assert_true(_names().has("Test Fighter"), "the hero stays in the fight")


func test_outside_a_fight_it_is_a_plain_delete() -> void:
	var del := CombatModule.token_delete(s.state, "m", "g1")
	assert_eq(String(del["type"]), String(TokenModule.DELETE))
	assert_ok(_send("g1"))
	assert_true(TableData.token(s.state, "m", "g1").is_empty())
