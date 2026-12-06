class_name CalendarPanel
extends DmPanel
## The calendar and world clock (Phase 9.7): today's date, the moons and holidays, moving time on, overland
## travel at the 5e paces, and scheduled events (secret until revealed).

const STEPS := [["+10 min", 10], ["+1 hour", 60], ["Short rest", 60], ["Long rest", 480], ["+1 day", 1440]]

var _date: Label
var _time: Label
var _sky: HFlowContainer
var _miles: SpinBox
var _pace: OptionButton
var _travel_text: Label
var _events: VBoxContainer
var _event_title: LineEdit
var _event_days: SpinBox


func watches() -> PackedStringArray:
	return PackedStringArray([CalendarModule.ROOT, "session/roster"])


func build() -> void:
	var head := DmUi.row(UiTokens.SPACE_3)
	add_child(head)
	_date = DmUi.label("", &"H3")
	_date.add_theme_font_size_override("font_size", UiTokens.SIZE_LARGE)
	_date.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_date.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head.add_child(_date)
	_time = DmUi.label("", &"Mono")
	_time.add_theme_font_size_override("font_size", UiTokens.SIZE_LARGE)
	head.add_child(_time)
	_sky = HFlowContainer.new()
	_sky.add_theme_constant_override("h_separation", 6)
	_sky.add_theme_constant_override("v_separation", 4)
	add_child(_sky)
	var steps := HFlowContainer.new()
	steps.add_theme_constant_override("h_separation", 4)
	steps.add_theme_constant_override("v_separation", 4)
	add_child(steps)
	for st: Array in STEPS:
		var minutes := int(st[1])
		var why := String(st[0]) if not String(st[0]).begins_with("+") else ""
		steps.add_child(DmUi.button(String(st[0]), func() -> void: request(CalendarModule.ADVANCE, {"minutes": minutes, "why": why.to_lower()}), &"",
			"Move the world clock on by %s" % CalendarMath.describe_duration(minutes)))
	steps.add_child(DmUi.flat("−1 hour", func() -> void: request(CalendarModule.ADVANCE, {"minutes": -60}), "Turn the clock back an hour"))

	add_child(DmUi.header("Travel"))
	var trow := DmUi.row(6)
	add_child(trow)
	_miles = SpinBox.new()
	_miles.min_value = 0
	_miles.max_value = 5000
	_miles.step = 1
	_miles.value = 24
	_miles.suffix = "mi"
	_miles.custom_minimum_size.x = 84
	_miles.value_changed.connect(func(_v: float) -> void: _update_travel())
	trow.add_child(_miles)
	_pace = OptionButton.new()
	_pace.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	for p: String in CalendarMath.PACES:
		_pace.add_item("%s %d" % [p.capitalize(), int(CalendarMath.PACES[p])])
		_pace.set_item_tooltip(_pace.item_count - 1, "%s pace: %d miles a day" % [p.capitalize(), int(CalendarMath.PACES[p])])
	_pace.selected = 1
	_pace.item_selected.connect(func(_i: int) -> void: _update_travel())
	trow.add_child(_pace)
	trow.add_child(DmUi.button("Travel", _travel, &"", "Move the world clock on by the journey, nights included"))
	_travel_text = DmUi.small("", UiTokens.SIZE_CAPTION, &"Caption")
	_travel_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_travel_text)

	add_child(DmUi.header("Coming up"))
	_event_title = LineEdit.new()
	_event_title.placeholder_text = "Schedule something, e.g. \"Market day\""
	_event_title.text_submitted.connect(func(_t: String) -> void: _schedule())
	add_child(_event_title)
	var erow := DmUi.row(6)
	add_child(erow)
	erow.add_child(DmUi.small("in", UiTokens.SIZE_SMALL, &"Muted"))
	_event_days = SpinBox.new()
	_event_days.min_value = 0
	_event_days.max_value = 3650
	_event_days.value = 3
	_event_days.suffix = "days"
	_event_days.custom_minimum_size.x = 100
	erow.add_child(_event_days)
	erow.add_child(DmUi.spacer())
	erow.add_child(DmUi.button("+ Add", _schedule))
	_events = DmUi.column(4)
	add_child(DmUi.scroll(_events))
	_update_travel()


