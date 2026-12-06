extends TestCase
## The DM's Delete key and the table's Undo / Redo (the owner's request, 2026-12-06): Delete removes what the
## DM has selected (monsters and other tokens as one action, or the prop or trap they clicked), and Undo and
## Redo, by key or by the toolbar's buttons, step exactly one action, up to 25 back and forward.

const Kit := preload("res://tests/unit/test_table_kit.gd")

var holder: Node3D
var view: TableView
var store: StateStore


func before_each() -> void:
	store = Kit.store()
	assert_ok(Kit.blank_map(store))
	assert_ok(Kit.token(store, "gob1", [2.5, 2.5], {"name": "Goblin 1"}))
	assert_ok(Kit.token(store, "gob2", [3.5, 2.5], {"name": "Goblin 2"}))
	assert_ok(Kit.token(store, "hero", [5.5, 5.5], {"name": "Ayla", "owner": "p1"}))
	assert_ok(Kit.run(store, PropModule.CREATE, {"map": "m", "prop": {"id": "crate1", "def": "crate", "at": [7.5, 7.5]}}))
	assert_ok(Kit.run(store, TrapModule.SET, {"map": "m", "trap": {"id": "pit", "kind": "pit", "at": [8.5, 2.5]}}))
	holder = Node3D.new()
	tree.root.add_child(holder)
	view = _bind(holder, "dm", CommandContext.DM)


func after_each() -> void:
	if is_instance_valid(view):
		view.unbind()
	if is_instance_valid(holder):
		holder.queue_free()


func _bind(parent: Node, actor: String, role: StringName) -> TableView:
	var v := TableView.new()
	parent.add_child(v)
	v.bind(TableLink.local(store, actor, role))
	return v


func _has(coll: String, id: String) -> bool:
	return not TableData.item(Kit.map(store), coll, id).is_empty()


## A click with the select tool on board square `cell`, away from any token.
func _click(cell: Vector2) -> void:
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.position = Vector2(-5000, -5000)
	mb.pressed = true
	view.controller._press(cell, mb)
	mb.pressed = false
	view.controller._release(cell, mb)


func test_delete_removes_the_selected_monsters() -> void:
	view.select(["gob1", "gob2"] as Array[String])
	assert_true(view.controller.delete_selection())
	assert_false(_has("tokens", "gob1"))
	assert_false(_has("tokens", "gob2"))
	assert_true(_has("tokens", "hero"), "only the selection goes")
	assert_true(view.selected.is_empty())
	view.controller.undo()
	assert_true(_has("tokens", "gob2") and not _has("tokens", "gob1"), "each Undo brings one back, the last removed first")
	view.controller.undo()
	assert_true(_has("tokens", "gob1"))
	view.controller.undo(true)
	assert_false(_has("tokens", "gob1"), "Redo removes it again")


func test_the_dm_picks_a_prop_with_the_select_tool_and_deletes_it() -> void:
	assert_eq(view.controller.tool, TableController.SELECT)
	_click(Vector2(7.5, 7.5))
	assert_eq(view.controller.selected_prop, "crate1", "a click on the crate picks it")
	assert_true(view.controller.delete_selection())
	assert_false(_has(PropModule.COLL, "crate1"))
	assert_eq(view.controller.selected_prop, "")
	view.controller.undo()
	assert_true(_has(PropModule.COLL, "crate1"), "Undo puts the crate back")


func test_the_dm_deletes_a_trap_they_clicked() -> void:
	_click(Vector2(8.5, 2.5))
	assert_eq(view.controller.selected_trap, "pit")
	assert_true(view.controller.delete_selection())
	assert_false(_has(TrapModule.COLL, "pit"))
	view.controller.undo()
	assert_true(_has(TrapModule.COLL, "pit"))


func test_a_token_click_or_empty_floor_drops_the_picked_prop() -> void:
	_click(Vector2(7.5, 7.5))
	assert_eq(view.controller.selected_prop, "crate1")
	_click(Vector2(1.5, 8.5))
	assert_eq(view.controller.selected_prop, "", "empty floor")
	assert_false(view.controller.delete_selection(), "nothing picked: Delete does nothing")
	assert_true(_has(PropModule.COLL, "crate1"))


func test_players_cannot_delete() -> void:
	view.unbind()
	view.queue_free()
	view = _bind(holder, "p1", CommandContext.PLAYER)
	view.select(["hero"] as Array[String])
	assert_false(view.controller.delete_selection())
	assert_true(_has("tokens", "hero"))


func test_one_ctrl_z_undoes_exactly_one_step_and_stops_there() -> void:
	# As in the app: the table sits in a SubViewport, under App, whose own Ctrl+Z handler hears unhandled keys
	# after its children do. Before the fix the key reached both, so one press undid two steps at a hosted table.
	view.unbind()
	view.queue_free()
	var app_like := KeySpy.new()
	tree.root.add_child(app_like)
	var box := SubViewportContainer.new()
	box.stretch = true
	box.size = Vector2(320, 200)
	var vp := SubViewport.new()
	vp.handle_input_locally = true
	box.add_child(vp)
	app_like.add_child(box)
	view = _bind(vp, "dm", CommandContext.DM)
	await tree.process_frame
	var before := _undone()
	var ev := InputEventKey.new()
	ev.keycode = KEY_Z
	ev.physical_keycode = KEY_Z
	ev.ctrl_pressed = true
	ev.pressed = true
	tree.root.push_input(ev)
	assert_eq(_undone() - before, 1, "one press, one step")
	assert_eq(app_like.undos, 0, "the table handled it: App's Ctrl+Z handler never saw it")
	view.unbind()
	app_like.queue_free()  # and the table under it


func test_the_toolbar_buttons_follow_the_history() -> void:
	var bar := TableToolbar.new()
	tree.root.add_child(bar)
	bar.attach(view)
	await tree.process_frame
	assert_false(bar.undo_button.disabled)
	assert_true(bar.undo_button.tooltip_text.begins_with("Undo: "), bar.undo_button.tooltip_text)
	assert_true(bar.redo_button.disabled, "nothing undone yet")
	bar.undo_button.pressed.emit()
	assert_false(_has(TrapModule.COLL, "pit"), "the latest action (setting the trap) is undone")
	assert_true(_has("tokens", "hero"), "and only that one")
	assert_false(bar.redo_button.disabled)
	assert_true(bar.redo_button.tooltip_text.begins_with("Redo: "), bar.redo_button.tooltip_text)
	bar.redo_button.pressed.emit()
	assert_true(_has(TrapModule.COLL, "pit"))
	assert_true(bar.redo_button.disabled, "redone: nothing left to redo")
	print("TOOLBAR min width with Undo and Redo: %.0f" % bar.get_combined_minimum_size().x)
	bar.queue_free()


## How many of the table's actions are undone right now.
func _undone() -> int:
	var n := 0
	for t: Dictionary in store.transactions():
		if bool(t["undone"]):
			n += 1
	return n


## Stands in for App: counts Ctrl+Z presses that reach the window's own unhandled input.
class KeySpy extends Node:
	var undos := 0

	func _unhandled_input(e: InputEvent) -> void:
		if e is InputEventKey and e.is_pressed() and InputMap.has_action(&"lantern_undo") and e.is_action_pressed(&"lantern_undo", false, false):
			undos += 1
