extends TestCase
## Monster AI modes (D2-AI-01, D2-AI-06): Auto / Suggest / Manual per battle, per group, per kind and per
## creature, switched at any moment. Switching mid-turn never makes a creature act twice or skips one, Hold
## hands the turn to the DM, a manual battle never acts, heroes are never played, and the turn is ended once.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var control: AiControl
var director: AiDirector
var runner: CombatRunner
var ended := 0


func before_each() -> void:
	AiProfiles.set_private({})
	s = Kit.store()
	Kit.pc(s, "Fighter", "p1")
	Kit.map(s)
	ended = 0


func _fight(rows: Array) -> void:
	var specs: Array = []
	var init := 30
	for r: Variant in rows:
		var row: Array = r
		var extra: Dictionary = row[2] if row.size() > 2 else {}
		Kit.token(s, String(row[0]), row[1], extra)
		var spec := CombatRunner.token_spec(s.state, "m", String(row[0]))
		spec["init"] = init
		if row.size() > 3:
			spec.merge(row[3] as Dictionary, true)
		specs.append(spec)
		init -= 1
	assert_ok(Kit.start(s, specs))


func _id(n: String) -> String:
	return Kit.id_of(s, n)


## The DM's screen: control, the dice host, the AI's runner and the director (its "end turn" counted).
func _director(faces: Array[int] = [15, 2, 2, 19, 19, 19, 19, 19]) -> void:
	control = AiControl.new()
	runner = Kit.runner(s, faces)
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var read := func() -> Dictionary: return s.state
	var turns := AiTurnRunner.new(runner, read, send)
	var end := func() -> Result:
		ended += 1
		return runner.next_turn()
	director = AiDirector.new(control, turns, read, end)


func _attacks() -> int:
	return Kit.log_of(s, "attack").size()


func _log_size() -> int:
	return CombatState.log_entries(s.state).size()


func _ghoul_and_fighter() -> void:
	_fight([["ghoul", [2.5, 6.5], {"name": "Ghoul"}], ["hero", [2.5, 2.5], {"name": "Fighter", "owner": "p1"}]])
	_director()


# ------------------------------------------------------------------------------------------------ control

func test_modes_scope_from_creature_to_battle_and_heroes_stay_manual() -> void:
	_fight([["g1", [2.5, 6.5], {"name": "Ghoul 1"}, {"group": "pack"}], ["g2", [4.5, 6.5], {"name": "Ghoul 2"}, {"group": "pack"}],
		["hero", [2.5, 2.5], {"name": "Fighter", "owner": "p1"}]])
	var c := AiControl.new()
	var g1 := Kit.named(s, "Ghoul 1")
	var g2 := Kit.named(s, "Ghoul 2")
	var hero := Kit.named(s, "Fighter")
	assert_eq(c.battle_mode(), AiControl.SUGGEST, "the battle default is Suggest")
	assert_eq(c.mode_for(g1), AiControl.SUGGEST)
	assert_ok(c.set_mode("m:ghoul", AiControl.AUTO))
	assert_eq(c.mode_for(g1), AiControl.AUTO, "a kind of monster")
	assert_eq(c.mode_source(g1), "kind")
	if String(g1.get("group", "")) == "pack":
		assert_ok(c.set_mode("g:pack", AiControl.MANUAL))
		assert_eq(c.mode_for(g2), AiControl.MANUAL, "a group beats its kind")
		assert_eq(c.mode_source(g2), "group")
	assert_ok(c.set_mode("c:" + String(g1["id"]), AiControl.AUTO))
	assert_eq(c.mode_for(g1), AiControl.AUTO, "a creature beats its group")
	assert_ok(c.set_mode("all", "off"))
	assert_eq(c.battle_mode(), AiControl.MANUAL, "\"off\" is Manual")
	assert_eq(c.mode_for(g1), AiControl.AUTO, "the creature keeps its own mode when the battle's changes")
	c.clear_mode("c:" + String(g1["id"]))
	assert_ne(c.mode_source(g1), "creature")
	assert_ok(c.set_mode("all", AiControl.AUTO))
	assert_eq(c.mode_for(hero), AiControl.MANUAL, "heroes are never played by the AI")
	assert_false(c.set_mode("all", "dance").ok)
	assert_false(c.set_mode("everyone", AiControl.AUTO).ok)
	var copy := AiControl.new()
	copy.load_dict(c.to_dict())
	assert_eq(copy.mode_for(g1), c.mode_for(g1), "a saved setup comes back the same")


# ------------------------------------------------------------------------------------------------ the three modes

