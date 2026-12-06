class_name PauseMenu
extends Modal
## The table's menu (Esc at the table, or the frame's Menu button). The game doesn't stop (everyone shares
## the table), so it's a menu, not a pause: back to play, the books and settings, and the way out.
##
## Role-aware. Everyone: Back to the table, Compendium, Settings, Graphics, Quit Lantern. The DM: Command
## Center, Back to the lobby (everyone comes along) and End the session. A player: Journal, Handouts and
## Leave the table. On a practice table (offline) there's just Leave.
##
## Opening screens is done here (Bus.go); the ways out ask first, then emit `chosen` (so the screen can
## note it's leaving) and do the standard thing: Net.seat's "back_to_lobby", Net.stop, Net.leave, quit.
## Every entry explains itself when the mouse rests on it. At an online table, "Connection trouble…" lists
## the problems Net's Fix-it doctor knows (FixItMenu) and opens the doctor on the one picked.

## After a way out is confirmed, just before it happens: &"lobby", &"end", &"leave" or &"quit".
signal chosen(entry: StringName)

var is_dm := false
var online := false
## Entry id -> its button (&"resume", &"dm", &"journal", &"handouts", &"content", &"settings",
## &"graphics", &"fixit", &"door", &"lobby", &"end", &"leave", &"quit"), for screens and tests.
var entries: Dictionary[StringName, MenuItemButton] = {}
## "Connection trouble…"'s list (online only): the problems, in FixItMenu's words.
var fix_menu: PopupMenu
## Called with the problem picked (ActionSeed.doctor unless a test sets its own).
var open_fix: Callable = func(fix: String) -> void: ActionSeed.doctor(fix)

var _list: VBoxContainer


func _init(dm: bool = false, at_table_online: bool = false) -> void:
	super()
	name = "PauseMenu"
	is_dm = dm
	online = at_table_online
	set_title("The DM's menu" if dm else "Menu")
	set_message("The table carries on while this is open." if online else "")
	_list = VBoxContainer.new()
	_list.add_theme_constant_override(&"separation", 2)
	body.add_child(_list)
	_entry(&"resume", "Back to the table", "Closes this menu.", func() -> void: close(false), "Esc")
	_rule()
	if dm:
		_entry(&"dm", "Command Center", "Every DM tool in panels you can arrange, save as layouts and pop out onto a second screen.", _go.bind(&"dm"))
		if online:
			var waiting := (Net.seat.lobby.get("waiting", []) as Array).size() if Net.seat != null else 0
			_entry(&"door", ("At the door (%d waiting)" % waiting) if waiting > 0 else "Join code and the door",
				"Let a latecomer in (or turn them away) and copy the join code, without sending everyone back to the lobby.", _show_door)
	else:
		_entry(&"journal", "Journal", "What your hero has learned: lore, quests, handouts, the world as you know it and the session recaps.", _go.bind(&"journal"))
		_entry(&"handouts", "Handouts", "Every handout the DM has given you: letters, maps and pictures.", _go.bind(&"handouts"))
	_entry(&"content", "Compendium", "Look up any rule, spell, monster or item.", _go.bind(&"content"))
	_entry(&"settings", "Settings", "Display, sound, controls and accessibility.", _go.bind(&"settings"))
	_entry(&"graphics", "Graphics", "Quality, resolution and effects, with a live summary of what your graphics card will draw.", _go.bind(&"settings", {"tab": "Graphics"}))
	if online:
		fix_menu = PopupMenu.new()
		fix_menu.name = "FixItList"
		FixItMenu.fill(fix_menu, &"table_dm" if dm else &"table")
		fix_menu.index_pressed.connect(_on_fix)
		add_child(fix_menu)
		_entry(&"fixit", "Connection trouble…", FixItMenu.TIP, _show_fixes)
	_rule()
	if online and dm:
		_entry(&"lobby", "Back to the lobby", "Everyone goes back to the lobby with you. The table stays as it is.", _ask_out.bind(&"lobby"))
		_entry(&"end", "End the session", "Closes the table for everyone. You can host it again from Host a game.", _ask_out.bind(&"end"))
	else:
		_entry(&"leave", "Leave the table", "You can come back any time with the same code: your seat is kept." if online else "Back to the main menu.", _ask_out.bind(&"leave"))
	_entry(&"quit", "Quit Lantern", "Closes Lantern." + (" Everyone at your table is disconnected." if online and dm else ""), _ask_out.bind(&"quit"))
	buttons.visible = false  # the entries are the buttons
	_focus_first = entries[&"resume"]


