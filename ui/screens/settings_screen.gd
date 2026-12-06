class_name SettingsScreen
extends Screen
## Settings, built from SettingsSchema: one tab per section, one row per setting with its explanation,
## and a Reset button that only shows when the setting differs from the default. Changes apply and save
## at once; there's no OK button to forget.
##
## The interface-size slider applies when you let go, so the screen doesn't jump while you drag. Shortcut
## buttons listen for the next key; Esc cancels, and a key already used elsewhere is refused with a reason.
## Controls lists every shortcut Lantern has (SettingsSchema.controls), under group headings.

var tabs: TabContainer
var _rows: Dictionary[String, Dictionary] = {}  # key -> {"control", "reset", "value_label"}
var _capturing := ""  # the shortcut key being listened for, if any
var _dragging := false


func _init() -> void:
	super()
	add_child(MenuBackdrop.new())  # the night scene behind the settings too, dimmed by the panels over it
	var column := layout_with_bar("Settings", "Back")
	var saved := label("Changes apply and save straight away.", &"Caption")
	saved.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar_row.add_child(saved)
	var margin := MarginContainer.new()
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_5)
	column.add_child(margin)
	tabs = TabContainer.new()
	tabs.name = "Tabs"
	margin.add_child(tabs)
	for section in SettingsSchema.sections():
		# Graphics has its own page: grouped choices with a live summary of what the GPU will draw.
		tabs.add_child(SettingsGraphicsTab.new() if section == "Graphics" else _section(section))
	tabs.add_child(_about())


## params: {"tab": "Graphics"} opens on that tab (the pause menu's Graphics shortcut uses it).
func on_enter() -> void:
	Settings.changed.connect(_on_setting_changed)
	_refresh_all()
	var wanted := String(params.get("tab", ""))
	for i in range(tabs.get_tab_count()):
		if tabs.get_tab_control(i).name == wanted:
			tabs.current_tab = i


func on_exit() -> void:
	Settings.changed.disconnect(_on_setting_changed)


func handle_back() -> bool:
	if not _capturing.is_empty():
		_stop_capture()
		return true
	return false


func default_focus() -> Control:
	return tabs.get_tab_bar()


# ------------------------------------------------------------------------------------------------ building

func _section(section: String) -> ScrollContainer:
	var scroll := ScrollContainer.new()
	scroll.name = section
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", UiTokens.SPACE_4)
	scroll.add_child(list)
	if section == "Controls":
		list.add_child(label("Click a shortcut, then press the new key; Esc cancels. Esc always goes back and Shift always speeds up moving the view: those two stay as they are.", &"Muted", true))
	var group := ""
	for e in SettingsSchema.entries():
		if String(e["section"]) != section:
			continue
		if String(e.get("group", "")) != group:
			group = String(e["group"])
			var heading := label(group, &"H3")
			heading.name = "Group_" + group.validate_node_name()
			list.add_child(heading)
		list.add_child(_row(e))
	var reset := button("Reset %s settings" % section.to_lower(), &"FlatButton", func() -> void:
		Settings.reset_section(section)
		Bus.toast("%s settings are back to their defaults." % section, Bus.SUCCESS))
	reset.size_flags_horizontal = Control.SIZE_SHRINK_END
	reset.tooltip_text = "Puts every %s setting back to how Lantern came." % section.to_lower()
	list.add_child(reset)
	return scroll


