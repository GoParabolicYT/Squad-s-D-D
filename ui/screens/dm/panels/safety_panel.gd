class_name SafetyPanel
extends DmPanel
## Safety tools for the DM (Phase 9.14): the X-card alert, Lines & Veils, tonight's content notes, the safety
## switches and the Session Zero checklist.
##
## Where things live: the X-card, the switches, Lines & Veils and content notes are the lobby's (core/lobby
## TableSetup keys "safety/..."), changed through StoryLink.lobby_request("set_setup", {key, value}). The
## X-card count never says who tapped it. The Session Zero checklist is the Storyteller's (SessionModule).

const SWITCHES := [["safety/x_card", "X-card", "Anyone can tap it, any time. You're told someone did, never who."],
	["safety/open_door", "Open door", "Anyone may step away or leave, no explanation needed."],
	["safety/stars_wishes", "Stars & wishes", "Players share what they loved and what they'd like next, at the end."]]
const ZERO_COLORS := {"": UiTokens.TEXT_FAINT, "agreed": UiTokens.SUCCESS, "talk": UiTokens.WARNING, "no": UiTokens.DANGER}

var _alert: VBoxContainer
var _switches: HFlowContainer
var _lists: VBoxContainer
var _notes: LineEdit
var _zero: VBoxContainer
var _seen_x := 0


func watches() -> PackedStringArray:
	return PackedStringArray([SessionModule.ROOT + "/zero"])


func build() -> void:
	watch_lobby()
	var body := DmUi.column(UiTokens.SPACE_2)
	add_child(DmUi.scroll(body))
	_alert = DmUi.column(4)
	body.add_child(_alert)
	_switches = HFlowContainer.new()
	_switches.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	body.add_child(_switches)
	_lists = DmUi.column(4)
	body.add_child(_lists)
	body.add_child(DmUi.header("Content notes for tonight"))
	_notes = LineEdit.new()
	_notes.placeholder_text = "e.g. \"Spiders, a funeral\": shown in the lobby before play"
	_notes.max_length = 200
	_notes.text_submitted.connect(func(_t: String) -> void: _save_notes())
	_notes.focus_exited.connect(_save_notes)
	body.add_child(_notes)
	body.add_child(DmUi.header("Session zero"))
	_zero = DmUi.column(2)
	body.add_child(_zero)


func refresh() -> void:
	var has_lobby := link != null and link.has_lobby()
	var setup := link.setup() if link != null else {}
	_fill_alert(has_lobby, setup)
	_fill_switches(has_lobby, setup)
	_fill_lists(has_lobby, setup)
	_notes.editable = has_lobby
	if not _notes.has_focus():
		_notes.text = String(setup.get("safety/content_notes", ""))
	_fill_zero()


func _fill_alert(has_lobby: bool, setup: Dictionary) -> void:
	DmUi.clear(_alert)
	if not has_lobby:
		var l := DmUi.small("No table lobby connected: the X-card, Lines & Veils and the safety switches are kept with the table, so they show here when a table is open.", UiTokens.SIZE_CAPTION, &"Caption")
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_alert.add_child(l)
		return
	var taps := int(link.lobby.get("x_cards", 0))
	if not bool(setup.get("safety/x_card", true)):
		_alert.add_child(DmUi.small("The X-card is off at this table.", UiTokens.SIZE_SMALL, &"Muted"))
		return
	if taps > _seen_x:
		var box := DmUi.item_box(true)
		var r := DmUi.row(6)
		box.add_child(r)
		r.add_child(DmUi.chip("X-card", UiTokens.DANGER))
		var l := DmUi.label("Someone tapped the X-card. Skip, rewind or fade out what's happening now. No questions asked.", &"", true)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
		r.add_child(l)
		r.add_child(DmUi.flat("Done", func() -> void:
			_seen_x = taps
			refresh(), "Hide this until the next tap"))
		_alert.add_child(box)
	else:
		_alert.add_child(DmUi.small("X-card: %s." % ("not tapped this session" if taps == 0 else "tapped %d time%s this session" % [taps, "" if taps == 1 else "s"]),
			UiTokens.SIZE_SMALL, &"Muted"))


func _fill_switches(has_lobby: bool, setup: Dictionary) -> void:
	DmUi.clear(_switches)
	for sw: Array in SWITCHES:
		var key := String(sw[0])
		var cb := CheckButton.new()
		cb.text = String(sw[1])
		cb.tooltip_text = String(sw[2])
		cb.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
		cb.button_pressed = bool(setup.get(key, true))
		cb.disabled = not has_lobby
		cb.toggled.connect(func(on: bool) -> void: link.lobby_request("set_setup", {"key": key, "value": on}))
		_switches.add_child(cb)


