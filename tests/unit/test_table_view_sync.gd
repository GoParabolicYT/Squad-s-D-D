extends TestCase
## What a player's board pays per state change (QA PERF-009: 22-48 ms per chat message): changes outside the
## board's roots cost nothing, and the fog and the visible tokens are only worked out again when the
## player's sight can have changed.

const Kit := preload("res://tests/unit/test_table_kit.gd")

var holder: Node3D
var s: StateStore
var view: TableView


func before_each() -> void:
	holder = Node3D.new()
	tree.root.add_child(holder)
	s = Kit.store()
	assert_ok(Kit.blank_map(s, "dark", 20, 14))
	assert_ok(Kit.wall(s, "w1", [6, 0], [6, 9]))
	assert_ok(Kit.token(s, "mine", [2.5, 2.5], {"owner": "p1", "vision": {"darkvision": 60}}))
	assert_ok(Kit.token(s, "theirs", [3.5, 5.5], {"owner": "p2", "vision": {"darkvision": 60}}))
	assert_ok(Kit.token(s, "goblin", [10.5, 5.5], {}))
	view = TableView.new()
	holder.add_child(view)
	view.bind(TableLink.local(s, "p1", CommandContext.PLAYER))


func after_each() -> void:
	view.unbind()
	holder.queue_free()


func test_changes_off_the_board_cost_no_sync() -> void:
	view._on_changed("chat/messages")
	view._on_changed("presence")
	assert_false(view._dirty, "chat and presence don't touch the board")
	view._on_changed("table/maps/m")
	assert_true(view._dirty)


func test_the_fog_is_redrawn_only_when_sight_changes() -> void:
	var fog0 := view.fog.redraws
	var vis0 := view.vision_queries
	# the DM moves a goblin behind the wall: the fog stays, the visible tokens are checked again
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "goblin", "path": [[11.5, 5.5]]}))
	view._sync()
	assert_eq(view.fog.redraws, fog0, "the goblin isn't one of my eyes")
	assert_eq(view.vision_queries, vis0 + 1)
	view._sync()
	assert_eq(view.vision_queries, vis0 + 1, "nothing changed: nothing worked out")
	# my own mini moves: both
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "mine", "path": [[3.5, 2.5]]}, "p1", Kit.PLAYER))
	view._sync()
	assert_eq(view.fog.redraws, fog0 + 1, "I see from somewhere else")
	assert_eq(view.vision_queries, vis0 + 2)
	# a light comes on: the room changed
	assert_ok(Kit.run(s, WallModule.LIGHT_CREATE, {"map": "m", "light": {"id": "l", "x": 4.5, "y": 4.5, "bright": 10, "dim": 20}}))
	view._sync()
	assert_eq(view.fog.redraws, fog0 + 2)


func test_what_the_player_sees_is_still_right() -> void:
	view._sync()
	assert_false(view.visible_tokens.has("goblin"), "behind the wall in the dark")
	assert_ok(Kit.run(s, TableModule.MAP_UPDATE, {"map": "m", "patch": {"ambient": "bright"}}))
	assert_ok(Kit.run(s, WallModule.DELETE, {"map": "m", "ids": ["w1"]}))
	view._sync()
	assert_true(view.visible_tokens.has("goblin"), "the wall is gone and the room is lit")
