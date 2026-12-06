class_name JoinScreen
extends Screen
## Where a friend pastes the DM's join code (docs/adr/0007-self-hosted-no-third-party.md).
##
## One big box, clearly labelled, with a Paste button beside it. If the clipboard already holds a Lantern
## code, the box fills itself. The code is checked as it's typed or pasted, gently while it's still being
## typed and plainly once it's complete, so a typo is caught before anything tries to connect. Pasting
## the DM's whole invite message works too.
##
## Phase 1 stops at "the code checks out": Phase 3 connects to the DM's PC.

enum State { EMPTY, TYPING, VALID, INVALID }

var field: LineEdit
var paste_button: Button
var join_button: Button
var status: Label
var notice: PanelContainer
var state := State.EMPTY
var code: InviteCode = null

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
	join_button = button("Join the table", &"PrimaryButton", try_join)
	join_button.name = "JoinButton"
	join_button.custom_minimum_size = Vector2(220, 52)
	actions.add_child(join_button)

	box.add_child(HSeparator.new())
	box.add_child(label("No code yet? Ask your DM to click Host a game, then Copy invite. Lantern connects straight to the DM's computer: nothing goes through anyone else's server.", &"Caption", true))
	_show_state()


func on_enter() -> void:
	fill_from_clipboard()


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
	if state != State.VALID:
		if state != State.INVALID:
			_set_status("Paste the join code first. It looks like %s." % InviteCode.EXAMPLE, UiTokens.WARNING)
		field.grab_focus()
		return
	_notice_text.text = "The code checks out: it points to your DM's PC. Connecting to it arrives in Phase 3 (The Table), so this early build stops here."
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
