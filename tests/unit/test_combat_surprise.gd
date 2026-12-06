extends TestCase
## Surprise (D2-SYS-07, the 2014 rule): a surprised creature loses its first turn and can't react until that
## turn has gone by; Stealth against passive Perception decides who is surprised.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var fighter := ""
var other := ""


func before_each() -> void:
	s = Kit.store()
	fighter = Kit.pc(s, "Test Fighter", "p1")
	other = Kit.pc(s, "Sample Rogue", "p2")


func _c(character_id: String) -> Dictionary:
	return CombatState.by_character(s.state, character_id)


func test_a_surprised_hero_loses_the_first_turn_and_its_reaction() -> void:
	if not CombatModule.loses_first_turn():
		return  # the 2024 rule is on: initiative with disadvantage instead
	assert_ok(Kit.start(s, [{"monster": "goblin", "init": 15}, {"character": fighter, "init": 10, "surprised": true}, {"character": other, "init": 5}]))
	assert_eq(Kit.current_name(s), "Goblin")
	assert_true(bool(_c(fighter)["surprised"]))
	assert_eq(int((_c(fighter)["economy"] as Dictionary)["reaction"]), 0, "no reactions while surprised")
	var r := Kit.runner(s, [10, 10, 10])
	assert_ok(r.next_turn())
	assert_eq(Kit.current_name(s), "Sample Rogue", "the surprised fighter's first turn passes")
	assert_false(bool(_c(fighter).get("surprised", false)))
	assert_eq(int((_c(fighter)["economy"] as Dictionary)["reaction"]), 1, "it can react once that turn has gone by")
	assert_true(String(Kit.log_of(s, "surprise").back()["text"]).contains("Test Fighter was surprised"))
	assert_ok(r.next_turn())
	assert_ok(r.next_turn())
	assert_eq(Kit.current_name(s), "Test Fighter", "round 2: it acts")


func test_surprised_monsters_first_in_the_order_wait_too() -> void:
	if not CombatModule.loses_first_turn():
		return
	assert_ok(Kit.start(s, [{"monster": "goblin", "init": 20, "surprised": true}, {"character": fighter, "init": 10}]))
	assert_eq(Kit.current_name(s), "Test Fighter", "the goblin is surprised: the fighter goes first")
	assert_false(bool(Kit.named(s, "Goblin").get("surprised", false)), "its lost turn is behind it")
	assert_ok(Kit.runner(s, [10, 10]).next_turn())
	assert_eq(Kit.current_name(s), "Goblin", "round 2")


func test_stealth_against_passive_perception() -> void:
	var pp := CombatRunner.passive_perception(s.state, fighter)
	assert_true(pp >= 10)
	# The goblin's Stealth is +6: a 15 makes 21, above any passive Perception here.
	var sneaky := Kit.runner(s, [15]).surprise_check(CombatRunner.monster_specs("goblin", 1, false), [fighter])
	assert_ok(sneaky)
	assert_eq((sneaky.value as Dictionary)["surprised"], [fighter])
	# A 1 makes 7: they hear it coming.
	var loud := Kit.runner(s, [1]).surprise_check(CombatRunner.monster_specs("goblin", 1, false), [fighter])
	assert_ok(loud)
	assert_true(((loud.value as Dictionary)["surprised"] as Array).is_empty())
	assert_true(String((loud.value as Dictionary)["text"]).contains("Passive Perception"))
