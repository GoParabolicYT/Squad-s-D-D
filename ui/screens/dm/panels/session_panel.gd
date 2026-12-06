class_name SessionPanel
extends DmPanel
## The session at a glance (Phases 9.1, 9.13): the table's phase from the lobby (setting the scene, playing,
## a break), the numbered session record with attendance and XP, the "Previously on..." intro, the recap
## (drafted from what the party saw, then edited) and Stars & Wishes.
##
## The phase itself belongs to the lobby (core/lobby); this panel only asks it to change, through
## StoryLink.lobby_request. Without a lobby it still keeps the session record.

const PHASES := {"lobby": "In the lobby", "prep": "Setting the scene", "playing": "Playing", "break": "On a break"}
const PHASE_COLORS := {"lobby": UiTokens.TEXT_MUTED, "prep": UiTokens.INFO, "playing": UiTokens.SUCCESS, "break": UiTokens.WARNING}
const STATUS_NAMES := {"present": "Present", "absent": "Absent", "late": "Late", "away": "Stepped away"}

var _phase_row: HBoxContainer
var _scene_note: LineEdit
var _record: VBoxContainer
var _attendance: VBoxContainer
var _prev_title: Label
var _prev_edit: TextEdit
var _prev_tools: HBoxContainer
var _recap_title: Label
var _recap_edit: TextEdit
var _recap_tools: HBoxContainer
var _feedback: VBoxContainer
var _tick: Timer
var _prev_target := ""    # "<n>/<key>" the "Previously on..." box edits
var _recap_target := 0    # the session the recap box edits


func watches() -> PackedStringArray:
	return PackedStringArray([SessionModule.ROOT])


func build() -> void:
	watch_lobby()
	var body := DmUi.column(UiTokens.SPACE_2)
	add_child(DmUi.scroll(body))
	_phase_row = DmUi.row(6)
	body.add_child(_phase_row)
	_scene_note = LineEdit.new()
	_scene_note.placeholder_text = "What players see while you set the scene (optional)"
	_scene_note.max_length = 140
	body.add_child(_scene_note)
	var prep := HFlowContainer.new()
	prep.add_theme_constant_override("h_separation", 6)
	prep.add_theme_constant_override("v_separation", 6)
	body.add_child(prep)
	prep.add_child(DmUi.button("Import prepared campaign", import_campaign, &"",
		"Brings in the NPCs, handouts, quests, codex, tracks, tables and shops prepared in your DM campaign pack. Everything starts hidden; importing again updates the text and never duplicates."))
	prep.add_child(DmUi.flat("Roster from seats", roster_from_seats, "Puts every seated player on the roster (it also happens by itself while you host)"))
	_record = DmUi.column(4)
	body.add_child(_record)
	_attendance = DmUi.column(2)
	body.add_child(_attendance)

	_prev_title = DmUi.header("Previously on...")
	body.add_child(_prev_title)
	_prev_edit = _text_box("Read this aloud to open the session. Draft it from last session, then make it yours.")
	_prev_edit.focus_exited.connect(_save_previously)
	body.add_child(_prev_edit)
	_prev_tools = DmUi.row(6)
	body.add_child(_prev_tools)

	_recap_title = DmUi.header("Recap")
	body.add_child(_recap_title)
	_recap_edit = _text_box("What happened, for the players' journal and your group chat.")
	_recap_edit.focus_exited.connect(_save_recap)
	body.add_child(_recap_edit)
	_recap_tools = DmUi.row(6)
	body.add_child(_recap_tools)

	body.add_child(DmUi.header("Stars & wishes"))
	_feedback = DmUi.column(2)
	body.add_child(_feedback)
	_tick = Timer.new()
	_tick.wait_time = 15.0
	_tick.timeout.connect(func() -> void:
		if link != null and link.phase() == "break":
			mark_dirty())
	_tick.autostart = true
	add_child(_tick)


func refresh() -> void:
	var s := state()
	_fill_phase()
	var cur := SessionModule.current(s)
	var running := not cur.is_empty() and int(cur.get("end_seq", 0)) == 0
	_fill_record(s, cur, running)
	_fill_attendance(s, cur, running)
	_fill_previously(s, cur, running)
	_fill_recap(cur)
	_fill_feedback(s, cur)


