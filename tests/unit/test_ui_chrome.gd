extends TestCase
## The table's chrome and controls: the pause menu (PauseMenu) for each role, the frame around the board
## (TableFrame), every keyboard shortcut being a rebindable input action (core/settings/data/controls.json),
## and the name chips (NamePicks: this PC's list of usual players, from a local file the repo never holds).

var _made: Array[Node] = []


func after_each() -> void:
	NamePicks.save(PackedStringArray(), "")  # this test profile's list: gone again
	for n in _made:
		if is_instance_valid(n):
			n.queue_free()
	_made.clear()
	await wait_frames(2)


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
