extends "res://tests/framework/test_case.gd"
## GraphicsService: how the Graphics settings reach the engine's viewports.

const MONITOR_4K := Vector2i(3840, 2160)


func _profile(overrides: Dictionary) -> Dictionary:
	var values := SettingsSchema.defaults().merged({"display/window_mode": "borderless"}, true).merged(overrides, true)
	return GraphicsProfile.compute(values, MONITOR_4K, MONITOR_4K)


## The 3D a full-screen SubViewport draws, in pixels.
func _drawn(p: Dictionary) -> Vector2i:
	var sub := SubViewport.new()
	sub.size = MONITOR_4K
	GraphicsService.set_up_viewport(sub, p)
	var drawn := Vector2i((Vector2(sub.size) * sub.scaling_3d_scale).round())
	sub.free()
	return drawn


func test_resolution_reaches_the_subviewports_the_table_draws_in() -> void:
	# The table (CinematicView), the menus' scene and the dice tray draw their 3D in SubViewports.
	assert_eq(_drawn(_profile({"display/resolution": "1080p", "graphics/upscaler": "off"})), Vector2i(1920, 1080),
		"1080p on a 4K monitor draws the table at 1080p")
	assert_eq(_drawn(_profile({"display/resolution": "1080p", "graphics/upscaler": "quality"})), Vector2i(1280, 720),
		"FSR Quality stacks on the chosen resolution")
	assert_eq(_drawn(_profile({"display/resolution": "auto", "graphics/upscaler": "quality"})), Vector2i(2560, 1440),
		"Match my monitor: FSR Quality only")
	assert_eq(_drawn(_profile({"display/resolution": "auto", "graphics/upscaler": "off"})), MONITOR_4K, "native")


func test_the_subviewport_draws_what_settings_says() -> void:
	for res: String in ["1080p", "1440p", "auto"]:
		for up: String in ["off", "ultra_quality", "quality", "balanced", "performance"]:
			var p := _profile({"display/resolution": res, "graphics/upscaler": up})
			assert_eq(_drawn(p), p["render_size"], "%s, %s: the size the Graphics tab shows" % [res, up])


func test_a_cinematic_band_still_never_goes_past_native() -> void:
	var sub := SubViewport.new()
	sub.set_meta(GraphicsService.RENDER_GAIN_META, 5.0)
	GraphicsService.set_up_viewport(sub, _profile({"display/resolution": "1080p", "graphics/upscaler": "quality"}))
	assert_almost(sub.scaling_3d_scale, 1.0, 1e-6, "the band's gain is capped at native")
	sub.set_meta(GraphicsService.RENDER_GAIN_META, 1.06)
	GraphicsService.set_up_viewport(sub, _profile({"display/resolution": "1080p", "graphics/upscaler": "quality"}))
	assert_almost(sub.scaling_3d_scale, (1.0 / 3.0) * 1.06, 1e-4, "the gain multiplies the resolution's scale")
	sub.free()
