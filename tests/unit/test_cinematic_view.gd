extends "res://tests/framework/test_case.gd"
## CinematicView: the 2:1 band, the sharper render it buys, camera framing and the setting.


func test_band_on_16_9_is_a_centred_2_to_1_strip() -> void:
	var band := CinematicView.band_rect(Vector2i(1920, 1080))
	assert_eq(band, Rect2i(0, 60, 1920, 960), "60 px of black top and bottom, about 5.5 % each")
	var laptop := CinematicView.band_rect(Vector2i(1366, 768))
	assert_eq(laptop.size, Vector2i(1366, 683))
	assert_true(absi(laptop.position.y - (768 - laptop.end.y)) <= 1, "centred within a pixel")


func test_band_on_16_10_and_4_3() -> void:
	assert_eq(CinematicView.band_rect(Vector2i(1920, 1200)), Rect2i(0, 120, 1920, 960))
	assert_eq(CinematicView.band_rect(Vector2i(1024, 768)), Rect2i(0, 128, 1024, 512))


func test_no_bars_on_21_9_or_wider() -> void:
	for view: Vector2i in [Vector2i(2560, 1080), Vector2i(3440, 1440), Vector2i(2000, 1000), Vector2i(5120, 1440)]:
		assert_eq(CinematicView.band_rect(view), Rect2i(Vector2i.ZERO, view), str(view))


func test_render_gain_keeps_the_pixel_count() -> void:
	var full := Vector2i(1920, 1080)
	var band := CinematicView.band_rect(full).size
	var gain := CinematicView.render_gain(full, band)
	assert_almost(gain, sqrt(1080.0 / 960.0), 1e-6)
	var quality := GraphicsProfile.FSR_SCALE["quality"]
	assert_almost(quality * gain, 0.7071, 0.001, "FSR Quality: 0.667 becomes about 0.707")
	var pixels_full := (full.x * quality) * (full.y * quality)
	var pixels_band := (band.x * quality * gain) * (band.y * quality * gain)
	assert_almost(pixels_band / pixels_full, 1.0, 1e-4, "same pixel count, so no performance loss")
	assert_almost(CinematicView.render_gain(full, full), 1.0)


func test_graphics_caps_the_gain_at_native() -> void:
	var vp := SubViewport.new()
	vp.set_meta(GraphicsService.RENDER_GAIN_META, 5.0)
	Graphics.apply_to_viewport(vp)
	assert_true(vp.scaling_3d_scale <= 1.0, "never above native: %f" % vp.scaling_3d_scale)
	vp.free()


func test_cameras_keep_their_horizontal_framing() -> void:
	assert_almost(CinematicView.horizontal_fov(60.0, 16.0 / 9.0), 91.4928, 0.001)
	var cine := CinematicView.new()
	var cam := Camera3D.new()
	cam.fov = 60.0
	cine.viewport.add_child(cam)
	cine.adopt(cam)
	assert_eq(cam.keep_aspect, Camera3D.KEEP_WIDTH)
	cine.adopt(cam)
	assert_true(cam.fov > 60.0 and cam.fov < 179.0, "converted once, not twice: %f" % cam.fov)
	var ortho := Camera3D.new()
	ortho.projection = Camera3D.PROJECTION_ORTHOGONAL
	ortho.size = 9.0
	cine.viewport.add_child(ortho)
	cine.adopt(ortho)
	assert_almost(ortho.size, 16.0, 0.001, "an orthographic height of 9 at 16:9 is a width of 16")
	cine.free()


