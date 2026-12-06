class_name InfluencePanel
extends DmPanel
## The influence dashboard (campaign feature C3, Phase 9.18): factions ranked by influence within each region
## and type, with tier bands, a tick at last session's value, one-click changes with a reason, alerts, and
## "what changed since last session". Settlement standing and stances are listed below.

var _alerts: VBoxContainer
var _body: VBoxContainer
var _why: LineEdit
var _step: OptionButton


func watches() -> PackedStringArray:
	return PackedStringArray(["tracks", "session/sessions", "session/roster"])


func build() -> void:
	var top := DmUi.row(6)
	add_child(top)
	_why = LineEdit.new()
	_why.placeholder_text = "Reason for the next change (kept in the history)"
	_why.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(_why)
	_step = OptionButton.new()
	_step.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	for n: int in [1, 5, 10]:
		_step.add_item("±%d" % n)
	_step.selected = 1
	_step.tooltip_text = "How much each click changes influence"
	top.add_child(_step)
	_alerts = DmUi.column(4)
	add_child(_alerts)
	_body = DmUi.column(UiTokens.SPACE_2)
	add_child(DmUi.scroll(_body))


func refresh() -> void:
	var s := state()
	var tracks := TrackModule.all(s)
	var names := DmUi.names(s)
	DmUi.clear(_alerts)
	for a: Variant in TrackModule.alerts(s):
		var ad: Dictionary = a
		var r := DmUi.row(6)
		var chip := DmUi.chip("Alert", UiTokens.WARNING)
		r.add_child(chip)
		var msg := DmUi.label(String(ad.get("message", "")), &"", true)
		msg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		r.add_child(msg)
		r.add_child(DmUi.flat("Dismiss", func() -> void: request(TrackModule.DISMISS, {"id": ad["id"]})))
		_alerts.add_child(r)
	DmUi.clear(_body)
	var last := SessionModule.last_finished(s)
	var since_seq := int(last.get("start_seq", -1))
	var before := {}   # track id -> value before last session
	if since_seq >= 0:
		for c: Variant in TrackMath.changes_since(tracks, since_seq):
			before[(c as Dictionary)["id"]] = (c as Dictionary)["from"]
	var groups := TrackMath.grouped(tracks, "influence")
	var regions := groups.keys()
	regions.sort()
	if regions.is_empty():
		_body.add_child(DmUi.empty("No faction influence yet. Add an influence track to a faction to rank it here."))
	for region: Variant in regions:
		var rl := DmUi.label(String(region) if not String(region).is_empty() else "Elsewhere", &"H3")
		rl.add_theme_font_size_override("font_size", UiTokens.SIZE_LARGE)
		_body.add_child(rl)
		var types: Dictionary = groups[region]
		var tkeys := types.keys()
		tkeys.sort()
		for type: Variant in tkeys:
			_body.add_child(DmUi.header(String(type) if not String(type).is_empty() else "Other"))
			for t: Variant in types[type]:
				_body.add_child(_track_row(t, before.get((t as Dictionary)["id"]), names))
	var others: Array = TrackMath.ranked(tracks).filter(func(t: Dictionary) -> bool: return String(t.get("kind", "")) in ["standing", "stance", "renown", "custom"])
	if not others.is_empty():
		var hl := DmUi.label("Standing & stance", &"H3")
		hl.add_theme_font_size_override("font_size", UiTokens.SIZE_LARGE)
		_body.add_child(hl)
		for t: Variant in others:
			_body.add_child(_track_row(t, before.get((t as Dictionary)["id"]), names))
	_body.add_child(HSeparator.new())
	var hl2 := DmUi.label("Since last session", &"H3")
	hl2.add_theme_font_size_override("font_size", UiTokens.SIZE_LARGE)
	_body.add_child(hl2)
	if since_seq < 0:
		_body.add_child(DmUi.small("Changes show here once a session has been played.", UiTokens.SIZE_CAPTION, &"Caption"))
	else:
		var changes := TrackMath.changes_since(tracks, since_seq)
		if changes.is_empty():
			_body.add_child(DmUi.small("Nothing has moved since session %d began." % int(last.get("n", 0)), UiTokens.SIZE_CAPTION, &"Caption"))
		for c: Variant in changes:
			var cd: Dictionary = c
			var by := int(cd["by"])
			var line := "%s  %s%d  (%s → %s)" % [cd["name"], "+" if by >= 0 else "", by, cd["from_label"], cd["to_label"]]
			var l := DmUi.small(line, UiTokens.SIZE_SMALL)
			l.add_theme_color_override("font_color", UiTokens.SUCCESS if by > 0 else (UiTokens.DANGER if by < 0 else UiTokens.TEXT_MUTED))
			l.tooltip_text = "\n".join(PackedStringArray(cd.get("whys", [])))
			l.mouse_filter = Control.MOUSE_FILTER_STOP
			_body.add_child(l)


func _track_row(t: Dictionary, before: Variant, names: Dictionary) -> Control:
	var id := String(t["id"])
	var row := DmUi.row(4)
	var vis := DmUi.vis_dot(t.get("vis"), names)
	vis.tooltip_text += "\nPlayers see: %s" % TrackMath.display_name(String(t.get("display", "hidden")))
	row.add_child(vis)
	var name_label := DmUi.small(String(t.get("name", "")), UiTokens.SIZE_SMALL)
	name_label.custom_minimum_size.x = 104
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.size_flags_stretch_ratio = 0.6
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.tooltip_text = _history_tip(t)
	name_label.mouse_filter = Control.MOUSE_FILTER_STOP
	row.add_child(name_label)
	var bar := TrackBar.new()
	bar.custom_minimum_size.x = 48
	bar.show_track(t, before)
	bar.tooltip_text = name_label.tooltip_text
	row.add_child(bar)
	var value := DmUi.small("%s %s" % [TrackMath.label(t), ("(%d)" % int(t.get("value", 0))) if (t.get("states", []) as Array).is_empty() else ""], UiTokens.SIZE_CAPTION)
	value.custom_minimum_size.x = 92
	value.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	value.tooltip_text = value.text
	value.mouse_filter = Control.MOUSE_FILTER_STOP
	row.add_child(value)
	var step: int = [1, 5, 10][maxi(_step.selected, 0)] if String(t.get("kind", "")) == "influence" else 1
	row.add_child(DmUi.flat("−", func() -> void: _adjust(id, -step), "Lower it by %d" % step))
	row.add_child(DmUi.flat("+", func() -> void: _adjust(id, step), "Raise it by %d" % step))
	return row


func _adjust(id: String, by: int) -> void:
	var why := _why.text.strip_edges()
	if request(TrackModule.ADJUST, {"id": id, "by": by, "why": why}).ok:
		_why.text = ""


## The last few changes, for the hover: who, how much, why.
static func _history_tip(t: Dictionary) -> String:
	var lines := PackedStringArray([String(t.get("name", ""))])
	var history: Array = t.get("history", [])
	for i in range(history.size() - 1, maxi(history.size() - 6, 0) - 1, -1):
		var h: Dictionary = history[i]
		var by := int(h.get("by", 0))
		var why := String(h.get("why", ""))
		lines.append("%s%d → %d%s" % ["+" if by >= 0 else "", by, int(h.get("to", 0)), ("  " + why) if not why.is_empty() else ""])
	if history.is_empty():
		lines.append("No changes yet.")
	return "\n".join(lines)
