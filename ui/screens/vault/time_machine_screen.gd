class_name TimeMachineScreen
extends Screen
## The Time Machine (Phase 2.9): a campaign's sessions, checkpoints and actions on the left; click any
## moment to see the table as it was on the right, then restore it or bookmark it.
##
## Restoring never deletes anything: it starts a new timeline from that moment, and the Timeline menu
## switches between them. So it happens at once, with Undo in the toast, instead of asking first.
## params: {"campaign_id": String}

const EVENTS_PER_PAGE := 120
const STATE_LINES := 80
const DIFF_LINES := 10

var vault: VaultService
var campaign_id := ""
var branch := ""
var end_seq := 0
var selected_seq := -1
var title_label: Label
var branch_picker: OptionButton
var timeline_list: VBoxContainer
var preview_title: Label
var preview_sub: Label
var diff_label: Label
var state_box: VBoxContainer
var restore_button: Button
var checkpoint_button: Button

var _branches: Array[Dictionary] = []
var _shown: Dictionary = {}  # session id -> how many of its latest actions are listed (0 = folded)
var _rows: Dictionary = {}  # action number -> its Button, to show which is selected
var _group := ButtonGroup.new()
var _now_flat: Dictionary = {}
var _events: Dictionary = {}  # action number -> event dictionary, for what's listed


func _init() -> void:
	super()
	var bg := ColorRect.new()
	bg.color = UiTokens.BG
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	var column := layout_with_bar("Time Machine", "Campaigns")
	title_label = bar_row.get_child(1) as Label
	var picker_label := label("Timeline", &"Caption")
	picker_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar_row.add_child(picker_label)
	branch_picker = OptionButton.new()
	branch_picker.name = "Timeline"
	branch_picker.custom_minimum_size = Vector2(280, UiTokens.TARGET_MIN)
	branch_picker.tooltip_text = "Every timeline this campaign has. Restoring a past moment adds one; none is ever deleted."
	branch_picker.item_selected.connect(_on_branch_picked)
	bar_row.add_child(branch_picker)

	var margin := MarginContainer.new()
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_5)
	column.add_child(margin)
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", UiTokens.SPACE_5)
	margin.add_child(cols)

	var history := card("History")
	var history_panel := panel_of(history)
	history_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	history_panel.size_flags_stretch_ratio = 1.1
	cols.add_child(history_panel)
	history.add_child(label("Every session, checkpoint and action. Click a moment to see the table as it was.", &"Muted", true))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	history.add_child(scroll)
	timeline_list = VBoxContainer.new()
	timeline_list.name = "History"
	timeline_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	timeline_list.add_theme_constant_override("separation", UiTokens.SPACE_1)
	scroll.add_child(timeline_list)

	var preview := card("")
	var preview_panel := panel_of(preview)
	preview_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(preview_panel)
	preview_title = label("", &"H2")
	preview_title.name = "PreviewTitle"
	preview.add_child(preview_title)
	preview_sub = label("", &"Muted", true)
	preview.add_child(preview_sub)
	diff_label = label("", &"", true)
	diff_label.name = "Difference"
	preview.add_child(diff_label)
	var sunken := PanelContainer.new()
	sunken.theme_type_variation = &"Sunken"
	sunken.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview.add_child(sunken)
	var state_scroll := ScrollContainer.new()
	state_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sunken.add_child(state_scroll)
	state_box = VBoxContainer.new()
	state_box.name = "State"
	state_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	state_box.add_theme_constant_override("separation", UiTokens.SPACE_1)
	state_scroll.add_child(state_box)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", UiTokens.SPACE_2)
	preview.add_child(actions)
	restore_button = button("Restore to this moment", &"PrimaryButton", restore_selected)
	restore_button.name = "Restore"
	actions.add_child(restore_button)
	checkpoint_button = button("Name a checkpoint here…", &"", name_checkpoint)
	checkpoint_button.name = "Checkpoint"
	actions.add_child(checkpoint_button)
	preview.add_child(label("Restoring starts a new timeline from that moment. Nothing is deleted: the timeline you're on now is kept, and the Timeline menu switches back.", &"Caption", true))


