class_name SettingsGraphicsTab
extends HBoxContainer
## Settings ▸ Graphics. On the left, scrolling, the choices in four groups (display, FSR and anti-aliasing,
## post-processing, base quality) under one-click presets, ending with a live summary of what the GPU will
## draw. On the right, always in view, "About this setting": what the setting you're pointing at does, how
## much it costs, and a picture of your choice next to the lowest one (drag to compare; double-click to
## enlarge). It has its own scroll for short windows, so it never scrolls away with the list.
##
## Every choice applies at once. A change of resolution or display mode asks "Keep these display
## settings?" and goes back by itself after 15 seconds, in case the screen went black.
## The numbers come from GraphicsProfile through the Graphics autoload, and the words and pictures from
## ui/theme/graphics_examples/examples.json, so this screen and the renderer can never disagree.

const CONFIRM_SECONDS := 15
const EXAMPLES_DIR := "res://ui/theme/graphics_examples/"
const DISPLAY_KEYS := ["display/window_mode", "display/resolution"]
const PRESETS: Array[Dictionary] = [
	{"name": "Recommended", "tip": "Lantern's defaults: FSR 2.2 Quality and every effect on High.",
		"values": {"graphics/upscaler": "quality", "graphics/msaa": 8, "graphics/post": "high", "graphics/quality": "high"}},
	{"name": "Best looking", "tip": "Native resolution, MSAA 8×, every effect on High. Needs a strong GPU.",
		"values": {"graphics/upscaler": "off", "graphics/msaa": 8, "graphics/post": "high", "graphics/quality": "high"}},
	{"name": "Balanced", "tip": "FSR 2.2 Quality, every effect on, medium base quality.",
		"values": {"graphics/upscaler": "quality", "graphics/msaa": 8, "graphics/post": "high", "graphics/quality": "medium"}},
	{"name": "Fastest", "tip": "FSR 2.2 Low, post-processing Low, low base quality. For laptops and older PCs.",
		"values": {"graphics/upscaler": "performance", "graphics/msaa": 4, "graphics/post": "low", "graphics/quality": "low"}},
]
## The post-processing effects, with the profile flag that allows each and the scale that dials it back.
const EFFECTS: Array[Array] = [
	["Ambient occlusion", "ssao", "ssao_scale", "Soft shadows in corners and where things touch."],
	["Bounce light", "ssil", "", "Light bouncing off nearby surfaces."],
	["Reflections", "ssr", "", "Screen-space reflections on water and polished stone."],
	["Glow", "glow", "glow_scale", "Fire, magic and lamps bleed a little light."],
	["Volumetric fog", "volumetric_fog", "fog_scale", "Light shafts and mist you can see lamps through."],
	["Depth of field", "dof", "", "The miniature look: soft focus away from the table."],
	["Colour grade", "adjustments", "", "Each location's colour mood."],
	["Heat distortion", "distortion", "distortion_scale", "The air shimmers over flames and lamps, more with distance, and blasts bend the light around them. Off while Reduce motion is on."],
	["God rays", "god_rays", "god_rays_scale", "Bright lamps and the sky's light stream out in faint rays through the haze."],
]

var _examples: Dictionary = {}
var _active_key := "graphics/upscaler"
var _scroll: ScrollContainer  # the settings list
var _side: ScrollContainer  # "About this setting"
var _controls: Dictionary[String, SegmentedControl] = {}
var _captions: Dictionary[String, Label] = {}
var _rows: Dictionary[String, Control] = {}
var _effect_rows: Array[Dictionary] = []
var _base_rows: Dictionary[String, Label] = {}
var _summary: Dictionary[String, Label] = {}
var _preset_buttons: Array[Button] = []
var _custom_chip: PanelContainer
var _meter: ProgressBar
var _meter_label: Label
var _confirm: PanelContainer
var _confirm_label: Label
var _confirm_timer: Timer
var _confirm_left := 0
var _previous_display: Dictionary = {}
var _reverting := false
# "About this setting"
var _about_title: Label
var _about_body: Label
var _about_look: Label
var _about_cost: Label
var _about_note: Label
var _compare: CompareView