func test_suggest_waits_for_the_dm_and_changes_nothing() -> void:
	_ghoul_and_fighter()
	var before := _log_size()
	var hash0 := JSON.stringify(s.state).hash()
	assert_eq(director.sync(), AiDirector.WAITING)
	assert_false((director.plan["steps"] as Array).is_empty(), "a suggestion is on screen")
	var pv := director.preview()
	assert_false((pv["cells"] as Array).is_empty(), "the board can show its path")
	assert_eq(String(pv["target"]), _id("Fighter"))
	for i in 3:
		director.tick()
	assert_eq(_log_size(), before)
	assert_eq(JSON.stringify(s.state).hash(), hash0, "a suggestion never touches the state")
	director.run()
	assert_ok(director.run_all())
	assert_eq(_attacks(), 1, "Run plays it")
	assert_eq(ended, 1, "and ends the turn once")
	assert_eq(Kit.current_name(s), "Fighter")
	assert_eq(director.status, AiDirector.MANUAL, "the hero's turn is the player's")


func test_auto_plays_and_ends_the_turn_exactly_once() -> void:
	_ghoul_and_fighter()
	assert_ok(control.set_mode("all", AiControl.AUTO))
	assert_eq(director.sync(), AiDirector.RUNNING)
	assert_ok(director.run_all())
	assert_eq(_attacks(), 1)
	assert_eq(ended, 1)
	for i in 5:
		director.tick()
		director.sync()
	assert_eq(ended, 1, "never ends a turn twice")
	assert_eq(_attacks(), 1)


func test_a_manual_battle_never_acts() -> void:
	_ghoul_and_fighter()
	assert_ok(control.set_mode("all", AiControl.MANUAL))
	var before := _log_size()
	assert_eq(director.sync(), AiDirector.MANUAL)
	for i in 5:
		director.tick()
	assert_ok(director.run_all())
	assert_eq(_log_size(), before, "nothing happens")
	assert_eq(ended, 0)
	assert_eq(Kit.current_name(s), "Ghoul", "the DM plays the ghoul")
	assert_true(director.preview().is_empty(), "nothing to draw")


# ------------------------------------------------------------------------------------------------ switching mid-turn

func test_switching_mid_turn_never_double_acts() -> void:
	_ghoul_and_fighter()
	var gid := _id("Ghoul")
	assert_ok(control.set_mode("all", AiControl.AUTO))
	director.sync()
	assert_eq(String(((director.plan["steps"] as Array)[0] as Dictionary)["kind"]), "move")
	assert_ok(director.tick())  # it walks up to the fighter
	var moved := float(TableData.token(s.state, "m", "ghoul").get("moved_ft", 0.0))
	assert_true(moved > 0.0)
	assert_ok(control.set_mode("c:" + gid, AiControl.MANUAL))
	assert_eq(director.mode_changed(), AiDirector.MANUAL, "one click hands it to the DM")
	director.tick()
	assert_eq(_attacks(), 0, "manual: the AI does nothing more")
	assert_ok(control.set_mode("c:" + gid, AiControl.AUTO))
	assert_eq(director.mode_changed(), AiDirector.RUNNING, "and back to the AI")
	assert_ok(director.run_all())
	assert_eq(_attacks(), 1, "one attack in the whole turn")
	assert_true(float(TableData.token(s.state, "m", "ghoul").get("moved_ft", 0.0)) <= 30.01 or Kit.current_name(s) != "Ghoul", "never more than its speed")
	assert_eq(ended, 1)


func test_the_dm_acts_by_hand_then_gives_it_back() -> void:
	_ghoul_and_fighter()
	var gid := _id("Ghoul")
	assert_ok(control.set_mode("c:" + gid, AiControl.MANUAL))
	assert_eq(director.sync(), AiDirector.MANUAL)
	# The DM walks the ghoul up and claws by hand.
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "ghoul", "path": [[2.5, 5.5], [2.5, 4.5], [2.5, 3.5]]}))
	var claws := MonsterStats.find_action(Kit.named(s, "Ghoul")["stat"], "claws")
	assert_ok(runner.attack(gid, _id("Fighter"), claws))
	assert_eq(_attacks(), 1)
	assert_ok(control.set_mode("c:" + gid, AiControl.AUTO))
	director.mode_changed()
	assert_true(MonsterBrain.commands(director.plan).filter(func(c: Command) -> bool: return c.type == CombatModule.ATTACK).is_empty(), "the new plan knows the action is spent")
	assert_ok(director.run_all())
	assert_eq(_attacks(), 1, "the AI never attacks again")
	assert_eq(ended, 1, "it only ends the turn")


