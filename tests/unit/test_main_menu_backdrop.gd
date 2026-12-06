extends "res://tests/framework/test_case.gd"
## The main menu's background (Settings ▸ Graphics ▸ Main menu background, display/menu_background): "auto" is the
## 3D cabin unless Base quality is Low (then the 2D night sky), an explicit choice wins, the menu builds with
## either, Host and Join glide the cabin's camera to the table before changing screen (straight there with the
## sky), and changing the setting swaps the backdrop at once.

const KEYS: Array[String] = ["display/menu_background", "graphics/quality"]

var _saved: Dictionary = {}
var _routes: Array[StringName] = []


func before_each() -> void:
	super()
	_saved.clear()
	for k: String in KEYS:
		_saved[k] = Settings.get_value(k)
	_routes.clear()
	Bus.screen_requested.connect(_on_route)


func after_each() -> void:
	if Bus.screen_requested.is_connected(_on_route):
		Bus.screen_requested.disconnect(_on_route)
	for k: String in _saved:
		Settings.set_value(k, _saved[k])
	super()


func _on_route(screen: StringName, _params: Dictionary) -> void:
	_routes.append(screen)


## A menu whose cabin (when it has one) builds at once, light and quick, so the glide can be tested headless.
func _menu(choice: String, quality: String = "medium") -> MainMenu:
	Settings.set_value("graphics/quality", quality)
	Settings.set_value("display/menu_background", choice)
	var menu := MainMenu.new()
	if menu.cabin != null:
		menu.cabin.scene.async_load = false
		menu.cabin.scene.hq = false
		menu.cabin.scene.forced_tier = "low"
		menu.cabin.scene.with_sound = false
		menu.cabin.scene.glide_seconds = 0.15
		menu.cabin.scene.reduce_motion_override = 0
	tree.root.add_child(menu)
	return menu


func _free(node: Node) -> void:
	node.queue_free()
	await tree.process_frame
	await tree.process_frame


func _wait_route(seconds: float) -> bool:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while _routes.is_empty() and Time.get_ticks_msec() < until:
		await tree.process_frame
	return not _routes.is_empty()


func test_the_setting_is_in_the_graphics_section() -> void:
	var e := SettingsSchema.entry("display/menu_background")
	assert_eq(String(e["section"]), "Graphics")
	assert_eq(String(e["default"]), "auto")
	assert_eq(e["options"], ["auto", "cabin", "sky"])
	assert_eq(String((e["option_labels"] as Array)[0]), "Automatic (3D cabin, 2D sky on Low)")
	assert_false(String(e.get("help", "")).is_empty(), "it explains itself")


func test_auto_is_the_cabin_unless_quality_is_low() -> void:
	assert_eq(MainMenu.background_for("auto", "low"), "sky", "Low: the 2D sky")
	assert_eq(MainMenu.background_for("auto", "medium"), "cabin", "Medium: the cabin")
	assert_eq(MainMenu.background_for("auto", "high"), "cabin", "High: the cabin")
	assert_eq(MainMenu.background_for("cabin", "low"), "cabin", "an explicit cabin wins over Low")
	assert_eq(MainMenu.background_for("sky", "high"), "sky", "an explicit sky wins over High")
	assert_eq(MainMenu.background_for("nonsense", "low"), "sky", "anything else is automatic")
	Settings.set_value("display/menu_background", "auto")
	Settings.set_value("graphics/quality", "low")
	assert_false(MainMenu.uses_cabin())
	Settings.set_value("graphics/quality", "medium")
	assert_true(MainMenu.uses_cabin())


func test_the_menu_builds_with_the_sky() -> void:
	Settings.set_value("display/menu_background", "sky")
	var menu := MainMenu.new()
	assert_true(menu.backdrop is MenuBackdrop, "the 2D night sky")
	assert_null(menu.cabin)
	assert_eq(menu.get_child(0), menu.backdrop, "behind everything")
	menu.free()


func test_the_menu_builds_with_the_cabin() -> void:
	Settings.set_value("display/menu_background", "cabin")
	var menu := MainMenu.new()
	assert_true(menu.backdrop is CabinBackdrop, "the 3D cabin")
	assert_eq(menu.cabin, menu.backdrop)
	assert_eq(menu.get_child(0), menu.backdrop, "behind everything")
	menu.free()


func test_host_and_join_go_straight_there_with_the_sky() -> void:
	var menu := _menu("sky")
	await tree.process_frame
	menu.host_tile.pressed.emit()
	assert_eq(_routes, [&"campaigns"], "Host: at once")
	_routes.clear()
	menu.join_tile.pressed.emit()
	assert_eq(_routes, [&"join"], "Join: at once")
	await _free(menu)


func test_host_and_join_glide_to_the_cabin_table_first() -> void:
	var menu := _menu("cabin")
	await tree.process_frame
	assert_true(menu.cabin.scene.built, "the cabin is built")
	menu.join_tile.pressed.emit()
	assert_true(_routes.is_empty(), "not yet: the camera glides first")
	assert_true(menu.cabin.scene.gliding, "gliding to the table")
	menu.host_tile.pressed.emit()   # a second press mid-glide is ignored
	assert_true(await _wait_route(3.0), "the screen changes when the camera arrives")
	assert_eq(_routes, [&"join"], "Join, once")
	assert_true(menu.cabin.scene.at_table)
	# Back on the menu: the camera returns to the room, and Host glides again.
	var back := [false]
	menu.cabin.returned.connect(func() -> void: back[0] = true, CONNECT_ONE_SHOT)
	menu.on_resume()
	var until := Time.get_ticks_msec() + 3000
	while not bool(back[0]) and Time.get_ticks_msec() < until:
		await tree.process_frame
	assert_true(bool(back[0]), "back in the room")
	_routes.clear()
	menu.host_tile.pressed.emit()
	assert_true(await _wait_route(3.0), "Host arrives too")
	assert_eq(_routes, [&"campaigns"])
	await _free(menu)


func test_changing_the_setting_swaps_the_backdrop() -> void:
	var menu := _menu("cabin")
	await tree.process_frame
	Settings.set_value("display/menu_background", "sky")
	await tree.process_frame
	await tree.process_frame
	assert_true(menu.backdrop is MenuBackdrop, "the sky now")
	assert_null(menu.cabin)
	assert_eq(menu.get_child(0), menu.backdrop, "still behind the banner")
	menu.join_tile.pressed.emit()
	assert_eq(_routes, [&"join"], "and Join goes straight there")
	await _free(menu)


func test_low_quality_swaps_an_automatic_cabin_for_the_sky() -> void:
	var menu := _menu("cabin")
	await tree.process_frame
	Settings.set_value("display/menu_background", "auto")   # medium: still the cabin
	await tree.process_frame
	assert_not_null(menu.cabin, "automatic at Medium keeps the cabin")
	Settings.set_value("graphics/quality", "low")
	await tree.process_frame
	await tree.process_frame
	assert_null(menu.cabin, "Low: the sky")
	assert_true(menu.backdrop is MenuBackdrop)
	await _free(menu)