# ------------------------------------------------------------------------------------------------ prepared campaign

## Imports the DM's prepared campaign (StoryPackImport) and says what came in.
func import_campaign() -> Result:
	if link == null:
		return Result.fail(&"no_table", "Open a table first.")
	var r := StoryPackImport.run(link)
	if not r.ok:
		DmUi.toast(self, r.message, &"warning")
		return r
	DmUi.toast(self, StoryPackImport.summary(r.value), &"success")
	return r


## Seated players become the roster now (the host does it by itself; this is for a table opened another way).
func roster_from_seats() -> int:
	if link == null or not link.has_lobby():
		DmUi.toast(self, "Open the table's lobby first: the roster comes from its seats.")
		return 0
	var n := 0
	for cmd in SessionRoster.commands(link.state(), link.lobby):
		if link.request(cmd.type, cmd.payload).ok:
			n += 1
	DmUi.toast(self, "The roster is up to date." if n == 0 else "Added or updated %d player%s." % [n, "" if n == 1 else "s"], &"success")
	return n


# ------------------------------------------------------------------------------------------------ phase

func _fill_phase() -> void:
	DmUi.clear(_phase_row)
	if link == null or not link.has_lobby():
		var l := DmUi.small("No table lobby connected: the phase (setting the scene, playing, breaks) shows here when a table is open.", UiTokens.SIZE_CAPTION, &"Caption")
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_phase_row.add_child(l)
		_scene_note.visible = false
		return
	var phase := link.phase()
	var lobby := link.lobby
	var chip_text := String(PHASES.get(phase, phase.capitalize()))
	if phase == "break":
		var left := maxi(0, int(lobby.get("break_until_ms", 0)) - link.now_ms())
		chip_text += ": %d min left" % ceili(left / 60000.0)
	elif phase == "prep" and not String(lobby.get("scene_note", "")).is_empty():
		chip_text += ": " + String(lobby["scene_note"])
	var chip := DmUi.chip(chip_text, PHASE_COLORS.get(phase, UiTokens.TEXT_MUTED), "The table's phase: every player sees it.")
	_phase_row.add_child(chip)
	_phase_row.add_child(DmUi.spacer())
	_scene_note.visible = phase in ["lobby", "playing"]
	match phase:
		"lobby":
			_phase_row.add_child(DmUi.button("Set the scene", _set_scene, &"", "Players see you're preparing the scene"))
		"prep":
			_phase_row.add_child(DmUi.button("Reveal the scene", func() -> void: link.lobby_request("reveal_scene"), &"PrimaryButton", "Show the scene and start playing"))
		"playing":
			_phase_row.add_child(DmUi.button("Set the scene", _set_scene, &"", "Hide the map while you set up the next scene"))
			_phase_row.add_child(DmUi.button("Break (10 min)", func() -> void: link.lobby_request("take_break", {"minutes": 10}), &"", "Everyone sees a break timer"))
		"break":
			_phase_row.add_child(DmUi.button("End the break", func() -> void: link.lobby_request("end_break"), &"PrimaryButton"))


func _set_scene() -> void:
	if link.lobby_request("set_scene", {"note": _scene_note.text}).ok:
		_scene_note.text = ""


# ------------------------------------------------------------------------------------------------ record

