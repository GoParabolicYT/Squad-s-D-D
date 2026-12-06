extends TestCase
## Settings (Phase 1.10): checked values, live apply, saves that survive bad files, readable shortcuts.

var path: String
var settings: SettingsService


func before_each() -> void:
	path = AppPaths.root() + "unit/settings_test.json"
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	settings = _fresh()


func after_each() -> void:
	settings.free()
	for p: String in [path, path + ".bad", path + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)


func _fresh() -> SettingsService:
	var s := SettingsService.new()
	s.file_path = path
	s.apply_to_engine = false
	return s


func test_every_setting_has_words_for_people() -> void:
	for e in SettingsSchema.entries():
		assert_true(String(e["label"]).length() > 2, "%s has a label" % e["key"])
		assert_true(e.has("help"), "%s has help (empty is fine)" % e["key"])
		assert_ok(SettingsSchema.check(String(e["key"]), e["default"]), "%s's default is valid" % e["key"])
	assert_eq(SettingsSchema.sections(), PackedStringArray(["Display", "Graphics", "Audio", "Controls", "Accessibility"]))


func test_numbers_are_clamped_and_snapped() -> void:
	assert_eq(SettingsSchema.check("display/ui_scale", 5).value, 2.0)
	assert_eq(SettingsSchema.check("display/ui_scale", 1.23).value, 1.25)
	assert_eq(SettingsSchema.check("audio/music", -1.0).value, 0.0)
	assert_err(SettingsSchema.check("audio/music", "loud"), &"bad_value")
	assert_err(SettingsSchema.check("audio/music", NAN), &"bad_value")
	assert_err(SettingsSchema.check("nope/never", 1), &"unknown_setting")


func test_choices_accept_json_numbers() -> void:
	assert_eq(SettingsSchema.check("display/max_fps", 60.0).value, 60, "60.0 from JSON is the option 60")
	assert_err(SettingsSchema.check("display/max_fps", 61), &"bad_value")
	assert_eq(SettingsSchema.check("display/window_mode", "exclusive").value, "exclusive")
	assert_err(SettingsSchema.check("display/window_mode", "tiny"), &"bad_value")
	assert_eq(SettingsSchema.check("graphics/msaa", 4.0).value, 4)
	assert_err(SettingsSchema.check("graphics/msaa", 2), &"bad_value", "MSAA offers 8x and 4x only")


func test_window_modes_from_older_versions_still_load() -> void:
	assert_eq(SettingsSchema.check("display/window_mode", "fullscreen").value, "borderless")
	assert_eq(SettingsSchema.check("display/window_mode", "maximized").value, "windowed")


func test_f11_switches_between_a_window_and_the_last_full_screen() -> void:
	settings.set_value("display/window_mode", "exclusive")
	settings.toggle_fullscreen()
	assert_eq(settings.get_value("display/window_mode"), "windowed")
	settings.toggle_fullscreen()
	assert_eq(settings.get_value("display/window_mode"), "exclusive", "back to the full screen the player chose")


func test_shortcuts_read_like_people_write_them() -> void:
	var r := KeyCombo.parse("ctrl+shift+z")
	assert_ok(r)
	var ev: InputEventKey = r.value
	assert_true(ev.ctrl_pressed and ev.shift_pressed)
	assert_eq(ev.keycode, KEY_Z)
	assert_eq(KeyCombo.describe(ev), "Ctrl+Shift+Z")
	assert_eq(SettingsSchema.check("input/undo", "control+z").value, "Ctrl+Z")
	assert_err(KeyCombo.parse("Ctrl+"), &"bad_key")
	assert_err(KeyCombo.parse("Hyper+Z"), &"bad_key")
	assert_err(KeyCombo.parse("Ctrl+Shift"), &"bad_key")


