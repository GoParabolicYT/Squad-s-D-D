extends "res://tests/framework/test_case.gd"
## GraphicsProfile: the numbers behind the Graphics settings.

const MONITOR_1440 := Vector2i(2560, 1440)
const MONITOR_4K := Vector2i(3840, 2160)


func _values(overrides: Dictionary = {}) -> Dictionary:
	return SettingsSchema.defaults().merged(overrides, true)


func test_defaults_are_the_monitor_with_fsr_balanced_and_low_settings() -> void:
	var p := GraphicsProfile.compute(_values(), MONITOR_1440, MONITOR_1440)
	assert_eq(p["target"], MONITOR_1440, "auto matches the monitor")
	assert_eq(p["output_size"], MONITOR_1440, "the picture is the monitor's own size")
	assert_true(bool(p["fsr"]), "FSR 2.2 Balanced by default (the owner's choice, 2026-12-06)")
	assert_eq(p["upscaler"], "balanced")
	assert_eq(int(p["msaa"]), 0, "FSR does its own anti-aliasing")
	assert_almost(float(p["render_scale"]), 1.0 / 1.7)
	assert_eq(p["tier"], "low", "base quality and post-processing both Low")
	var hi := GraphicsProfile.compute(_values({"graphics/quality": "high", "graphics/post": "high", "graphics/upscaler": "quality"}), MONITOR_1440, MONITOR_1440)
	assert_almost(float(hi["render_scale"]), 1.0 / 1.5)
	assert_eq(hi["tier"], "ultra", "base quality and post-processing both High")


func test_match_my_monitor_is_native_in_every_window_mode() -> void:
	for mode: String in ["borderless", "exclusive"]:
		var p := GraphicsProfile.compute(_values({"display/window_mode": mode, "graphics/upscaler": "off"}), MONITOR_4K, MONITOR_4K)
		assert_eq(p["render_size"], MONITOR_4K, "%s: native 4K without FSR" % mode)
		var fsr := GraphicsProfile.compute(_values({"display/window_mode": mode}), MONITOR_4K, MONITOR_4K)
		assert_eq(fsr["output_size"], MONITOR_4K, "%s: FSR rebuilds the picture at the monitor's size" % mode)
	var window := Vector2i(2560, 1369)  # a maximised window on a 1440p monitor, under the taskbar
	var w := GraphicsProfile.compute(_values({"display/window_mode": "windowed", "graphics/upscaler": "off"}), window, MONITOR_1440)
	assert_eq(w["render_size"], window, "windowed: Match my monitor draws the whole maximised window")


func test_fsr_presets_use_amds_scales_and_turn_msaa_off() -> void:
	var expected := {"ultra_quality": 1.0 / 1.3, "quality": 1.0 / 1.5, "balanced": 1.0 / 1.7, "performance": 0.5}
	for preset: String in expected:
		var p := GraphicsProfile.compute(_values({"graphics/upscaler": preset}), MONITOR_4K, MONITOR_4K)
		assert_true(bool(p["fsr"]), preset)
		assert_eq(int(p["msaa"]), 0, "%s: FSR does its own anti-aliasing" % preset)
		assert_almost(float(p["render_scale"]), float(expected[preset]))
	var quality := GraphicsProfile.compute(_values({"graphics/upscaler": "quality"}), MONITOR_4K, MONITOR_4K)
	assert_eq(quality["render_size"], Vector2i(2560, 1440), "4K Quality renders at 1440p")


func test_msaa_4x_when_fsr_is_off() -> void:
	var p := GraphicsProfile.compute(_values({"graphics/msaa": 4, "graphics/upscaler": "off"}), MONITOR_1440, MONITOR_1440)
	assert_eq(int(p["msaa"]), 4)


func test_full_screen_renders_the_3d_at_the_chosen_resolution() -> void:
	var p := GraphicsProfile.compute(_values({"display/resolution": "1080p", "graphics/upscaler": "off"}), MONITOR_4K, MONITOR_4K)
	assert_almost(float(p["render_scale"]), 0.5)
	assert_eq(p["render_size"], Vector2i(1920, 1080))
	var up := GraphicsProfile.compute(_values({"display/resolution": "2160p", "graphics/upscaler": "off"}), MONITOR_1440, MONITOR_1440)
	assert_almost(float(up["render_scale"]), 1.5)
	assert_true(bool(up["supersampling"]), "4K on a 1440p screen supersamples")
	var both := GraphicsProfile.compute(_values({"display/resolution": "1080p", "graphics/upscaler": "performance"}), MONITOR_4K, MONITOR_4K)
	assert_almost(float(both["render_scale"]), 0.25, 0.001, "FSR stacks on a lower resolution")