func _fill_record(s: Dictionary, cur: Dictionary, running: bool) -> void:
	DmUi.clear(_record)
	var r := DmUi.row(6)
	_record.add_child(r)
	if running:
		var t := DmUi.label("Session %d%s" % [int(cur["n"]), (": " + String(cur["title"])) if not String(cur.get("title", "")).is_empty() else ""], &"H3")
		t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		r.add_child(t)
		var started := int(cur.get("started_ms", 0))
		if started > 0 and link != null:
			r.add_child(DmUi.small("began " + DmUi.ago(started, link.now_ms()), UiTokens.SIZE_CAPTION, &"Caption"))
		var r2 := DmUi.row(6)
		_record.add_child(r2)
		r2.add_child(DmUi.small("XP", UiTokens.SIZE_SMALL, &"Muted"))
		var xp := SpinBox.new()
		xp.max_value = 1000000
		xp.step = 25
		xp.value = int(cur.get("xp", 0))
		xp.tooltip_text = "XP for the session (in the recap)"
		xp.custom_minimum_size.x = 90
		r2.add_child(xp)
		r2.add_child(DmUi.spacer())
		r2.add_child(DmUi.button("End session", func() -> void: _end(int(xp.value)), &"", "Close the record (undo reopens it). The table goes back to the lobby."))
		return
	var next := SessionModule.current_number(s) + 1
	var title := LineEdit.new()
	title.placeholder_text = "Session %d title (optional)" % next
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_child(title)
	r.add_child(DmUi.button("Begin session %d" % next, func() -> void: _begin(title.text), &"PrimaryButton",
		"Start the session record (attendance, recap) and the table's play"))
	if not cur.is_empty():
		_record.add_child(DmUi.small("Session %d ended%s." % [int(cur["n"]), (" with %d XP" % int(cur.get("xp", 0))) if int(cur.get("xp", 0)) > 0 else ""],
			UiTokens.SIZE_CAPTION, &"Caption"))


func _begin(title: String) -> void:
	if not request(SessionModule.START, {"title": title.strip_edges()}).ok:
		return
	if link.has_lobby():
		match link.phase():
			"lobby":
				link.lobby_request("start")
			"prep":
				link.lobby_request("reveal_scene")


func _end(xp: int) -> void:
	_save_previously()
	_save_recap()
	if request(SessionModule.END, {"xp": xp}).ok and link.has_lobby() and link.phase() != "lobby":
		link.lobby_request("back_to_lobby")


func _fill_attendance(s: Dictionary, cur: Dictionary, running: bool) -> void:
	DmUi.clear(_attendance)
	if not running:
		return
	var roster := SessionModule.roster(s)
	if roster.is_empty():
		return
	_attendance.add_child(DmUi.header("Attendance"))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	grid.add_theme_constant_override("v_separation", 2)
	_attendance.add_child(grid)
	var att: Dictionary = cur.get("attendance", {})
	for pid: String in roster:
		var name_label := DmUi.small(SessionModule.display_name(s, pid) + "  (" + String((roster[pid] as Dictionary).get("character", "")) + ")", UiTokens.SIZE_SMALL)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		grid.add_child(name_label)
		var pick := OptionButton.new()
		pick.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
		for st: String in SessionModule.STATUSES:
			pick.add_item(String(STATUS_NAMES[st]))
		pick.selected = SessionModule.STATUSES.find(String(att.get(pid, "present")))
		pick.item_selected.connect(func(i: int) -> void: request(SessionModule.ATTENDANCE, {"player": pid, "status": SessionModule.STATUSES[i]}))
		grid.add_child(pick)


# ------------------------------------------------------------------------------------------------ texts

func _fill_previously(s: Dictionary, cur: Dictionary, running: bool) -> void:
	DmUi.clear(_prev_tools)
	if cur.is_empty():
		_prev_target = ""
		_prev_title.text = "PREVIOUSLY ON..."
		_set_text(_prev_edit, "", false)
		_prev_tools.add_child(DmUi.small("Write it once the first session has ended.", UiTokens.SIZE_CAPTION, &"Caption"))
		return
	var n := int(cur["n"])
	var key := "previously" if running else "next_previously"
	_prev_target = "%d/%s" % [n, key]
	_prev_title.text = ("PREVIOUSLY ON... (SESSION %d)" % n) if running else ("PREVIOUSLY ON... (FOR SESSION %d)" % (n + 1))
	_set_text(_prev_edit, String(cur.get(key, "")), true)
	_prev_tools.add_child(DmUi.flat("Draft", func() -> void:
		_prev_edit.text = RecapBuilder.previously_on(state(), link.history(), link.campaign_name)
		_save_previously(), "Builds it from what the whole party saw last session (nothing secret)"))
	_prev_tools.add_child(DmUi.spacer())
	if running:
		var shown := bool(cur.get("previously_public", false))
		var b := DmUi.flat("Shown ✓" if shown else "Show players", func() -> void:
			_save_previously()
			request(SessionModule.SET_RECORD, {"n": n, "previously_public": not shown}), "Players read it in their journal")
		b.add_theme_color_override("font_color", UiTokens.SUCCESS if shown else UiTokens.TEXT_MUTED)
		_prev_tools.add_child(b)
	else:
		_prev_tools.add_child(DmUi.small("Opens session %d." % (n + 1), UiTokens.SIZE_CAPTION, &"Caption"))