func _fill_lists(has_lobby: bool, setup: Dictionary) -> void:
	DmUi.clear(_lists)
	for which: Array in [["safety/lines", "Lines", "Never in the game"], ["safety/veils", "Veils", "Can happen, off-screen"]]:
		var key := String(which[0])
		var items: Array = (setup.get(key, []) as Array) if setup.get(key, []) is Array else []
		var head := DmUi.row(6)
		_lists.add_child(head)
		head.add_child(DmUi.header("%s: %s" % [which[1], which[2]]))
		var flow := HFlowContainer.new()
		flow.add_theme_constant_override("h_separation", 4)
		flow.add_theme_constant_override("v_separation", 4)
		_lists.add_child(flow)
		for i in range(items.size()):
			var item := String(items[i])
			var chip := DmUi.row(0)
			var b := DmUi.flat(item + "  ✕", func() -> void: _remove(key, item), "Remove \"%s\"" % item)
			b.disabled = not has_lobby
			b.add_theme_color_override("font_color", UiTokens.DANGER if key == "safety/lines" else UiTokens.WARNING)
			chip.add_child(b)
			flow.add_child(chip)
		var add := LineEdit.new()
		add.placeholder_text = "+ Add a %s" % String(which[1]).to_lower().trim_suffix("s")
		add.custom_minimum_size.x = 150
		add.editable = has_lobby
		add.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
		add.text_submitted.connect(func(t: String) -> void:
			if not t.strip_edges().is_empty():
				_add(key, t.strip_edges()))
		flow.add_child(add)


func _add(key: String, text: String) -> void:
	var items: Array = (link.setup().get(key, []) as Array).duplicate() if link.setup().get(key, []) is Array else []
	if items.has(text):
		return
	items.append(text)
	link.lobby_request("set_setup", {"key": key, "value": items})


func _remove(key: String, text: String) -> void:
	var items: Array = (link.setup().get(key, []) as Array).duplicate() if link.setup().get(key, []) is Array else []
	items.erase(text)
	link.lobby_request("set_setup", {"key": key, "value": items})


func _save_notes() -> void:
	if link == null or not link.has_lobby():
		return
	var t := _notes.text.strip_edges()
	if t != String(link.setup().get("safety/content_notes", "")):
		link.lobby_request("set_setup", {"key": "safety/content_notes", "value": t})


func _fill_zero() -> void:
	DmUi.clear(_zero)
	var s := state()
	var saved: Dictionary = SessionModule.data(s).get("zero", {})
	var names := SessionModule.zero_status_names()
	var group := ""
	var agreed := 0
	var items := SessionModule.zero_items()
	for it: Variant in items:
		var item: Dictionary = it
		var id := String(item.get("id", ""))
		if String(item.get("group", "")) != group:
			group = String(item.get("group", ""))
			var g := DmUi.small(group, UiTokens.SIZE_SMALL, &"Muted")
			_zero.add_child(g)
		var entry: Dictionary = saved.get(id, {})
		var status := String(entry.get("status", ""))
		if status == "agreed":
			agreed += 1
		var r := DmUi.row(6)
		_zero.add_child(r)
		var dot := DmUi.small("●", UiTokens.SIZE_SMALL)
		dot.add_theme_color_override("font_color", ZERO_COLORS.get(status, UiTokens.TEXT_FAINT))
		r.add_child(dot)
		var t := DmUi.small(String(item.get("title", id)), UiTokens.SIZE_SMALL)
		t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		t.tooltip_text = String(item.get("hint", "")) + (("\nNote: " + String(entry["note"])) if not String(entry.get("note", "")).is_empty() else "")
		t.mouse_filter = Control.MOUSE_FILTER_STOP
		r.add_child(t)
		var pick := OptionButton.new()
		pick.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
		for st: String in SessionModule.ZERO_STATUSES:
			pick.add_item(String(names.get(st, st.capitalize())))
		pick.selected = maxi(0, SessionModule.ZERO_STATUSES.find(status))
		pick.custom_minimum_size.x = 128
		pick.item_selected.connect(func(i: int) -> void: request(SessionModule.ZERO, {"item": id, "status": SessionModule.ZERO_STATUSES[i]}))
		r.add_child(pick)
		var note := LineEdit.new()
		note.placeholder_text = "Note"
		note.text = String(entry.get("note", ""))
		note.custom_minimum_size.x = 110
		note.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
		note.text_submitted.connect(func(text: String) -> void: request(SessionModule.ZERO, {"item": id, "note": text}))
		r.add_child(note)
	if items.is_empty():
		_zero.add_child(DmUi.empty("The checklist couldn't load (core/session/data/session_zero.json)."))
	else:
		_zero.add_child(DmUi.small("%d of %d agreed." % [agreed, items.size()], UiTokens.SIZE_CAPTION, &"Caption"))
