extends Control
## The Sound Test: auditions every sound in the catalog by category, switches music states and ambience
## layers, fires stings, and has a slider per bus. For the team and for the DM. Uses the `Audio` autoload
## when there is one, otherwise makes its own AudioDirector (so the scene also runs on its own).

const CATEGORIES := [
	["ui", "Interface"], ["dice", "Dice"], ["table", "Table"], ["combat", "Combat"], ["foot", "Footsteps"],
	["magic", "Magic"], ["moment", "Moments"], ["creature", "Creatures"], ["foley", "Foley"], ["spot", "Spots"], ["reprise", "Reprises"],
]
const BUSES := ["Master", "Music", "Ambience", "Effects", "Interface", "Dice"]

var director: AudioDirector
var _status: Label
var _music_label: Label
var _music_buttons: Dictionary[String, Button] = {}
var _amb_boxes: Dictionary[String, CheckBox] = {}


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = ThemeFactory.build()
	var existing := get_node_or_null("/root/Audio")
	if existing is AudioDirector:
		director = existing as AudioDirector
	else:
		director = AudioDirector.new()
		director.name = "SoundTestAudio"
		add_child(director)
	director.played.connect(_on_played)
	director.music_changed.connect(func(_s: StringName) -> void: _refresh_music())
	_build()
	_refresh_music()
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshot="):
			_screenshot(arg.get_slice("=", 1))


## For docs and reviews: `-- --screenshot=<absolute png path>` saves the screen and quits.
func _screenshot(path: String) -> void:
	director.set_music(&"menu")
	director.set_ambience(["amb.campfire"] as Array[String])
	if _amb_boxes.has("amb.campfire"):
		_amb_boxes["amb.campfire"].set_pressed_no_signal(true)
	for i in range(30):
		await get_tree().process_frame
	get_viewport().get_texture().get_image().save_png(path)
	get_tree().quit()


func _build() -> void:
	var bg := ColorRect.new()
	bg.color = UiTokens.BG
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_5)
	add_child(margin)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", UiTokens.SPACE_4)
	margin.add_child(col)

	# header
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UiTokens.SPACE_4)
	col.add_child(head)
	var titles := VBoxContainer.new()
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(titles)
	titles.add_child(_label("Sound Test", &"H1"))
	titles.add_child(_label("Every sound in Lantern. Click one to hear it; sounds with several takes play a different one each time.", &"Muted"))
	var mute := CheckButton.new()
	mute.text = "Mute all"
	mute.toggled.connect(func(on: bool) -> void: director.mute_all(on))
	head.add_child(mute)
	var stop := Button.new()
	stop.text = "Stop everything"
	stop.theme_type_variation = &"DangerButton"
	stop.pressed.connect(_stop_all)
	head.add_child(stop)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", UiTokens.SPACE_5)
	col.add_child(body)

	# left: music, stings, ambience, mix
	var side_scroll := ScrollContainer.new()
	side_scroll.custom_minimum_size.x = 420
	side_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(side_scroll)
	var side := VBoxContainer.new()
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side.add_theme_constant_override("separation", UiTokens.SPACE_3)
	side_scroll.add_child(side)

	var music_card := _card(side, "Music")
	_music_label = _label("", &"Caption")
	music_card.add_child(_music_label)
	var music_flow := HFlowContainer.new()
	music_flow.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	music_flow.add_theme_constant_override("v_separation", UiTokens.SPACE_2)
	music_card.add_child(music_flow)
	for st: Variant in director.mix().get("music_states", {}):
		var state := String(st)
		var b := Button.new()
		b.text = state.capitalize()
		b.toggle_mode = true
		b.tooltip_text = "Crossfade to the %s music" % state
		b.pressed.connect(func() -> void: director.set_music(StringName(state)))
		music_flow.add_child(b)
		_music_buttons[state] = b

	var sting_card := _card(side, "Stings (duck the music)")
	var sting_flow := HFlowContainer.new()
	sting_flow.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	sting_card.add_child(sting_flow)
	for id: String in director.sound_ids("sting"):
		var b := Button.new()
		b.text = id.get_slice(".", 1).capitalize()
		b.pressed.connect(func() -> void: director.play_sting(id))
		sting_flow.add_child(b)
	var reprise := Button.new()
	reprise.text = "Main theme reprise"
	reprise.tooltip_text = "Plays a reprise of the main theme once (from an exploration state)"
	reprise.pressed.connect(func() -> void: director.play_reprise())
	sting_flow.add_child(reprise)
	var hi := Button.new()
	hi.text = "Intensity layer"
	hi.toggle_mode = true
	hi.tooltip_text = "Fades the combat track's intensity layer in or out"
	hi.toggled.connect(func(on: bool) -> void: director.set_music_intensity(on))
	sting_flow.add_child(hi)

	var scene_card := _card(side, "Ambience scenes")
	var scene_flow := HFlowContainer.new()
	scene_flow.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	scene_flow.add_theme_constant_override("v_separation", UiTokens.SPACE_2)
	scene_card.add_child(scene_flow)
	for sc: Variant in director.mix().get("ambience_scenes", {}):
		var scene := String(sc)
		var b := Button.new()
		b.text = scene.capitalize()
		b.tooltip_text = ", ".join(PackedStringArray(director.scene_ids(scene)))
		b.pressed.connect(func() -> void: _play_scene(scene))
		scene_flow.add_child(b)

	var amb_card := _card(side, "Ambience layers")
	amb_card.add_child(_label("Tick several to layer them; each fades in and out.", &"Caption"))
	var amb_grid := GridContainer.new()
	amb_grid.columns = 2
	amb_card.add_child(amb_grid)
	for id: String in director.sound_ids("ambience"):
		var cb := CheckBox.new()
		cb.text = id.get_slice(".", 1).capitalize()
		cb.tooltip_text = ", ".join(PackedStringArray(director.sound(id).get("tags", [])))
		cb.toggled.connect(func(_on: bool) -> void: _apply_ambience())
		amb_grid.add_child(cb)
		_amb_boxes[id] = cb

	var mix_card := _card(side, "Mix")
	for bus: String in BUSES:
		var row := HBoxContainer.new()
		var name_label := _label(bus, &"")
		name_label.custom_minimum_size.x = 110
		row.add_child(name_label)
		var s := HSlider.new()
		s.min_value = 0.0
		s.max_value = 1.0
		s.step = 0.05
		s.value = director.get_bus_volume_linear(StringName(bus)) if AudioServer.get_bus_index(bus) != -1 else 1.0
		s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		s.custom_minimum_size.y = 28
		s.value_changed.connect(func(v: float) -> void: director.set_bus_volume_linear(StringName(bus), v))
		row.add_child(s)
		mix_card.add_child(row)

	# right: one tab per category, plus the game moments
	var tabs := TabContainer.new()
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(tabs)
	for pair: Array in CATEGORIES:
		var ids := director.sound_ids(String(pair[0]))
		var page := _sound_page(ids)
		page.name = "%s (%d)" % [String(pair[1]), ids.size()]
		tabs.add_child(page)
	var moments := _moment_page()
	moments.name = "Game moments"
	tabs.add_child(moments)

	_status = _label("Nothing played yet.", &"Mono")
	col.add_child(_status)