func _init() -> void:
	name = "Graphics"
	add_theme_constant_override("separation", UiTokens.SPACE_5)
	var loaded := JsonUtil.read_file(EXAMPLES_DIR + "examples.json")
	if loaded.ok and loaded.value is Dictionary:
		_examples = (loaded.value as Dictionary).get("settings", {})
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_stretch_ratio = 1.15
	add_child(_scroll)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", UiTokens.SPACE_4)
	_scroll.add_child(left)
	_side = ScrollContainer.new()
	_side.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_side.custom_minimum_size.x = 480
	add_child(_side)

	left.add_child(_presets())
	_confirm = _confirm_bar()
	left.add_child(_confirm)
	var display_rows: Array[Control] = [
		_choice_row("display/resolution", [["auto", "Match monitor"], ["720p", "720p"], ["900p", "900p"], ["1080p", "1080p"], ["1440p", "1440p"], ["2160p", "4K"]]),
		_choice_row("display/window_mode", [["windowed", "Windowed"], ["borderless", "Windowed full screen"], ["exclusive", "Exclusive full screen"]]),
		_choice_row("graphics/cinematic_bars", [[true, "On"], [false, "Off"]]),
		_choice_row("display/menu_background", [["auto", "Automatic"], ["cabin", "3D cabin"], ["sky", "2D night sky"]]),
	]
	left.add_child(_group("DISPLAY", display_rows))
	var aa_rows: Array[Control] = [
		_choice_row("graphics/upscaler", [["off", "Off"], ["ultra_quality", "Ultra quality"], ["quality", "Quality"], ["balanced", "Medium"], ["performance", "Low"]]),
		_choice_row("graphics/msaa", [[8, "8×"], [4, "4×"]]),
	]
	left.add_child(_group("UPSCALING AND ANTI-ALIASING", aa_rows))
	var post_rows: Array[Control] = [_choice_row("graphics/post", [["high", "High"], ["low", "Low"], ["off", "Off"]]), _effects_grid()]
	left.add_child(_group("POST-PROCESSING", post_rows))
	var base_rows: Array[Control] = [_choice_row("graphics/quality", [["high", "High"], ["medium", "Medium"], ["low", "Low"]]), _base_grid()]
	left.add_child(_group("BASE QUALITY", base_rows))
	var vfx_rows: Array[Control] = [_choice_row("graphics/vfx", [[true, "On"], [false, "Off"]])]
	left.add_child(_group("SPELL AND ATTACK EFFECTS", vfx_rows))
	left.add_child(_summary_card())
	var reset := Screen.button("Reset graphics settings", &"FlatButton", _reset_all)
	reset.size_flags_horizontal = Control.SIZE_SHRINK_END
	reset.tooltip_text = "Put every graphics setting back to its default."
	left.add_child(reset)

	var about := _about_card()
	about.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_side.add_child(about)

	_confirm_timer = Timer.new()
	_confirm_timer.wait_time = 1.0
	_confirm_timer.timeout.connect(_tick_confirm)
	add_child(_confirm_timer)


func _ready() -> void:
	Settings.changed.connect(_on_setting_changed)
	Graphics.changed.connect(_refresh)
	_refresh(false)
	_show_about(false)


func _exit_tree() -> void:
	if Settings.changed.is_connected(_on_setting_changed):
		Settings.changed.disconnect(_on_setting_changed)
	if Graphics.changed.is_connected(_refresh):
		Graphics.changed.disconnect(_refresh)


# ------------------------------------------------------------------------------------------------ building

func _presets() -> Control:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", UiTokens.SPACE_2)
	var title := Screen.label("QUICK PRESETS", &"Banner")
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title.custom_minimum_size.x = 130
	box.add_child(title)
	for p: Dictionary in PRESETS:
		var b := Screen.button(String(p["name"]), &"", _apply_preset.bind(p["values"]))
		b.tooltip_text = String(p["tip"])
		b.toggle_mode = true
		box.add_child(b)
		_preset_buttons.append(b)
	_custom_chip = PanelContainer.new()
	_custom_chip.theme_type_variation = &"Chip"
	_custom_chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_custom_chip.add_child(Screen.label("Custom", &"Caption"))
	_custom_chip.tooltip_text = "Your own mix of settings."
	box.add_child(_custom_chip)
	return box


func _confirm_bar() -> PanelContainer:
	var bar := PanelContainer.new()
	bar.theme_type_variation = &"Toast"
	bar.visible = false
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_3)
	bar.add_child(row)
	_confirm_label = Screen.label("", &"", true)
	_confirm_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_confirm_label)
	row.add_child(Screen.button("Keep", &"PrimaryButton", _keep_display))
	row.add_child(Screen.button("Go back", &"", _revert_display))
	(row.get_child(1) as Control).tooltip_text = "Keep the new display setting."
	(row.get_child(2) as Control).tooltip_text = "Put the old display setting back (it goes back by itself if you do nothing)."
	return bar


