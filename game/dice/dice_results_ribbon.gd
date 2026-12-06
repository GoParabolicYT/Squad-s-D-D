class_name DiceResultsRibbon
extends Control
## The results ribbon over the dice tray (Phase 6.3/6.6): one chip per roller with their total, sorted high to low
## (initiative order), the full breakdown in each chip's tooltip ("every number explains itself"), and "Waiting
## for: ..." during group rolls. Dice numbers fly here from the tray (DiceFeel); target_for() says where.
##
## While a roller's dice are still landing their chip shows a provisional running sum in muted text; the final
## total from the host replaces it (add_result).

const DOT := 10

var _entries: Dictionary = {}   # roller_id -> {"name", "color", "total", "running", "final", "breakdown", "sort_key", "chip", "total_label", "name_label", "dot"}
var _labels: Dictionary = {}    # roller_id -> {"name", "color"}
var _panel: PanelContainer
var _row: HBoxContainer
var _waiting: Label


func _init() -> void:
	name = "DiceResultsRibbon"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	offset_top = UiTokens.SPACE_3
	offset_bottom = 120
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", _box(Color(UiTokens.SURFACE, 0.9), UiTokens.BORDER, UiTokens.RADIUS_L, UiTokens.SPACE_3, UiTokens.SPACE_2))
	_panel.visible = false
	center.add_child(_panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", UiTokens.SPACE_1)
	_panel.add_child(col)
	_row = HBoxContainer.new()
	_row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	_row.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_child(_row)
	_waiting = Label.new()
	_waiting.add_theme_font_override("font", UiTokens.body_font())
	_waiting.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	_waiting.add_theme_color_override("font_color", UiTokens.TEXT_MUTED)
	_waiting.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_waiting.visible = false
	col.add_child(_waiting)


## Remembers a roller's name and colour for chips made later (and updates an existing chip).
func set_label(roller_id: String, display_name: String, color: Color) -> void:
	_labels[roller_id] = {"name": display_name, "color": color}
	if _entries.has(roller_id):
		var e: Dictionary = _entries[roller_id]
		e["name"] = display_name
		e["color"] = color
		_refresh(roller_id)


## The host's final result for a roller. sort_key orders the chips (high first); it defaults to the total.
func add_result(roller_id: String, display_name: String, color: Color, total: int, breakdown: String, sort_key: int = total) -> void:
	var e := _entry(roller_id)
	e["name"] = display_name
	e["color"] = color
	e["total"] = total
	e["final"] = true
	e["breakdown"] = breakdown
	e["sort_key"] = sort_key
	_refresh(roller_id)
	_sort()
	_pulse(roller_id)


## One die's number arrived from the tray: adds to the provisional sum until the final result is in.
func note_die(roller_id: String, value: int, kept: bool = true) -> void:
	var e := _entry(roller_id)
	if bool(e["final"]):
		_pulse(roller_id)
		return
	if kept:
		e["running"] = int(e["running"]) + value
	_refresh(roller_id)
	_sort()
	_pulse(roller_id)


## "Waiting for: Name, Name" under the chips (empty hides it).
func set_waiting(names: PackedStringArray) -> void:
	_waiting.text = "" if names.is_empty() else "Waiting for: " + ", ".join(names)
	_waiting.visible = not names.is_empty()
	_update_visibility()


func clear() -> void:
	for id: String in _entries:
		var chip: Control = (_entries[id] as Dictionary)["chip"]
		chip.queue_free()
	_entries.clear()
	set_waiting(PackedStringArray())


## The screen point (this ribbon's viewport) a roller's dice numbers fly to: the middle of their total.
func target_for(roller_id: String) -> Vector2:
	var e := _entry(roller_id)
	var label: Label = e["total_label"]
	var rect := label.get_global_rect()
	if rect.size.x <= 0.0:
		var r := get_global_rect()
		return Vector2(r.get_center().x, r.position.y + 40.0)
	return rect.get_center()


## The chips in display order: [{"roller_id", "name", "total", "running", "final", "breakdown"}].
func entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for chip: Node in _row.get_children():
		if chip.is_queued_for_deletion():
			continue
		var id := String(chip.get_meta(&"roller_id", ""))
		if not _entries.has(id):
			continue
		var e: Dictionary = _entries[id]
		out.append({"roller_id": id, "name": e["name"], "total": int(e["total"]), "running": int(e["running"]), "final": bool(e["final"]), "breakdown": e["breakdown"]})
	return out


func _entry(roller_id: String) -> Dictionary:
	if _entries.has(roller_id):
		return _entries[roller_id]
	var known: Dictionary = _labels.get(roller_id, {})
	var e := {"name": String(known.get("name", roller_id)), "color": known.get("color", UiTokens.ACCENT), "total": 0, "running": 0,
		"final": false, "breakdown": "", "sort_key": 0}
	var chip := PanelContainer.new()
	chip.set_meta(&"roller_id", roller_id)
	chip.mouse_filter = Control.MOUSE_FILTER_STOP
	chip.add_theme_stylebox_override("panel", _box(UiTokens.SURFACE_RAISED, UiTokens.BORDER, UiTokens.RADIUS_M, UiTokens.SPACE_3, UiTokens.SPACE_1))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(row)
	var dot := Panel.new()
	dot.custom_minimum_size = Vector2(DOT, DOT)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(dot)
	var name_label := Label.new()
	name_label.add_theme_font_override("font", UiTokens.body_font())
	name_label.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	name_label.add_theme_color_override("font_color", UiTokens.TEXT_MUTED)
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(name_label)
	var total_label := Label.new()
	total_label.add_theme_font_override("font", UiTokens.heading_font())
	total_label.add_theme_font_size_override("font_size", UiTokens.SIZE_H2)
	total_label.custom_minimum_size.x = 44
	total_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	total_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(total_label)
	_row.add_child(chip)
	e["chip"] = chip
	e["dot"] = dot
	e["name_label"] = name_label
	e["total_label"] = total_label
	_entries[roller_id] = e
	_refresh(roller_id)
	_update_visibility()
	return e


func _refresh(roller_id: String) -> void:
	var e: Dictionary = _entries[roller_id]
	var final := bool(e["final"])
	var color: Color = e["color"]
	(e["dot"] as Panel).add_theme_stylebox_override("panel", _box(color, Color.TRANSPARENT, DOT / 2, 0, 0))
	(e["name_label"] as Label).text = String(e["name"])
	var total_label: Label = e["total_label"]
	var running := int(e["running"])
	total_label.text = str(int(e["total"])) if final else ("…" if running == 0 else str(running))
	total_label.add_theme_color_override("font_color", UiTokens.TEXT if final else UiTokens.TEXT_FAINT)
	(e["chip"] as Control).tooltip_text = String(e["breakdown"]) if final else "Still rolling"


func _sort() -> void:
	var ids: Array[String] = []
	for id: String in _entries:
		ids.append(id)
	ids.sort_custom(func(a: String, b: String) -> bool:
		var ea: Dictionary = _entries[a]
		var eb: Dictionary = _entries[b]
		var ka := int(ea["sort_key"]) if bool(ea["final"]) else int(ea["running"])
		var kb := int(eb["sort_key"]) if bool(eb["final"]) else int(eb["running"])
		if ka != kb:
			return ka > kb
		return String(ea["name"]).naturalnocasecmp_to(String(eb["name"])) < 0)
	for i in range(ids.size()):
		_row.move_child((_entries[ids[i]] as Dictionary)["chip"], i)


func _pulse(roller_id: String) -> void:
	var label: Label = (_entries[roller_id] as Dictionary)["total_label"]
	if not label.is_inside_tree():
		return
	label.pivot_offset = label.size * 0.5
	var t := label.create_tween()
	t.tween_property(label, "scale", Vector2.ONE * 1.25, 0.08).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.tween_property(label, "scale", Vector2.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _update_visibility() -> void:
	_panel.visible = not _entries.is_empty() or _waiting.visible


static func _box(bg: Color, border: Color, radius: int, pad_h: int, pad_v: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1 if border.a > 0.0 else 0)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad_h
	sb.content_margin_right = pad_h
	sb.content_margin_top = pad_v
	sb.content_margin_bottom = pad_v
	sb.anti_aliasing = true
	return sb