func _row(e: Dictionary) -> Control:
	var key := String(e["key"])
	var row := HBoxContainer.new()
	row.name = key.replace("/", "_")
	row.add_theme_constant_override("separation", UiTokens.SPACE_4)
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_constant_override("separation", 2)
	text.add_child(label(String(e["label"])))
	var help := String(e.get("help", ""))
	var also: PackedStringArray = e.get("also", PackedStringArray())
	if not also.is_empty():
		help = ("%s %s works too." % [help, " and ".join(also)]).strip_edges()
	if not help.is_empty():
		text.add_child(label(help, &"Caption", true))
	row.add_child(text)
	var info: Dictionary = {}
	match String(e["type"]):
		"bool":
			var check := CheckButton.new()
			check.tooltip_text = ("%s: click to turn it on or off. %s" % [String(e["label"]), help]).strip_edges()
			check.toggled.connect(func(on: bool) -> void: _apply_setting(key, on))
			info["control"] = check
			row.add_child(check)
		"float":
			var box := HBoxContainer.new()
			var slider := HSlider.new()
			slider.tooltip_text = ("%s: drag, or click and use the arrow keys. %s" % [String(e["label"]), help]).strip_edges()
			slider.set_meta(&"tip", slider.tooltip_text)  # _refresh swaps it while the setting is locked, then puts it back
			slider.min_value = float(e["min"])
			slider.max_value = float(e["max"])
			slider.step = float(e["step"])
			slider.custom_minimum_size = Vector2(240, UiTokens.TARGET_MIN)
			slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			var shown := label("", &"Muted")
			shown.custom_minimum_size.x = 56
			shown.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			var percent := bool(e.get("percent", false))
			slider.value_changed.connect(func(v: float) -> void:
				shown.text = _format(v, percent)
				if not (_dragging and key == "display/ui_scale"):
					_apply_setting(key, v))
			slider.drag_started.connect(func() -> void: _dragging = true)
			slider.drag_ended.connect(func(_changed: bool) -> void:
				_dragging = false
				_apply_setting(key, slider.value))
			box.add_child(slider)
			box.add_child(shown)
			info["control"] = slider
			info["value_label"] = shown
			row.add_child(box)
		"choice":
			var option := OptionButton.new()
			option.tooltip_text = ("%s: click to choose. %s" % [String(e["label"]), help]).strip_edges()
			var labels: Array = e.get("option_labels", e["options"])
			for i in range(labels.size()):
				option.add_item(str(labels[i]), i)
			var options: Array = e["options"]
			option.item_selected.connect(func(index: int) -> void: _apply_setting(key, options[index]))
			option.custom_minimum_size = Vector2(220, UiTokens.TARGET_MIN)
			info["control"] = option
			row.add_child(option)
		"key":
			var key_button := Button.new()
			key_button.custom_minimum_size = Vector2(160, UiTokens.TARGET_MIN)
			key_button.tooltip_text = "%s: click, then press the new key. Esc cancels." % String(e["label"])
			key_button.pressed.connect(func() -> void: _start_capture(key))
			info["control"] = key_button
			row.add_child(key_button)
	var reset := button("Reset", &"FlatButton", func() -> void: Settings.reset(key))
	reset.tooltip_text = "Back to the default"
	info["reset"] = reset
	row.add_child(reset)
	_rows[key] = info
	return row


func _about() -> ScrollContainer:
	var scroll := ScrollContainer.new()
	scroll.name = "About"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", UiTokens.SPACE_4)
	scroll.add_child(list)
	list.add_child(label("Lantern", &"H2"))
	list.add_child(label(AppInfo.summary(), &"Muted"))
	list.add_child(label("Lantern runs entirely on your group's own computers. The DM's PC hosts the table and everyone else connects straight to it: no accounts, no outside servers, nothing sent anywhere else. Voice stays in Discord.", &"", true))
	list.add_child(HSeparator.new())
	list.add_child(label("Diagnostics", &"H3"))
	list.add_child(label("If something goes wrong, copy a report and paste it into your bug report. Your Windows user name is removed from it.", &"Muted", true))
	var row := HBoxContainer.new()
	list.add_child(row)
	var copy := button("Copy diagnostics", &"", func() -> void:
		Clipboard.copy(Log.diagnostics_text({"Network": Net.stats(), "Started in": "%d ms" % Log.ready_msec}))
		Bus.toast("Diagnostics copied. Paste them into your bug report.", Bus.SUCCESS))
	copy.tooltip_text = "Copies a report about this PC, Lantern and the network, ready to paste into a bug report."
	row.add_child(copy)
	var logs := button("Open log folder", &"", func() -> void: OS.shell_open(ProjectSettings.globalize_path(AppPaths.logs_dir())))
	logs.tooltip_text = "Opens the folder with Lantern's log files, in case someone asks for them."
	row.add_child(logs)
	var overlay := button("Show performance overlay (%s)" % Settings.shortcut_text("input/diagnostics"), &"FlatButton", Bus.diagnostics_toggled.emit)
	overlay.tooltip_text = "Frame rate and network traffic in a corner of the screen."
	row.add_child(overlay)
	var doctor := button("Connection check", &"", func() -> void: Bus.go(&"doctor", {"side": "dm"}))
	doctor.name = "ConnectionCheck"
	doctor.tooltip_text = "Checks, step by step, whether friends can reach this PC when you host, with the fix for each step. Joining someone else? The Join screen offers its own check if joining fails."
	row.add_child(doctor)
	list.add_child(HSeparator.new())
	var reset_all := button("Reset every setting", &"DangerButton", func() -> void:
		var d := Confirm.ask("Reset every setting?", "Display, audio, controls and accessibility all go back to their defaults. Your campaigns and characters aren't touched.", "Reset everything", true)
		d.confirmed.connect(func() -> void:
			Settings.reset_all()
			Bus.toast("Every setting is back to its default.", Bus.SUCCESS)))
	reset_all.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	reset_all.tooltip_text = "Every setting back to its default. Your campaigns and characters aren't touched."
	list.add_child(reset_all)
	# The licences ask for these credits (SRD 5.1 and the dice packs are CC-BY-4.0).
	list.add_child(OrnateDivider.new())
	list.add_child(CreditsView.new())
	return scroll