func _group(title_text: String, rows: Array[Control]) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"Card"
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", UiTokens.SPACE_4)
	panel.add_child(col)
	var head := HBoxContainer.new()
	head.add_child(Screen.label(title_text, &"Banner"))
	var rule := OrnateDivider.new(false, UiTokens.GOLD_DEEP)
	rule.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(rule)
	col.add_child(head)
	for r in rows:
		col.add_child(r)
	return panel


## A setting: its name and a one-line note on top, the choices underneath at full width. Pointing at it
## (mouse or keyboard) shows it in "About this setting".
func _choice_row(key: String, options: Array) -> Control:
	var e := SettingsSchema.entry(key)
	var row := VBoxContainer.new()
	row.name = key.replace("/", "_")
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	var head := HBoxContainer.new()
	head.add_child(Screen.label(String(e["label"])))
	var more := Screen.button("What's this?", &"FlatButton", _inspect.bind(key))
	more.custom_minimum_size.y = 28
	more.size_flags_horizontal = Control.SIZE_EXPAND | Control.SIZE_SHRINK_END
	more.tooltip_text = "Explain this setting and show an example."
	head.add_child(more)
	row.add_child(head)
	var opts: Array[Dictionary] = []
	for o: Array in options:
		opts.append({"value": o[0], "label": o[1]})
	var seg := SegmentedControl.new(opts)
	seg.name = "Choice"
	seg.selected.connect(_on_choice.bind(key))
	row.add_child(seg)
	var cap := Screen.label("", &"Caption", true)
	row.add_child(cap)
	row.mouse_entered.connect(_inspect.bind(key))
	for b in seg.find_children("*", "Button", true, false):
		(b as Control).tooltip_text = "%s: %s. About this setting explains what it changes." % [String(e["label"]), (b as Button).text]
		(b as Control).mouse_entered.connect(_inspect.bind(key))
		(b as Control).focus_entered.connect(_inspect.bind(key))
	_controls[key] = seg
	_captions[key] = cap
	_rows[key] = row
	return row


func _effects_grid() -> Control:
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_6)
	grid.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	for fx: Array in EFFECTS:
		var row := HBoxContainer.new()
		row.tooltip_text = String(fx[3])
		row.mouse_filter = Control.MOUSE_FILTER_PASS
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var dot := Label.new()
		dot.custom_minimum_size.x = 18
		row.add_child(dot)
		var name_label := Screen.label(String(fx[0]), &"Muted")
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(name_label)
		var state := Screen.label("", &"Caption")
		row.add_child(state)
		grid.add_child(row)
		_effect_rows.append({"fx": fx, "dot": dot, "state": state, "row": row})
	return grid


func _base_grid() -> Control:
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_6)
	grid.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	for item: Array in [["Shadows", "shadows"], ["Texture sharpness", "textures"], ["Detail at a distance", "lod"], ["Particles", "particles"], ["Global illumination", "gi"], ["Fog detail", "fog"]]:
		var row := HBoxContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var name_label := Screen.label(String(item[0]), &"Muted")
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(name_label)
		var v := Screen.label("", &"Caption")
		row.add_child(v)
		grid.add_child(row)
		_base_rows[String(item[1])] = v
	return grid


func _about_card() -> PanelContainer:
	var panel := PanelContainer.new()
	panel.name = "About"
	panel.theme_type_variation = &"Ornate"
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", UiTokens.SPACE_3)
	panel.add_child(col)
	panel.add_child(OrnateFrame.new())
	var banner := Screen.label("ABOUT THIS SETTING", &"Banner")
	banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(banner)
	_about_title = Screen.label("", &"H2")
	_about_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(_about_title)
	col.add_child(OrnateDivider.new())
	_about_body = Screen.label("", &"", true)
	col.add_child(_about_body)
	_about_cost = Screen.label("", &"Muted")
	col.add_child(_about_cost)
	_compare = CompareView.new()
	_compare.custom_minimum_size = Vector2(440, 248)
	_compare.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_compare.expand_requested.connect(_enlarge)
	_compare.resized.connect(_fit_compare)
	col.add_child(_compare)
	_about_look = Screen.label("", &"Muted", true)
	col.add_child(_about_look)
	_about_note = Screen.label("", &"Caption", true)
	col.add_child(_about_note)
	return panel