func refresh() -> void:
	var s := state()
	var def := CalendarModule.definition(s)
	var now := CalendarModule.now(s)
	var d := CalendarMath.date(def, now)
	_date.text = CalendarMath.format(def, now, false)
	_date.tooltip_text = _date.text
	_time.text = "%02d:%02d" % [int(d["hour"]), int(d["minute"])]
	_time.tooltip_text = CalendarMath.time_of_day(int(d["hour"]) * 60 + int(d["minute"])).capitalize()
	DmUi.clear(_sky)
	_sky.add_child(DmUi.chip(CalendarMath.time_of_day(int(d["hour"]) * 60 + int(d["minute"])).capitalize(), UiTokens.INFO))
	for m: Variant in CalendarMath.moons_on(def, now):
		var md: Dictionary = m
		_sky.add_child(DmUi.chip("%s: %s" % [md["name"], md["phase_name"]], UiTokens.TEXT_MUTED))
	for h: String in CalendarMath.holidays_on(def, int(d["month"]), int(d["day"])):
		_sky.add_child(DmUi.chip(h, UiTokens.ACCENT, "A holiday today"))
	DmUi.clear(_events)
	var names := DmUi.names(s)
	var all := CalendarModule.events(s)
	var coming: Array = CalendarMath.upcoming(def, all, now, 12)
	for e: Variant in coming:
		var ed: Dictionary = e
		var id := String(ed["id"])
		var r := DmUi.row(6)
		var when := DmUi.small(CalendarMath.short_date(def, int(ed["at"])), UiTokens.SIZE_SMALL, &"Muted")
		when.custom_minimum_size.x = 96
		when.tooltip_text = "%s\nin %s" % [CalendarMath.format(def, int(ed["at"])), CalendarMath.describe_duration(int(ed["at"]) - now, def)]
		when.mouse_filter = Control.MOUSE_FILTER_STOP
		r.add_child(when)
		var t := DmUi.small(String(ed.get("title", "")) + ("  (yearly)" if String(ed.get("repeat", "")) == "yearly" else ""), UiTokens.SIZE_SMALL)
		t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		t.tooltip_text = String(ed.get("notes", ""))
		t.mouse_filter = Control.MOUSE_FILTER_STOP
		r.add_child(t)
		r.add_child(DmUi.vis_chip(ed.get("vis"), names))
		r.add_child(DmUi.audience_menu("Tell ▾", s, func(v: Dictionary) -> void: request(CalendarModule.REVEAL_EVENT, {"id": id, "to": v}), "Let players know about it"))
		r.add_child(DmUi.flat("✕", func() -> void: request(CalendarModule.CANCEL, {"id": id}), "Cancel this event (undo brings it back)"))
		_events.add_child(r)
	if coming.is_empty():
		_events.add_child(DmUi.empty("Nothing scheduled. Add festivals, deadlines and the villain's plans: they show here as they come due."))


func _update_travel() -> void:
	var t := CalendarMath.travel(_miles.value, _pace_id())
	_travel_text.text = "%s. The clock moves on %s." % [t["text"], CalendarMath.describe_duration(int(t["world_minutes"]))]


func _pace_id() -> String:
	var keys: Array = CalendarMath.PACES.keys()
	return String(keys[clampi(_pace.selected, 0, keys.size() - 1)])


func _travel() -> void:
	var t := CalendarMath.travel(_miles.value, _pace_id())
	if int(t["world_minutes"]) <= 0:
		_miles.get_line_edit().grab_focus()
		return
	request(CalendarModule.ADVANCE, {"minutes": int(t["world_minutes"]), "why": "travelled %d miles" % int(_miles.value)})


func _schedule() -> void:
	var t := _event_title.text.strip_edges()
	if t.is_empty():
		_event_title.grab_focus()
		return
	var s := state()
	var def := CalendarModule.definition(s)
	var d := CalendarMath.date(def, CalendarModule.now(s) + int(_event_days.value) * CalendarMath.minutes_per_day(def))
	if request(CalendarModule.SCHEDULE, {"title": t, "date": {"year": d["year"], "month": d["month"], "day": d["day"], "hour": 9}}).ok:
		_event_title.text = ""