func _entry(id: StringName, text: String, tip: String, action: Callable, shortcut: String = "") -> void:
	var b := MenuItemButton.new(text, shortcut)
	b.name = "Entry_" + String(id)
	b.tooltip_text = tip
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(action)
	_list.add_child(b)
	entries[id] = b


func _rule() -> void:
	var r := OrnateDivider.new(false, UiTokens.GOLD_DEEP)
	r.custom_minimum_size.y = UiTokens.SPACE_3
	_list.add_child(r)


## The DM's door during play: who's waiting (Let in / Turn away) and the join code, in a dialog that
## stays current while it's open. Returns the dialog (for tests).
func _show_door() -> Modal:
	close(true)
	var m := Modal.new()
	m.name = "DoorDialog"
	m.set_title("Who's at the door")
	m.set_message("Latecomers wait here until you let them in. Copy the join code for anyone who still needs it.")
	var d := DoorPanel.new()
	d.follow_net = true
	d.custom_minimum_size.x = 420
	m.body.add_child(d)
	m.add_button("Done", true, &"PrimaryButton", true)
	m.open()
	return m


## "Connection trouble…": the problems, under the entry.
func _show_fixes() -> void:
	var under: Control = entries[&"fixit"]
	fix_menu.reset_size()
	fix_menu.popup(Rect2i(Vector2i(under.get_screen_position() + Vector2(0, under.size.y)), Vector2i(int(under.size.x), 0)))


## A problem picked: the menu closes and the Connection Doctor opens on it (Back returns to the table).
func _on_fix(i: int) -> void:
	var fix := String(fix_menu.get_item_metadata(i))
	if fix.is_empty():
		return
	close(true)
	open_fix.call(fix)


## Opens a screen over the table; Back on it returns to the table.
func _go(screen: StringName, params: Dictionary = {}) -> void:
	close(true)
	Bus.go(screen, params)


func _ask_out(entry: StringName) -> void:
	var words: Dictionary = {
		&"lobby": ["Back to the lobby?", "Everyone goes back to the lobby with you. The table stays as it is.", "Back to the lobby", false],
		&"end": ["End the session?", "The table closes for everyone. Your table's setup is kept, so you can host it again from Host a game.", "End the session", true],
		&"leave": ["Leave the table?", "You can come back any time with the same code: your seat is kept." if online else "Back to the main menu.", "Leave", true],
		&"quit": ["Quit Lantern?", "Everyone at your table is disconnected." if online and is_dm else ("You leave the table; you can come back with the same code." if online else "Lantern closes."), "Quit", true],
	}
	var w: Array = words[entry]
	var d := Confirm.ask(String(w[0]), String(w[1]), String(w[2]), bool(w[3]), "Stay")
	d.confirmed.connect(_out.bind(entry))


func _out(entry: StringName) -> void:
	close(true)
	chosen.emit(entry)
	match entry:
		&"lobby":
			if Net.seat != null:
				Net.seat.lobby_request("back_to_lobby")
		&"end":
			Net.stop()
			Bus.home()
		&"leave":
			if online:
				Net.leave()
			Bus.home()
		&"quit":
			if online and is_dm:
				Net.stop()
			elif online:
				Net.leave()
			get_tree().quit()
