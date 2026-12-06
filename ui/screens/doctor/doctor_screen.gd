class_name DoctorScreen
extends Screen
## The Connection Doctor (MASTER_PLAN 3.12): what works and what doesn't between friends and the DM, step
## by step, with the fix for each, in plain words. The DM opens it from the lobby; a player from Join.
##
## Params (all optional):
##   "side":    "dm" (default) or "player"
##   "context": what NetDoctor.run() takes: "port", "hosting", "door_report", "typed_address",
##              "code_text", "v4_address", "v6_address"
##   "results": finished results to show instead of running (Copy report, demos)
##   "probe":   a NetDoctor.Probe (default: the real one); "autorun": false to wait for the button
##   "fix":     a Help bar id ("cant_join", "lag", ...) or a Fix it case id ("firewall"): its cases come first,
##              each with a Fix it button or the one step only the person can do (FixIt, phase 14)
##
## The checks run on a WorkerThreadPool task, one step at a time, so the window never freezes while the
## router or the DM's PC takes seconds to answer. Each row fills in as its step finishes.

const LEFT_WIDTH := 380
const CHIP_WIDTH := 104
const GUIDE_SHOW := "▸  Show the port-forwarding guide"
const GUIDE_HIDE := "▾  Hide the guide"

var doctor := NetDoctor.new()
var fix_it := FixIt.new()
## The Fix it cases asked for (params "fix"), above the verdict; hidden when none were asked for.
var fix_box: VBoxContainer
var side: StringName = NetDoctor.DM
var results: Array[Dictionary] = []
var run_button: Button
var copy_button: Button
var headline: Label
var summary_text: Label
var summary_chip: PanelContainer
var counts_label: Label
var side_caption: Label
var intro: Label
var facts_box: VBoxContainer
var rows: VBoxContainer

var _facts: Dictionary = {}
var _task := -1
var _row_nodes: Array[Control] = []


func _init() -> void:
	super()
	var column := layout_with_bar("Connection doctor", "Back")
	copy_button = button("Copy report", &"FlatButton", copy_report)
	copy_button.name = "CopyReport"
	copy_button.tooltip_text = "Copies every step and its fix, to paste to your DM or a friend"
	bar_row.add_child(copy_button)
	run_button = button("Run checks again", &"PrimaryButton", run_checks)
	run_button.name = "RunChecks"
	run_button.custom_minimum_size.x = 190
	bar_row.add_child(run_button)

	var margin := MarginContainer.new()
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for edge: String in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + edge, UiTokens.SPACE_5)
	column.add_child(margin)
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", UiTokens.SPACE_5)
	margin.add_child(cols)

	var left_scroll := ScrollContainer.new()
	left_scroll.custom_minimum_size.x = LEFT_WIDTH
	left_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	cols.add_child(left_scroll)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", UiTokens.SPACE_4)
	left_scroll.add_child(left)
	fix_box = VBoxContainer.new()
	fix_box.name = "FixIt"
	fix_box.add_theme_constant_override("separation", UiTokens.SPACE_3)
	fix_box.visible = false
	left.add_child(fix_box)
	var verdict := card()
	left.add_child(_flat(panel_of(verdict)))
	side_caption = label("", &"Caption")
	verdict.add_child(side_caption)
	summary_chip = _chip("waiting")
	verdict.add_child(_shrink(summary_chip))
	headline = label("", &"H3", true)
	headline.name = "Headline"
	verdict.add_child(headline)
	summary_text = label("", &"Muted", true)
	summary_text.name = "Summary"
	verdict.add_child(summary_text)
	counts_label = label("", &"Caption", true)
	verdict.add_child(counts_label)

	facts_box = card("Your connection")
	left.add_child(_flat(panel_of(facts_box)))
	facts_box.add_theme_constant_override("separation", UiTokens.SPACE_2)

	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", UiTokens.SPACE_3)
	cols.add_child(right)
	var header := VBoxContainer.new()
	header.add_theme_constant_override("separation", 2)
	right.add_child(header)
	header.add_child(label("CHECKS, IN ORDER", &"Caption"))
	intro = label("", &"Muted", true)
	header.add_child(intro)
	var scroll := ScrollContainer.new()
	scroll.name = "StepsScroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(scroll)
	rows = VBoxContainer.new()
	rows.name = "Steps"
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.add_theme_constant_override("separation", UiTokens.SPACE_3)
	scroll.add_child(rows)


