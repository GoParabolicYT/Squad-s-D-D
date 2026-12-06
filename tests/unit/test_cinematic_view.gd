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
