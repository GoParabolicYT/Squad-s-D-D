extends TestCase
## The DM command center (Phase 9.2) with the placeholder sample campaign and an in-process lobby: every
## panel builds without an engine error, layouts switch and round-trip, panels close and pop out, and the
## Session and Safety panels change the lobby's phase and Lines & Veils (the lobby owns them).

var store: StateStore
var lobby: TableLobby
var link: StoryLink


func _setup_table(played: bool = true) -> void:
	store = StorySample.store()
	if played:
		StorySample.play_session(store)
	lobby = TableLobby.new()
	lobby.add_dm("Test DM")
	link = StoryLink.new(store, _send, {"id": "dm", "role": "dm"})
	link.lobby_send = _lobby_send
	link.set_lobby(lobby.view_for(TableLobby.DM_CLIENT))


func _send(type: StringName, payload: Dictionary) -> Result:
	return StorySample.run(store, type, payload, 1_700_000_500_000)


func _lobby_send(op: String, args: Dictionary) -> Result:
	var r := lobby.handle(TableLobby.DM_CLIENT, op, args)
	link.set_lobby(lobby.view_for(TableLobby.DM_CLIENT))
	return r


func _center(layout: String = "Live") -> DmCommandCenter:
	var c := DmCommandCenter.new()
	c.params = {"link": link, "layout": layout, "persist": false}
	tree.root.add_child(c)
	c.on_enter()
	return c


func _close(c: Node) -> void:
	c.queue_free()
	await wait_frames(2)


func test_every_panel_builds() -> void:
	_setup_table()
	var c := _center()
	await wait_frames(2)
	for id: StringName in DmPanelRegistry.ids():
		c.dock.open_panel(id)
		await wait_frames(1)
		assert_true(c.dock.is_open(id), "%s opens" % id)
		var p := c.dock.panel(id)
		assert_not_null(p, "%s has a panel" % id)
		if p != null:
			assert_true(p.get_child_count() > 0, "%s built its controls" % id)
			assert_eq(p.title, DmPanelRegistry.title_of(id))
	await _close(c)


func test_layouts_switch_and_round_trip() -> void:
	_setup_table()
	var c := _center("Laptop")
	await wait_frames(1)
	var wanted := DmLayouts.panel_ids(DmLayouts.builtin()["Laptop"])
	var open := c.dock.open_ids().map(func(id: StringName) -> String: return String(id))
	for id: String in wanted:
		assert_has(open, id)
	assert_eq(open.size(), wanted.size(), "only the layout's panels are open")
	var saved := c.dock.to_layout()
	assert_true(DmLayouts.is_layout(saved))
	assert_true(c.use_layout("Prep"))
	await wait_frames(1)
	assert_eq(c.dock.open_ids().size(), DmLayouts.panel_ids(DmLayouts.builtin()["Prep"]).size())
	c.dock.apply_layout(saved)
	await wait_frames(1)
	assert_eq(c.dock.to_layout()["columns"], saved["columns"], "a saved layout comes back the same")
	assert_false(c.use_layout("No such layout"))
	c.save_layout_as("My table")
	assert_true((c._user["saved"] as Dictionary).has("My table"))
	assert_has(DmLayouts.names(c._user), "My table")
	await _close(c)


func test_close_and_pop_out() -> void:
	_setup_table()
	var c := _center()
	await wait_frames(1)
	c.dock.close_panel(&"notes")
	assert_false(c.dock.is_open(&"notes"))
	c.dock.pop_out(&"calendar")
	await wait_frames(1)
	assert_true(c.dock.is_popped(&"calendar"))
	assert_has(c.dock.to_layout()["popped"], "calendar")
	c.dock._dock_back(&"calendar", true)
	await wait_frames(1)
	assert_false(c.dock.is_popped(&"calendar"))
	assert_true(c.dock.is_open(&"calendar"), "a closed window docks the panel again")
	c.dock.move_to_column(&"calendar", 0)
	await wait_frames(1)
	assert_true(c.dock.is_open(&"calendar"))
	await _close(c)


