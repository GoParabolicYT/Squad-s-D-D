class_name VitalsPanel
extends DmPanel
## Party vitals at a glance (Phase 9.2, D2-SYS-37): each character with HP, AC, conditions and exhaustion, who
## is at the table, and tonight's attendance. HP and the rest come from the character sheets in the table's
## state (SessionRoster.vitals; a host may inject its own StoryLink.vitals); the roster fills itself from the
## lobby's seats.

var _rows: VBoxContainer


func watches() -> PackedStringArray:
	return PackedStringArray(["session", "heroes"])


func build() -> void:
	_rows = DmUi.column(UiTokens.SPACE_2)
	add_child(DmUi.scroll(_rows))


func refresh() -> void:
	DmUi.clear(_rows)
	var s := state()
	var roster := SessionModule.roster(s)
	var vitals: Dictionary = {}
	if link != null and link.vitals.is_valid():
		var v: Variant = link.vitals.call()
		vitals = v if v is Dictionary else {}
	else:
		vitals = SessionRoster.vitals(s)
	var attendance: Dictionary = SessionModule.current(s).get("attendance", {})
	var running := int(SessionModule.current(s).get("end_seq", 1)) == 0
	if roster.is_empty():
		_rows.add_child(DmUi.empty("No one on the roster yet. Players appear here when they take a seat in the lobby."))
		return
	var ids := roster.keys()
	ids.sort()
	for pid: Variant in ids:
		var r: Dictionary = roster[pid]
		var box := DmUi.item_box()
		_rows.add_child(box)
		var c := DmUi.column(4)
		box.add_child(c)
		var top := DmUi.row()
		c.add_child(top)
		var name_label := DmUi.label(String(r.get("character", pid)), &"")
		if not String(r.get("color", "")).is_empty() and Color.html_is_valid(String(r["color"])):
			name_label.add_theme_color_override("font_color", Color.html(String(r["color"])).lightened(0.2))
		name_label.add_theme_font_override("font", UiTokens.heading_font())
		top.add_child(name_label)
		top.add_child(DmUi.small(String(r.get("name", "")), UiTokens.SIZE_CAPTION, &"Caption"))
		top.add_child(DmUi.spacer())
		if running and attendance.has(pid):
			var st := String(attendance[pid])
			var col := UiTokens.SUCCESS if st == "present" else (UiTokens.WARNING if st in ["late", "away"] else UiTokens.TEXT_FAINT)
			top.add_child(DmUi.chip(st.capitalize(), col))
		var v: Dictionary = vitals.get(pid, {})
		if v.is_empty():
			c.add_child(DmUi.small("Sheet not connected", UiTokens.SIZE_CAPTION, &"Caption"))
			continue
		var hp := int(v.get("hp", 0))
		var max_hp := maxi(int(v.get("max_hp", 1)), 1)
		var bar_row := DmUi.row()
		c.add_child(bar_row)
		var bar := ProgressBar.new()
		bar.show_percentage = false
		bar.max_value = max_hp
		bar.value = hp
		bar.custom_minimum_size = Vector2(80, 10)
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var ratio := float(hp) / float(max_hp)
		bar.add_theme_stylebox_override("fill", ThemeFactory.box(UiTokens.SUCCESS if ratio > 0.5 else (UiTokens.WARNING if ratio > 0.25 else UiTokens.DANGER), Color.TRANSPARENT, 99, 0, 0, 4))
		bar_row.add_child(bar)
		var temp := int(v.get("temp_hp", 0))
		bar_row.add_child(DmUi.small("%d/%d%s" % [hp, max_hp, (" +%d" % temp) if temp > 0 else ""], UiTokens.SIZE_SMALL))
		bar_row.add_child(DmUi.chip("AC %d" % int(v.get("ac", 10)), UiTokens.INFO))
		var conds: Array = v.get("conditions", [])
		if not conds.is_empty():
			var cr := HFlowContainer.new()
			cr.add_theme_constant_override("h_separation", 4)
			c.add_child(cr)
			for cond: Variant in conds:
				cr.add_child(DmUi.chip(String(cond), UiTokens.WARNING))
