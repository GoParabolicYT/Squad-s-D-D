class_name ChatPanel
extends VBoxContainer
## The table chat box (core/chat): the log, a line to type in, and who is typing. A lobby or table screen
## adds it in one line:
##
##   add_child(ChatPanel.new(seat))       # seat: this PC's ClientSession (Net.seat)
##
## Lines are drawn by ChatModule.line_bbcode, so BBCode someone types shows as text. What you type goes
## through ChatParser.parse on this PC first ("/w Brisk hi", "/r 1d20+5", "/help"), so a typo or a name
## nobody has is explained right here and nothing is sent. The replica only ever holds what this person
## may see (the spoiler firewall), so whispers between others never reach the log.
##
## Typing tells the table you're typing (PresenceModule), at most every few seconds. The log follows new
## lines unless you've scrolled up to read: then it stays put and "New messages" counts what arrived and
## takes you back down. Spectators chat out of character. Texts and tunables: chat.json "panel".

var seat: ClientSession
var log_view: RichTextLabel
var input: LineEdit
var send_button: Button
var typing_label: Label
var jump_button: Button
## True while the log shows its newest line and should keep doing so as lines arrive.
var following := true
## Lines that arrived while the reader was scrolled up.
var unread := 0

var _cfg: Dictionary = {}
var _notes: Array[Dictionary] = []        # {"after": message id, "bbcode"}: lines only this PC shows
var _shown: Dictionary[String, bool] = {}  # message ids in the log as last drawn
var _queued := false
var _typing_sent_at := -1                 # when we last told the table we're typing (ticks ms); -1: we aren't
var _by_code := false                     # true while the panel itself moves the scroll bar


func _init(at: ClientSession) -> void:
	seat = at
	name = "ChatPanel"
	_cfg = ChatModule.data().get("panel", {})
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", UiTokens.SPACE_2)

	var frame := PanelContainer.new()
	frame.theme_type_variation = &"Sunken"
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(frame)
	log_view = RichTextLabel.new()
	log_view.name = "Log"
	log_view.bbcode_enabled = true
	log_view.scroll_active = true
	log_view.scroll_following = false  # the panel decides (it pauses while someone reads back)
	log_view.selection_enabled = true
	log_view.context_menu_enabled = true
	log_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_view.custom_minimum_size = Vector2(0, int(_cfg.get("min_height", 160)))
	_style_log(log_view)
	log_view.get_v_scroll_bar().value_changed.connect(_on_scrolled)
	log_view.resized.connect(_on_resized)
	frame.add_child(log_view)

	jump_button = Screen.button("", &"FlatButton", jump_to_end)
	jump_button.name = "Jump"
	jump_button.tooltip_text = "Jump to the newest messages."
	jump_button.visible = false
	jump_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	add_child(jump_button)

	typing_label = Screen.label("", &"Caption")
	typing_label.name = "Typing"
	typing_label.custom_minimum_size.y = UiTokens.SIZE_CAPTION + UiTokens.SPACE_2  # no jump when it fills in
	add_child(typing_label)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	add_child(row)
	input = LineEdit.new()
	input.name = "Say"
	input.tooltip_text = "Type and press Enter. /w name message whispers; /r 1d20+5 rolls; /me waves acts it out."
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input.max_length = int((ChatModule.data().get("limits", {}) as Dictionary).get("max_text", 500)) + 40
	input.clear_button_enabled = true
	input.text_changed.connect(_on_text_changed)
	input.text_submitted.connect(func(t: String) -> void: submit(t))
	row.add_child(input)
	send_button = Screen.button(String(_cfg.get("send", "Send")), &"", func() -> void: submit(input.text))
	send_button.name = "Send"
	send_button.tooltip_text = "Send the message (Enter)."
	row.add_child(send_button)

	var timer := Timer.new()
	timer.wait_time = float(_cfg.get("typing_refresh_ms", 1000)) / 1000.0
	timer.autostart = true
	timer.timeout.connect(_show_typing)
	add_child(timer)

	seat.store.changed.connect(_on_store_changed)
	seat.lobby_changed.connect(_on_lobby_changed)
	seat.refused.connect(_on_refused)
	_show_mode()
	refresh()