func on_enter() -> void:
	side = StringName(String(params.get("side", "dm")))
	_facts = (params.get("context", {}) as Dictionary).duplicate(true)
	side_caption.text = doctor.side_title(side).to_upper()
	intro.text = doctor.side_intro(side)
	show_fix(str(params.get("fix", "")))
	var given: Variant = params.get("results")
	if given is Array and not (given as Array).is_empty():
		results.clear()
		for r: Variant in given:
			results.append(r as Dictionary)
		_show_all()
	elif bool(params.get("autorun", true)):
		run_checks()
	else:
		_build_rows()
		_show_summary()


func on_exit() -> void:
	_finish_task()


func default_focus() -> Control:
	return run_button


func is_running() -> bool:
	return _task != -1


## Runs every check again, off the main thread.
func run_checks() -> void:
	if is_running():
		return
	results.clear()
	var defs := doctor.steps(side, _facts)
	for d in defs:
		results.append({"id": d["id"], "n": d["n"], "title": d["title"], "status": "waiting", "found": "", "fix": "", "guide": ""})
	run_button.disabled = true
	run_button.text = "Checking…"
	var probe: NetDoctor.Probe = NetDoctor.RealProbe.new()
	var given_probe: Variant = params.get("probe")
	if given_probe is NetDoctor.Probe:
		probe = given_probe
	var facts := (params.get("context", {}) as Dictionary).duplicate(true)
	# The worker's results arrive through call_deferred, so they land after these rows are built.
	_task = WorkerThreadPool.add_task(_work.bind(side, probe, facts, defs.size()), false, "Connection doctor")
	_build_rows()
	_show_summary()


## Puts the whole run, as text, on the clipboard.
func copy_report() -> void:
	if results.is_empty():
		return
	if Clipboard.copy(doctor.report_text(side, results)):
		Bus.toast("Report copied. Paste it to your DM or to a friend who knows networks.", Bus.SUCCESS)
	else:
		Bus.toast("There's no clipboard here, so the report couldn't be copied.", Bus.WARNING)


# ------------------------------------------------------------------------------------------------ the run

## On the worker thread: one step at a time, each result handed back to the main thread.
func _work(for_side: StringName, probe: NetDoctor.Probe, facts: Dictionary, count: int) -> void:
	for i in range(count):
		_step_started.call_deferred(i)
		var r := doctor.run_step(for_side, i, probe, facts)
		_step_finished.call_deferred(i, r, facts.duplicate(true))
	_run_finished.call_deferred()


func _step_started(index: int) -> void:
	if index < results.size():
		results[index]["status"] = "running"
		_fill_row(index)


func _step_finished(index: int, r: Dictionary, facts: Dictionary) -> void:
	_facts = facts
	if index < results.size():
		results[index] = r
		_fill_row(index)
	_show_facts()


func _run_finished() -> void:
	_finish_task()
	doctor.settle(side, results)
	_show_all()


func _finish_task() -> void:
	if _task != -1:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	run_button.disabled = false
	run_button.text = "Run checks again"


# ------------------------------------------------------------------------------------------------ showing

func _show_all() -> void:
	_build_rows()
	_show_summary()
	_show_facts()


func _show_summary() -> void:
	var finished := results.all(func(r: Dictionary) -> bool: return not (String(r["status"]) in ["waiting", "running"]))
	if results.is_empty() or not finished:
		_set_chip(summary_chip, "running" if is_running() else "waiting")
		headline.text = "Checking your connection…" if is_running() else "Ready to check."
		summary_text.text = "Each step fills in as it finishes. Nothing is sent anywhere except your own router and the DM's PC."
		counts_label.text = ""
		return
	var s := doctor.summary(side, results)
	_set_chip(summary_chip, String(s["status"]))
	headline.text = String(s["headline"])
	summary_text.text = String(s["text"])
	var c: Dictionary = s["counts"]
	var parts := PackedStringArray()
	for key: String in [NetDoctor.PASS, NetDoctor.WARN, NetDoctor.FAIL, NetDoctor.SKIP, NetDoctor.UNKNOWN]:
		if int(c.get(key, 0)) > 0:
			parts.append("%d %s" % [int(c[key]), doctor.status_label(key).to_lower()])
	counts_label.text = " · ".join(parts)