func _sound_page(ids: PackedStringArray) -> Control:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var flow := HFlowContainer.new()
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	flow.add_theme_constant_override("v_separation", UiTokens.SPACE_2)
	scroll.add_child(flow)
	for id: String in ids:
		var entry := director.sound(id)
		var takes: int = (entry.get("files", []) as Array).size()
		var b := Button.new()
		b.text = id.get_slice(".", 1).replace("_", " ").capitalize() + ("  ×%d" % takes if takes > 1 else "")
		b.custom_minimum_size = Vector2(210, UiTokens.TARGET_MIN)
		b.tooltip_text = "%s\n%s\nbus: %s" % [id, ", ".join(PackedStringArray(entry.get("tags", []))), String(entry.get("bus", ""))]
		b.pressed.connect(func() -> void: director.play(id))
		flow.add_child(b)
	return scroll


func _moment_page() -> Control:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var flow := HFlowContainer.new()
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	flow.add_theme_constant_override("v_separation", UiTokens.SPACE_2)
	scroll.add_child(flow)
	for m: String in director.moment_names():
		var b := Button.new()
		b.text = m
		b.theme_type_variation = &"FlatButton"
		b.custom_minimum_size = Vector2(230, UiTokens.TARGET_MIN)
		b.tooltip_text = "Plays " + ", ".join(director.resolve(m))
		b.pressed.connect(func() -> void: director.play(m))
		flow.add_child(b)
	return scroll


func _card(parent: Control, title: String) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"Card"
	parent.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UiTokens.SPACE_2)
	panel.add_child(box)
	box.add_child(_label(title, &"H3"))
	return box


func _label(text: String, variation: StringName) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = variation
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _apply_ambience() -> void:
	var ids: Array[String] = []
	for id: String in _amb_boxes:
		if _amb_boxes[id].button_pressed:
			ids.append(id)
	director.set_ambience(ids)


## Plays an ambience scene and ticks its layers.
func _play_scene(scene: String) -> void:
	var ids := director.scene_ids(scene)
	for id: String in _amb_boxes:
		_amb_boxes[id].set_pressed_no_signal(ids.has(id))
	director.set_ambience(ids)


func _refresh_music() -> void:
	for state: String in _music_buttons:
		_music_buttons[state].set_pressed_no_signal(StringName(state) == director.music_state)
	var track := director.music_track()
	_music_label.text = "Playing: %s" % (track if not track.is_empty() else "nothing")


func _stop_all() -> void:
	director.stop_all()
	for id: String in _amb_boxes:
		_amb_boxes[id].set_pressed_no_signal(false)
	_refresh_music()


func _on_played(id: String, path: String) -> void:
	if _status != null:
		_status.text = "%s  →  %s" % [id, path.get_file()]
