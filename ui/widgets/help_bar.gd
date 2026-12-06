class_name HelpBar
extends Control
## The Help bar (F1, or ? at the bottom left): type what you want to do ("how do I whisper", "level up",
## "teleport players", "undo", "fix lag") and pick a small guide: the steps, where to click (named as on
## screen), "Show me" (opens the screen and rings the control in gold) and "Do it" (when there's an action for
## it). Matching actions are listed too, ready to run. Before anything is typed it offers what fits the moment.
##
##   var bar := HelpBar.new(index); add_child(bar); bar.open("whisper")
## Signals ask the help layer for what it owns: the tour, the hints switch, and Show me.

signal dismissed
signal show_me_requested(topic: Dictionary)
signal tour_requested
signal hints_toggled

const PANEL_SIZE := Vector2(1040, 660)

var index: HelpIndex
var role := "player"
var ctx: Dictionary = {}
var search: LineEdit
var results: VBoxContainer
var guide: VBoxContainer
var hints_button: Button
var shown: Dictionary = {}
var hints_on := true

var _panel: PanelContainer
var _result_buttons: Array[Button] = []
var _picked := -1


func _init(help_index: HelpIndex = null) -> void:
	index = help_index if help_index != null else HelpIndex.new()
	name = "HelpBar"
	visible = false
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.5)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(_on_dim_input)
	add_child(dim)
	var centre := CenterContainer.new()
	centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	centre.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(centre)
	_panel = PanelContainer.new()
	_panel.name = "HelpPanel"
	_panel.theme_type_variation = &"Ornate"
	_panel.custom_minimum_size = PANEL_SIZE
	centre.add_child(_panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override(&"separation", UiTokens.SPACE_3)
	_panel.add_child(col)
	_build_head(col)
	_build_body(col)
	_build_foot(col)


func _build_head(col: VBoxContainer) -> void:
	var head := HBoxContainer.new()
	col.add_child(head)
	var titles := VBoxContainer.new()
	titles.add_theme_constant_override(&"separation", 0)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(titles)
	titles.add_child(Screen.label("LANTERN HELP", &"Banner"))
	titles.add_child(Screen.label("What do you want to do?", &"H2"))
	var x := Screen.button("✕", &"FlatButton", close)
	x.name = "HelpClose"
	x.tooltip_text = "Close help (Esc or F1)."
	head.add_child(x)
	search = LineEdit.new()
	search.name = "HelpSearch"
	search.placeholder_text = "Type a few words: whisper, level up, move my token, undo, join a game, fix lag…"
	search.tooltip_text = "Type what you want to do. Typos are fine. ↑ ↓ pick a guide, Enter opens it."
	search.clear_button_enabled = true
	search.custom_minimum_size.y = 48
	search.add_theme_font_size_override(&"font_size", UiTokens.SIZE_LARGE)
	search.text_changed.connect(func(_t: String) -> void: _refresh_results())
	search.text_submitted.connect(func(_t: String) -> void: _open_picked())
	search.gui_input.connect(_on_search_key)
	col.add_child(search)


func _build_body(col: VBoxContainer) -> void:
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override(&"separation", UiTokens.SPACE_4)
	col.add_child(body)
	var left := PanelContainer.new()
	left.theme_type_variation = &"Sunken"
	left.custom_minimum_size.x = 400
	body.add_child(left)
	var ls := ScrollContainer.new()
	ls.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left.add_child(ls)
	results = VBoxContainer.new()
	results.name = "HelpResults"
	results.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	results.add_theme_constant_override(&"separation", 2)
	ls.add_child(results)
	var rs := ScrollContainer.new()
	rs.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	rs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(rs)
	guide = VBoxContainer.new()
	guide.name = "HelpGuide"
	guide.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	guide.add_theme_constant_override(&"separation", UiTokens.SPACE_3)
	rs.add_child(guide)


func _build_foot(col: VBoxContainer) -> void:
	col.add_child(OrnateDivider.new(false, UiTokens.GOLD_DEEP))
	var foot := HBoxContainer.new()
	col.add_child(foot)
	var keys := Screen.label("F1 opens and closes help · F2 the action tree · Esc closes", &"Caption")
	keys.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(keys)
	var tour := Screen.button("Take the tour", &"FlatButton", func() -> void:
		close()
		tour_requested.emit())
	tour.name = "HelpTour"
	tour.tooltip_text = "A short guided walk round the table: where everything is."
	foot.add_child(tour)
	hints_button = Screen.button("Hints: on", &"FlatButton", func() -> void: hints_toggled.emit())
	hints_button.name = "HelpHints"
	hints_button.tooltip_text = "The coach's gentle hints at the bottom of the screen when you seem stuck. Click to turn them on or off."
	foot.add_child(hints_button)


## Opens the bar (on a search, or on a topic id), for who's looking and what's happening.
func open(query: String = "", context: Dictionary = {}) -> void:
	ctx = context if not context.is_empty() else Actions.context()
	role = "dm" if String(ctx.get("role", "")) == "dm" else "player"
	visible = true
	set_hints(hints_on)
	search.text = query if not index.by_id.has(query) else ""
	_refresh_results()
	if index.by_id.has(query):
		show_topic(query)
	search.grab_focus.call_deferred()
	search.caret_column = search.text.length()
	if not UiTokens.reduce_motion():
		UiMotion.settle(_panel, 0.3)


func close() -> void:
	if not visible:
		return
	visible = false
	dismissed.emit()


func set_hints(on: bool) -> void:
	hints_on = on
	if hints_button != null:
		hints_button.text = "Hints: on" if on else "Hints: off"


func _refresh_results() -> void:
	for old: Node in results.get_children():
		results.remove_child(old)
		old.queue_free()
	_result_buttons.clear()
	_picked = -1
	var q := search.text.strip_edges()
	var topics: Array[Dictionary] = index.suggested(ctx) if q.is_empty() else index.search(q, role, 14)
	results.add_child(Screen.label("Suggested for you" if q.is_empty() else ("Guides" if not topics.is_empty() else "No guide matches yet"), &"Banner"))
	for t: Dictionary in topics:
		var b := Screen.button(String(t["title"]), &"FlatButton", show_topic.bind(String(t["id"])))
		b.name = "Topic_" + String(t["id"]).replace(".", "_")
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		b.tooltip_text = "%s\n%s" % [String(t["summary"]), String(t.get("where", ""))]
		if String(t.get("status", "ready")) == "coming":
			b.text += "  · coming"
		results.add_child(b)
		_result_buttons.append(b)
	if not q.is_empty():
		var acts := Actions.catalog().search(q, role, 5)
		if not acts.is_empty():
			results.add_child(Screen.label("Actions", &"Banner"))
		for a: Dictionary in acts:
			var path := String(a["path"])
			var can := ActionCatalog.available(a, ctx)
			var b := Screen.button("▶  %s ▸ %s" % [String(a["category"]), String(a["label"])], &"FlatButton", _do.bind(path))
			b.name = "Action_" + path.validate_node_name()
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			b.tooltip_text = String(a["tooltip"]) + ("" if can else "\nNot right now.") + (("\nShortcut: " + String(a["shortcut"])) if not String(a.get("shortcut", "")).is_empty() else "")
			if not can:
				b.add_theme_color_override(&"font_color", UiTokens.TEXT_FAINT)
			results.add_child(b)
	if topics.is_empty() and not q.is_empty():
		results.add_child(Screen.label("Try fewer or other words (\"roll\", \"door\", \"turn\"), or browse the action tree with F2.", &"Caption", true))
	if shown.is_empty() and not topics.is_empty():
		show_topic(String(topics[0]["id"]))
	elif not q.is_empty() and not topics.is_empty():
		show_topic(String(topics[0]["id"]))
	if not _result_buttons.is_empty():
		_pick(0)


## Shows one guide on the right.
func show_topic(id: String) -> void:
	var t := index.get_topic(id)
	if t.is_empty():
		return
	shown = t
	for old: Node in guide.get_children():
		guide.remove_child(old)
		old.queue_free()
	var crumbs := Screen.label(String(t.get("category", "")).to_upper(), &"Banner")
	guide.add_child(crumbs)
	var title := Screen.label(String(t["title"]), &"H2", true)
	guide.add_child(title)
	if String(t.get("status", "ready")) == "coming":
		var chip := PanelContainer.new()
		chip.theme_type_variation = &"Badge"
		chip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		chip.tooltip_text = "This part of Lantern isn't built yet. The steps say what to do meanwhile."
		chip.add_child(Screen.label("Coming soon", &"Caption"))
		guide.add_child(chip)
	guide.add_child(Screen.label(String(t["summary"]), &"Muted", true))
	var n := 1
	for s: Variant in t.get("steps", []):
		var row := HBoxContainer.new()
		row.add_theme_constant_override(&"separation", UiTokens.SPACE_3)
		var num := Screen.label(str(n), &"H3")
		num.add_theme_color_override(&"font_color", UiTokens.GOLD)
		num.custom_minimum_size.x = 26
		num.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(num)
		var step := Screen.label(String(s), &"", true)
		step.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(step)
		guide.add_child(row)
		n += 1
	if not String(t.get("where", "")).is_empty():
		guide.add_child(Screen.label("Where: " + String(t["where"]), &"Caption", true))
	if not String(t.get("keys", "")).is_empty():
		guide.add_child(Screen.label("Shortcut: " + String(t["keys"]), &"Caption", true))
	if not String(t.get("tip", "")).is_empty():
		var tip := Screen.label("Tip: " + String(t["tip"]), &"Caption", true)
		tip.add_theme_color_override(&"font_color", UiTokens.GOLD_BRIGHT)
		guide.add_child(tip)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override(&"separation", UiTokens.SPACE_2)
	guide.add_child(buttons)
	var sm: Dictionary = t.get("show_me", {}) if t.get("show_me") is Dictionary else {}
	if not String(sm.get("control", "")).is_empty() or not String(sm.get("screen", "")).is_empty():
		var show_btn := Screen.button("Show me", &"PrimaryButton", func() -> void: show_me_requested.emit(shown))
		show_btn.name = "HelpShowMe"
		show_btn.tooltip_text = "Takes you there and rings it in gold."
		buttons.add_child(show_btn)
	var act := action_for(t)
	if not act.is_empty():
		var can := ActionCatalog.available(act, ctx)
		var doit := Screen.button("Do it", &"PrimaryButton" if buttons.get_child_count() == 0 else &"", _do.bind(String(act["path"])))
		doit.name = "HelpDoIt"
		doit.disabled = not can
		doit.tooltip_text = (String(act["tooltip"]) if can else "Not right now: " + String(act["tooltip"]))
		buttons.add_child(doit)
	var also: Array = t.get("see_also", [])
	if not also.is_empty():
		guide.add_child(Screen.label("See also", &"Banner"))
		var flow := HFlowContainer.new()
		guide.add_child(flow)
		for other: Variant in also:
			var o := index.get_topic(String(other))
			if o.is_empty() or not HelpIndex.visible_to(o, role):
				continue
			var b := Screen.button(String(o["title"]), &"FlatButton", show_topic.bind(String(other)))
			b.tooltip_text = String(o["summary"])
			flow.add_child(b)


## The action that does what a guide describes: the topic's "action" path, else one whose help is this topic.
func action_for(t: Dictionary) -> Dictionary:
	var cat := Actions.catalog()
	var path := String(t.get("action", ""))
	if not path.is_empty() and cat.has(path):
		return cat.find(path)
	var fix: Variant = t.get("fix_it")
	if fix is Dictionary:
		for cs: Variant in (fix as Dictionary).get("cases", []):
			var p := ActionSeed.fix_path(String(cs))
			if not p.is_empty() and cat.has(p) and ActionCatalog.for_role(cat.find(p), role):
				return cat.find(p)
	var id := String(t.get("id", ""))
	for a: Dictionary in cat.listed(role):
		if String(a.get("help", "")) == id and String(a.get("status", "ready")) != "coming":
			return a
	return {}


func _do(path: String) -> void:
	close()
	Actions.run(path)


func _pick(i: int) -> void:
	if _result_buttons.is_empty():
		return
	_picked = clampi(i, 0, _result_buttons.size() - 1)
	for k in _result_buttons.size():
		_result_buttons[k].add_theme_color_override(&"font_color", UiTokens.GOLD_BRIGHT if k == _picked else UiTokens.TEXT_MUTED)


func _open_picked() -> void:
	if _picked >= 0 and _picked < _result_buttons.size():
		_result_buttons[_picked].pressed.emit()


func _on_dim_input(e: InputEvent) -> void:
	var mb := e as InputEventMouseButton
	if mb != null and mb.pressed:
		close()


func _on_search_key(e: InputEvent) -> void:
	var k := e as InputEventKey
	if k == null or not k.pressed:
		return
	if k.keycode == KEY_DOWN:
		_pick(_picked + 1)
		_open_picked()
		search.accept_event()
	elif k.keycode == KEY_UP:
		_pick(_picked - 1)
		_open_picked()
		search.accept_event()
