extends TestCase
## The table's chrome and controls: the pause menu (PauseMenu) for each role, the frame around the board
## (TableFrame), every keyboard shortcut being a rebindable input action (core/settings/data/controls.json),
## the name chips (NamePicks: this PC's list of usual players, from a local file the repo never holds), and
## setup dropdowns kept inside the 1280 x 720 room (HostSetupScreen.fit_choices).

var _made: Array[Node] = []


func after_each() -> void:
	NamePicks.save(PackedStringArray(), "")  # this test profile's list: gone again
	for n in _made:
		if is_instance_valid(n):
			n.queue_free()
	_made.clear()
	await wait_frames(2)


## A card a screen built outside the tree comes in its panel: the panel is what to free.
func _outermost(n: Node) -> Node:
	while n.get_parent() != null:
		n = n.get_parent()
	return n


func _menu(dm: bool, online: bool) -> PauseMenu:
	var m := PauseMenu.new(dm, online)
	m.open(tree.root)
	_made.append(m)
	return m


func test_the_dm_menu_has_the_dm_tools_and_ways_out() -> void:
	var m := _menu(true, true)
	for id: StringName in [&"resume", &"dm", &"content", &"settings", &"graphics", &"lobby", &"end", &"quit"]:
		assert_true(m.entries.has(id), "the DM's menu has %s" % id)
	for id: StringName in [&"journal", &"handouts", &"leave"]:
		assert_false(m.entries.has(id), "the DM's menu has no %s" % id)


func test_a_player_menu_has_the_journal_and_leave() -> void:
	var m := _menu(false, true)
	for id: StringName in [&"resume", &"journal", &"handouts", &"content", &"settings", &"graphics", &"leave", &"quit"]:
		assert_true(m.entries.has(id), "a player's menu has %s" % id)
	for id: StringName in [&"dm", &"lobby", &"end"]:
		assert_false(m.entries.has(id), "a player's menu has no %s" % id)


func test_a_practice_table_menu_just_leaves() -> void:
	var m := _menu(true, false)
	assert_true(m.entries.has(&"leave"))
	assert_false(m.entries.has(&"lobby"), "no lobby to go back to offline")
	assert_false(m.entries.has(&"end"))


func test_every_menu_entry_explains_itself() -> void:
	for dm: bool in [true, false]:
		var m := _menu(dm, true)
		for id: StringName in m.entries:
			assert_true(m.entries[id].tooltip_text.length() > 5, "%s has a tooltip" % id)


func test_leaving_asks_first() -> void:
	var m := _menu(false, true)
	var chosen: Array[StringName] = []
	m.chosen.connect(func(e: StringName) -> void: chosen.append(e))
	m.entries[&"leave"].pressed.emit()
	await wait_frames(1)
	var dialogs := tree.get_nodes_in_group(Modal.OPEN_GROUP)
	var confirm: ConfirmDialog = null
	for d: Node in dialogs:
		if d is ConfirmDialog:
			confirm = d as ConfirmDialog
			_made.append(d)
	assert_not_null(confirm, "Leave asks before leaving")
	assert_true(chosen.is_empty(), "nothing happens until it's confirmed")


func test_the_frame_has_its_slots_from_the_start() -> void:
	var f := TableFrame.new()
	_made.append(f)
	assert_not_null(f.get("tool_slot"), "TableScreen reads tool_slot straight after new()")
	assert_not_null(f.side_slot)
	tree.root.add_child(f)
	await wait_frames(1)
	var toolbar := Button.new()
	f.tool_slot.add_child(toolbar)
	assert_true(f.tool_slot.get_parent().get_parent() is CenterContainer, "the toolbar sits centred at the top")
	assert_true((f.tool_slot.get_parent() as Control).visible, "its bar shows once a toolbar is in it")
	assert_eq(f.mouse_filter, Control.MOUSE_FILTER_IGNORE, "the board stays clickable")


func test_a_toolbar_wider_than_the_room_is_scaled_to_fit() -> void:
	var f := TableFrame.new()
	_made.append(f)
	tree.root.add_child(f)
	f.set_anchors_preset(Control.PRESET_TOP_LEFT)
	f.size = Vector2(1280, 720)  # 1080p at a 150 % interface
	var toolbar := Control.new()
	toolbar.custom_minimum_size = Vector2(600, 40)
	f.tool_slot.add_child(toolbar)
	await wait_frames(2)
	var tools := f.tool_slot.get_parent().get_parent() as Control
	assert_eq(tools.scale, Vector2.ONE, "a toolbar that fits is left as it is")
	toolbar.custom_minimum_size = Vector2(1480, 40)
	await wait_frames(2)
	assert_true(tools.scale.x < 1.0, "a wider one is scaled down")
	var bar := (f.tool_slot.get_parent() as Control).get_global_rect()
	assert_true(bar.position.x >= 0.0 and bar.end.x <= 1280.0 + 0.5, "all of it is on screen: %s" % bar)
	assert_almost(bar.get_center().x, 640.0, 1.0, "and still centred")
	f.size = Vector2(1920, 1080)
	await wait_frames(2)
	assert_eq(tools.scale, Vector2.ONE, "with room again it is full size")


