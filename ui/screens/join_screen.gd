class_name JoinScreen
extends Screen
## Where a friend pastes the DM's join code (docs/adr/0007-self-hosted-no-third-party.md).
##
## One big box, clearly labelled, with a Paste button beside it. If the clipboard already holds a Lantern
## code, the box fills itself. The code is checked as it's typed or pasted, gently while it's still being
## typed and plainly once it's complete, so a typo is caught before anything tries to connect. Pasting
## the DM's whole invite message works too.
##
## Join the table: connects straight to the DM's PC (Net.join), showing each step in words ("Reaching the
## DM's PC…", "At the door…"), with Cancel, and plain reasons when it fails. Once in, the lobby opens.

enum State { EMPTY, TYPING, VALID, INVALID }

var field: LineEdit
var paste_button: Button
var join_button: Button
var status: Label
var notice: PanelContainer
var state := State.EMPTY
var code: InviteCode = null

var name_field: LineEdit
var cancel_button: Button
var rejoin_button: Button
var connecting := false
var doctor_button: Button  # Phase 3: shown when joining fails

var _notice_text: Label
var _last_error := ""


func _init() -> void:
	super()
	var column := layout_with_bar("Join a game", "Main menu")
	var center := CenterContainer.new()
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(center)
	var box := card()
	center.add_child(panel_of(box))
	panel_of(box).custom_minimum_size.x = 680
	box.add_theme_constant_override("separation", UiTokens.SPACE_4)

	box.add_child(label("Join a game", &"H1"))
	box.add_child(label("Paste the join code your DM sent you. That's all you need: no account, no setup.", &"Muted", true))
	box.add_child(label("YOUR NAME", &"Caption"))
	name_field = LineEdit.new()
	name_field.name = "YourName"
	name_field.placeholder_text = "What the table calls you, e.g. your character's player name"
	name_field.max_length = TableLobby.MAX_NAME
	name_field.text = PlayerIdentity.display_name()
	name_field.tooltip_text = "If the DM reserved a seat under this name, you get it automatically."
	box.add_child(name_field)

	var caption := label("JOIN CODE", &"Caption")
	box.add_child(caption)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	box.add_child(row)
	field = LineEdit.new()
	field.name = "Code"
	field.theme_type_variation = &"CodeInput"
	field.placeholder_text = "XXXX-XXXX-XXXX-XXXX"
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.alignment = HORIZONTAL_ALIGNMENT_CENTER
	field.caret_blink = true
	field.clear_button_enabled = true
	field.tooltip_text = "Capitals, spaces and dashes don't matter. You can also paste the DM's whole invite message."
	field.text_changed.connect(_on_text_changed)
	field.text_submitted.connect(func(_t: String) -> void: try_join())
	row.add_child(field)
	paste_button = button("Paste", &"", paste_from_clipboard)
	paste_button.name = "Paste"
	paste_button.custom_minimum_size = Vector2(110, 64)
	paste_button.tooltip_text = "Paste the code you copied (Ctrl+V works in the box too)"
	row.add_child(paste_button)

	status = label("", &"", true)
	status.name = "Status"
	box.add_child(status)

	notice = PanelContainer.new()
	notice.theme_type_variation = &"Sunken"
	notice.visible = false
	_notice_text = label("", &"", true)
	notice.add_child(_notice_text)
	box.add_child(notice)

	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	box.add_child(actions)
	rejoin_button = button("", &"FlatButton", rejoin_last)
	rejoin_button.name = "Rejoin"
	rejoin_button.visible = false
	actions.add_child(rejoin_button)
	# Phase 3: when joining fails, the Connection Doctor checks each step from this side.
	doctor_button = button("Open Connection Doctor", &"FlatButton", open_doctor)
	doctor_button.name = "Doctor"
	doctor_button.visible = false
	actions.add_child(doctor_button)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_child(spacer)
	cancel_button = button("Cancel", &"FlatButton", cancel_join)
	cancel_button.name = "Cancel"
	cancel_button.visible = false
	actions.add_child(cancel_button)
	join_button = button("Join the table", &"PrimaryButton", try_join)
	join_button.name = "JoinButton"
	join_button.custom_minimum_size = Vector2(220, 52)
	actions.add_child(join_button)

	box.add_child(HSeparator.new())
	box.add_child(label("No code yet? Ask your DM to click Host a game, then Copy invite. Lantern connects straight to the DM's computer: nothing goes through anyone else's server.", &"Caption", true))
	_show_state()


func on_enter() -> void:
	Net.join_state_changed.connect(_on_join_state)
	var last := PlayerIdentity.last_table()
	if not str(last.get("code", "")).is_empty():
		rejoin_button.text = "↺  Rejoin %s" % (str(last.get("name", "")) if not str(last.get("name", "")).is_empty() else "your last table")
		rejoin_button.tooltip_text = "Uses the code that worked last time: %s" % str(last.get("code", ""))
		rejoin_button.visible = true
	fill_from_clipboard()