func _summary_card() -> PanelContainer:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"Card"
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", UiTokens.SPACE_2)
	panel.add_child(col)
	col.add_child(Screen.label("YOUR PICTURE", &"Banner"))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_5)
	grid.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	col.add_child(grid)
	for item: Array in [["Monitor", "monitor"], ["Shown at", "output"], ["3D drawn at", "render"], ["Anti-aliasing", "aa"], ["Art tier", "tier"]]:
		var name_label := Screen.label(String(item[0]), &"Muted")
		grid.add_child(name_label)
		var v := Screen.label("", &"")
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		grid.add_child(v)
		_summary[String(item[1])] = v
	col.add_child(Screen.label("Relative GPU load", &"Caption"))
	_meter = ProgressBar.new()
	_meter.min_value = 0.0
	_meter.max_value = 100.0
	_meter.show_percentage = false
	_meter.custom_minimum_size.y = 12
	col.add_child(_meter)
	_meter_label = Screen.label("", &"Caption", true)
	col.add_child(_meter_label)
	col.add_child(Screen.label("These settings only change your own screen. Everyone at the table plays the same game.", &"Caption", true))
	return panel


# ------------------------------------------------------------------------------------------------ actions

func _on_choice(v: Variant, key: String) -> void:
	_inspect(key)
	if DISPLAY_KEYS.has(key) and not _reverting:
		_remember_display()
	var r := Settings.set_value(key, v)
	if not r.ok:
		Bus.toast(r.message, Bus.WARNING)
	if DISPLAY_KEYS.has(key) and not _reverting:
		_start_confirm()


func _apply_preset(values: Dictionary) -> void:
	for key: String in values:
		Settings.set_value(key, values[key])
	Bus.toast("Graphics set. You can fine-tune any of them below.", Bus.SUCCESS)


func _reset_all() -> void:
	for e in SettingsSchema.entries():
		if String(e["section"]) == "Graphics" and not DISPLAY_KEYS.has(String(e["key"])):
			Settings.reset(String(e["key"]))
	Bus.toast("Graphics settings are back to their defaults. Resolution and display mode stay as they are.", Bus.SUCCESS)


func _remember_display() -> void:
	if not _confirm.visible:
		_previous_display = {}
		for key: String in DISPLAY_KEYS:
			_previous_display[key] = Settings.get_value(key)


func _start_confirm() -> void:
	var same := true
	for key: String in DISPLAY_KEYS:
		if Settings.get_value(key) != _previous_display.get(key):
			same = false
	if same:
		_hide_confirm()
		return
	_confirm_left = CONFIRM_SECONDS
	_update_confirm_text()
	if not _confirm.visible:
		_confirm.visible = true
		if not UiTokens.reduce_motion():
			_confirm.modulate.a = 0.0
			UiTokens.tween(_confirm).tween_property(_confirm, "modulate:a", 1.0, UiTokens.DUR)
	_confirm_timer.start()


func _tick_confirm() -> void:
	_confirm_left -= 1
	if _confirm_left <= 0:
		_revert_display()
		Bus.toast("Display settings went back to how they were.", Bus.INFO)
		return
	_update_confirm_text()


func _update_confirm_text() -> void:
	_confirm_label.text = "Keep these display settings? Going back in %d s." % _confirm_left


func _keep_display() -> void:
	_hide_confirm()


func _revert_display() -> void:
	_reverting = true
	for key: String in _previous_display:
		Settings.set_value(key, _previous_display[key])
	_reverting = false
	_hide_confirm()


func _hide_confirm() -> void:
	_confirm_timer.stop()
	_confirm.visible = false


func _on_setting_changed(key: String, _value: Variant) -> void:
	if key.begins_with("graphics/") or DISPLAY_KEYS.has(key):
		_refresh.call_deferred()


## The picture keeps close to 16:9 as the column widens, up to 30 % of the window's height (never under
## 248 px), so a short window keeps a compact card and a tall one shows more of the scene.
func _fit_compare() -> void:
	var cap := maxf(248.0, get_viewport_rect().size.y * 0.3)
	var h := clampf(roundf(_compare.size.x * 9.0 / 16.0), 220.0, cap)
	if absf(_compare.custom_minimum_size.y - h) > 1.0:
		_compare.custom_minimum_size.y = h


