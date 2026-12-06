class_name SeatsEditor
extends VBoxContainer
## The reserved seats of a table: one row per regular player with a color, the character's name and the
## player's name. A friend who joins under that player name is seated automatically (TableLobby).

signal changed(seats: Array)

var read_only := false
var rows: VBoxContainer
var add_button: Button

var _seats: Array = []


func _init(start: Array, locked: bool = false) -> void:
	read_only = locked
	add_theme_constant_override("separation", UiTokens.SPACE_2)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UiTokens.SPACE_3)
	for pair: Array in [["", 44], ["Character", 260], ["Player (their name in Lantern)", 260]]:
		var l := Screen.label(String(pair[0]), &"Caption")
		l.custom_minimum_size.x = int(pair[1])
		head.add_child(l)
	add_child(head)
	rows = VBoxContainer.new()
	rows.add_theme_constant_override("separation", UiTokens.SPACE_2)
	add_child(rows)
	add_button = Screen.button("+  Add a seat", &"", _add_seat)
	add_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add_button.disabled = read_only
	add_child(add_button)
	set_seats(start)


func set_seats(seats: Array) -> void:
	_seats = seats.duplicate(true)
	_rebuild()


func seats() -> Array:
	return _seats.duplicate(true)


func _add_seat() -> void:
	if _seats.size() >= TableSetup.MAX_SEATS:
		Bus.toast("A table can have at most %d seats." % TableSetup.MAX_SEATS, Bus.WARNING)
		return
	_seats.append({"id": "", "character": "", "player": "", "color": TableSetup.SEAT_COLORS[_seats.size() % TableSetup.SEAT_COLORS.size()]})
	_rebuild()
	var last := rows.get_child(rows.get_child_count() - 1)
	(last.get_child(1) as LineEdit).grab_focus()


func _rebuild() -> void:
	for child in rows.get_children():
		rows.remove_child(child)
		child.queue_free()
	if _seats.is_empty():
		rows.add_child(Screen.label("No reserved seats yet. Players can still join; reserving seats lets each friend get their own character back every week.", &"Caption", true))
	for i in _seats.size():
		rows.add_child(_row(i))
	add_button.disabled = read_only or _seats.size() >= TableSetup.MAX_SEATS


func _row(i: int) -> HBoxContainer:
	var seat := _seats[i] as Dictionary
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_3)
	var color := ColorPickerButton.new()
	color.custom_minimum_size = Vector2(44, UiTokens.TARGET_MIN)
	color.color = Color.html(str(seat.get("color", TableSetup.SEAT_COLORS[0])))
	color.edit_alpha = false
	color.disabled = read_only
	color.tooltip_text = "This seat's color: token ring, cursor and name"
	color.color_changed.connect(func(c: Color) -> void: _edit(i, "color", "#" + c.to_html(false)))
	row.add_child(color)
	for pair: Array in [["character", "Character name", 260, 48], ["player", "Player name", 260, 32]]:
		var e := LineEdit.new()
		e.text = str(seat.get(pair[0], ""))
		e.placeholder_text = String(pair[1])
		e.custom_minimum_size.x = int(pair[2])
		e.max_length = int(pair[3])
		e.editable = not read_only
		e.tooltip_text = "The hero's name on this seat" if String(pair[0]) == "character" else "Your friend's name in Lantern. When they join with this name, they're seated here automatically."
		var field := String(pair[0])
		e.text_changed.connect(func(t: String) -> void: _edit(i, field, t, false))
		e.focus_exited.connect(func() -> void: changed.emit(_seats.duplicate(true)))
		row.add_child(e)
	var remove := Screen.button("Remove", &"FlatButton", func() -> void:
		_seats.remove_at(i)
		_rebuild()
		changed.emit(_seats.duplicate(true)))
	remove.disabled = read_only
	remove.tooltip_text = "Remove this seat"
	row.add_child(remove)
	return row


func _edit(i: int, field: String, value: String, announce: bool = true) -> void:
	if i >= _seats.size():
		return
	(_seats[i] as Dictionary)[field] = value
	if announce:
		changed.emit(_seats.duplicate(true))