func on_exit() -> void:
	Net.join_state_changed.disconnect(_on_join_state)
	if connecting:
		Net.cancel_join()


func handle_back() -> bool:
	if connecting:
		cancel_join()
		return true
	return false


func on_resume() -> void:
	fill_from_clipboard()


func default_focus() -> Control:
	return field


func _notification(what: int) -> void:
	# Coming back from Discord with a freshly copied code: fill it in.
	if what == NOTIFICATION_APPLICATION_FOCUS_IN and is_visible_in_tree():
		fill_from_clipboard()


## Fills the box from the clipboard when it's empty and the clipboard holds a valid code.
func fill_from_clipboard() -> bool:
	if not field.text.strip_edges().is_empty():
		return false
	var r := InviteCode.read(Clipboard.read())
	if not r.ok:
		return false
	set_code_text(Clipboard.read())
	status.text = "Filled in from your clipboard. " + status.text
	return true


func paste_from_clipboard() -> void:
	var clip := Clipboard.read()
	if clip.strip_edges().is_empty():
		_set_status("Your clipboard is empty. Copy the code from the DM's message first, then press Paste.", UiTokens.WARNING)
		field.grab_focus()
		return
	set_code_text(clip)
	field.grab_focus()


## What a paste or typing does: check the text, and tidy a valid code into its standard form.
func set_code_text(text: String) -> void:
	field.text = text
	_on_text_changed(text)


func try_join() -> void:
	if connecting:
		return
	if state != State.VALID:
		if state != State.INVALID:
			_set_status("Paste the join code first. It looks like %s." % InviteCode.EXAMPLE, UiTokens.WARNING)
		field.grab_focus()
		return
	var who := name_field.text.strip_edges()
	if who.is_empty():
		_show_notice("Type your name first, so the table knows who's joining.", UiTokens.WARNING)
		name_field.grab_focus()
		return
	PlayerIdentity.set_display_name(who)
	var r := Net.join(code, who)
	if r.ok:
		_set_connecting(true)


## Joins the table that worked last time (the same code; your seat comes back with you).
func rejoin_last() -> void:
	set_code_text(str(PlayerIdentity.last_table().get("code", "")))
	try_join()


## Phase 3: the Connection Doctor, player side, with the code that didn't get through.
func open_doctor() -> void:
	Bus.go(&"doctor", {"side": "player", "context": {"code_text": field.text.strip_edges()}})


func cancel_join() -> void:
	Net.cancel_join()
	_set_connecting(false)
	_show_notice("Cancelled. Press Join the table to try again.", UiTokens.TEXT_MUTED)


func _on_join_state(s: StringName, text: String) -> void:
	match s:
		&"connecting", &"hello", &"reconnecting":
			_show_notice(text, UiTokens.INFO)
		&"waiting":
			_show_notice("You're at the door. The DM will let you in shortly.", UiTokens.INFO)
		&"joined":
			_set_connecting(false)
			Bus.replace(&"lobby")
		&"failed":
			_set_connecting(false)
			_show_notice(text, UiTokens.DANGER)
			doctor_button.visible = true  # Phase 3
		&"left":
			_set_connecting(false)


func _set_connecting(on: bool) -> void:
	connecting = on
	cancel_button.visible = on
	doctor_button.visible = doctor_button.visible and not on  # Phase 3: a new try hides it
	join_button.disabled = on or state != State.VALID
	join_button.text = "Connecting…" if on else "Join the table"
	field.editable = not on
	name_field.editable = not on


func _show_notice(text: String, color: Color) -> void:
	_notice_text.text = text
	_notice_text.add_theme_color_override("font_color", color)
	notice.visible = true


func _on_text_changed(text: String) -> void:
	notice.visible = false
	var r := InviteCode.read(text)
	if r.ok:
		code = r.value
		state = State.VALID
		var tidy := code.text()
		if field.text != tidy:
			field.text = tidy
			field.caret_column = tidy.length()
	else:
		code = null
		var typed := text.strip_edges()
		if typed.is_empty():
			state = State.EMPTY
		elif r.code == &"too_short":
			state = State.TYPING
		else:
			state = State.INVALID
		_last_error = r.message
	_show_state()


func _show_state() -> void:
	join_button.disabled = state != State.VALID
	match state:
		State.EMPTY:
			_set_status("It looks like %s. Capitals, spaces and dashes don't matter." % InviteCode.EXAMPLE, UiTokens.TEXT_MUTED)
		State.TYPING:
			var have := field.text.strip_edges().replace("-", "").replace(" ", "").length()
			_set_status("Keep going: %d of %d characters so far." % [have, InviteCode.MIN_LENGTH], UiTokens.TEXT_MUTED)
		State.VALID:
			_set_status("✓  The code checks out.", UiTokens.SUCCESS)
		State.INVALID:
			_set_status(_last_error, UiTokens.DANGER)


func _set_status(text: String, color: Color) -> void:
	status.text = text
	status.add_theme_color_override("font_color", color)