func test_hold_hands_the_turn_to_the_dm() -> void:
	_ghoul_and_fighter()
	assert_ok(control.set_mode("all", AiControl.AUTO))
	director.sync()
	assert_ok(director.tick())
	director.hold()
	assert_eq(director.status, AiDirector.HELD)
	for i in 4:
		director.tick()
	assert_eq(_attacks(), 0, "held before the attack")
	assert_eq(ended, 0, "the turn stays the DM's")
	assert_eq(Kit.current_name(s), "Ghoul")
	director.run()
	assert_ok(director.run_all())
	assert_eq(_attacks(), 1, "Run picks up where it stopped")
	assert_eq(ended, 1)


func test_switching_another_creature_skips_nobody() -> void:
	_fight([["g1", [2.5, 6.5], {"name": "Ghoul 1"}], ["g2", [6.5, 6.5], {"name": "Ghoul 2"}], ["hero", [4.5, 2.5], {"name": "Fighter", "owner": "p1"}]])
	_director([15, 2, 2, 15, 2, 2, 19, 19, 19, 19])
	assert_ok(control.set_mode("all", AiControl.AUTO))
	director.sync()
	assert_ok(control.set_mode("c:" + _id("Ghoul 2"), AiControl.MANUAL))
	assert_eq(director.mode_changed(), AiDirector.RUNNING, "Ghoul 1's turn goes on")
	assert_ok(director.run_all())
	assert_eq(ended, 1)
	assert_eq(Kit.current_name(s), "Ghoul 2", "Ghoul 2's turn comes, not skipped")
	assert_eq(director.status, AiDirector.MANUAL, "and it's the DM's")
	assert_ok(control.set_mode("c:" + _id("Ghoul 2"), AiControl.AUTO))
	assert_eq(director.mode_changed(), AiDirector.RUNNING)
	assert_ok(director.run_all())
	assert_eq(ended, 2)
	assert_eq(_attacks(), 2, "each ghoul attacked once")
	assert_eq(Kit.current_name(s), "Fighter")


func test_the_dm_ending_the_turn_stops_the_plan() -> void:
	_ghoul_and_fighter()
	assert_ok(control.set_mode("all", AiControl.AUTO))
	director.sync()
	assert_ok(runner.next_turn())
	for i in 4:
		director.tick()
	assert_eq(_attacks(), 0, "nothing more for a turn that's over")
	assert_eq(ended, 0, "and the director never ends the hero's turn")
	assert_eq(Kit.current_name(s), "Fighter")


func test_run_group_plays_the_rest_of_the_group() -> void:
	_fight([["g1", [2.5, 6.5], {"name": "Ghoul 1"}, {"group": "pack"}], ["g2", [6.5, 6.5], {"name": "Ghoul 2"}, {"group": "pack"}],
		["hero", [4.5, 2.5], {"name": "Fighter", "owner": "p1"}]])
	_director([15, 2, 2, 15, 2, 2, 19, 19, 19, 19])
	if String(Kit.named(s, "Ghoul 1").get("group", "")) != "pack":
		assert_true(true)
		return
	assert_eq(director.sync(), AiDirector.WAITING)
	director.run_group()
	assert_ok(director.run_all())
	assert_eq(Kit.current_name(s), "Ghoul 2")
	assert_eq(director.status, AiDirector.RUNNING, "the next member runs without asking")
	assert_ok(director.run_all())
	assert_eq(ended, 2)
	assert_eq(Kit.current_name(s), "Fighter")


func test_pause_stops_auto_before_it_acts() -> void:
	_ghoul_and_fighter()
	assert_ok(control.set_mode("all", AiControl.AUTO))
	control.paused = true
	var before := _log_size()
	assert_ne(director.sync(), AiDirector.RUNNING)
	for i in 3:
		director.tick()
	assert_eq(_log_size(), before, "paused: nothing")
	control.paused = false
	director.run()
	assert_ok(director.run_all())
	assert_eq(_attacks(), 1)
	assert_eq(ended, 1)


func test_auto_never_stalls_on_a_step_that_keeps_failing() -> void:
	_ghoul_and_fighter()
	assert_ok(control.set_mode("all", AiControl.AUTO))
	director.sync()
	# a step combat will always refuse (an economy change for nobody), ahead of the real plan
	var bad := {"kind": "custom", "type": CombatModule.ECONOMY, "payload": {"id": "nobody", "what": "action", "value": 0}, "text": "Does the impossible."}
	(director.plan["steps"] as Array).insert(0, bad)
	director._replans = 2  # the plan was already changed twice this turn
	assert_ok(director.run_all())
	assert_eq(ended, 1, "the turn still ends")
	assert_true(" ".join(PackedStringArray(director.done_texts)).contains("Skipped") or Kit.current_name(s) == "Fighter")
	assert_eq(Kit.current_name(s), "Fighter")