# ------------------------------------------------------------------------------------------------ values

func _apply_setting(key: String, value: Variant) -> void:
	var r := Settings.set_value(key, value)
	if not r.ok:
		Bus.toast(r.message, Bus.WARNING)
		_refresh(key)


func _on_setting_changed(key: String, _value: Variant) -> void:
	_refresh(key)
	if key == "display/ui_scale_auto":
		_refresh("display/ui_scale")


func _refresh_all() -> void:
	for key: String in _rows:
		_refresh(key)


## Shows a setting's current value without sending it back (no signal loops).
func _refresh(key: String) -> void:
	if not _rows.has(key):
		return
	var info := _rows[key]
	var e := SettingsSchema.entry(key)
	var v: Variant = Settings.get_value(key)
	var control: Control = info["control"]
	match String(e["type"]):
		"bool":
			(control as CheckButton).set_pressed_no_signal(bool(v))
		"float":
			var slider := control as HSlider
			if not _dragging:
				slider.set_value_no_signal(float(v))
			(info["value_label"] as Label).text = _format(float(v), bool(e.get("percent", false)))
		"choice":
			(control as OptionButton).select(maxi(0, (e["options"] as Array).find(v)))
		"key":
			(control as Button).text = "Press a key…" if _capturing == key else String(v)
	var reset: Button = info["reset"]
	reset.visible = not Settings.is_default(key)
	if key == "display/ui_scale":
		var manual := not bool(Settings.get_value("display/ui_scale_auto"))
		(control as HSlider).editable = manual
		control.tooltip_text = String(control.get_meta(&"tip", "")) if manual else "Turn off automatic sizing to choose a size yourself."


static func _format(v: float, percent: bool) -> String:
	return "%d %%" % roundi(v * 100.0) if percent else str(snappedf(v, 0.01))


# ------------------------------------------------------------------------------------------------ shortcuts

## The shortcut setting that already answers to `combo` (its key or one of its fixed "also" keys), other
## than `except`; "" when the combo is free.
static func shortcut_owner(combo: String, except: String = "") -> String:
	for e in SettingsSchema.controls():
		var other := String(e["key"])
		if other == except:
			continue
		if String(Settings.get_value(other)) == combo or (e.get("also", PackedStringArray()) as PackedStringArray).has(combo):
			return other
	return ""


func _start_capture(key: String) -> void:
	var previous := _capturing
	_capturing = key
	if not previous.is_empty():
		_refresh(previous)
	_refresh(key)


func _stop_capture() -> void:
	var key := _capturing
	_capturing = ""
	_refresh(key)


func _input(event: InputEvent) -> void:
	if _capturing.is_empty():
		return
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	get_viewport().set_input_as_handled()
	if k.keycode == KEY_ESCAPE:
		_stop_capture()
		return
	if k.keycode in [KEY_CTRL, KEY_SHIFT, KEY_ALT, KEY_META]:
		return  # wait for the real key
	var combo := KeyCombo.describe(k)
	var taken := shortcut_owner(combo, _capturing)
	if not taken.is_empty():
		Bus.toast("%s is already the shortcut for \"%s\". Pick another key, or change that one first." % [combo, String(SettingsSchema.entry(taken)["label"])], Bus.WARNING)
		return
	var key := _capturing
	_capturing = ""
	_apply_setting(key, combo)
	_refresh(key)