func on_enter() -> void:
	vault = VaultUi.vault(get_tree())
	campaign_id = String(params.get("campaign_id", vault.open_id()))
	if not vault.library.exists(campaign_id):
		Bus.toast("That campaign isn't there any more.", Bus.WARNING)
		return
	title_label.text = "Time Machine  ·  %s" % String(vault.library.describe(campaign_id)["name"])
	vault.timeline_changed.connect(reload)
	reload()


func on_exit() -> void:
	if vault != null and vault.timeline_changed.is_connected(reload):
		vault.timeline_changed.disconnect(reload)


func default_focus() -> Control:
	return restore_button


## Rebuilds everything from disk: the campaign's current timeline, its history, and the selection.
func reload() -> void:
	var pos := vault.position(campaign_id)
	branch = String(pos["branch"])
	end_seq = int(pos["seq"])
	var now := vault.preview(campaign_id, branch, end_seq)
	_now_flat = VaultUi.flatten((now.value as Dictionary)["state"], "", {}) if now.ok else {}
	_fill_branches()
	_build_history()
	select(selected_seq if selected_seq >= 0 and selected_seq <= end_seq else end_seq)


func _fill_branches() -> void:
	_branches = vault.timeline(campaign_id).branches()
	branch_picker.clear()
	for i in range(_branches.size()):
		var b := _branches[i]
		branch_picker.add_item(String(b["name"]))
		if String(b["id"]) == branch:
			branch_picker.select(i)


# ------------------------------------------------------------------------------------------------ history

func _build_history() -> void:
	for child in timeline_list.get_children():
		timeline_list.remove_child(child)
		child.queue_free()
	_rows.clear()
	_events.clear()
	_group = ButtonGroup.new()
	_group.allow_unpress = false
	var tl := vault.timeline(campaign_id)
	var items := tl.summary(branch, end_seq)
	var last_session := ""
	for item in items:
		if String(item["type"]) == "session":
			last_session = String(item["id"])
	timeline_list.add_child(_moment_row(0, "The very start", "Before anything happened", &""))
	for item in items:
		match String(item["type"]):
			"session":
				_session_rows(tl, item, String(item["id"]) == last_session)
			"checkpoint":
				_checkpoint_row(item)
			"branch":
				var b := label("↳  This timeline starts here: restored from action #%d of \"%s\"." % [int(item["seq"]), _branch_name(String(item["parent"]))], &"Caption", true)
				b.add_theme_color_override("font_color", UiTokens.INFO)
				timeline_list.add_child(_padded(b, UiTokens.SPACE_2))


func _session_rows(tl: CampaignTimeline, item: Dictionary, latest: bool) -> void:
	var id := String(item["id"])
	var from := int(item["from"])
	var to := int(item["to"])
	var count := maxi(0, to - from + 1)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UiTokens.SPACE_3)
	var texts := VBoxContainer.new()
	texts.add_theme_constant_override("separation", 0)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(texts)
	texts.add_child(label("Session %d" % int(item["number"]), &"H3"))
	var ended := int(item.get("ended", 0))
	var span := VaultUi.when(int(item["started"])) + ((" – %s" % VaultUi.clock_time(ended)) if ended > 0 else "  (now)")
	var detail := "%s  ·  %s" % [span, VaultUi.plural(count, "action")]
	if bool(item.get("crashed", false)):
		detail += "  ·  recovered after Lantern stopped unexpectedly"
	if bool(item.get("clipped", false)):
		detail += "  ·  continues on another timeline"
	texts.add_child(label(detail, &"Muted", true))
	if not _shown.has(id):
		_shown[id] = EVENTS_PER_PAGE if latest else 0
	if count > 0:
		var toggle := button("Hide actions" if int(_shown[id]) > 0 else "Show actions", &"FlatButton", func() -> void:
			_shown[id] = 0 if int(_shown[id]) > 0 else EVENTS_PER_PAGE
			_build_history()
			select(selected_seq))
		toggle.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(toggle)
	timeline_list.add_child(_padded(head, UiTokens.SPACE_3))
	var shown := mini(int(_shown[id]), count)
	if shown <= 0:
		return
	if shown < count:
		timeline_list.add_child(button("Show %d earlier actions" % mini(EVENTS_PER_PAGE, count - shown), &"FlatButton", func() -> void:
			_shown[id] = int(_shown[id]) + EVENTS_PER_PAGE
			_build_history()
			select(selected_seq)))
	for e in tl.events(branch, to - shown, to):
		var seq := int(e.get("seq", 0))
		_events[seq] = e
		var who := _who(String(e.get("actor", "")))
		timeline_list.add_child(_moment_row(seq, vault.describe_event(e), "%s  ·  %s" % [who, VaultUi.clock_time(int(e.get("at_ms", 0)))], &""))