## Points "About this setting" at a setting.
func _inspect(key: String) -> void:
	if key == _active_key:
		return
	_active_key = key
	_show_about(true)


## The comparison picture opened large, in a dialog. It fits the window both ways: the dialog's title,
## caption and button need about a third of the height, so the picture gets at most 62 % of it.
func _enlarge() -> void:
	if _compare.left_texture == null:
		return  # nothing to compare (display mode)
	var spec: Dictionary = _examples.get(_active_key, {})
	var d := Modal.new()
	d.set_title(String(spec.get("title", "")))
	var big := CompareView.new()
	var window := get_viewport_rect().size
	var h := minf(minf(window.x * 0.8, 1600.0) * 9.0 / 16.0, window.y * 0.62)
	big.custom_minimum_size = Vector2(h * 16.0 / 9.0, h)
	big.show_pair(_compare.left_texture, _compare.right_texture, _compare.left_label, _compare.right_label, false)
	d.body.add_child(big)
	d.set_message(String(spec.get("note", "")))
	d.add_button("Close", false, &"PrimaryButton", true)
	d.open()


# ------------------------------------------------------------------------------------------------ showing

func _show_about(animate: bool) -> void:
	var spec: Dictionary = _examples.get(_active_key, {})
	var e := SettingsSchema.entry(_active_key)
	_about_title.text = String(spec.get("title", e.get("label", "")))
	_about_body.text = String(spec.get("explain", e.get("help", "")))
	_about_look.text = String(spec.get("look_for", ""))
	_about_note.text = String(spec.get("note", ""))
	var cost := int(spec.get("cost", 0))
	_about_cost.text = "Performance impact:  %s%s" % ["◆ ".repeat(cost), "◇ ".repeat(maxi(0, 5 - cost))] if cost > 0 else ""
	var images: Dictionary = spec.get("images", {})
	if images.is_empty():
		_compare.empty_text = "All the choices look the same, so there's nothing to compare."
		_compare.show_pair(null, null, "", "", false)
		return
	var labels: Dictionary = spec.get("labels", {})
	var current := _option_shown(_active_key)
	var other := String(spec.get("lowest", ""))
	var other_word := "Lowest"
	if current == other:
		other = String(spec.get("highest", ""))
		other_word = "Highest"
	if _active_key == "graphics/post" and other == "off":
		other_word = "Off"
	var left := _picture(spec, current)
	var right := _picture(spec, other)
	var left_text := "Yours: %s" % String(labels.get(current, current))
	var right_text := ("%s: %s" % [other_word, String(labels.get(other, other))]) if other_word != "Off" else "Off"
	_compare.show_pair(left, right, left_text, right_text, animate)


## The option whose picture stands for the current setting. "Match monitor" shows the monitor's own
## resolution; FSR on makes the MSAA picture irrelevant, but it still shows the chosen MSAA.
func _option_shown(key: String) -> String:
	var v: Variant = Settings.get_value(key)
	if key == "display/resolution" and String(v) == "auto":
		var h := _monitor().y
		return "2160p" if h >= 2000 else ("1440p" if h >= 1400 else "1080p")
	return str(v)


func _picture(spec: Dictionary, option: String) -> Texture2D:
	var path := "%s%s__%s.webp" % [EXAMPLES_DIR, String(spec.get("slug", "")), option]
	if not ResourceLoader.exists(path):
		return null
	return load(path) as Texture2D


func _monitor() -> Vector2i:
	return Graphics.monitor_size()


