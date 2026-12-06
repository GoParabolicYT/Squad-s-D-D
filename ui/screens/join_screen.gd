class_name JoinScreen
extends Screen
## Where a friend pastes the DM's join code (docs/adr/0007-self-hosted-no-third-party.md), over the same
## night scene as the main menu.
##
## One gilt-framed card: your name, then the code box with a rune seal beside it whose quarters light up
## as the code is typed, flaring gold once it checks out (a typo turns it red, with a shake). If the
## clipboard already holds a Lantern code, the box fills itself. The code is checked as it's typed or
## pasted, gently while it's still being typed and plainly once it's complete, so a typo is caught before
## anything tries to connect. Pasting the DM's whole invite message works too.
##
## Join the table: connects straight to the DM's PC (Net.join), and a lantern travels a gilt road as each
## step happens (reaching the DM's PC, at the door, at the table), with Cancel and plain reasons when it
## fails. Once in, the lobby opens. Every control explains itself on hover.

enum State { EMPTY, TYPING, VALID, INVALID }

var field: LineEdit
var paste_button: Button
var join_button: Button
var status: Label
var notice: PanelContainer
var state := State.EMPTY
var code: InviteCode = null

var name_field: LineEdit
var name_picks: NamePicks  # one-tap names from this PC's list (QA roster spec)
var cancel_button: Button
var rejoin_button: Button
var connecting := false
var doctor_button: Button  # Phase 3: shown when joining fails
var fix_it: FixItMenu  # phase 14: "Trouble joining? ▾", Net's Fix-it doctor on the problem picked
var seal: CodeSeal
var journey: JourneySteps

var _notice_text: Label
var _last_error := ""
var _panel: PanelContainer
var _rows: Array[Control] = []
var _code_full := 0  # the code box's own font size, before any shrinking
var _fitting := false