func test_the_frame_shows_the_session_role_and_who_is_here() -> void:
	var f := TableFrame.new()
	_made.append(f)
	tree.root.add_child(f)
	var view := {
		"setup": {"table/campaign_name": "The Sunken Crown", "table/session_number": 4, "table/session_title": "Into the Deep"},
		"you": {"role": "player"},
		"people": [{"name": "DM", "status": "here", "color": "#c9a25e"}, {"name": "Avander", "status": "away", "ready": true}],
	}
	f.show_view(view, false)
	assert_eq(f.badge_label.text, "The Sunken Crown · Session 4: Into the Deep")
	assert_eq(f.role_label.text, "Player")
	assert_eq(f.presence.get_child_count(), 2, "a dot each")
	assert_true((f.presence.get_child(1) as Control).tooltip_text.contains("away"), "hover says who's away")
	var labels := PackedStringArray()
	for b: Node in f.quick.get_children():
		labels.append((b as Button).text)
	assert_has(labels, "Journal", "a player gets their journal")
	assert_false(labels.has("Command Center"))
	f.show_view(view.merged({"you": {"role": "dm"}}, true), true)
	labels.clear()
	for b: Node in f.quick.get_children():
		labels.append((b as Button).text)
	assert_has(labels, "Command Center", "the DM gets the Command Center")
	assert_false(labels.has("Journal"))


func test_every_shortcut_is_an_input_action_with_its_default() -> void:
	var controls := SettingsSchema.controls()
	assert_true(controls.size() > 30, "every shortcut is listed (%d)" % controls.size())
	for e in controls:
		var action: StringName = e["action"]
		assert_true(InputMap.has_action(action), "%s is an input action" % action)
		if not InputMap.has_action(action):
			continue
		var events := InputMap.action_get_events(action)
		assert_eq(events.size(), 1 + (e["also"] as PackedStringArray).size(), "%s answers to its key and its extras" % action)
		assert_eq(KeyCombo.describe(events[0] as InputEventKey), String(Settings.get_value(String(e["key"]))), "%s has its key" % action)


func test_no_two_shortcuts_share_a_key_by_default() -> void:
	var seen := {}
	for e in SettingsSchema.controls():
		var keys := PackedStringArray([String(e["default"])])
		keys.append_array(e["also"] as PackedStringArray)
		for k in keys:
			assert_false(seen.has(k), "%s is used by both %s and %s" % [k, seen.get(k, ""), e["key"]])
			seen[k] = e["key"]


func test_a_taken_key_is_refused_with_its_owner() -> void:
	assert_eq(SettingsScreen.shortcut_owner("W"), "input/pan_forward")
	assert_eq(SettingsScreen.shortcut_owner("Backspace"), "input/delete", "the fixed extra keys count too")
	assert_eq(SettingsScreen.shortcut_owner("W", "input/pan_forward"), "", "a shortcut doesn't clash with itself")
	assert_eq(SettingsScreen.shortcut_owner("Ctrl+Alt+F12"), "")


# ------------------------------------------------------------------------------------------------ name chips

func test_without_a_local_list_the_chips_are_placeholders() -> void:
	NamePicks.save(PackedStringArray(), "")
	assert_false(FileAccess.file_exists(NamePicks.path()))
	var d := NamePicks.defaults()
	assert_false(bool(d["from_file"]))
	assert_eq(d["players"], PackedStringArray(["Player 1", "Player 2", "Player 3", "Player 4"]))
	assert_eq(String(d["dm"]), "DM")
	var picks := NamePicks.new()
	_made.append(picks)
	assert_eq(picks.chips.size(), 4)
	assert_not_null(picks.edit_button, "the list can be changed from any chip row")


func test_this_pcs_list_is_read_cleaned_and_saved_in_the_user_folder() -> void:
	assert_true(NamePicks.path().begins_with(AppPaths.root()), "per PC and per profile, never res://")
	assert_ok(NamePicks.save(PackedStringArray(["  Tester A ", "Tester B", "", "Tester A"]), "Host C"))
	var d := NamePicks.defaults()
	assert_true(bool(d["from_file"]))
	assert_eq(d["players"], PackedStringArray(["Tester A", "Tester B"]), "trimmed, blanks and repeats dropped")
	assert_eq(String(d["dm"]), "Host C")
	assert_ok(NamePicks.save(PackedStringArray(), ""))
	assert_false(FileAccess.file_exists(NamePicks.path()), "an empty list removes the file")