func _exit_tree() -> void:
	_typing(false)


# ------------------------------------------------------------------------------------------------ sending

## What Enter does: check the text here, then send it (or show help, or say what's wrong and keep the text).
func submit(typed: String) -> Result:
	var text := typed.strip_edges()
	if text.is_empty():
		return Result.fail(&"empty", "")
	var parsed := ChatParser.parse(text, people(), seat.actor, default_kind(), seat.is_dm())
	if not parsed.ok:
		note(parsed.message, UiTokens.DANGER)
		return parsed
	var payload: Dictionary = parsed.value
	if String(payload.get("kind", "")) == "help":
		note(String(payload.get("text", "")), UiTokens.TEXT_MUTED)
		_clear_input()
		return parsed
	var sent := seat.request(ChatModule.POST, payload)
	if not sent.ok:
		note(sent.message, UiTokens.DANGER)
		return sent
	_clear_input()
	jump_to_end()  # your own line: back to the bottom
	return sent


## "say" (in character) for players; spectators may only talk out of character.
func default_kind() -> String:
	return "ooc" if is_spectator() else "say"


func is_spectator() -> bool:
	return seat.lobby_role == TableLobby.ROLE_SPECTATOR or seat.role == CommandContext.SPECTATOR


## A line only this PC shows (help, a typo explained, a refusal from the host), placed after the newest line.
func note(text: String, color: Color = UiTokens.TEXT_MUTED) -> void:
	if text.is_empty():
		return
	var last := ""
	var lines := ChatModule.log_of(seat.store.state)
	if not lines.is_empty():
		last = String((lines.back() as Dictionary).get("id", ""))
	var safe := text.replace("[", "[lb]")
	_notes.append({"after": last, "bbcode": "[color=#%s]%s[/color]" % [color.to_html(false), safe]})
	while _notes.size() > int(_cfg.get("max_notes", 20)):
		_notes.pop_front()
	jump_to_end()
	refresh()


func _clear_input() -> void:
	input.clear()
	_typing(false)


func _on_text_changed(text: String) -> void:
	_typing(not text.strip_edges().is_empty())


## Tells the table we started or stopped typing; while we keep typing, at most every typing_resend_ms.
func _typing(on: bool) -> void:
	if seat == null or not seat.is_joined():
		return
	var now := Time.get_ticks_msec()
	if on:
		if _typing_sent_at >= 0 and now - _typing_sent_at < int(_cfg.get("typing_resend_ms", 2500)):
			return
		_typing_sent_at = now
		seat.request(PresenceModule.TYPING, {"on": true})
	elif _typing_sent_at >= 0:
		_typing_sent_at = -1
		seat.request(PresenceModule.TYPING, {"on": false})


func _on_refused(command_type: StringName, _code: StringName, message: String) -> void:
	if command_type in [ChatModule.POST, ChatModule.REMOVE, ChatModule.REACT]:
		note(message, UiTokens.DANGER)


# ------------------------------------------------------------------------------------------------ showing

## Who is at the table, from the lobby view: [{"actor", "name", ...}].
func people() -> Array:
	var raw: Variant = seat.lobby.get("people", [])
	return raw if raw is Array else []


func names() -> Dictionary:
	var out := {"dm": String(_cfg.get("dm_name", "DM"))}
	for p: Variant in people():
		if p is Dictionary:
			out[String((p as Dictionary).get("actor", ""))] = String((p as Dictionary).get("name", ""))
	return out


