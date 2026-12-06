class_name DoorPanel
extends VBoxContainer
## Who's at the door, and the join code, for the DM during play (ux audit P0 10): a latecomer is let in
## or turned away, and the code copied for them, without sending everyone back to the lobby. The same as
## the lobby's door card. The door itself is Net's: lobby requests "let_in" / "turn_away" {"who"}.
## On the table it sits in the frame's side panel; the pause menu shows one in a dialog (`follow_net`).

## Called with (op, args); returns a Result.
var request: Callable = func(op: String, args: Dictionary) -> Result:
	if Net.seat == null:
		return Result.fail(&"offline", "You're not at a table.")
	return Net.seat.lobby_request(op, args)
## Keeps itself current from Net.lobby_changed while in the tree (for a dialog; the table feeds it).
var follow_net := false
var rows: VBoxContainer
var copy_button: Button
## Names waiting at the door, in order (for tests and the table's notice).
var waiting_names := PackedStringArray()

var _code := ""


func _init() -> void:
	name = "Door"
	add_theme_constant_override(&"separation", UiTokens.SPACE_1)
	rows = VBoxContainer.new()
	rows.name = "Waiting"
	rows.add_theme_constant_override(&"separation", UiTokens.SPACE_1)
	add_child(rows)
	copy_button = Screen.button("Copy join code", &"FlatButton", copy_code)
	copy_button.name = "CopyCode"
	copy_button.tooltip_text = "Copies the table's join code for a friend who's late. They paste it on Join a game; you let them in here."
	copy_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add_child(copy_button)


func _enter_tree() -> void:
	if follow_net:
		if not Net.lobby_changed.is_connected(show_view):
			Net.lobby_changed.connect(show_view)
		if Net.seat != null:
			show_view(Net.seat.lobby)


func _exit_tree() -> void:
	if Net.lobby_changed.is_connected(show_view):
		Net.lobby_changed.disconnect(show_view)


## Rebuilds from the DM's lobby view ("code", "waiting": [{actor, name}]).
func show_view(v: Dictionary) -> void:
	_code = String(v.get("code", ""))
	copy_button.disabled = _code.is_empty()
	copy_button.tooltip_text = ("This table runs on this PC only, so it has no join code." if _code.is_empty()
		else "Copies the table's join code for a friend who's late. They paste it on Join a game; you let them in here.")
	for r: Node in rows.get_children():
		rows.remove_child(r)
		r.queue_free()
	waiting_names.clear()
	var waiting: Array = v.get("waiting", [])
	rows.visible = not waiting.is_empty()
	if waiting.is_empty():
		return
	var head := Screen.label("AT THE DOOR", &"Banner")
	head.add_theme_color_override(&"font_color", UiTokens.WARNING)
	rows.add_child(head)
	for p: Variant in waiting:
		var who := p as Dictionary
		var who_name := String(who.get("name", "Someone"))
		var actor := String(who.get("actor", ""))
		waiting_names.append(who_name)
		var row := HBoxContainer.new()
		row.name = "At_" + actor.validate_node_name()
		row.add_theme_constant_override(&"separation", UiTokens.SPACE_1)
		var n := Screen.label(who_name)
		n.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		n.clip_text = true
		n.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		n.tooltip_text = who_name
		n.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(n)
		var let_in := Screen.button("Let in", &"PrimaryButton", func() -> void: _send("let_in", {"who": actor}))
		let_in.name = "LetIn"
		let_in.tooltip_text = "Lets %s sit down at the table, now, mid-session." % who_name
		row.add_child(let_in)
		var away := Screen.button("Turn away", &"FlatButton", func() -> void: _send("turn_away", {"who": actor}))
		away.name = "TurnAway"
		away.tooltip_text = "Doesn't let %s in." % who_name
		row.add_child(away)
		rows.add_child(row)


func copy_code() -> void:
	if _code.is_empty():
		return
	if Clipboard.copy(_code):
		Bus.toast("Join code copied. Paste it to your friend in Discord.", Bus.SUCCESS)
	else:
		Bus.toast("Couldn't reach the clipboard. Your code is %s." % _code, Bus.WARNING)


func _send(op: String, args: Dictionary) -> void:
	var r := request.call(op, args) as Result
	if r != null and not r.ok:
		Bus.toast(r.message, Bus.WARNING)