func _show_facts() -> void:
	for child in facts_box.get_children():
		if child is GridContainer:
			child.queue_free()
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_4)
	grid.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	facts_box.add_child(grid)
	var lines: Array[PackedStringArray] = []
	if side == NetDoctor.PLAYER:
		lines.append(PackedStringArray(["DM's PC", String(_facts.get("v4_target", _facts.get("address", "")))]))
		lines.append(PackedStringArray(["DM's IPv6", String(_facts.get("v6_target", ""))]))
		lines.append(PackedStringArray(["Port", "%d UDP" % int(_facts.get("port", InviteCode.DEFAULT_PORT))]))
		lines.append(PackedStringArray(["This PC", String(_facts.get("lan_ip", ""))]))
	else:
		lines.append(PackedStringArray(["Port", "%d UDP" % int(_facts.get("port", InviteCode.DEFAULT_PORT))]))
		lines.append(PackedStringArray(["This PC", String(_facts.get("lan_ip", ""))]))
		lines.append(PackedStringArray(["Router", String(_facts.get("gateway", ""))]))
		lines.append(PackedStringArray(["Outside", String(_facts.get("external", ""))]))
		lines.append(PackedStringArray(["IPv6", String(_facts.get("v6", ""))]))
	for line in lines:
		var key := label(line[0], &"Caption")
		grid.add_child(key)
		var value := label(line[1] if not line[1].is_empty() else "not known yet", &"Mono")
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		value.clip_text = true
		value.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		if line[1].is_empty():
			value.add_theme_color_override("font_color", _palette()["text_faint"])
		grid.add_child(value)


func _build_rows() -> void:
	for child in rows.get_children():
		rows.remove_child(child)
		child.queue_free()
	_row_nodes.clear()
	for i in range(results.size()):
		var holder := MarginContainer.new()
		holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		rows.add_child(holder)
		_row_nodes.append(holder)
		_fill_row(i)


## (Re)draws one step's row: the status chip, the title, what was found, and for problems the fix and,
## when there is one, the port-forwarding guide behind a button.
func _fill_row(index: int) -> void:
	if index >= _row_nodes.size():
		return
	var holder := _row_nodes[index]
	for child in holder.get_children():
		holder.remove_child(child)
		child.queue_free()
	var r := results[index]
	var status := String(r.get("status", "waiting"))
	var p := _palette()
	var panel := PanelContainer.new()
	panel.name = "Step_%s" % str(r.get("id", index))
	var border: Color = p["border"]
	if status == NetDoctor.FAIL:
		border = Color(p["danger"], 0.65)
	elif status == NetDoctor.WARN:
		border = Color(p["warning"], 0.5)
	panel.add_theme_stylebox_override("panel", ThemeFactory.box(p["surface"], border, UiTokens.RADIUS_M, 1, UiTokens.SPACE_4, UiTokens.SPACE_3))
	holder.add_child(panel)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", UiTokens.SPACE_4)
	panel.add_child(line)
	var chip := _chip(status)
	chip.custom_minimum_size.x = CHIP_WIDTH
	var chip_holder := VBoxContainer.new()
	chip_holder.add_child(chip)
	line.add_child(chip_holder)

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", UiTokens.SPACE_1)
	line.add_child(body)
	var title := label("%d.  %s" % [int(r.get("n", index + 1)), String(r.get("title", ""))], &"", true)
	title.add_theme_font_override("font", UiTokens.heading_font())
	title.add_theme_font_size_override("font_size", UiTokens.SIZE_LARGE)
	if status in [NetDoctor.SKIP, "waiting"]:
		title.add_theme_color_override("font_color", p["text_muted"])
	body.add_child(title)
	var found := String(r.get("found", ""))
	if status == "running":
		found = "Checking…"
	if not found.is_empty():
		body.add_child(label(found, &"Muted", true))
	var fix := String(r.get("fix", ""))
	if not fix.is_empty() and status in [NetDoctor.FAIL, NetDoctor.WARN, NetDoctor.UNKNOWN]:
		body.add_child(_fix_box(fix, _status_color(status)))
	if status in [NetDoctor.FAIL, NetDoctor.WARN, NetDoctor.UNKNOWN]:
		for c in fix_it.cases_for_step(str(r.get("id", "")), side):
			var b := _fix_button(c)
			if b != null:
				body.add_child(b)
	var guide := String(r.get("guide", ""))
	if not guide.is_empty():
		var guide_panel := _guide_box(guide)
		var toggle := button(GUIDE_SHOW, &"FlatButton")
		toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
		toggle.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		toggle.pressed.connect(func() -> void:
			guide_panel.visible = not guide_panel.visible
			toggle.text = GUIDE_HIDE if guide_panel.visible else GUIDE_SHOW)
		body.add_child(toggle)
		body.add_child(guide_panel)


# ------------------------------------------------------------------------------------------------ fix it