func test_session_panel_drives_the_lobby() -> void:
	_setup_table()
	var c := _center()
	await wait_frames(1)
	var panel := c.dock.panel(&"session") as SessionPanel
	assert_eq(link.phase(), "lobby")
	panel._begin("Under the Toll Bridge")
	assert_eq(SessionModule.current_number(store.state), 2, "session 2 begins")
	assert_eq(link.phase(), "playing", "and the lobby moves to playing")
	assert_ok(link.lobby_request("take_break", {"minutes": 5}))
	await wait_frames(2)
	assert_eq(link.phase(), "break")
	panel._end(150)
	var rec := SessionModule.record(store.state, 2)
	assert_true(int(rec.get("end_seq", 0)) > 0, "the session ended")
	assert_eq(int(rec.get("xp", 0)), 150)
	assert_eq(link.phase(), "lobby", "ending the session goes back to the lobby")
	await _close(c)


func test_session_panel_without_a_lobby() -> void:
	_setup_table(false)
	link.lobby_send = Callable()
	link.set_lobby({})
	var c := _center()
	await wait_frames(1)
	var panel := c.dock.panel(&"session") as SessionPanel
	panel._begin("")
	assert_eq(SessionModule.current_number(store.state), 1, "the record works without a lobby")
	await _close(c)


func test_safety_panel_keeps_lines_and_veils_in_the_lobby() -> void:
	_setup_table()
	var c := _center()
	await wait_frames(1)
	c.dock.open_panel(&"safety")
	await wait_frames(1)
	var panel := c.dock.panel(&"safety") as SafetyPanel
	panel._add("safety/lines", "Placeholder line")
	panel._add("safety/veils", "Placeholder veil")
	assert_has(lobby.setup["safety/lines"], "Placeholder line")
	assert_has(lobby.setup["safety/veils"], "Placeholder veil")
	panel._remove("safety/lines", "Placeholder line")
	assert_false((lobby.setup["safety/lines"] as Array).has("Placeholder line"))
	assert_ok(link.request(SessionModule.ZERO, {"item": "tone", "note": "A placeholder note from the UI test"}))
	await wait_frames(2)
	assert_false(c._xbadge.visible)
	lobby.handle(TableLobby.DM_CLIENT, "x_card", {})
	link.set_lobby(lobby.view_for(TableLobby.DM_CLIENT))
	assert_true(c._xbadge.visible, "a tap shows the X-card badge, with no name")
	assert_false(c._xbadge.text.contains("Test DM"))
	await _close(c)


func test_view_as_player_is_read_only_and_filtered() -> void:
	_setup_table()
	var c := _center()
	await wait_frames(1)
	var preview := c.preview_link("ana")
	assert_false(preview.is_dm())
	assert_err(preview.request(QuestModule.CREATE, {"title": "Nope"}), &"preview")
	var quests := QuestModule.all(preview.state())
	assert_false(quests.has("q_secret"), "a secret quest stays out of the preview")
	assert_false(quests.has("q_debt"), "another player's personal quest stays out")
	await _close(c)


func test_user_layouts_file_round_trip() -> void:
	var path := AppPaths.root() + "test_dm_layouts.json"
	var data := {"version": 1, "current": "Mine", "last": DmLayouts.builtin()["Live"], "saved": {"Mine": DmLayouts.builtin()["Laptop"], "Broken": {"columns": []}}}
	assert_ok(DmLayouts.save_user(data, path))
	var back := DmLayouts.load_user(path)
	assert_eq(back["current"], "Mine")
	assert_true((back["saved"] as Dictionary).has("Mine"))
	assert_false((back["saved"] as Dictionary).has("Broken"), "a broken layout is dropped")
	assert_eq(DmLayouts.find("Mine", back)["columns"], DmLayouts.builtin()["Laptop"]["columns"])
	DirAccess.remove_absolute(path)
	assert_eq((DmLayouts.load_user(path)["saved"] as Dictionary).size(), 0, "no file: nothing saved")