func _refresh(animate: bool = true) -> void:
	if not is_inside_tree():
		return
	var p := Graphics.profile()
	for key: String in _controls:
		_controls[key].set_value(Settings.get_value(key), animate)
	var monitor := _monitor()
	var auto_button := _controls["display/resolution"].button_for("auto")
	if auto_button != null:
		auto_button.text = "Match monitor (%s)" % _short(monitor)
		auto_button.tooltip_text = "Your monitor is %d × %d." % [monitor.x, monitor.y]
	var fsr := bool(p["fsr"])
	_controls["graphics/msaa"].set_all_disabled(fsr, "FSR 2.2 does its own anti-aliasing. Turn FSR off to choose MSAA.")
	_captions["graphics/msaa"].text = "Off while FSR is on: FSR smooths edges itself." if fsr else "8× is the smoothest; 4× is faster."
	_captions["display/resolution"].text = _resolution_caption(p, monitor)
	_captions["display/window_mode"].text = String({
		"windowed": "A normal window you can move and resize.",
		"borderless": "Fills the screen; Alt+Tab to Discord is instant.",
		"exclusive": "Takes over the screen; can have a little less input lag.",
	}.get(String(p["window_mode"]), ""))
	var render: Vector2i = p["render_size"]
	var output: Vector2i = p["output_size"]
	_captions["graphics/upscaler"].text = "Off: the table is drawn at full resolution." if not fsr \
		else "Draws the table at %d × %d and rebuilds it to %d × %d." % [render.x, render.y, output.x, output.y]
	_captions["graphics/post"].text = String({"high": "Every effect the location uses, at full strength.",
		"low": "Every effect dialled back a lot; the costliest ones are off.", "off": "No post-processing at all."}[String(p["post"])])
	_captions["graphics/quality"].text = String({"high": "Full shadows, textures and detail.",
		"medium": "About 30 % lighter than High.", "low": "About 30 % lighter again: for laptops and older PCs."}[String(p["quality"])])
	_captions["graphics/vfx"].text = "Spells, attacks and blasts play their effects." if bool(Settings.get_value("graphics/vfx")) \
		else "Off: rolls and results still show, without the fireworks."
	var band := CinematicView.band_rect(monitor)
	if not bool(Settings.get_value("graphics/cinematic_bars")):
		_captions["graphics/cinematic_bars"].text = "Off: the 3D table fills the screen."
	elif band.size == monitor:
		_captions["graphics/cinematic_bars"].text = "Your screen is already 21:9 or wider, so there are no bars."
	else:
		var sharper := roundi((minf(CinematicView.render_gain(monitor, band.size), 1.0 / maxf(float(p["render_scale"]), 0.01)) - 1.0) * 100.0)
		_captions["graphics/cinematic_bars"].text = ("A 2:1 widescreen band; the pixels the bars save make the table %d %% sharper." % sharper) \
			if sharper > 0 else "A 2:1 widescreen band. The table already draws at full resolution, so it simply costs less."
	var menu_bg := String(Settings.get_value("display/menu_background"))
	_captions["display/menu_background"].text = String({
		"cabin": "The firelit 3D cabin, on every quality setting.",
		"sky": "The lighter 2D night sky, on every quality setting.",
	}.get(menu_bg, "Now the 3D cabin; the 2D night sky whenever Base quality is Low." if MainMenu.uses_cabin()
		else "Now the 2D night sky, because Base quality is Low."))
	_refresh_effects(p)
	_refresh_base(p)
	_refresh_summary(p, monitor)
	_refresh_presets()
	_show_about(animate)


func _resolution_caption(p: Dictionary, monitor: Vector2i) -> String:
	var target: Vector2i = p["target"]
	if String(p["window_mode"]) == "windowed":
		if target.x > monitor.x or target.y > monitor.y:
			return "Bigger than your screen, so the window uses the largest size that fits."
		return "The window's size. Text and menus stay sharp at any size."
	if bool(p["supersampling"]):
		return "Higher than your monitor: the table is drawn sharper, then scaled down. Costs more."
	if target.y < monitor.y:
		return "The table is drawn at %d × %d and scaled up to your screen. Text stays sharp." % [target.x, target.y]
	return "Your monitor's own resolution."


func _refresh_effects(p: Dictionary) -> void:
	var fx_service := get_node_or_null(^"/root/UiFeedback")
	for row: Dictionary in _effect_rows:
		var fx: Array = row["fx"]
		var allowed := bool(p[String(fx[1])])
		var scaled := not String(fx[2]).is_empty() and float(p[String(fx[2])]) < 0.99
		var state_text := "Off"
		var dot_text := "○"
		var color := UiTokens.TEXT_FAINT
		if allowed and scaled:
			state_text = "Reduced"
			dot_text = "◐"
			color = UiTokens.GOLD_DEEP.lightened(0.25)
		elif allowed:
			state_text = "Full"
			dot_text = "●"
			color = UiTokens.GOLD
		var state: Label = row["state"]
		var dot: Label = row["dot"]
		if fx_service != null and state.text != state_text and not state.text.is_empty():
			fx_service.call(&"flash", row["row"], 0.6)
		state.text = state_text
		dot.text = dot_text
		dot.add_theme_color_override(&"font_color", color)
		state.add_theme_color_override(&"font_color", color)


