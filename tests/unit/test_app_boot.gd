extends TestCase
## The whole app, booted for real (res://ui/app.tscn): start-up, the main menu, every screen, and a full
## round on the demo table (host, change, undo, a test player's refusal, leave).

const BOOT_TIMEOUT_FRAMES := 120

var app: App


func before_each() -> void:
	app = (load("res://ui/app.tscn") as PackedScene).instantiate() as App
	tree.root.add_child(app)
	for i in range(BOOT_TIMEOUT_FRAMES):
		if app.booted:
			break
		await wait_frames()


func after_each() -> void:
	Net.stop()
	Store.close()
	app.queue_free()
	await wait_frames(3)
	tree.root.theme = null  # only once nothing uses its fonts any more


func _settle(frames: int = 4) -> void:
	await wait_frames(frames)


func test_the_app_boots_to_the_main_menu() -> void:
	assert_true(app.booted, "booted within %d frames" % BOOT_TIMEOUT_FRAMES)
	assert_eq(app.router.current_id(), &"menu")
	assert_not_null(tree.root.theme, "the theme is set on the window, so tooltips and popups get it too")
	assert_true(Log.ready_msec > 0, "cold-start time recorded")
	var menu := app.router.current() as MainMenu
	assert_not_null(menu)
	if menu != null:
		assert_true(menu.join_tile.tooltip_text.contains("Paste"), "Join says what to do with the code")
		assert_eq(menu.default_focus(), menu.host_tile)


func test_every_menu_choice_opens_a_screen_and_esc_comes_back() -> void:
	for id: StringName in [&"join", &"settings", &"characters", &"content"]:
		Bus.go(id)
		await _settle()
		assert_eq(app.router.current_id(), id)
		Bus.back()
		await _settle()
		assert_eq(app.router.current_id(), &"menu", "back from %s" % id)


func test_the_settings_screen_has_a_tab_per_section_and_about() -> void:
	Bus.go(&"settings")
	await _settle()
	var s := app.router.current() as SettingsScreen
	assert_not_null(s)
	if s == null:
		return
	var names: Array[String] = []
	for child in s.tabs.get_children():
		names.append(String(child.name))
	var expected: Array[String] = []
	for section in SettingsSchema.sections():
		expected.append(section)
	expected.append("About")
	assert_eq(names, expected)


func test_a_full_round_at_the_demo_table() -> void:
	Bus.go(&"counter_demo")
	await _settle(6)
	var t := app.router.current() as TableDemo
	assert_not_null(t)
	if t == null:
		return
	assert_true(Net.is_hosting())
	assert_true(Store.is_open(), "the DM's own seat joined over the loopback")
	assert_eq(t.code_label.text.length(), 19, "a join code is shown")

	t._add(5)
	await _settle()
	assert_eq(int(Store.value(CounterModule.PATH)), 5)
	assert_eq(t.counter.text, "5")
	assert_eq(t.counter.tooltip_text, "Counter 5 = 0 start + 5 DM")
	assert_true(t.undo_button.text.begins_with("Undo: Added 5"), t.undo_button.text)

	t._undo()
	await _settle()
	assert_eq(int(Store.value(CounterModule.PATH)), 0)
	assert_true(t.redo_button.text.begins_with("Redo: "))

	t.set_test_player(true)
	await _settle()
	assert_eq(Net.host.people().size(), 2, "the DM and Avander")
	var refusals := [0]
	var count_refusals := func(text: String, _k: StringName, _l: String, _a: Callable) -> void:
		if text.begins_with("Avander was refused"):
			refusals[0] += 1
	Bus.toast_requested.connect(count_refusals)
	t._test_set()
	await _settle()
	Bus.toast_requested.disconnect(count_refusals)
	assert_eq(int(refusals[0]), 1, "a player can't set the counter, and is told why")
	t._test_add()
	await _settle()
	assert_eq(int(Store.value(CounterModule.PATH)), 1)
	assert_true(t.test_view.text.contains("1"), "Avander's screen agrees")

	assert_true(t.handle_back(), "leaving asks first")
	var dialogs := tree.get_nodes_in_group(Modal.OPEN_GROUP)
	assert_eq(dialogs.size(), 1)
	if dialogs.size() == 1:
		var d := dialogs[0] as ConfirmDialog
		d.confirm_button.pressed.emit()
	await _settle(6)
	assert_eq(app.router.current_id(), &"menu")
	assert_false(Net.is_hosting(), "the table closed")


func test_a_dm_hosts_from_the_setup_screen_and_runs_the_lobby() -> void:
	Bus.go(&"host")
	await _settle()
	var setup := app.router.current() as HostSetupScreen
	assert_not_null(setup)
	if setup == null:
		return
	assert_eq(setup.tabs.get_tab_count(), TableSetup.SECTIONS.size(), "a tab per section")
	setup.load_preset(TableSetup.PRESET_OUR_CAMPAIGN)
	assert_true(bool(setup.values["campaign/influence"]), "our campaign's systems start switched on")
	setup.values["connection/address"] = "this_pc"
	setup.values["connection/port"] = 24996
	setup.host_now()
	await _settle(2)
	if not Vault.is_open():
		var ask := tree.get_nodes_in_group(Modal.OPEN_GROUP)
		assert_eq(ask.size(), 1, "with no campaign open, hosting first offers to pick one")
		if ask.size() == 1:
			((ask[0] as Node).find_child("HostUnsaved", true, false) as Button).pressed.emit()
		await _settle(2)
	var prompt := tree.get_nodes_in_group(Modal.OPEN_GROUP)
	assert_eq(prompt.size(), 1, "hosting first asks where the story stands")
	if prompt.size() == 1:
		assert_not_null((prompt[0] as Node).find_child("ChapterPick", true, false), "with the chapter picker")
		((prompt[0] as Node).find_child("HostConfirmed", true, false) as Button).pressed.emit()
	await _settle(8)
	var lobby_screen := app.router.current() as LobbyScreen
	assert_not_null(lobby_screen, "hosting opens the lobby")
	if lobby_screen == null:
		return
	assert_true(lobby_screen.is_dm)
	assert_true(lobby_screen.code_label.text.length() >= 19, "the join code is shown: " + lobby_screen.code_label.text)
	assert_eq(lobby_screen.reach_label.text, "Testing mode: only this PC can join.")
	Net.add_test_player("Test player 1")
	await _settle(4)
	assert_eq(lobby_screen.people_list.get_child_count(), 2, "the DM and the test player")
	lobby_screen._ask("start")
	await _settle(8)
	assert_eq(app.router.current_id(), &"table", "starting the session takes the DM to the table")
	var t := app.router.current() as GameTableScreen
	assert_true(t != null and t.online, "the table uses the hosted session, not a practice table of its own")
	Net.seat.lobby_request("back_to_lobby")
	await _settle(8)
	assert_eq(app.router.current_id(), &"lobby", "back to the lobby together")
	assert_true(lobby_screen.handle_back(), "stopping asks first")
	var dialogs := tree.get_nodes_in_group(Modal.OPEN_GROUP)
	if dialogs.size() == 1:
		(dialogs[0] as ConfirmDialog).confirm_button.pressed.emit()
	await _settle(6)
	assert_eq(app.router.current_id(), &"menu")
	assert_false(Net.is_hosting())
	for saved in TableProfiles.list():
		TableProfiles.delete(String(saved["id"]))