func test_changes_apply_signal_and_save() -> void:
	var seen: Array[String] = []
	settings.changed.connect(func(key: String, _v: Variant) -> void: seen.append(key))
	assert_ok(settings.set_value("audio/music", 0.3))
	assert_ok(settings.set_value("audio/music", 0.3))  # no change, no signal
	assert_eq(seen, ["audio/music"] as Array[String])
	assert_false(settings.is_default("audio/music"))
	assert_ok(settings.save_now())
	var again := _fresh()
	assert_ok(again.load_from_disk())
	assert_almost(float(again.get_value("audio/music")), 0.3)
	assert_eq(again.load_problem, "")
	again.free()


func test_shortcut_changes_update_the_input_map() -> void:
	assert_ok(settings.set_value("input/redo", "Ctrl+Shift+Z"))
	var events := InputMap.action_get_events(&"lantern_redo")
	assert_eq(events.size(), 1)
	assert_eq(KeyCombo.describe(events[0] as InputEventKey), "Ctrl+Shift+Z")
	settings.reset("input/redo")
	assert_eq(KeyCombo.describe(InputMap.action_get_events(&"lantern_redo")[0] as InputEventKey), "Ctrl+Y")


func test_a_broken_file_keeps_a_copy_and_uses_defaults() -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("{ this is not json")
	f.close()
	var r := settings.load_from_disk()
	assert_err(r, &"settings_unreadable")
	assert_has(settings.load_problem, "defaults")
	assert_true(FileAccess.file_exists(path + ".bad"), "the old file is kept")
	assert_eq(settings.get_value("audio/music"), 0.6)


func test_one_bad_value_doesnt_lose_the_others() -> void:
	AtomicFile.write_json(path, {"format": 1, "values": {"audio/music": 0.25, "display/window_mode": "huge", "made/up": 1}})
	assert_ok(settings.load_from_disk())
	assert_almost(float(settings.get_value("audio/music")), 0.25)
	assert_eq(settings.get_value("display/window_mode"), "borderless")
	assert_has(settings.load_problem, "Display mode")


func test_reset_section() -> void:
	settings.set_value("audio/music", 0.1)
	settings.set_value("audio/effects", 0.1)
	settings.set_value("access/reduce_motion", true)
	settings.reset_section("Audio")
	assert_true(settings.is_default("audio/music"))
	assert_true(settings.is_default("audio/effects"))
	assert_false(settings.is_default("access/reduce_motion"))


func test_automatic_interface_size() -> void:
	assert_eq(SettingsSchema.auto_ui_scale(96, 1080), 1.0)
	assert_eq(SettingsSchema.auto_ui_scale(96, 1440), 1.0)
	assert_eq(SettingsSchema.auto_ui_scale(96, 2160), 1.5, "4K at 100% Windows scaling")
	assert_eq(SettingsSchema.auto_ui_scale(144, 2160), 1.5, "4K at 150% Windows scaling")
	assert_eq(SettingsSchema.auto_ui_scale(192, 2160), 2.0)
	assert_eq(SettingsSchema.auto_ui_scale(0, 0), 1.0, "unknown screens get 100%")


## QA-002: a 4K monitor's 150% in a laptop-sized window pushed buttons off the bottom of the screen.
func test_the_automatic_size_fits_the_window() -> void:
	assert_eq(SettingsSchema.fit_ui_scale(1.5, Vector2i(3840, 2160)), 1.5, "full screen on 4K: unchanged")
	assert_eq(SettingsSchema.fit_ui_scale(1.5, Vector2i(1920, 1080)), 1.5, "a 1080p window still has 1280 × 720 of room")
	assert_eq(SettingsSchema.fit_ui_scale(1.5, Vector2i(1366, 768)), 1.05, "1366 × 768: shrunk to fit")
	assert_eq(SettingsSchema.fit_ui_scale(1.0, Vector2i(1024, 600)), 0.8, "smaller than the room: smaller than 100%")
	assert_eq(SettingsSchema.fit_ui_scale(1.0, Vector2i(400, 300)), 0.75, "never below the smallest size")
	assert_eq(SettingsSchema.fit_ui_scale(1.25, Vector2i.ZERO), 1.25, "no window yet: unchanged")