func test_a_camera_that_keeps_setting_its_fov_stays_framed() -> void:
	var loose := Camera3D.new()
	assert_almost(CinematicView.lens_fov(loose, 42.0), 42.0, 1e-6, "outside a CinematicView nothing changes")
	loose.free()
	var cine := CinematicView.new()
	tree.root.add_child(cine)
	cine.set_anchors_preset(Control.PRESET_TOP_LEFT)
	cine.size = Vector2(1920, 1080)
	var cam := Camera3D.new()
	cine.viewport.add_child(cam)
	cam.fov = CinematicView.lens_fov(cam, 42.0)
	assert_eq(cam.keep_aspect, Camera3D.KEEP_WIDTH)
	assert_almost(cam.fov, CinematicView.horizontal_fov(42.0, 1920.0 / 1080.0), 1e-4, "42 degrees tall on the full view")
	var before := cam.fov
	cine.adopt(cam)
	assert_almost(cam.fov, before, 1e-6, "lens_fov already adopted it: no second conversion")
	assert_almost(CinematicView.fov_span(cam), cine.viewport.get_visible_rect().size.x, 1e-3, "the fov spans the width")
	cine.queue_free()


func test_the_setting_turns_the_bars_off_and_on_live() -> void:
	var was: Variant = Settings.get_value(CinematicView.SETTING)
	var calm: Variant = Settings.get_value("access/reduce_motion")
	Settings.set_value("access/reduce_motion", true)  # no easing: the bars arrive at once
	Settings.set_value(CinematicView.SETTING, true)
	_pin_ui_scale(1.0)  # interface units are pixels here (the runner's automatic size is about 0.75)
	var cine := CinematicView.new()
	tree.root.add_child(cine)
	cine.set_anchors_preset(Control.PRESET_TOP_LEFT)
	cine.size = Vector2(1920, 1080)
	await tree.process_frame
	assert_true(cine.has_bars())
	assert_eq(cine.container.size, Vector2(1920, 960), "only the band renders")
	assert_almost(float(cine.viewport.get_meta(GraphicsService.RENDER_GAIN_META)), sqrt(1080.0 / 960.0), 1e-4)
	Settings.set_value(CinematicView.SETTING, false)
	assert_false(cine.has_bars())
	assert_eq(cine.container.size, Vector2(1920, 1080), "bars off: the full view renders")
	assert_almost(float(cine.viewport.get_meta(GraphicsService.RENDER_GAIN_META)), 1.0)
	Settings.set_value(CinematicView.SETTING, true)
	assert_eq(cine.container.position, Vector2(0, 60))
	cine.queue_free()
	_unpin_ui_scale()
	Settings.set_value(CinematicView.SETTING, was)
	Settings.set_value("access/reduce_motion", calm)


func test_the_hud_hears_the_live_bar_size() -> void:
	var was: Variant = Settings.get_value(CinematicView.SETTING)
	var calm: Variant = Settings.get_value("access/reduce_motion")
	Settings.set_value("access/reduce_motion", true)
	Settings.set_value(CinematicView.SETTING, true)
	var heard: Array[float] = []
	var cine := CinematicView.new()
	cine.bands_changed.connect(func(f: float) -> void: heard.append(f))
	tree.root.add_child(cine)
	cine.set_anchors_preset(Control.PRESET_TOP_LEFT)
	cine.size = Vector2(1920, 1080)
	await tree.process_frame
	assert_almost(cine.fraction(), 60.0 / 1080.0, 1e-4, "16:9: each bar is 60 px of 1080")
	assert_almost(CinematicView.current_fraction(), 60.0 / 1080.0, 1e-4)
	assert_false(heard.is_empty())
	assert_almost(heard.back(), 60.0 / 1080.0, 1e-4)
	Settings.set_value(CinematicView.SETTING, false)
	assert_almost(heard.back(), 0.0, 1e-6, "bars off: 0")
	Settings.set_value(CinematicView.SETTING, true)
	cine.size = Vector2(2560, 1080)
	assert_almost(heard.back(), 0.0, 1e-6, "21:9: no bars")
	cine.size = Vector2(1920, 1200)
	assert_almost(heard.back(), 120.0 / 1200.0, 1e-4, "16:10: 120 px of 1200")
	var n := heard.size()
	cine.size = Vector2(1920, 1200)
	assert_eq(heard.size(), n, "no signal when nothing changed")
	tree.root.remove_child(cine)
	assert_almost(CinematicView.current_fraction(), 0.0, 1e-6, "no CinematicView open: 0")
	cine.free()
	Settings.set_value(CinematicView.SETTING, was)
	Settings.set_value("access/reduce_motion", calm)