## Redraws the log from the replica (at most once a frame when called through _queue_refresh).
func refresh() -> void:
	_queued = false
	var who := names()
	var parts := PackedStringArray()
	var ids: Dictionary[String, bool] = {}
	var fresh := 0
	for n: Dictionary in _notes:
		if String(n["after"]).is_empty():
			parts.append(String(n["bbcode"]))
	for m: Variant in ChatModule.log_of(seat.store.state):
		var msg: Dictionary = m
		var id := String(msg.get("id", ""))
		ids[id] = true
		if not _shown.has(id):
			fresh += 1
		parts.append(ChatModule.line_bbcode(msg, who))
		for n: Dictionary in _notes:
			if String(n["after"]) == id and not id.is_empty():
				parts.append(String(n["bbcode"]))
	_shown = ids
	if parts.is_empty():
		parts.append("[color=#%s]%s[/color]" % [UiTokens.TEXT_FAINT.to_html(false), String(_cfg.get("empty", "No messages yet."))])
	var keep := log_view.get_v_scroll_bar().value
	_by_code = true
	log_view.clear()
	log_view.append_text("\n".join(parts))
	_by_code = false
	if following:
		unread = 0
		_scroll_to(-1.0)
	else:
		unread += fresh
		_scroll_to(keep)
	_show_jump()
	_show_typing()


## Back to the newest line, and keep following.
func jump_to_end() -> void:
	following = true
	unread = 0
	_show_jump()
	_scroll_to(-1.0)


func _queue_refresh() -> void:
	if _queued:
		return
	_queued = true
	refresh.call_deferred()


func _on_store_changed(path: String) -> void:
	if path.is_empty() or path.begins_with(ChatModule.ROOT) or path.begins_with(PresenceModule.ROOT):
		_queue_refresh()


func _on_lobby_changed(_view: Dictionary) -> void:
	_show_mode()
	_queue_refresh()


## The box's hint: what plain text becomes for this person.
func _show_mode() -> void:
	input.placeholder_text = String(_cfg.get("placeholder_spectator" if is_spectator() else "placeholder", ""))


func _show_typing() -> void:
	if seat == null:
		return
	var who := names()
	var typing_names: Array[String] = []
	var now_ms := int(Time.get_unix_time_from_system() * 1000.0)
	for a: String in PresenceModule.typing(seat.store.state, now_ms, seat.actor):
		typing_names.append(String(who.get(a, a)))
	typing_label.text = PresenceModule.typing_line(typing_names)


func _show_jump() -> void:
	jump_button.visible = not following and unread > 0
	jump_button.text = String(_cfg.get("jump", "{count} new ↓")).format({"count": unread})


## Scrolls to `value` (-1: the end) once the new text is laid out.
func _scroll_to(value: float) -> void:
	_apply_scroll.call_deferred(value)


func _apply_scroll(value: float) -> void:
	if not is_instance_valid(log_view):
		return
	log_view.get_content_height()  # lays the text out, so the scroll bar knows its new length
	var bar := log_view.get_v_scroll_bar()
	_by_code = true
	bar.value = bar.max_value if value < 0.0 else value
	_by_code = false


func _on_scrolled(value: float) -> void:
	if _by_code:
		return
	var bar := log_view.get_v_scroll_bar()
	following = value >= bar.max_value - bar.page - float(_cfg.get("follow_slack_px", 8))
	if following:
		unread = 0
	_show_jump()


func _on_resized() -> void:
	if following:
		_scroll_to(-1.0)


## Bold and italic faces for [b] and [i] (the theme gives RichTextLabel only the regular face).
static func _style_log(view: RichTextLabel) -> void:
	var base := UiTokens.body_font()
	if base == null:
		return
	var bold := FontVariation.new()
	bold.base_font = base
	bold.variation_embolden = 0.7
	var italic := FontVariation.new()
	italic.base_font = base
	italic.variation_transform = Transform2D(Vector2(1.0, 0.0), Vector2(0.2, 1.0), Vector2.ZERO)
	view.add_theme_font_override("normal_font", base)
	view.add_theme_font_override("bold_font", bold)
	view.add_theme_font_override("italics_font", italic)
	view.add_theme_font_size_override("normal_font_size", UiTokens.SIZE_SMALL)
	view.add_theme_font_size_override("bold_font_size", UiTokens.SIZE_SMALL)
	view.add_theme_font_size_override("italics_font_size", UiTokens.SIZE_SMALL)
	view.add_theme_constant_override("line_separation", UiTokens.SPACE_1)