func _checkpoint_row(item: Dictionary) -> void:
	var seq := int(item["seq"])
	var row := HBoxContainer.new()
	var b := _moment_row(seq, "◆  " + String(item["name"]), "Checkpoint  ·  %s" % VaultUi.when(int(item["at"])), &"checkpoint")
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(b)
	var rename := button("Rename", &"FlatButton", rename_checkpoint.bind(String(item["id"]), String(item["name"])))
	rename.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(rename)
	timeline_list.add_child(row)


## One clickable moment: "#121  Added 5 to the counter" with a quieter detail on the right.
func _moment_row(seq: int, text: String, detail: String, kind: StringName) -> Button:
	var b := Button.new()
	b.name = "Moment_%d" % seq
	b.theme_type_variation = &"FlatButton"
	b.toggle_mode = true
	b.button_group = _group
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size.y = 34
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	b.clip_text = true
	var short := text if text.length() <= 46 else text.left(45).strip_edges() + "…"
	b.text = ("#%d   %s" % [seq, short]) if kind != &"checkpoint" else short
	b.tooltip_text = "%s\n%s" % [text, detail]
	if kind == &"checkpoint":
		b.add_theme_color_override("font_color", UiTokens.ACCENT)
		b.add_theme_color_override("font_hover_color", UiTokens.ACCENT_HOVER)
		b.add_theme_color_override("font_pressed_color", UiTokens.ACCENT_HOVER)
	b.pressed.connect(select.bind(seq))
	var right := label(detail, &"Caption")
	right.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
	right.offset_left = -260
	right.offset_right = -UiTokens.SPACE_3
	right.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(right)
	if not _rows.has(seq) or kind == &"":
		_rows[seq] = b
	return b


static func _padded(c: Control, top: int) -> Control:
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_top", top)
	m.add_theme_constant_override("margin_left", UiTokens.SPACE_2)
	m.add_child(c)
	return m


func _who(actor: String) -> String:
	if actor == "dm":
		return "DM"
	return actor.replace("_", " ").capitalize() if not actor.is_empty() else "Someone"


func _branch_name(id: String) -> String:
	for b in _branches:
		if String(b["id"]) == id:
			return String(b["name"])
	return "another timeline"


# ------------------------------------------------------------------------------------------------ preview

## Shows the table just after action `seq`.
func select(seq: int) -> void:
	selected_seq = seq
	if _rows.has(seq):
		(_rows[seq] as Button).set_pressed_no_signal(true)
	var r := vault.preview(campaign_id, branch, seq)
	for child in state_box.get_children():
		state_box.remove_child(child)
		child.queue_free()
	if not r.ok:
		preview_title.text = "Can't show action #%d" % seq
		preview_sub.text = r.message
		diff_label.text = ""
		restore_button.disabled = true
		return
	var e: Dictionary = _events.get(seq, {})
	if e.is_empty() and seq > 0:
		var found := vault.timeline(campaign_id).events(branch, seq - 1, seq)
		e = found[0] if not found.is_empty() else {}
	if seq == end_seq:
		preview_title.text = "Now  ·  action #%d" % seq
	elif seq == 0:
		preview_title.text = "The very start"
	else:
		preview_title.text = "Just after action #%d" % seq
	if not e.is_empty():
		preview_sub.text = "%s  ·  %s  ·  %s" % [vault.describe_event(e), _who(String(e.get("actor", ""))), VaultUi.when(int(e.get("at_ms", 0)))]
	else:
		preview_sub.text = "The latest moment of this timeline." if seq == end_seq else ("How the campaign began." if seq == 0 else "")
	var flat := VaultUi.flatten((r.value as Dictionary)["state"], "", {})
	var changed := PackedStringArray()
	var keys: Array = flat.keys()
	keys.sort()
	for k: Variant in keys:
		if String(_now_flat.get(k, "")) != String(flat[k]):
			changed.append("%s: %s (now %s)" % [k, flat[k], _now_flat.get(k, "gone")])
	for k: Variant in _now_flat:
		if not flat.has(k):
			changed.append("%s: not there yet (now %s)" % [k, _now_flat[k]])
	if seq == end_seq:
		diff_label.text = "This is how the table is right now."
	elif changed.is_empty():
		diff_label.text = "The table looked just like it does now."
	else:
		var shown := changed.slice(0, DIFF_LINES)
		diff_label.text = "Different from now:\n• " + "\n• ".join(shown) + ("\n…and %d more." % (changed.size() - DIFF_LINES) if changed.size() > DIFF_LINES else "")
	diff_label.add_theme_color_override("font_color", UiTokens.TEXT if seq != end_seq else UiTokens.TEXT_MUTED)
	var n := 0
	for k: Variant in keys:
		if n >= STATE_LINES:
			state_box.add_child(label("…and %d more" % (keys.size() - n), &"Caption"))
			break
		var row := HBoxContainer.new()
		var key := label(String(k), &"Muted")
		key.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		key.clip_text = true
		row.add_child(key)
		var value := label(String(flat[k]), &"Mono")
		value.add_theme_font_override("font", UiTokens.mono_font())
		row.add_child(value)
		state_box.add_child(row)
		n += 1
	restore_button.disabled = seq == end_seq
	restore_button.tooltip_text = "This is already the latest moment." if seq == end_seq else "Start a new timeline from just after action #%d." % seq