func test_native_means_native_at_any_interface_scale() -> void:
	# Measured on a 4K screen at 150 %: before, "native" rendered the band at 1/1.5 per axis and stretched it.
	var was: Variant = Settings.get_value(CinematicView.SETTING)
	var calm: Variant = Settings.get_value("access/reduce_motion")
	Settings.set_value("access/reduce_motion", true)
	Settings.set_value(CinematicView.SETTING, true)
	_pin_ui_scale(1.5)
	assert_almost(tree.root.content_scale_factor, 1.5, 1e-6, "Settings ▸ Display ▸ Interface size 150 %")
	var cine := CinematicView.new()
	tree.root.add_child(cine)
	cine.set_anchors_preset(Control.PRESET_TOP_LEFT)
	cine.size = Vector2(1280, 720)  # 1920 x 1080 real pixels at 150 %
	await tree.process_frame
	assert_eq(cine.viewport.size, Vector2i(1920, 960), "the band renders at the screen's own pixels, not 1280 x 640 stretched")
	assert_eq(cine.container.position, Vector2(0, 40), "the band still sits below a 40-unit bar")
	var on_screen := cine.container.get_global_rect()
	assert_true(on_screen.size.is_equal_approx(Vector2(1280, 640)), "and covers the same area on screen: %s" % on_screen)
	var centre := cine.container.get_global_transform().affine_inverse() * Vector2(640, 360)
	assert_true(centre.is_equal_approx(Vector2(960, 480)), "a click in the middle lands in the middle of the viewport: %s" % centre)
	assert_almost(cine.fraction(), 40.0 / 720.0, 1e-4, "the bars' share doesn't change with the scale")
	_pin_ui_scale(1.0)
	cine.size = Vector2(1920, 1080)
	await tree.process_frame
	assert_eq(cine.viewport.size, Vector2i(1920, 960), "at 100 %: the same pixels")
	assert_eq(cine.container.scale, Vector2.ONE)
	cine.queue_free()
	_unpin_ui_scale()
	Settings.set_value(CinematicView.SETTING, was)
	Settings.set_value("access/reduce_motion", calm)


func test_the_action_tree_switches_the_bars() -> void:
	var was: Variant = Settings.get_value(CinematicView.SETTING)
	var cine := CinematicView.new()
	tree.root.add_child(cine)
	var a: Dictionary = Actions.catalog().actions.get("Settings/Cinematic bars", {})
	assert_false(a.is_empty(), "a 3D view on screen offers the switch in the action tree")
	assert_false(String(a.get("tooltip", "")).is_empty(), "and says what it does")
	Settings.set_value(CinematicView.SETTING, true)
	if not a.is_empty():
		(a["call"] as Callable).call()
		assert_false(bool(Settings.get_value(CinematicView.SETTING)), "off")
		(a["call"] as Callable).call()
		assert_true(bool(Settings.get_value(CinematicView.SETTING)), "on again")
	cine.queue_free()
	Settings.set_value(CinematicView.SETTING, was)


var _scale_was: Array = []  # [ui_scale_auto, ui_scale] before _pin_ui_scale


## Sets the interface size the way a player does (automatic sizing off), so the window's own automatic size
## can't put it back mid-test.
func _pin_ui_scale(s: float) -> void:
	if _scale_was.is_empty():
		_scale_was = [Settings.get_value("display/ui_scale_auto"), Settings.get_value("display/ui_scale")]
	Settings.set_value("display/ui_scale_auto", false)
	Settings.set_value("display/ui_scale", s)


func _unpin_ui_scale() -> void:
	if _scale_was.is_empty():
		return
	Settings.set_value("display/ui_scale", _scale_was[1])
	Settings.set_value("display/ui_scale_auto", _scale_was[0])
	_scale_was = []
