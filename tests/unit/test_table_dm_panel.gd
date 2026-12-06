extends TestCase
## The DM's Table panel (ui_table #8, P1 after the 1080p tour at 150 %): it scrolls when its tools are taller
## than the room, starts below the toolbar and ends above the bottom bar, and is exactly as tall as its tools
## otherwise (a bare scroll container would collapse it to nothing).

var screen: TableScreen


func before_each() -> void:
	screen = TableScreen.new()
	tree.root.add_child(screen)
	screen.on_enter()


func after_each() -> void:
	screen.on_exit()
	screen.queue_free()


func _height() -> float:
	return screen.size.y if screen.size.y > 0.0 else screen.get_viewport_rect().size.y


func test_the_panel_scrolls_and_keeps_its_height() -> void:
	await wait_frames(3)
	assert_not_null(screen.dm_scroll)
	assert_eq(screen.dm_box.get_parent(), screen.dm_scroll, "the tools sit in the scroll")
	var tools := screen.dm_box.get_combined_minimum_size().y
	var shown := screen.dm_scroll.custom_minimum_size.y
	assert_true(shown > 100.0, "not collapsed (%.0f px)" % shown)
	assert_true(shown <= tools + 0.5, "never taller than its tools")
	assert_true(screen.dm_panel.offset_top >= screen.dm_panel_top() - 0.5, "below the toolbar")
	assert_true(screen.dm_panel.offset_bottom <= _height() - TableScreen.DM_PANEL_BOTTOM + 0.5 or shown <= 120.5,
		"above the bottom bar (%.0f of %.0f px)" % [screen.dm_panel.offset_bottom, _height()])


func test_a_short_window_scrolls_instead_of_running_off() -> void:
	await wait_frames(2)
	screen.size = Vector2(1280, 520)
	screen._fit_dm_scroll()
	var tools := screen.dm_box.get_combined_minimum_size().y
	var shown := screen.dm_scroll.custom_minimum_size.y
	if tools > shown + 1.0:
		assert_true(screen.dm_panel.offset_top >= screen.dm_panel_top() - 0.5, "the top stays on screen")
		assert_true(screen.dm_panel.offset_bottom <= 520.0 - TableScreen.DM_PANEL_BOTTOM + 0.5 or shown <= 120.5, "and so does the bottom")
	else:
		assert_true(shown >= tools - 0.5, "it all fits: no scrolling needed")