func restore_selected() -> void:
	if selected_seq < 0 or selected_seq == end_seq:
		return
	var previous := branch
	var seq := selected_seq
	var r := vault.restore(campaign_id, branch, seq, "Restored from #%d" % seq)
	if not r.ok:
		Bus.toast(r.message, Bus.ERROR)
		return
	selected_seq = -1
	reload()
	Bus.toast("Back at action #%d, on a new timeline. The one you were on is kept in the Timeline menu." % seq, Bus.SUCCESS, "Undo", func() -> void:
		var back := vault.switch_branch(campaign_id, previous)
		if not back.ok:
			Bus.toast(back.message, Bus.ERROR))


func name_checkpoint() -> void:
	var seq := selected_seq
	_ask_name("Name a checkpoint", "A bookmark at action #%d, so it's easy to find (and go back to) later." % seq, "", func(text: String) -> void:
		var r := vault.add_checkpoint(campaign_id, branch, seq, text)
		Bus.toast("Checkpoint \"%s\" added." % String((r.value as Dictionary)["name"]) if r.ok else r.message, Bus.SUCCESS if r.ok else Bus.ERROR))


func rename_checkpoint(id: String, current: String) -> void:
	_ask_name("Rename checkpoint", "", current, func(text: String) -> void:
		var r := vault.rename_checkpoint(campaign_id, id, text)
		if not r.ok:
			Bus.toast(r.message, Bus.ERROR))


func _ask_name(title_text: String, message: String, current: String, done: Callable) -> void:
	var d := Modal.new()
	d.set_title(title_text)
	d.set_message(message)
	var field := LineEdit.new()
	field.name = "CheckpointName"
	field.text = current
	field.placeholder_text = "Before the vault door"
	field.max_length = CampaignManifest.MAX_NAME
	field.custom_minimum_size.y = UiTokens.TARGET_MIN
	d.body.add_child(field)
	d.add_button("Cancel", false)
	var ok := d.add_button("Save", true, &"PrimaryButton")
	field.text_submitted.connect(func(_t: String) -> void: ok.pressed.emit())
	d.closed.connect(func(accepted: bool) -> void:
		if accepted:
			done.call(field.text))
	d.open()
	field.grab_focus.call_deferred()


func _on_branch_picked(index: int) -> void:
	if index < 0 or index >= _branches.size():
		return
	var target := String(_branches[index]["id"])
	if target == branch:
		return
	var previous := branch
	var r := vault.switch_branch(campaign_id, target)
	if not r.ok:
		Bus.toast(r.message, Bus.ERROR)
		reload()
		return
	selected_seq = -1
	reload()
	Bus.toast("Now on \"%s\"." % String(_branches[index]["name"]), Bus.SUCCESS, "Undo", func() -> void: vault.switch_branch(campaign_id, previous))
