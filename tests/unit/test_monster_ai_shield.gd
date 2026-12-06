extends TestCase
## A hero with Shield ready gets the same question on the AI's turns as on the DM's own attacks
## (core/combat/ai: AiTurnRunner.shield_question, AiDirector.answer): the AI's turn waits, "Cast Shield" turns
## the hit into a miss (AC +5, the reaction and a slot spent), "Take the hit" lets it land, and either way the
## turn carries on and ends once. A hit Shield can't turn never asks.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var ended := 0


func before_each() -> void:
	AiProfiles.set_private({})
	ended = 0
	s = Kit.store()
	Kit.pc(s, "Sample Wizard", "p2", {"classes": [{"id": "wizard", "level": 3}],
		"abilities": {"str": 8, "dex": 14, "con": 12, "int": 16, "wis": 12, "cha": 10},
		"inventory": [{"uid": "itm_q", "item": "quarterstaff", "equipped": true}],
		"spellcasting": {"known": ["fire_bolt", "magic_missile", "shield"], "prepared": ["magic_missile", "shield"]}})
	Kit.map(s)
	Kit.token(s, "orc", [5.5, 4.5], {"name": "Orc"})
	Kit.token(s, "wiz", [5.5, 3.5], {"name": "Sample Wizard", "owner": "p2"})
	var o := {"token": {"map": "m", "id": "orc"}, "name": "Orc", "monster": "orc", "init": 20}
	var w := CombatRunner.token_spec(s.state, "m", "wiz")
	w["init"] = 10
	assert_ok(Kit.start(s, [o, w]))


## The DM's screen in Auto, with dice that show `face` every time.
func _director(face: int) -> AiDirector:
	var faces: Array[int] = []
	for i in 40:
		faces.append(face)
	var control := AiControl.new()
	assert_ok(control.set_mode("all", AiControl.AUTO))
	var runner := Kit.runner(s, faces)
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var read := func() -> Dictionary: return s.state
	var end := func() -> Result:
		ended += 1
		return runner.next_turn()
	var turns := AiTurnRunner.new(runner, read, send)
	turns.ask_shield = true  # as the DM's AI panel sets it
	return AiDirector.new(control, turns, read, end)


func _attack_kind() -> String:
	var lines := Kit.log_of(s, "attack")
	if lines.is_empty():
		return ""
	var fx: Variant = lines[lines.size() - 1].get("fx", {})
	return String((fx as Dictionary).get("kind", "")) if fx is Dictionary else ""


func _wizard() -> Dictionary:
	return Kit.named(s, "Sample Wizard")


func test_the_ai_waits_and_shield_turns_the_hit() -> void:
	assert_eq(CombatState.ac(s.state, _wizard()), 12)
	var d := _director(9)  # 9 + 5 = 14: a hit on AC 12 that AC 17 turns
	assert_eq(d.sync(), AiDirector.RUNNING)
	assert_ok(d.run_all())
	assert_eq(d.status, AiDirector.ASKING, "the turn waits for the hero's answer")
	assert_eq(String(d.question.get("kind", "")), "shield")
	assert_true(String(d.question.get("text", "")).contains("AC 12"), String(d.question.get("text", "")))
	assert_eq(Kit.log_of(s, "attack").size(), 0, "nothing has landed yet")
	assert_ok(d.tick())
	assert_eq(d.status, AiDirector.ASKING, "ticking doesn't skip the question")
	d.mode_changed()
	assert_eq(d.status, AiDirector.ASKING, "nor does a mode switch")
	assert_ok(d.answer(true))
	assert_eq(CombatState.ac(s.state, _wizard()), 17, "Shield is up")
	assert_eq(int((_wizard()["economy"] as Dictionary)["reaction"]), 0, "it took the reaction")
	assert_eq(Kit.log_of(s, "attack").size(), 1)
	assert_eq(_attack_kind(), "miss", "the hit became a miss")
	assert_false(d.answer(true).ok, "answered once")
	assert_ok(d.run_all())
	assert_eq(ended, 1, "the turn carries on and ends once")
	assert_eq(Kit.current_name(s), "Sample Wizard")


func test_take_the_hit_lets_it_land() -> void:
	var d := _director(9)
	d.sync()
	assert_ok(d.run_all())
	assert_eq(d.status, AiDirector.ASKING)
	assert_ok(d.answer(false))
	assert_eq(_attack_kind(), "hit")
	assert_eq(CombatState.ac(s.state, _wizard()), 12, "no Shield")
	assert_eq(int((_wizard()["economy"] as Dictionary)["reaction"]), 1, "the reaction is kept")
	assert_ok(d.run_all())
	assert_eq(ended, 1)


func test_a_hit_shield_cant_turn_never_asks() -> void:
	var d := _director(15)  # 15 + 5 = 20: still a hit against AC 17
	d.sync()
	assert_ok(d.run_all())
	assert_ne(d.status, AiDirector.ASKING)
	assert_true(d.question.is_empty())
	assert_eq(_attack_kind(), "hit")
	assert_eq(ended, 1)


func test_running_a_plan_without_a_screen_lets_the_hit_land() -> void:
	var faces: Array[int] = []
	for i in 40:
		faces.append(9)
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var read := func() -> Dictionary: return s.state
	var turns := AiTurnRunner.new(Kit.runner(s, faces), read, send)
	turns.ask_shield = true
	assert_ok(turns.run(MonsterBrain.plan(s.state, Kit.id_of(s, "Orc"), 3)))
	assert_eq(_attack_kind(), "hit", "nobody to ask: the hit lands")


func test_callers_that_cant_ask_get_the_hit_by_default() -> void:
	var faces: Array[int] = []
	for i in 40:
		faces.append(9)
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var read := func() -> Dictionary: return s.state
	var turns := AiTurnRunner.new(Kit.runner(s, faces), read, send)
	var plan := MonsterBrain.plan(s.state, Kit.id_of(s, "Orc"), 3)
	for i in (plan["steps"] as Array).size():
		var r := turns.run_step(plan, i)
		assert_ok(r)
		assert_false((r.value as Dictionary).has("ask"), "run_step alone never waits")
	assert_eq(_attack_kind(), "hit")