func test_a_name_at_the_table_is_marked_in_use_not_hidden() -> void:
	NamePicks.save(PackedStringArray(["Tester A", "Tester B"]), "")
	var picks := NamePicks.new()
	_made.append(picks)
	var got: Array[String] = []
	picks.picked.connect(func(n: String) -> void: got.append(n))
	picks.mark_in_use(PackedStringArray(["tester a"]))
	var a := picks.chips["Tester A"]
	assert_true(a.visible, "still offered")
	assert_true(a.modulate.a < 1.0, "but dimmed")
	assert_true(a.tooltip_text.contains("(2)"), "and says what picking it does")
	assert_eq(picks.chips["Tester B"].modulate.a, 1.0)
	a.pressed.emit()
	assert_eq(got, ["Tester A"] as Array[String], "picking it anyway is allowed")
	picks.mark_in_use(PackedStringArray())
	assert_eq(a.modulate.a, 1.0, "free again once that person leaves or is removed")


func test_the_list_editor_saves_up_to_six_players_and_the_dm() -> void:
	var picks := NamePicks.new()
	_made.append(picks)
	var m := picks.open_editor()
	_made.append(m)
	(m.find_child("Player1", true, false) as LineEdit).text = "Tester A"
	(m.find_child("Player6", true, false) as LineEdit).text = "Tester F"
	(m.find_child("DmName", true, false) as LineEdit).text = "Host C"
	assert_null(m.find_child("Player7", true, false), "six seats at most")
	var save := m.find_child("Save", true, false) as Button
	if save == null:
		for b: Node in m.find_children("*", "Button", true, false):
			if (b as Button).text == "Save":
				save = b as Button
	assert_not_null(save)
	save.pressed.emit()
	var d := NamePicks.defaults()
	assert_eq(d["players"], PackedStringArray(["Tester A", "Tester F"]))
	assert_eq(String(d["dm"]), "Host C")
	assert_true(picks.chips.has("Tester F"), "the chips show the new list")


func test_join_offers_the_chips_and_a_pick_fills_the_name() -> void:
	var j := JoinScreen.new()
	tree.root.add_child(j)
	_made.append(j)
	assert_not_null(j.name_picks)
	j.name_picks.chips["Player 2"].pressed.emit()
	assert_eq(j.name_field.text, "Player 2", "a chip only fills the field in")
	j.name_field.text = "Anyone at all"
	assert_eq(j.name_field.text, "Anyone at all", "the field stays free text")


# ------------------------------------------------------------------------------------------------ the room

## Host setup and the lobby's setup must fit the 1280 x 720 room (SettingsSchema.MIN_ROOM): a dropdown's
## long chosen words ("Continue where we left off (I'll update each hero's sheet…)") are trimmed to the
## row, not allowed to widen the screen, and the full words stay a hover away.
func test_long_setup_choices_are_trimmed_not_widening_the_screen() -> void:
	var form := SetupForm.new("Story", TableSetup.preset(TableSetup.PRESET_ONE_SHOT))
	tree.root.add_child(form)
	_made.append(form)
	await wait_frames(2)
	var start := form.control_for("story/start") as OptionButton
	assert_not_null(start, "the story's first setting is a dropdown")
	if start == null:
		return
	var words := start.text
	var before := form.get_combined_minimum_size().x
	HostSetupScreen.fit_choices(form)
	HostSetupScreen.fit_choices(form)  # a second pass (a rebuilt tab) changes nothing
	await wait_frames(2)
	var after := form.get_combined_minimum_size().x
	# SetupForm trims its own dropdowns (phase1, 06:20); fit_choices stays as the safety net for any it misses.
	assert_true(after <= before, "fitting never widens: %.0f -> %.0f" % [before, after])
	assert_true(after <= 760.0, "fits beside the tables list in a 1280 room: %.0f" % after)
	assert_eq(start.text, words, "the words are kept, only drawn shorter")
	assert_true(start.clip_text)
	start.mouse_entered.emit()
	assert_true(start.tooltip_text.contains("Choices:") and start.tooltip_text.contains(words), "its own hover text, spelling every option out, is kept: " + start.tooltip_text)
	var pick := form.find_child("ChapterPick", true, false) as OptionButton
	if pick != null:
		pick.mouse_entered.emit()
		assert_eq(pick.tooltip_text, pick.get_item_text(pick.selected), "a dropdown with no hover text shows its choice in full")


