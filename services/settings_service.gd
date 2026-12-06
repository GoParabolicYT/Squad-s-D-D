class_name SettingsService
extends Node
## Autoload `Settings`. Loads settings, applies every change straight away, and saves a moment later
## (one write for a whole slider drag). The list of settings lives in SettingsSchema.

signal changed(key: String, value: Variant)

const SAVE_DELAY := 0.5
const BUSES := ["Music", "Ambience", "Effects", "Interface"]
const ACTIONS := {"input/undo": &"lantern_undo", "input/redo": &"lantern_redo", "input/fullscreen": &"lantern_fullscreen", "input/diagnostics": &"lantern_diagnostics"}

var file_path := AppPaths.settings_file()
var apply_to_engine := true  # tests switch this off so they don't resize windows or mute audio
var load_problem := ""       # plain English, shown once by the app when the file couldn't be used

var _values: Dictionary = SettingsSchema.defaults()
var _dirty := false
var _save_timer: Timer


func _ready() -> void:
	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = SAVE_DELAY
	_save_timer.timeout.connect(save_now)
	add_child(_save_timer)
	load_from_disk()
	apply_all()


func _exit_tree() -> void:
	if _dirty:
		save_now()


func get_value(key: String) -> Variant:
	return _values.get(key, SettingsSchema.entry(key).get("default"))


func set_value(key: String, value: Variant) -> Result:
	var checked := SettingsSchema.check(key, value)
	if not checked.ok:
		return checked
	var v: Variant = checked.value
	if typeof(_values.get(key)) == typeof(v) and _values.get(key) == v:
		return Result.success(v)
	_values[key] = v
	_apply(key)
	changed.emit(key, v)
	_schedule_save()
	return Result.success(v)


func is_default(key: String) -> bool:
	return get_value(key) == SettingsSchema.entry(key).get("default")


func reset(key: String) -> void:
	set_value(key, SettingsSchema.entry(key).get("default"))


func reset_section(section: String) -> void:
	for e in SettingsSchema.entries():
		if e["section"] == section:
			reset(String(e["key"]))


func reset_all() -> void:
	for e in SettingsSchema.entries():
		reset(String(e["key"]))


func save_now() -> Result:
	_dirty = false
	if _save_timer != null:
		_save_timer.stop()
	var r := AtomicFile.write_json(file_path, {"format": SettingsSchema.FORMAT, "values": _values}, "\t")
	if not r.ok:
		push_warning("Settings weren't saved: " + r.message)
	return r


## Unknown or broken values fall back to their defaults one by one, so one bad line loses nothing else.
func load_from_disk() -> Result:
	_values = SettingsSchema.defaults()
	if not FileAccess.file_exists(file_path):
		return Result.success(_values)
	var read := JsonUtil.read_file(file_path)
	var data: Variant = read.value if read.ok else null
	if not (data is Dictionary) or not ((data as Dictionary).get("values") is Dictionary):
		load_problem = "Your settings file couldn't be read, so Lantern is using the defaults. Your old file was kept as settings.json.bad."
		DirAccess.copy_absolute(file_path, file_path + ".bad")
		return Result.fail(&"settings_unreadable", load_problem)
	var stored: Dictionary = (data as Dictionary)["values"]
	var skipped := PackedStringArray()
	for key: String in stored:
		var checked := SettingsSchema.check(key, stored[key])
		if checked.ok:
			_values[key] = checked.value
		elif not SettingsSchema.entry(key).is_empty():
			skipped.append(String(SettingsSchema.entry(key)["label"]))
	if not skipped.is_empty():
		load_problem = "Some settings had values Lantern couldn't use, so they're back to their defaults: %s." % ", ".join(skipped)
	return Result.success(_values)


func effective_ui_scale() -> float:
	if bool(get_value("display/ui_scale_auto")):
		var screen := DisplayServer.window_get_current_screen()
		return SettingsSchema.auto_ui_scale(DisplayServer.screen_get_dpi(screen), DisplayServer.screen_get_size(screen).y)
	return float(get_value("display/ui_scale"))


func shortcut_text(action_key: String) -> String:
	return String(get_value(action_key))


func apply_all() -> void:
	for e in SettingsSchema.entries():
		_apply(String(e["key"]))


func _schedule_save() -> void:
	_dirty = true
	if _save_timer != null and is_inside_tree():
		_save_timer.start()


func _apply(key: String) -> void:
	if ACTIONS.has(key):
		_bind(ACTIONS[key], String(get_value(key)))  # input works headless too, and tests use it
	if not apply_to_engine or not is_inside_tree():
		return
	var headless := DisplayServer.get_name() == "headless"
	match key:
		"display/ui_scale", "display/ui_scale_auto":
			get_tree().root.content_scale_factor = effective_ui_scale()
		"display/window_mode":
			if not headless:
				match String(get_value(key)):
					"fullscreen":
						DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
					"maximized":
						DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MAXIMIZED)
					_:
						DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		"display/vsync":
			if not headless:
				DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if bool(get_value(key)) else DisplayServer.VSYNC_DISABLED)
		"display/max_fps":
			Engine.max_fps = int(get_value(key))
		"audio/master":
			_set_volume("Master", float(get_value(key)))
		"audio/music", "audio/ambience", "audio/effects", "audio/interface":
			_set_volume(key.get_slice("/", 1).capitalize(), float(get_value(key)))


func _set_volume(bus_name: String, linear: float) -> void:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx == -1:
		idx = AudioServer.bus_count
		AudioServer.add_bus(idx)
		AudioServer.set_bus_name(idx, bus_name)
		AudioServer.set_bus_send(idx, &"Master")
	AudioServer.set_bus_mute(idx, linear <= 0.001)
	AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(linear, 0.001)))


func _bind(action: StringName, combo: String) -> void:
	var parsed := KeyCombo.parse(combo)
	if not parsed.ok:
		return
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	InputMap.action_erase_events(action)
	InputMap.action_add_event(action, parsed.value)