func _init() -> void:
	super()
	add_child(MenuBackdrop.new(MenuBackdrop.Mode.LIVE, 0.18))
	var column := layout_with_bar("Join a game", "Main menu")
	# Scrolls on small windows instead of cutting the Join button off (QA-002).
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(center)
	_panel = PanelContainer.new()
	_panel.name = "Card"
	_panel.theme_type_variation = &"Ornate"
	_panel.custom_minimum_size.x = 780
	center.add_child(_panel)
	var pad := MarginContainer.new()
	for side: String in ["left", "right"]:
		pad.add_theme_constant_override("margin_" + side, UiTokens.SPACE_4)
	pad.add_theme_constant_override("margin_top", UiTokens.SPACE_5)
	pad.add_theme_constant_override("margin_bottom", UiTokens.SPACE_3)
	_panel.add_child(pad)
	_panel.add_child(OrnateFrame.new(true))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UiTokens.SPACE_3)
	pad.add_child(box)

	_row(box, _centered(label("A SEAT AT THE TABLE", &"Banner")))
	_row(box, _centered(label("Join a game", &"H1")))
	_row(box, _centered(label("Paste the join code your DM sent you. That's all you need: no account, no setup.", &"Muted", true)))
	_row(box, OrnateDivider.new())

	_row(box, _caption("YOUR NAME", "What the table calls you. The DM sees it in the lobby, and so does everyone else at the table."))
	name_field = LineEdit.new()
	name_field.name = "YourName"
	name_field.placeholder_text = "What the table calls you, e.g. your character's player name"
	name_field.max_length = TableLobby.MAX_NAME
	name_field.text = PlayerIdentity.display_name()
	name_field.tooltip_text = "Your name at the table. If the DM reserved a seat under this name, you get it automatically."
	_row(box, name_field)
	name_picks = NamePicks.new()
	name_picks.picked.connect(func(n: String) -> void:
		if not name_field.editable:
			return
		name_field.text = n
		name_field.caret_column = n.length()
		UiFeedback.play(&"ui.click"))
	_row(box, name_picks)

	_row(box, _caption("JOIN CODE", "The code from your DM's invite. It tells Lantern how to reach the DM's PC, and nothing else."))
	var code_row := HBoxContainer.new()
	code_row.add_theme_constant_override("separation", UiTokens.SPACE_3)
	_row(box, code_row)
	seal = CodeSeal.new()
	seal.tooltip_text = "Lights up as you type the code: one quarter for each group of four. Gold means the code checks out."
	seal.mouse_filter = Control.MOUSE_FILTER_PASS
	code_row.add_child(seal)
	field = LineEdit.new()
	field.name = "Code"
	field.theme_type_variation = &"CodeInput"
	field.placeholder_text = "XXXX-XXXX-XXXX-XXXX"
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	field.alignment = HORIZONTAL_ALIGNMENT_CENTER
	field.caret_blink = true
	field.clear_button_enabled = true
	field.tooltip_text = "The join code. Capitals, spaces and dashes don't matter, and you can paste the DM's whole invite message."
	field.text_changed.connect(_on_text_changed)
	field.text_submitted.connect(func(_t: String) -> void: try_join())
	field.custom_minimum_size.y = 64  # steady, whatever size the letters end up
	field.resized.connect(_fit_code)
	code_row.add_child(field)
	paste_button = button("Paste", &"", paste_from_clipboard)
	paste_button.name = "Paste"
	paste_button.custom_minimum_size = Vector2(110, 64)
	paste_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	paste_button.tooltip_text = "Paste the code you copied (Ctrl+V works in the box too)"
	code_row.add_child(paste_button)

	status = label("", &"", true)
	status.name = "Status"
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_row(box, status)

	journey = JourneySteps.new()
	journey.visible = false
	journey.tooltip_text = "How joining is going: first Lantern reaches the DM's PC, then you wait at the door until you're let in, then you're at the table."
	journey.mouse_filter = Control.MOUSE_FILTER_PASS
	box.add_child(journey)

	notice = PanelContainer.new()
	notice.theme_type_variation = &"Sunken"
	notice.visible = false
	_notice_text = label("", &"", true)
	notice.add_child(_notice_text)
	box.add_child(notice)

	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_theme_constant_override("separation", UiTokens.SPACE_2)
	_row(box, actions)
	rejoin_button = button("", &"FlatButton", rejoin_last)
	rejoin_button.name = "Rejoin"
	rejoin_button.tooltip_text = "Join the last table you were at again, with the same address and seat."
	rejoin_button.visible = false
	actions.add_child(rejoin_button)
	# Phase 3: when joining fails, the Connection Doctor checks each step from this side.
	doctor_button = button("Open Connection Doctor", &"FlatButton", open_doctor)
	doctor_button.name = "Doctor"
	doctor_button.visible = false
	doctor_button.tooltip_text = "Checks each step between you and the DM's PC, and says in plain words what's in the way."
	actions.add_child(doctor_button)
	# Phase 14: whatever the trouble, Net's Fix-it doctor is a click away, with the code typed so far.
	fix_it = FixItMenu.new(&"join", "Trouble joining?  ▾")
	fix_it.open_fix = func(fix: String) -> void:
		Bus.go(&"doctor", {"side": "player", "fix": fix, "context": {"code_text": field.text.strip_edges()}})
	actions.add_child(fix_it)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_child(spacer)
	cancel_button = button("Cancel", &"FlatButton", cancel_join)
	cancel_button.name = "Cancel"
	cancel_button.visible = false
	cancel_button.tooltip_text = "Stop trying to join. Nothing is lost; you can try again straight away."
	actions.add_child(cancel_button)
	join_button = button("Join the table", &"PrimaryButton", try_join)
	join_button.name = "JoinButton"
	join_button.custom_minimum_size = Vector2(240, 54)
	join_button.tooltip_text = "Connect to the DM's PC. You'll wait at the door until the DM lets you in, if they've asked to."
	actions.add_child(join_button)

	_row(box, OrnateDivider.new(false, UiTokens.GOLD_DEEP))
	_row(box, _centered(label("No code yet? Ask your DM to click Host a game, then Copy invite. Lantern connects straight to the DM's computer: nothing goes through anyone else's server.", &"Caption", true)))
	_show_state()


