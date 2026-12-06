extends TestCase
## Three small fixes from QA's area walks and UI sweep (2026-12-06):
##  - the DM's Table panel tucks away to a small tab (it covered the left of the map) and comes back;
##  - the "You are now in" banner is short-lived and small (it sat over the DM's view of the map);
##  - the Characters screen's menu buttons (Rest, Starter) can be reached by keyboard and controller.

var _made: Array[Node] = []
var _motion: Variant = false


func before_each() -> void:
	_motion = Settings.get_value("access/reduce_motion")
	Settings.set_value("access/reduce_motion", false)


func after_each() -> void:
	for n in _made:
		if is_instance_valid(n):
			if n.has_method(&"on_exit"):
				n.call(&"on_exit")
			n.queue_free()
	_made.clear()
	Settings.set_value("access/reduce_motion", _motion)
	await wait_frames(2)


func _table() -> GameTableScreen:
	var t := GameTableScreen.new()
	tree.root.add_child(t)
	_made.append(t)
	t.on_enter()
	return t


func test_the_dm_panel_tucks_away_to_a_tab_and_comes_back() -> void:
	var t := _table()
	await wait_frames(3)
	assert_true(t.dm_panel.visible, "the practice table's DM tools are showing")
	assert_false(t.dm_tab.visible, "no tab while the panel is out")
	assert_not_null(t.dm_fold, "the panel has a fold button")
	assert_eq(t.dm_fold.focus_mode, Control.FOCUS_ALL, "reachable by Tab and the controller")
	assert_true(t.dm_fold.tooltip_text.length() > 10, "it says what it does")
	var beside := t.left_column.offset_left
	t.dm_fold.pressed.emit()
	await wait_frames(2)
	assert_false(t.dm_panel.visible, "the panel is tucked away")
	assert_true(t.dm_tab.visible, "a tab is left to bring it back")
	assert_eq(t.dm_tab.focus_mode, Control.FOCUS_ALL)
	assert_true(t.dm_tab.has_focus(), "focus moves to the tab (the fold button just went)")
	assert_true(t.left_column.offset_left < beside, "the turns and chat column no longer leaves room for the panel")
	assert_true(t.left_column.offset_top >= t.dm_tab.position.y + t.dm_tab.get_combined_minimum_size().y, "and starts below the tab")
	t.dm_tab.pressed.emit()
	await wait_frames(2)
	assert_true(t.dm_panel.visible, "the tab brings it back")
	assert_false(t.dm_tab.visible)
	assert_almost(t.left_column.offset_left, beside, 0.5, "the column makes room again")
	assert_almost(t.left_column.offset_top, GameTableScreen.LEFT_COLUMN_TOP, 0.01, "and goes back up")
	assert_true(t.dm_fold.is_visible_in_tree(), "the fold button is there again")


func test_a_refresh_keeps_the_panel_tucked_away() -> void:
	var t := _table()
	await wait_frames(3)
	t._set_dm_collapsed(true)
	t._refresh_dm_panel()
	await wait_frames(2)
	assert_false(t.dm_panel.visible, "the table's own refreshes (a new map, a request) don't pop it back out")
	assert_true(t.dm_tab.visible)
	t._set_dm_collapsed(false)
	assert_true(t.dm_panel.visible)


func test_the_place_banner_is_short_lived_and_small() -> void:
	var host := Control.new()
	host.size = Vector2(1366, 768)
	tree.root.add_child(host)
	_made.append(host)
	var b := PlaceBanner.new()
	host.add_child(b)
	b.show_place("The Great Hall")
	await wait_frames(30)
	assert_true(b.lifetime() <= 3.0, "gone within three seconds (%.2f)" % b.lifetime())
	var card: Control = b.get_node("Card")
	assert_true(card.size.y <= 80.0, "a slim card (%.0f px tall)" % card.size.y)
	assert_true(card.size.x <= PlaceBanner.MAX_WIDTH + 0.5, "and not wide (%.0f px)" % card.size.x)
	assert_true(card.position.y + card.size.y <= 130.0, "so it stays near the top edge (%.0f px down)" % (card.position.y + card.size.y))


func test_the_characters_menu_buttons_can_be_focused() -> void:
	var session := CharacterSession.new("dm", CommandContext.DM)
	var link := SheetLink.new()
	link.use_session(session)
	var scr := CharactersScreen.new()
	scr.params = {"link": link}
	tree.root.add_child(scr)
	_made.append(scr)
	scr.on_enter()
	await wait_frames(3)
	var menus := scr.find_children("*", "MenuButton", true, false)
	assert_true(menus.size() >= 1, "the Rest menu is on the screen")
	for m: Node in menus:
		assert_eq((m as MenuButton).focus_mode, Control.FOCUS_ALL, "%s can be reached without a mouse" % (m as MenuButton).text)
