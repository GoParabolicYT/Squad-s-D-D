extends TestCase
## The DM's enemy-AI panel (ui/screens/combat/ai_turn_panel.gd): shows the battle's mode and the current
## enemy's plan, one click switches a creature's mode, Run plays the turn, and players never see any of it.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var panel: AiTurnPanel


const MODES_FILE := "user://test_monster_ai_modes.json"


func before_each() -> void:
	AiProfiles.set_private({})
	AiTurnPanel.modes_path = MODES_FILE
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
	if FileAccess.file_exists(MODES_FILE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(MODES_FILE))
	AiTurnPanel.modes_path = "user://ai_modes.json"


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


static func _button(root: Node, text: String) -> Button:
	for n: Node in root.find_children("*", "Button", true, false):
		if (n as Button).text == text:
			return n as Button
	return null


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


func test_the_action_tree_switches_modes() -> void:
	panel = AiTurnPanel.new(_link({"id": "dm", "role": "dm"}))
	tree.root.add_child(panel)
	await wait_frames(2)
	var cat := Actions.catalog()
	var ctx := {"role": "dm", "fight": true}
	for path: String in ["Battle/Enemy AI: Auto, Suggest or Manual", "Battle/Enemy AI: every enemy on Auto", "Battle/Enemy AI: every enemy on Suggest",
			"Battle/Enemy AI: every enemy by hand (Manual)", "Battle/Enemy AI: take this enemy by hand", "Battle/Enemy AI: let the AI play this enemy",
			"Battle/Enemy AI: hold this turn", "Battle/Enemy AI: pause or resume"]:
		assert_true(cat.has(path), "%s is in the action tree" % path)
		var a := cat.find(path)
		assert_ne(String(a.get("tooltip", "")), "", "%s has a tooltip" % path)
		assert_eq(String(a.get("status", "")), "ready")
		assert_eq(String(a.get("roles", "")), "dm", "DM only")
	panel.control.step_delay_ms = 100000  # no timer step during the test
	var ghoul := Kit.named(s, "Ghoul")
	assert_ok(cat.run("Battle/Enemy AI: take this enemy by hand", ctx))
	assert_eq(panel.control.mode_for(ghoul), AiControl.MANUAL, "the enemy whose turn it is goes Manual")
	assert_ok(cat.run("Battle/Enemy AI: every enemy by hand (Manual)", ctx))
	assert_eq(panel.control.battle_mode(), AiControl.MANUAL)
	assert_ok(cat.run("Battle/Enemy AI: let the AI play this enemy", ctx))
	assert_eq(panel.control.mode_for(ghoul), AiControl.AUTO)
	assert_false(cat.run("Battle/Enemy AI: every enemy on Auto", {"role": "player", "fight": true}).ok, "players can't")
	assert_eq(Kit.log_of(s, "attack").size(), 0)


func test_follow_battle_really_follows_the_battle() -> void:
	panel = AiTurnPanel.new(_link({"id": "dm", "role": "dm"}))
	tree.root.add_child(panel)
	await wait_frames(2)
	panel.control.step_delay_ms = 100000
	var ghoul := Kit.named(s, "Ghoul")
	assert_ok(panel.control.set_mode("m:ghoul", AiControl.MANUAL))
	panel.director.mode_changed()
	panel.on_turn_started()
	await wait_frames(2)
	assert_eq(panel.control.mode_source(ghoul), "kind", "every ghoul set to Manual")
	var follow := _button(panel, "Follow battle")
	assert_not_null(follow)
	follow.pressed.emit()
	await wait_frames(2)
	assert_eq(panel.control.mode_source(ghoul), "battle", "Follow battle drops the setting the mode came from")
	assert_eq(panel.control.mode_for(ghoul), AiControl.SUGGEST)
	assert_null(_button(panel, "Follow battle"), "and the button goes")


func test_the_lair_row_has_no_mode_buttons() -> void:
	panel = AiTurnPanel.new(_link({"id": "dm", "role": "dm"}))
	tree.root.add_child(panel)
	await wait_frames(2)
	var row := panel._mode_row({"id": "lair", "name": "Lair", "lair": true}, false)
	assert_eq(row.find_children("*", "Button", true, false).size(), 0, "the lair is always the DM's: nothing to switch")
	assert_true(_texts(row).contains("lair actions"))
	row.free()


func test_the_modes_survive_a_restart() -> void:
	var l := _link({"id": "dm", "role": "dm"})
	panel = AiTurnPanel.new(l)
	tree.root.add_child(panel)
	await wait_frames(2)
	panel.control.step_delay_ms = 100000
	(panel.find_child("Mode_manual_now", true, false) as Button).pressed.emit()
	await wait_frames(2)
	assert_true(FileAccess.file_exists(MODES_FILE), "kept on the DM's PC")
	panel.queue_free()
	panel = null
	AiTurnPanel._shared.erase(s.get_instance_id())  # a restart: nothing in memory any more
	panel = AiTurnPanel.new(l)
	tree.root.add_child(panel)
	await wait_frames(2)
	assert_eq(panel.control.mode_for(Kit.named(s, "Ghoul")), AiControl.MANUAL, "this fight's modes come back")
	assert_eq(Kit.log_of(s, "attack").size(), 0)