## Shows the Fix it cases for `ask` (a Help bar id or a case id) above the verdict; "" hides them.
func show_fix(ask: String) -> void:
	for child in fix_box.get_children():
		fix_box.remove_child(child)
		child.queue_free()
	var cases := fix_it.cases_for(ask, side) if not ask.is_empty() else ([] as Array[Dictionary])
	fix_box.visible = not cases.is_empty()
	if cases.is_empty():
		return
	fix_box.add_child(label("FIX IT", &"Caption"))
	for c in cases:
		fix_box.add_child(_flat(panel_of(_case_card(c))))


func _case_card(c: Dictionary) -> VBoxContainer:
	var box := card()
	box.name = "Case_%s" % str(c.get("id", ""))
	box.add_theme_constant_override("separation", UiTokens.SPACE_2)
	box.add_child(label(str(c.get("title", "")), &"H3", true))
	box.add_child(label(str(c.get("says", "")), &"Muted", true))
	var b := _fix_button(c)
	if b != null:
		box.add_child(b)
	var only_you := str(c.get("only_you", ""))
	if not only_you.is_empty():
		box.add_child(label(("Or, the step only you can do: " if b != null else "The step only you can do: ") + only_you, &"Caption", true))
	return box


## The case's one-press fix, or null when this PC can't do it right now.
func _fix_button(c: Dictionary) -> Button:
	var action := str(c.get("action", ""))
	var text := str(c.get("button", ""))
	if text.is_empty() or not fix_it.can_run(action):
		return null
	var b := button(text, &"PrimaryButton", func() -> void: apply_fix(action))
	b.name = "Fix_%s" % str(c.get("id", ""))
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return b


## Runs a Fix it action and says what happened.
func apply_fix(action: String) -> void:
	if action == "run_checks":
		run_checks()
		return
	var r := fix_it.run(action)
	var said := str(r.value) if r.ok and r.value is String else r.message
	if not said.is_empty():
		Bus.toast(said, Bus.SUCCESS if r.ok else Bus.WARNING)


func _fix_box(text: String, accent: Color) -> Control:
	var p := _palette()
	var box := PanelContainer.new()
	var sb := ThemeFactory.box(Color(accent, 0.08), Color.TRANSPARENT, UiTokens.RADIUS_S, 0, UiTokens.SPACE_3, UiTokens.SPACE_2)
	sb.border_width_left = 3
	sb.border_color = accent
	box.add_theme_stylebox_override("panel", sb)
	var inner := VBoxContainer.new()
	inner.add_theme_constant_override("separation", 2)
	box.add_child(inner)
	var caption := label("HOW TO FIX", &"Caption")
	caption.add_theme_color_override("font_color", accent)
	inner.add_child(caption)
	var body := label(text, &"", true)
	body.add_theme_color_override("font_color", p["text"])
	inner.add_child(body)
	return box


func _guide_box(text: String) -> Control:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"Sunken"
	panel.visible = false
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", UiTokens.SPACE_2)
	panel.add_child(column)
	var lines := text.split("\n")
	for i in range(lines.size()):
		column.add_child(label(lines[i], &"H3" if i == 0 else (&"Muted" if i == 1 else &""), true))
	return panel


# ------------------------------------------------------------------------------------------------ chips

func _chip(status: String) -> PanelContainer:
	var chip := PanelContainer.new()
	chip.theme_type_variation = &"Chip"
	var text := label("", &"Caption")
	text.name = "Text"
	text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	chip.add_child(text)
	_set_chip(chip, status)
	return chip


func _set_chip(chip: PanelContainer, status: String) -> void:
	var color := _status_color(status)
	chip.add_theme_stylebox_override("panel", ThemeFactory.box(Color(color, 0.14), Color(color, 0.6), 99, 1, UiTokens.SPACE_3, UiTokens.SPACE_1))
	var text: Label = chip.get_node("Text")
	text.text = doctor.status_label(status).to_upper()
	text.add_theme_color_override("font_color", color)


func _status_color(status: String) -> Color:
	var p := _palette()
	if status == NetDoctor.PASS:
		return p["success"]
	if status == NetDoctor.WARN:
		return p["warning"]
	if status == NetDoctor.FAIL:
		return p["danger"]
	if status == "running":
		return p["info"]
	return p["text_faint"]


func _palette() -> Dictionary[String, Color]:
	return UiTokens.palette(bool(Settings.get_value("access/high_contrast")))


## A card without its drop shadow: the left column scrolls, and a scroll area would cut the shadow off.
func _flat(c: Control) -> Control:
	var p := _palette()
	c.add_theme_stylebox_override("panel", ThemeFactory.box(p["surface"], p["border"], UiTokens.RADIUS_L, 1, UiTokens.SPACE_5, UiTokens.SPACE_5))
	return c


static func _shrink(c: Control) -> Control:
	c.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return c