func _refresh_base(p: Dictionary) -> void:
	var shadow_px := int(p["shadow_atlas"])
	_base_rows["shadows"].text = "%d px · %d %% distance" % [shadow_px, roundi(float(p["shadow_distance"]) * 100.0)]
	_base_rows["textures"].text = "%d %% · %d× filtering" % [roundi(pow(2.0, -float(p["mip_bias"])) * 100.0), [1, 2, 4, 8, 16][int(p["anisotropy"])]]
	_base_rows["lod"].text = "%d %%" % roundi(100.0 / float(p["lod_threshold"]))
	_base_rows["particles"].text = "%d %%" % roundi(float(p["particles"]) * 100.0)
	_base_rows["gi"].text = "SDFGI where used" if bool(p["sdfgi"]) else "Off"
	var fog: Vector2i = p["fog_volume"]
	_base_rows["fog"].text = "%d × %d" % [fog.x, fog.y]


func _refresh_summary(p: Dictionary, monitor: Vector2i) -> void:
	var output: Vector2i = p["output_size"]
	var render: Vector2i = p["render_size"]
	_summary["monitor"].text = "%d × %d" % [monitor.x, monitor.y]
	_summary["output"].text = "%d × %d" % [output.x, output.y]
	_summary["render"].text = "%d × %d" % [render.x, render.y]
	var upscaler_name := String({"ultra_quality": "Ultra quality", "quality": "Quality", "balanced": "Medium", "performance": "Low"}.get(String(p["upscaler"]), ""))
	_summary["aa"].text = ("FSR 2.2 %s" % upscaler_name) if bool(p["fsr"]) else "MSAA %d×" % int(p["msaa"])
	_summary["tier"].text = String(p["tier"]).capitalize()
	# Load relative to the best-looking settings at this resolution and display mode.
	var best_values := {"display/window_mode": p["window_mode"], "display/resolution": p["resolution"]}
	best_values.merge(PRESETS[0]["values"] as Dictionary)
	var best := GraphicsProfile.compute(best_values, output, monitor)
	var pct := clampf(GraphicsProfile.relative_cost(p) / maxf(GraphicsProfile.relative_cost(best), 0.001) * 100.0, 3.0, 100.0)
	if UiTokens.reduce_motion():
		_meter.value = pct
	else:
		UiTokens.tween(_meter).tween_property(_meter, "value", pct, UiTokens.DUR_SLOW)
	_meter_label.text = "%d %% of Best looking at this resolution." % roundi(pct)


func _refresh_presets() -> void:
	var matched := false
	for i in range(PRESETS.size()):
		var values: Dictionary = PRESETS[i]["values"]
		var same := true
		for key: String in values:
			if key == "graphics/msaa" and _fsr_on(values):
				continue  # MSAA doesn't matter while FSR is on
			if Settings.get_value(key) != values[key]:
				same = false
		_preset_buttons[i].set_pressed_no_signal(same)
		_mark_preset(_preset_buttons[i], same)
		matched = matched or same
	_custom_chip.visible = not matched


## The preset that matches the current settings wears a gold edge, like a chosen segment (a plain
## pressed button only gets a little darker).
func _mark_preset(b: Button, on: bool) -> void:
	var states: Array[StringName] = [&"normal", &"hover", &"pressed", &"hover_pressed"]
	var colors: Array[StringName] = [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_hover_pressed_color", &"font_focus_color"]
	if not on:
		for s in states:
			b.remove_theme_stylebox_override(s)
		for c in colors:
			b.remove_theme_color_override(c)
		return
	var chosen := ThemeFactory.box(Color(UiTokens.GOLD, 0.16), UiTokens.GOLD, UiTokens.RADIUS_M, 1, UiTokens.SPACE_4, 9)
	for s in states:
		b.add_theme_stylebox_override(s, chosen)
	for c in colors:
		b.add_theme_color_override(c, UiTokens.GOLD_BRIGHT)


static func _fsr_on(values: Dictionary) -> bool:
	return GraphicsProfile.FSR_SCALE.has(String(values.get("graphics/upscaler", "off")))


static func _short(size: Vector2i) -> String:
	match size.y:
		1080:
			return "1080p"
		1440:
			return "1440p"
		2160:
			return "4K"
	return "%d × %d" % [size.x, size.y]
