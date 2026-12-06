extends "res://tests/framework/test_case.gd"
## SettingsMigration and the owner's December 2026 defaults: FSR 2.2 Quality, a 60 fps cap, effects on.


func test_the_new_defaults() -> void:
	var d := SettingsSchema.defaults()
	assert_eq(d["graphics/upscaler"], "balanced")
	assert_eq(d["display/max_fps"], 60)
	assert_eq(d["display/resolution"], "auto")
	assert_eq(d["graphics/quality"], "low")
	assert_eq(d["graphics/post"], "low")
	assert_eq(d["display/vsync"], true)
	assert_eq(d["graphics/vfx"], true)
	assert_eq(SettingsSchema.FORMAT, 3)


func test_format_2_defaults_move_to_the_low_defaults_once() -> void:
	var old := {"graphics/quality": "high", "graphics/post": "high", "graphics/upscaler": "quality"}
	var now := SettingsMigration.migrate(old, 2)
	assert_eq(now["graphics/quality"], "low")
	assert_eq(now["graphics/post"], "low")
	assert_eq(now["graphics/upscaler"], "balanced")
	var chosen := SettingsMigration.migrate({"graphics/quality": "medium", "graphics/upscaler": "off"}, 2)
	assert_eq(chosen["graphics/quality"], "medium", "a choice the player made stays")
	assert_eq(chosen["graphics/upscaler"], "off")
	assert_eq(SettingsMigration.migrate(now, 3), now, "a format 3 file is left alone")


func test_the_frame_caps_on_offer() -> void:
	var e := SettingsSchema.entry("display/max_fps")
	assert_eq(e["options"], [60, 120, SettingsSchema.FPS_MONITOR, SettingsSchema.FPS_UNLOCKED])
	assert_eq(e["option_labels"], ["60", "120", "Monitor rate", "Unlocked"])
	assert_true(String(e["help"]).contains("V-Sync"), "Unlocked explains that V-Sync still caps it")
	assert_eq(SettingsSchema.check("display/max_fps", -1.0).value, SettingsSchema.FPS_MONITOR, "-1.0 from JSON is Monitor rate")


func test_old_defaults_move_to_the_new_ones_once() -> void:
	var old := {"display/max_fps": 0.0, "graphics/upscaler": "off", "graphics/quality": "medium"}
	var now := SettingsMigration.migrate(old, 1)
	assert_eq(now["display/max_fps"], 60, "the old No limit default becomes 60")
	assert_eq(now["graphics/upscaler"], "balanced", "the old FSR Off default becomes Quality, then Balanced (format 3)")
	assert_eq(now["graphics/quality"], "medium", "a value the player chose stays")
	assert_eq(SettingsMigration.migrate(now, 2), now, "a format 2 file is left alone")


func test_caps_no_longer_offered_move_to_the_nearest() -> void:
	assert_eq(SettingsMigration.migrate({"display/max_fps": 30}, 1)["display/max_fps"], 60)
	assert_eq(SettingsMigration.migrate({"display/max_fps": 144}, 1)["display/max_fps"], SettingsSchema.FPS_MONITOR)
	assert_eq(SettingsMigration.migrate({"display/max_fps": 240.0}, 1)["display/max_fps"], SettingsSchema.FPS_MONITOR)
	assert_eq(SettingsMigration.migrate({"display/max_fps": 120}, 1)["display/max_fps"], 120, "120 is still offered")
	assert_eq(SettingsMigration.migrate({"graphics/upscaler": "balanced"}, 1)["graphics/upscaler"], "balanced")


func test_settings_service_migrates_an_old_file_and_marks_it_for_saving() -> void:
	var path := "user://test_settings_migration_%d.json" % Time.get_ticks_usec()
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"format": 1, "values": {"display/max_fps": 0, "graphics/upscaler": "off", "graphics/post": "low"}}))
	f.close()
	var s := SettingsService.new()
	s.apply_to_engine = false
	s.file_path = path
	assert_ok(s.load_from_disk())
	assert_eq(s.get_value("display/max_fps"), 60)
	assert_eq(s.get_value("graphics/upscaler"), "balanced")
	assert_eq(s.get_value("graphics/post"), "low", "the player's own choice stays")
	assert_eq(s.load_problem, "", "a migration is not a problem to report")
	s.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