func _fill_recap(cur: Dictionary) -> void:
	DmUi.clear(_recap_tools)
	if cur.is_empty():
		_recap_target = 0
		_recap_title.text = "RECAP"
		_set_text(_recap_edit, "", false)
		_recap_tools.add_child(DmUi.small("Begin a session to keep its recap.", UiTokens.SIZE_CAPTION, &"Caption"))
		return
	var n := int(cur["n"])
	_recap_target = n
	_recap_title.text = "RECAP OF SESSION %d" % n
	_set_text(_recap_edit, String(cur.get("recap", "")), true)
	_recap_tools.add_child(DmUi.flat("Draft", func() -> void:
		_recap_edit.text = RecapBuilder.recap_draft(state(), link.history(), n)
		_save_recap(), "Lists what the whole party saw this session (secret things stay out)"))
	_recap_tools.add_child(DmUi.flat("Copy", func() -> void:
		_save_recap()
		if is_inside_tree():
			Clipboard.copy(RecapBuilder.discord_text(state(), n, link.history(), link.campaign_name))
			DmUi.toast(self, "Recap copied: paste it into your group chat."), "Copy as text for your group chat: title, dates in the world, who came, what happened and XP"))
	_recap_tools.add_child(DmUi.spacer())
	var shown := bool(cur.get("recap_public", false))
	var b := DmUi.flat("Shared ✓" if shown else "Share", func() -> void:
		_save_recap()
		request(SessionModule.SET_RECORD, {"n": n, "recap_public": not shown}), "Players read it in their journal")
	b.add_theme_color_override("font_color", UiTokens.SUCCESS if shown else UiTokens.TEXT_MUTED)
	_recap_tools.add_child(b)


func _fill_feedback(s: Dictionary, cur: Dictionary) -> void:
	DmUi.clear(_feedback)
	var n := int(cur.get("n", 0))
	var shown := 0
	for f: Variant in SessionModule.data(s).get("feedback", []):
		var fd: Dictionary = f
		if int(fd.get("session", -1)) != n:
			continue
		shown += 1
		var star := String(fd.get("kind", "")) == "star"
		var l := DmUi.label(("★  " if star else "✧  ") + String(fd.get("text", "")), &"", true)
		l.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
		l.add_theme_color_override("font_color", UiTokens.ACCENT if star else UiTokens.INFO)
		_feedback.add_child(l)
	if shown == 0:
		var on := link == null or not link.has_lobby() or bool(link.setup().get("safety/stars_wishes", true))
		_feedback.add_child(DmUi.empty("Players add stars (what they loved) and wishes (what they'd like next) at the end of the session." if on
			else "Stars and wishes are off at this table (Safety settings)."))


func _save_previously() -> void:
	if _prev_target.is_empty() or link == null:
		return
	var parts := _prev_target.split("/")
	var cur := SessionModule.record(state(), int(parts[0]))
	if String(cur.get(parts[1], "")) != _prev_edit.text:
		request(SessionModule.SET_RECORD, {"n": int(parts[0]), parts[1]: _prev_edit.text})


func _save_recap() -> void:
	if _recap_target <= 0 or link == null:
		return
	var cur := SessionModule.record(state(), _recap_target)
	if String(cur.get("recap", "")) != _recap_edit.text:
		request(SessionModule.SET_RECORD, {"n": _recap_target, "recap": _recap_edit.text})


static func _text_box(hint: String) -> TextEdit:
	var t := TextEdit.new()
	t.placeholder_text = hint
	t.custom_minimum_size.y = 84
	t.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	t.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	return t


## Shows saved text unless the DM is typing in the box.
static func _set_text(box: TextEdit, text: String, editable: bool) -> void:
	box.editable = editable
	if not box.has_focus() and box.text != text:
		box.text = text
