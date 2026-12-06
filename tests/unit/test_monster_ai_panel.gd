extends TestCase
## The DM's enemy-AI panel (ui/screens/combat/ai_turn_panel.gd): shows the battle's mode and the current
## enemy's plan, one click switches a creature's mode, Run plays the turn, and players never see any of it.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var panel: AiTurnPanel


func before_each() -> void:
	AiProfiles.set_private({})
	s = Kit.store()
	Kit.pc(s, "Fighter", "p1")
	Kit.map(s)
	Kit.token(s, "ghoul", [2.5, 6.5], {"name": "Ghoul"})
	Kit.token(s, "hero", [2.5, 2.5], {"name": "Fighter", "owner": "p1"})
	var g := CombatRunner.token_spec(s.state, "m", "ghoul")
	g["init"] = 20
	var h := CombatRunner.token_spec(s.state, "m", "hero")
	h["init"] = 10
	assert_ok(Kit.start(s, [g, h]))


func after_each() -> void:
	if panel != null and is_instance_valid(panel):
		panel.queue_free()
	panel = null


func _link(who: Dictionary, faces: Array[int] = []) -> CombatLink:
	var role := Kit.DM if String(who.get("role", "")) == "dm" else Kit.PLAYER
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload, String(who["id"]), role)
	return CombatLink.new(s, send, who, CombatDice.scripted(faces))


static func _texts(root: Node) -> String:
	var out := PackedStringArray()
	for n: Node in root.find_children("*", "", true, false):
		if n is Label:
			out.append((n as Label).text)
		elif n is Button:
			out.append((n as Button).text)
	return "\n".join(out)


func test_the_dm_sees_the_suggestion_and_can_run_it() -> void:
	panel = AiTurnPanel.new(_link({"id": "dm", "role": "dm"}, [15, 2, 2, 19, 19]))
	tree.root.add_child(panel)
	await wait_frames(2)
	assert_true(panel.visible)
	assert_not_null(panel.find_child("BattleMode", true, false), "the battle's mode picker")
	var words := _texts(panel)
	assert_true(words.contains("Suggestion ready"), "Suggest is the default")
	assert_true(words.contains("Ghoul"))
	var run := panel.find_child("AiRun", true, false) as Button
	assert_not_null(run)
	run.pressed.emit()
	assert_ok(panel.director.run_all())
	await wait_frames(2)
	assert_eq(Kit.log_of(s, "attack").size(), 1, "the ghoul attacked")
	assert_eq(Kit.current_name(s), "Fighter", "and its turn ended")


func test_one_click_switches_a_creature_and_survives_a_rebuild() -> void:
	var l := _link({"id": "dm", "role": "dm"})
	panel = AiTurnPanel.new(l)
	tree.root.add_child(panel)
	await wait_frames(2)
	var manual := panel.find_child("Mode_manual_now", true, false) as Button
	assert_not_null(manual, "a Manual button on the current enemy's row")
	manual.pressed.emit()
	await wait_frames(2)
	var ghoul := Kit.named(s, "Ghoul")
	assert_eq(panel.control.mode_for(ghoul), AiControl.MANUAL)
	assert_eq(panel.director.status, AiDirector.MANUAL)
	assert_true(_texts(panel).contains("Manual"))
	panel.queue_free()
	panel = AiTurnPanel.new(l)
	tree.root.add_child(panel)
	await wait_frames(2)
	assert_eq(panel.control.mode_for(ghoul), AiControl.MANUAL, "the screen rebuilding keeps the DM's choice")
	assert_eq(Kit.log_of(s, "attack").size(), 0, "manual: the AI never acted")


func test_players_never_see_the_ai() -> void:
	panel = AiTurnPanel.new(_link({"id": "p1", "role": "player"}))
	tree.root.add_child(panel)
	await wait_frames(2)
	assert_false(panel.visible, "hidden from players")
	assert_eq(_texts(panel), "", "and nothing built for them")
	assert_eq(Kit.log_of(s, "attack").size(), 0)