func on_enter() -> void:
	Net.join_state_changed.connect(_on_join_state)
	var last := PlayerIdentity.last_table()
	if not str(last.get("code", "")).is_empty():
		rejoin_button.text = "↺  Rejoin %s" % (str(last.get("name", "")) if not str(last.get("name", "")).is_empty() else "your last table")
		rejoin_button.tooltip_text = "Uses the code that worked last time: %s" % str(last.get("code", ""))
		rejoin_button.visible = true
	fill_from_clipboard()
	_entrance()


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
		UiFeedback.wobble(seal)
		field.grab_focus()
		return
	var who := name_field.text.strip_edges()
	if who.is_empty():
		_show_notice("Type your name first, so the table knows who's joining.", UiTokens.WARNING)
		UiFeedback.wobble(name_field)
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
	journey.visible = false
	_show_notice("Cancelled. Press Join the table to try again.", UiTokens.TEXT_MUTED)


func _on_join_state(s: StringName, text: String) -> void:
	match s:
		&"connecting", &"hello", &"reconnecting":
			journey.reach(0)
			_show_notice(text, UiTokens.INFO)
		&"waiting":
			journey.reach(1)
			_show_notice("You're at the door. The DM will let you in shortly.", UiTokens.INFO)
		&"joined":
			journey.reach(2)
			_set_connecting(false)
			Bus.replace(&"lobby")
		&"failed":
			journey.visible = true
			journey.fail()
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
	name_picks.visible = not on
	if on:
		journey.reset()
		journey.visible = true
		journey.reach(0)
	UiMotion.breathe(join_button, not on and state == State.VALID)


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
	_fit_code()
	_show_state()


func _show_state() -> void:
	join_button.disabled = state != State.VALID or connecting
	var have := field.text.strip_edges().replace("-", "").replace(" ", "").length()
	seal.show_code(state, 1.0 if state == State.VALID else float(have) / InviteCode.MIN_LENGTH)
	match state:
		State.EMPTY:
			_set_status("It looks like %s. Capitals, spaces and dashes don't matter." % InviteCode.EXAMPLE, UiTokens.TEXT_MUTED)
		State.TYPING:
			_set_status("Keep going: %d of %d characters so far." % [have, InviteCode.MIN_LENGTH], UiTokens.TEXT_MUTED)
		State.VALID:
			_set_status("✓  The code checks out.", UiTokens.SUCCESS)
		State.INVALID:
			_set_status(_last_error, UiTokens.DANGER)
	if is_inside_tree():
		UiMotion.breathe(join_button, state == State.VALID and not connecting)


## Long codes (a custom port, an IPv6 address) add groups: the letters shrink so the whole code shows.
## The code font is monospace, so its width scales exactly with its size and one ratio is enough. The
## size is worked out from the box's full size, never from the current one, and changed only when it
## differs: a new size resizes the box, which calls this again, and that call must change nothing.
func _fit_code() -> void:
	if _fitting or not field.is_inside_tree():
		return
	_fitting = true
	if not field.has_theme_font_size_override(&"font_size"):
		_code_full = field.get_theme_font_size(&"font_size")
	var shown := field.text if not field.text.is_empty() else field.placeholder_text
	var room := field.size.x - field.get_theme_stylebox(&"normal").get_minimum_size().x - 48.0  # the clear button
	var wide := field.get_theme_font(&"font").get_string_size(shown, HORIZONTAL_ALIGNMENT_LEFT, -1, _code_full).x
	var want := _code_full
	if room > 0.0 and wide > room:
		want = maxi(UiTokens.SIZE_SMALL, floori(_code_full * room / wide))
	if want == _code_full:
		if field.has_theme_font_size_override(&"font_size"):
			field.remove_theme_font_size_override(&"font_size")
	elif field.get_theme_font_size(&"font_size") != want:
		field.add_theme_font_size_override(&"font_size", want)
	_fitting = false


func _set_status(text: String, color: Color) -> void:
	status.text = text
	status.add_theme_color_override("font_color", color)


# ------------------------------------------------------------------------------------------------ building

## Adds a row to the card and remembers it for the entrance.
func _row(box: VBoxContainer, c: Control) -> Control:
	box.add_child(c)
	_rows.append(c)
	return c


static func _centered(l: Label) -> Label:
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return l


func _caption(text: String, tip: String) -> Label:
	var l := label(text, &"Banner")
	l.tooltip_text = tip
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	return l


## The card settles into place and its rows arrive one after another.
func _entrance() -> void:
	if UiTokens.reduce_motion():
		return
	await get_tree().process_frame
	if not is_inside_tree():
		return
	UiMotion.settle(_panel)
	UiMotion.stagger(_rows, 0.08, 0.035)