func test_a_window_draws_at_its_own_size() -> void:
	var p := GraphicsProfile.compute(_values({"display/window_mode": "windowed", "display/resolution": "1080p", "graphics/upscaler": "off"}), Vector2i(1920, 1080), MONITOR_4K)
	assert_almost(float(p["render_scale"]), 1.0)


func test_each_base_quality_step_is_about_30_percent() -> void:
	var high := GraphicsProfile.BASE["high"]
	var medium := GraphicsProfile.BASE["medium"]
	var low := GraphicsProfile.BASE["low"]
	for key: String in ["particles", "draw_distance", "shadow_distance"]:
		assert_almost(float(medium[key]) / float(high[key]), 0.7, 0.01, key)
		assert_almost(float(low[key]) / float(medium[key]), 0.7, 0.01, key)
	# Shadow texel density per metre: atlas size / distance.
	var density := func(b: Dictionary) -> float: return float(b["shadow_atlas"]) / float(b["shadow_distance"])
	assert_almost(float(density.call(medium)) / float(density.call(high)), 0.71, 0.02)
	assert_almost(float(density.call(low)) / float(density.call(medium)), 0.71, 0.02)
	assert_almost(pow(2.0, -float(medium["mip_bias"])), 0.71, 0.01, "textures sample at 71 %")


func test_post_processing_off_removes_everything_and_low_dials_back() -> void:
	var off := GraphicsProfile.POST["off"]
	for key: String in ["ssao", "ssil", "ssr", "glow", "volumetric_fog", "dof", "adjustments"]:
		assert_false(bool(off[key]), "Off removes %s" % key)
	var low := GraphicsProfile.POST["low"]
	assert_true(float(low["ssao_scale"]) < 1.0 and float(low["glow_scale"]) < 1.0)
	# Low keeps the fog (the art direction's "high" tier has volumetric fog "low"), thinner and coarser.
	assert_true(bool(low["volumetric_fog"]) and float(low["fog_scale"]) < 1.0, "Low keeps thinner fog")
	var high_p := GraphicsProfile.compute(_values({"graphics/post": "high", "graphics/quality": "high"}), MONITOR_4K, MONITOR_4K)
	var low_p := GraphicsProfile.compute(_values({"graphics/post": "low", "graphics/quality": "high"}), MONITOR_4K, MONITOR_4K)
	var grid := func(p: Dictionary) -> float:
		var v: Vector2i = p["fog_volume"]
		return float(v.x * v.x * v.y)
	assert_true(float(grid.call(low_p)) < float(grid.call(high_p)) * 0.4, "Low draws fog on a much coarser grid")
	var lowest := GraphicsProfile.compute(_values({"graphics/post": "low", "graphics/quality": "low"}), MONITOR_4K, MONITOR_4K)
	var smallest: Vector2i = lowest["fog_volume"]
	assert_true(smallest.x >= GraphicsProfile.FOG_VOLUME_MIN.x and smallest.y >= GraphicsProfile.FOG_VOLUME_MIN.y, "never below the minimum grid")


func test_choices_map_onto_the_art_direction_tiers() -> void:
	assert_eq(GraphicsProfile.tier("high", "high"), "ultra")
	assert_eq(GraphicsProfile.tier("high", "low"), "high")
	assert_eq(GraphicsProfile.tier("medium", "high"), "medium")
	assert_eq(GraphicsProfile.tier("low", "off"), "low")


func test_cost_meter_goes_down_with_cheaper_choices() -> void:
	var best := GraphicsProfile.relative_cost(GraphicsProfile.compute(_values({"graphics/upscaler": "off"}), MONITOR_4K, MONITOR_4K))
	var fast := GraphicsProfile.relative_cost(GraphicsProfile.compute(_values({"graphics/upscaler": "performance", "graphics/post": "off", "graphics/quality": "low"}), MONITOR_4K, MONITOR_4K))
	assert_true(fast < best * 0.3, "the fastest choices cost far less (%.2f vs %.2f)" % [fast, best])