## The lobby's table setup opens as a dialog over the lobby, so it must fit the room as well (its tabs scroll).
func test_the_lobbys_setup_dialog_fits_the_room() -> void:
	var s := LobbyScreen.new()
	_made.append(s)
	s.view = {"setup": TableSetup.preset(TableSetup.PRESET_ONE_SHOT)}
	s.open_setup("Story")
	var m := s._setup_modal
	assert_not_null(m, "the dialog opened")
	if m == null:
		return
	_made.append(m)
	await wait_frames(3)
	var need := m._card.get_combined_minimum_size()
	assert_true(need.x <= 1280.0 and need.y <= 720.0, "the setup dialog needs %s; the room is 1280 x 720" % need)
	var start := m.find_child("story_start", true, false)
	assert_not_null(start, "it opened at the Story tab's settings")
	for n: Node in m.find_children("*", "OptionButton", true, false):
		assert_true((n as OptionButton).clip_text, "%s trims long words" % n.name)


# ------------------------------------------------------------------------------------------------ fix it

## Phase 14: Net's Fix-it doctor is a click away. Each place lists the problems likely there, in the Help
## bar's words, then "Check everything"; picking one opens the doctor on it.
func test_fix_it_lists_the_doctors_problems_and_opens_the_one_picked() -> void:
	var m := FixItMenu.new(&"join")
	tree.root.add_child(m)
	_made.append(m)
	assert_eq(m.fixes[0], "cant_join", "joining: can't join comes first")
	assert_eq(m.fixes[m.fixes.size() - 1], FixItMenu.ALL, "and everything at once last")
	var pop := m.get_popup()
	assert_eq(pop.get_item_text(0), "Can't join", "the Help bar's words, without repeating Fix it")
	assert_false(m.tooltip_text.is_empty())
	assert_eq(m.focus_mode, Control.FOCUS_ALL, "Tab reaches it (a MenuButton is click-only by default)")
	for i in pop.item_count:
		if not pop.is_item_separator(i):
			assert_false(pop.get_item_tooltip(i).is_empty(), "%s explains itself" % pop.get_item_text(i))
	var picked: Array[String] = []
	m.open_fix = func(fix: String) -> void: picked.append(fix)
	pop.index_pressed.emit(1)
	pop.index_pressed.emit(pop.item_count - 1)
	assert_eq(picked, ["wrong_version", FixItMenu.ALL] as Array[String])
	var known := {}
	for f: Array in ActionSeed.FIXES:
		known[String(f[0])] = true
	for place: StringName in FixItMenu.PLACES:
		for id: Variant in FixItMenu.PLACES[place]:
			assert_true(known.has(String(id)), "%s offers %s, which the doctor knows" % [place, id])
	assert_false((FixItMenu.PLACES[&"lobby"] as Array).has("cant_host"), "hosting trouble is only the DM's")


func test_fix_it_is_in_the_join_box_the_lobby_and_the_tables_menu() -> void:
	var j := JoinScreen.new()
	tree.root.add_child(j)
	_made.append(j)
	assert_not_null(j.fix_it, "the join box")
	if j.fix_it != null:
		assert_eq(j.fix_it.fixes[0], "cant_join")
	var lobby := LobbyScreen.new()
	_made.append(lobby)
	lobby.is_dm = true
	var invite_card := lobby._invite_card()
	_made.append(_outermost(invite_card))
	for n: String in ["CopyCode", "CopyInvite", "NewCode", "ConnectionHelp", "FixIt"]:
		assert_not_null(invite_card.find_child(n, true, false), "the invite card's %s has its own name (Help's Show me)" % n)
	assert_not_null(lobby.fix_it, "the DM's invite card")
	if lobby.fix_it != null:
		assert_eq(lobby.fix_it.fixes[0], "cant_host", "the DM's list starts with hosting")
	lobby.is_dm = false
	var you_card := lobby._you_card()
	_made.append(_outermost(you_card))
	for n: String in ["RaiseHand", "StepAway", "XCard", "FixIt"]:
		assert_not_null(you_card.find_child(n, true, false), "the You card's %s has its own name" % n)
	assert_not_null(lobby.fix_it, "a player's own card")
	if lobby.fix_it != null:
		assert_eq(lobby.fix_it.fixes[0], "lobby_stuck")
	var menu := _menu(false, true)
	assert_true(menu.entries.has(&"fixit"), "the table's menu, online")
	var picked: Array[String] = []
	menu.open_fix = func(fix: String) -> void: picked.append(fix)
	menu.fix_menu.index_pressed.emit(0)
	assert_eq(picked, ["lag"] as Array[String], "the doctor opens on the problem picked")
	assert_false(_menu(true, false).entries.has(&"fixit"), "a practice table has no connection to fix")
