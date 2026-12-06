extends TestCase
## The Dice Workshop (Phase 6.3 customisation), driven through its own controls like a person would.

const TEST_NAME := "Workshop Test Set"

var w: DiceWorkshop


func before_each() -> void:
	w = DiceWorkshop.new()
	tree.root.add_child(w)
	w.on_enter()
	await wait_frames(2)


func after_each() -> void:
	var path := DiceWorkshop.sets_dir().path_join(DiceSet.file_name_for(TEST_NAME))
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	if FileAccess.file_exists(DiceWorkshop.prefs_path()):
		DirAccess.remove_absolute(DiceWorkshop.prefs_path())
	w.queue_free()
	await wait_frames(2)


func pick(key: String, id: String) -> void:
	var opt := w.control(key) as OptionButton
	for i in range(opt.item_count):
		if String(opt.get_item_metadata(i)) == id:
			opt.select(i)
			opt.item_selected.emit(i)
			return
	fail("no option %s for %s" % [id, key])


func test_the_screen_builds_with_a_valid_set_and_a_preview() -> void:
	assert_ok(DiceSet.validate(w.current_set()))
	assert_not_null(w.stage, "a 3D preview")
	assert_eq(w.stage.tray.dice.size(), 7, "the turntable shows all seven dice")
	assert_true(w.gallery.get_child_count() > 16, "the gallery lists the presets")
	assert_true(DiceWorkshop.sets_dir().begins_with(AppPaths.root()), "saved sets follow the profile (tests never touch real files)")


func test_controls_change_the_set() -> void:
	w.load_set(DiceSet.preset("ivory_scholar"), "ivory_scholar")
	pick("material", "metal")
	var style: Dictionary = w.current_set()["style"]
	assert_eq(String(style["material"]), "metal")
	assert_eq(float(style["metallic"]), 1.0, "metal brings its metallic look")
	assert_eq(String(w.current_set()["sound"]), "metal", "and its sound")
	var colour := w.control("primary") as ColorPickerButton
	colour.color = Color("#123456")
	colour.color_changed.emit(colour.color)
	assert_eq(String((w.current_set()["style"] as Dictionary)["primary"]), "#123456")
	var rounding := w.control("rounding") as HSlider
	rounding.value = 0.9
	assert_almost(float((w.current_set()["style"] as Dictionary)["rounding"]), 0.9, 0.001)
	pick("trail", "frost")
	assert_eq(String((w.current_set()["effects"] as Dictionary)["trail"]), "frost")
	pick("finish", "matte")
	assert_almost(float((w.current_set()["style"] as Dictionary)["roughness"]), 0.78, 0.001, "a matte finish roughens the dice")
	assert_ok(DiceSet.validate(w.current_set()), "the edited set is still valid")


func test_editing_one_die_type_writes_an_override() -> void:
	w.load_set(DiceSet.preset("frost_crystal"), "frost_crystal")
	w.set_target("d20")
	pick("pattern", "galaxy")
	var s := w.current_set()
	assert_eq(String((s["overrides"] as Dictionary)["d20"]["pattern"]), "galaxy")
	assert_ne(String((s["style"] as Dictionary)["pattern"]), "galaxy", "the rest of the set is unchanged")
	assert_eq(String(DiceSet.style_for(s, "d20")["pattern"]), "galaxy")
	assert_true(w.clear_override_button.visible)
	w.clear_override()
	assert_false((w.current_set()["overrides"] as Dictionary).has("d20"), "clearing puts the d20 back with the set")


func test_export_then_import_round_trips() -> void:
	w.load_set(DiceSet.preset("obsidian_kintsugi"), "obsidian_kintsugi")
	w.set_value("name", "Gift From A Friend")
	var before := w.current_set()
	var code := w.export_code()
	w.load_set(DiceSet.preset("oak_grove"), "oak_grove")
	var r := w.import_code(code)
	assert_ok(r)
	assert_eq(JsonUtil.stringify(w.current_set()), JsonUtil.stringify(before))
	assert_false(w.import_error.visible)


