extends TestCase
## Conditions with durations (Phase 8): until removed, N rounds, until the end (or start) of someone's next
## turn, and "save ends" (the save repeated at the end of the creature's turn), ticked by the turn engine, in
## each creature's one home (the PC's sheet, the token, or the combatant).

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s)
	assert_ok(Kit.start(s, [{"monster": "goblin", "name": "Goblin", "init": 15}, {"character": pc, "init": 12}, {"monster": "wolf", "name": "Wolf", "init": 5}]))


func _has(combatant_name: String, cond: String) -> bool:
	return CombatState.has_condition(s.state, Kit.named(s, combatant_name), cond)


func _next(times: int = 1) -> void:
	for i in times:
		assert_ok(Kit.run(s, CombatModule.NEXT))


func test_until_the_end_of_its_next_turn_lasts_through_this_one() -> void:
	var gob := Kit.id_of(s, "Goblin")
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": gob, "condition": "frightened", "duration": {"kind": "end_of_turn", "who": gob}}))
	assert_has(String(Kit.last_log(s)["text"]), "until the end of Goblin's next turn")
	_next()  # the goblin's current turn ends: it stays frightened
	assert_true(_has("Goblin", "frightened"))
	_next(2)  # round 2: the goblin's turn again
	assert_true(_has("Goblin", "frightened"))
	_next()   # ...and now its next turn has ended
	assert_false(_has("Goblin", "frightened"))
	assert_has(String(Kit.log_of(s, "condition").back()["text"]), "Goblin's frightened ends.")


func test_n_rounds_on_a_pcs_sheet() -> void:
	var me := Kit.id_of(s, "Test Fighter")
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": me, "condition": "poisoned", "source": "Giant spider",
		"duration": {"kind": "rounds", "rounds": 2, "who": me}}))
	assert_true(_has("Test Fighter", "poisoned"))
	var conds: Array = CharacterData.read(CharacterModule.record(s.state, pc), "sheet/conditions", [])
	assert_eq(String((conds[0] as Dictionary)["id"]), "poisoned", "on the sheet itself")
	_next()  # the fighter's turn starts: 1 round left
	assert_true(_has("Test Fighter", "poisoned"))
	_next(3)  # the fighter's next turn starts: over
	assert_false(_has("Test Fighter", "poisoned"))


func test_save_ends_repeats_at_the_end_of_its_turn() -> void:
	var gob := Kit.id_of(s, "Goblin")
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": gob, "condition": "restrained",
		"duration": {"kind": "save_ends", "save": {"ability": "str", "dc": 12}}}))
	var timers: Dictionary = CombatState.root(s.state)["timers"]
	assert_eq(timers.size(), 1)
	# End of the goblin's turn: Str save, -1: a 9 makes 8, a failure.
	assert_ok(Kit.runner(s, [9]).next_turn())
	assert_true(_has("Goblin", "restrained"))
	assert_has(String(Kit.log_of(s, "save").back()["text"]), "8, failure")
	_next(2)
	# Next time a 15 makes 14: free.
	assert_ok(Kit.runner(s, [15]).next_turn())
	assert_false(_has("Goblin", "restrained"))
	assert_has(String(Kit.log_of(s, "condition").back()["text"]), "Goblin is no longer restrained.")
	assert_true((CombatState.root(s.state)["timers"] as Dictionary).is_empty())


func test_until_removed_and_removing_clears_its_timer() -> void:
	var wolf := Kit.id_of(s, "Wolf")
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": wolf, "condition": "prone"}))
	_next(6)
	assert_true(_has("Wolf", "prone"), "until removed")
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": wolf, "condition": "blinded", "duration": {"kind": "rounds", "rounds": 10}}))
	assert_ok(Kit.run(s, CombatModule.CONDITION_REMOVE, {"target": wolf, "condition": "blinded"}))
	assert_true((CombatState.root(s.state)["timers"] as Dictionary).is_empty())
	assert_err(Kit.run(s, CombatModule.CONDITION_REMOVE, {"target": wolf, "condition": "blinded"}), &"no_change")


func test_bad_conditions_and_durations_are_refused_in_plain_words() -> void:
	var wolf := Kit.id_of(s, "Wolf")
	var r := Kit.run(s, CombatModule.CONDITION_ADD, {"target": wolf, "condition": "sleepy"})
	assert_err(r, &"unknown")
	assert_has(r.message, "isn't a condition")
	assert_err(Kit.run(s, CombatModule.CONDITION_ADD, {"target": wolf, "condition": "prone", "duration": {"kind": "rounds", "rounds": 0}}), &"bad_rounds")
	assert_err(Kit.run(s, CombatModule.CONDITION_ADD, {"target": wolf, "condition": "prone", "duration": {"kind": "save_ends"}}), &"bad_save")
	assert_ok(Kit.run(s, CombatModule.ADD, {"combatants": [{"monster": "skeleton", "name": "Bones", "init": 1}]}))
	assert_err(Kit.run(s, CombatModule.CONDITION_ADD, {"target": Kit.id_of(s, "Bones"), "condition": "poisoned"}), &"immune")


func test_conditions_on_a_token_live_on_the_token() -> void:
	Kit.map(s)
	Kit.token(s, "o", [2.5, 2.5], {"name": "Orc"})
	assert_ok(Kit.run(s, CombatModule.ADD, {"combatants": [CombatRunner.token_spec(s.state, "m", "o").merged({"init": 1})]}))
	var orc := Kit.id_of(s, "Orc")
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": orc, "condition": "prone"}))
	assert_eq(TableData.token(s.state, "m", "o")["conditions"], ["prone"])
	assert_false(Kit.named(s, "Orc").has("conditions"), "no second copy on the combatant")
	assert_ok(Kit.run(s, CombatModule.CONDITION_REMOVE, {"target": orc, "condition": "prone"}))
	assert_eq(TableData.token(s.state, "m", "o")["conditions"], [])


func test_reminders_for_the_turn() -> void:
	var me := Kit.id_of(s, "Test Fighter")
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": me, "condition": "poisoned"}))
	var reminders := Conditions.reminders(CombatState.conditions(s.state, Kit.named(s, "Test Fighter")), RulesAdapter.library())
	assert_eq(reminders.size(), 1)
	assert_has(reminders[0], "Poisoned")
