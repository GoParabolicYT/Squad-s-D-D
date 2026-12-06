extends TestCase
## QO-001, a token's pose: what an enemy is doing when the scene opens (asleep, sitting, feeding, drawing a
## bow...). The DM and scene data set it, it undoes, players see it, the mini plays that clip or falls back
## to idle, and it stands ready once a fight is on.

const Kit := preload("res://tests/unit/test_table_kit.gd")

var s: StateStore
var holder: Node3D


func before_each() -> void:
	s = Kit.store()
	assert_ok(Kit.blank_map(s))
	assert_ok(Kit.token(s, "gob", [4.5, 4.5], {"pose": "sleep"}))
	holder = Node3D.new()
	tree.root.add_child(holder)


func after_each() -> void:
	holder.queue_free()


func test_scene_data_and_the_dm_set_it_and_undo_restores() -> void:
	assert_eq(String(Kit.tok(s, "gob")["pose"]), "sleep", "from the scene data")
	assert_ok(Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "gob", "patch": {"pose": "feed"}}))
	assert_eq(String(Kit.tok(s, "gob")["pose"]), "feed")
	assert_ok(Kit.run(s, StateStore.UNDO, {}))
	assert_eq(String(Kit.tok(s, "gob")["pose"]), "sleep", "undo")
	assert_ok(Kit.token(s, "mine", [1.5, 1.5], {"owner": "p1"}))
	assert_err(Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "mine", "patch": {"pose": "sleep"}}, "p1", Kit.PLAYER), &"dm_only")


func test_players_see_the_pose() -> void:
	assert_ok(Kit.token(s, "mine", [3.5, 4.5], {"owner": "p1"}))
	var t := Visibility.project_table(s.state, {"id": "p1", "role": Visibility.PLAYER})
	var m: Dictionary = (t.get("maps", {}) as Dictionary).get("m", {})
	assert_eq(String(((m.get("tokens", {}) as Dictionary).get("gob", {}) as Dictionary).get("pose", "")), "sleep")


func test_the_mini_lies_down_asleep_and_stands_ready_in_a_fight() -> void:
	var tv := TokenView.new()
	holder.add_child(tv)
	tv.setup(Kit.tok(s, "gob"), TableGrid.default_grid(), null)
	assert_eq(tv.pose, "sleep")
	assert_true(bool(tv._rest()[1]), "no sleep clip on a pawn: it lies on its back")
	tv.set_in_fight(true)
	assert_false(bool(tv._rest()[1]), "a fight is on: it's up")
	tv.set_in_fight(false)
	assert_true(bool(tv._rest()[1]))
	assert_has(tv.pose_choices(), "draw_bow")
	assert_has(tv.pose_choices(), "")


func test_poses_without_a_clip_fall_back() -> void:
	assert_eq(String(TokenRig.POSE_FALLBACK["crouch_idle"]), "crouch")
	assert_eq(String(TokenRig.POSE_FALLBACK["sit_throne"]), "sit_idle")
	assert_eq(String(TokenRig.POSE_FALLBACK["feed"]), "crouch_idle")


func test_the_board_wakes_combatants_when_a_fight_is_on() -> void:
	var view := TableView.new()
	holder.add_child(view)
	view.bind(TableLink.local(s, "dm", CommandContext.DM))
	var tv := view.tokens["gob"] as TokenView
	assert_false(tv.in_fight)
	s.state["combat"] = {"active": true, "combatants": {"c1": {"token": {"map": "m", "id": "gob"}}}}
	view._sync()
	assert_true(tv.in_fight, "a combatant in a fight that's on")
	s.state["combat"] = {"active": false, "combatants": {}}
	view._sync()
	assert_false(tv.in_fight)
	view.unbind()


func test_the_dms_token_panel_has_a_pose_list() -> void:
	var screen := TableScreen.new()
	tree.root.add_child(screen)
	screen.on_enter()
	var v := screen.view
	assert_ok(v.request(TokenModule.CREATE, {"map": v.map_id, "token": {"id": "gob2", "name": "Goblin", "at": [2.5, 2.5], "pose": "sleep"}}))
	v._sync()
	screen._on_selection(["gob2"] as Array[String])
	var pick := screen.context_box.find_child("PosePick", true, false) as OptionButton
	assert_not_null(pick, "the DM's pose list")
	if pick != null:
		assert_eq(String(pick.get_item_metadata(pick.selected)), "sleep")
	assert_ok(screen.set_pose("gob2", "feed"))
	assert_eq(String(TableData.token(v.state(), v.map_id, "gob2")["pose"]), "feed")
	screen.on_exit()
	screen.queue_free()