func test_a_bad_code_explains_and_changes_nothing() -> void:
	w.load_set(DiceSet.preset("jade_temple"), "jade_temple")
	var before := JsonUtil.stringify(w.current_set())
	w.show_import(true)
	var r := w.import_code("LDS1:not really a code")
	assert_false(r.ok)
	assert_true(w.import_error.visible)
	assert_false(w.import_error.text.is_empty(), "the error is shown under the paste box")
	assert_eq(JsonUtil.stringify(w.current_set()), before)
	var wrong_shape := "LDS1:" + Marshalls.utf8_to_base64("{\"format\": \"something else\"}")
	assert_false(w.import_code(wrong_shape).ok)
	assert_false(w.import_error.text.contains("$"), "schema paths stay out of the message: " + w.import_error.text)
	assert_eq(JsonUtil.stringify(w.current_set()), before)
	assert_true(w.handle_back(), "Esc closes the import box first")
	assert_false(w.import_panel.visible)


func test_saving_lists_the_set() -> void:
	w.load_set(DiceSet.preset("sunset_swirl"), "sunset_swirl")
	w.name_edit.text = TEST_NAME
	assert_ok(w.save_current())
	var names: Array[String] = []
	for s: Dictionary in w.list_sets():
		names.append(String(s["name"]))
	assert_has(names, TEST_NAME)
	await wait_frames(1)
	var listed := false
	for c: Node in w.my_sets.get_children():
		if c is Button and (c as Button).text.begins_with(TEST_NAME):
			listed = true
	assert_true(listed, "My sets shows it")
	w.delete_current()
	names.clear()
	for s: Dictionary in w.list_sets():
		names.append(String(s["name"]))
	assert_false(names.has(TEST_NAME), "Delete removes it")


func test_model_sets_hide_procedural_controls() -> void:
	w.load_set(DiceSet.dm_default(), DiceSet.DM_DEFAULT_PRESET)
	assert_true(w.is_model_set())
	for key: String in ["material", "pattern", "primary", "font", "numbers", "rounding"]:
		assert_false(w.is_control_visible(key), key + " is hidden for model dice")
	for key: String in ["tint", "glow", "glow_color", "finish", "size", "trail", "sound"]:
		assert_true(w.is_control_visible(key), key + " still applies to model dice")
	assert_true(w.model_note.visible)
	w.load_set(DiceSet.preset("midnight_galaxy"), "midnight_galaxy")
	assert_true(w.is_control_visible("pattern"))
	assert_false(w.is_control_visible("tint"), "tint is for model dice only")


func test_table_preferences_are_saved() -> void:
	w.set_show_others(true)
	w.set_tray_style("velvet", Color("#4a1426"))
	w.set_uniform_dice(true)
	var prefs := DiceWorkshop.load_prefs()
	assert_true(bool(prefs["show_others_in_my_set"]))
	assert_true(bool(prefs["uniform_dice"]))
	assert_eq(String((prefs["uniform_set"] as Dictionary)["name"]), String(w.current_set()["name"]))
	assert_eq(String((prefs["tray"] as Dictionary)["surface"]), "velvet")
	w.use_current()
	assert_eq(String((DiceWorkshop.load_prefs()["active_set"] as Dictionary)["name"]), String(w.current_set()["name"]))


func test_randomize_and_reset() -> void:
	w.load_set(DiceSet.preset("marble_hall"), "marble_hall")
	w.randomize_set(99)
	assert_ok(DiceSet.validate(w.current_set()))
	assert_ne(String(w.current_set()["name"]), "Marble Hall")
	w.load_set(DiceSet.preset("marble_hall"), "marble_hall")
	w.set_value("primary", "#ff0000")
	w.reset_to_preset()
	assert_eq(String((w.current_set()["style"] as Dictionary)["primary"]), String((DiceSet.preset("marble_hall")["style"] as Dictionary)["primary"]))
