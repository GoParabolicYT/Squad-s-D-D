extends TestCase
## Regional looks (game/looks/looks_library.gd): every region of the atlas has a look at every time, in every
## weather and setting; the looks differ by region; blends start and end on their presets and a day/night cycle
## eases with no jumps (the sun hands over to the moon at the darkest moment); Low stays cheap; every PowersModule
## weather kind and light preset has a look; and the story's places start where the story says.

const REGION_SOURCE := "res://world/iknoxia.json"
const POWERS_SOURCE := "res://core/powers/data/powers.json"


func before_each() -> void:
	LooksLibrary.reload()


func _json(path: String) -> Variant:
	return JSON.parse_string(FileAccess.get_file_as_string(path))


func test_every_region_of_the_atlas_has_a_look() -> void:
	var atlas: Dictionary = _json(REGION_SOURCE)
	var want: Array[String] = []
	for r: Dictionary in atlas.get("regions", []):
		want.append(String(r.get("id", "")))
	var have := LooksLibrary.regions()
	for id: String in want:
		assert_has(have, id, "a look for region %s" % id)
		assert_false(LooksLibrary.region_info(id)["identity"].is_empty(), "%s has a lighting identity" % id)
	assert_eq(have.size(), want.size(), "no looks for regions the atlas doesn't have")


func test_every_combination_resolves_to_sane_values() -> void:
	var bad: Array[String] = []
	for region: String in LooksLibrary.regions():
		for time: String in LooksLibrary.TIMES:
			for weather: String in LooksLibrary.WEATHERS:
				for setting: String in LooksLibrary.SETTINGS:
					var p := LooksLibrary.preset(region, time, weather, setting)
					var tag := "%s/%s/%s/%s" % [region, time, weather, setting]
					for key: Variant in p.keys():
						var v: Variant = p[key]
						if v is float and (is_nan(v) or is_inf(v)):
							bad.append("%s %s not finite" % [tag, key])
						if v is Color and ((v as Color).r < 0.0 or (v as Color).g < 0.0 or (v as Color).b < 0.0):
							bad.append("%s %s negative colour" % [tag, key])
					if float(p["light_energy"]) < 0.0 or float(p["ambient_energy"]) < 0.0:
						bad.append("%s negative energy" % tag)
					if float(p["exposure"]) < 0.3 or float(p["exposure"]) > 4.0:
						bad.append("%s exposure %.2f" % [tag, float(p["exposure"])])
					if float(p["fog_density"]) < 0.0 or float(p["fog_density"]) > 0.2:
						bad.append("%s fog %.3f" % [tag, float(p["fog_density"])])
					var dir: Vector3 = p["source_dir"]
					if absf(dir.length() - 1.0) > 1e-3:
						bad.append("%s light direction not a unit vector" % tag)
					if p["region"] != region or p["time"] != time or p["weather"] != weather or p["setting"] != setting:
						bad.append("%s resolved as something else" % tag)
	assert_eq(bad, [] as Array[String], "presets out of range")


func test_unknown_names_fall_back() -> void:
	var p := LooksLibrary.preset("atlantis", "teatime", "frogs", "moon")
	assert_eq(p["region"], String(LooksLibrary.data()["default_region"]))
	assert_eq(p["time"], "day")
	assert_eq(p["weather"], "clear")
	assert_eq(p["setting"], "outdoor")


func test_each_region_looks_like_itself() -> void:
	var regions := LooksLibrary.regions()
	for time: String in ["day", "dusk", "night"]:
		for i in range(regions.size()):
			for j in range(i + 1, regions.size()):
				var a := LooksLibrary.preset(regions[i], time)
				var b := LooksLibrary.preset(regions[j], time)
				var differs := false
				for key: String in ["light_color", "sky_horizon", "fog_color", "grade_shadow", "ambient_color"]:
					if not (a[key] as Color).is_equal_approx(b[key]):
						differs = true
				assert_true(differs, "%s and %s look the same at %s" % [regions[i], regions[j], time])


func test_weather_intensity_scales_the_weather() -> void:
	var clear := LooksLibrary.preset("greenhaven", "day", "clear")
	var half := LooksLibrary.preset("greenhaven", "day", "storm", "outdoor", 0.5)
	var full := LooksLibrary.preset("greenhaven", "day", "storm", "outdoor", 1.0)
	var none := LooksLibrary.preset("greenhaven", "day", "storm", "outdoor", 0.0)
	assert_almost(float(none["light_energy"]), float(clear["light_energy"]), 1e-5, "no storm at intensity 0")
	assert_true(float(full["light_energy"]) < float(half["light_energy"]) and float(half["light_energy"]) < float(clear["light_energy"]), "a storm dims the sun in proportion")
	assert_true(float(full["cloud_cover"]) > float(clear["cloud_cover"]))


func test_blend_starts_and_ends_on_its_presets() -> void:
	var a := LooksLibrary.preset("aranthor", "dusk", "clear")
	var b := LooksLibrary.preset("aranthor", "dusk", "overcast")
	var start := LooksLibrary.blend(a, b, 0.0)
	var end := LooksLibrary.blend(a, b, 1.0)
	for key: String in ["exposure", "light_energy", "fog_density", "cloud_cover"]:
		assert_almost(float(start[key]), float(a[key]), 1e-5, "start %s" % key)
		assert_almost(float(end[key]), float(b[key]), 1e-5, "end %s" % key)
	assert_true((start["sky_horizon"] as Color).is_equal_approx(a["sky_horizon"]))
	assert_true((end["sky_horizon"] as Color).is_equal_approx(b["sky_horizon"]))
	var mid := LooksLibrary.blend(a, b, 0.5)
	var lo := minf(float(a["cloud_cover"]), float(b["cloud_cover"]))
	var hi := maxf(float(a["cloud_cover"]), float(b["cloud_cover"]))
	assert_true(float(mid["cloud_cover"]) >= lo and float(mid["cloud_cover"]) <= hi, "in between halfway")


## The sun never sweeps across the sky to become the moon: the light fades out, swaps, and fades in.
func test_sun_to_moon_hands_over_in_the_dark() -> void:
	var dusk := LooksLibrary.preset("greenhaven", "dusk")
	var night := LooksLibrary.preset("greenhaven", "night")
	assert_false(bool(dusk["light_is_moon"]))
	assert_true(bool(night["light_is_moon"]))
	var swap := LooksLibrary.blend(dusk, night, 0.5)
	assert_almost(float(swap["light_energy"]), 0.0, 1e-4, "dark at the hand-over")
	var before := LooksLibrary.blend(dusk, night, 0.49)
	var after := LooksLibrary.blend(dusk, night, 0.51)
	assert_true((before["source_dir"] as Vector3).is_equal_approx(dusk["source_dir"]), "still the sun before")
	assert_true((after["source_dir"] as Vector3).is_equal_approx(night["source_dir"]), "the moon after")
	assert_true(float(before["light_energy"]) < 0.01 and float(after["light_energy"]) < 0.01, "both sides near dark")


## A whole day in five-minute steps: nothing jumps, except the light direction at the dark hand-over.
func test_the_day_cycle_eases() -> void:
	for region: String in ["greenhaven", "frosthaven", "drakonia"]:
		var prev := LooksLibrary.preset_at(region, 0.0)
		var worst := {}
		for step in range(1, 289):
			var p := LooksLibrary.preset_at(region, step * 5.0)
			for key: String in ["exposure", "ambient_energy", "light_energy", "sky_energy", "fog_density"]:
				var jump := absf(float(p[key]) - float(prev[key]))
				worst[key] = maxf(float(worst.get(key, 0.0)), jump)
			var turn := rad_to_deg((p["source_dir"] as Vector3).angle_to(prev["source_dir"]))
			if turn > 6.0:
				assert_true(float(p["light_energy"]) < 0.05 or float(prev["light_energy"]) < 0.05, "%s: the light jumped %.0f deg while lit at minute %d" % [region, turn, step * 5])
			prev = p
		assert_true(float(worst["exposure"]) < 0.08, "%s exposure steps %.3f" % [region, float(worst["exposure"])])
		assert_true(float(worst["light_energy"]) < 0.35, "%s light steps %.3f" % [region, float(worst["light_energy"])])
		assert_true(float(worst["ambient_energy"]) < 0.08, "%s ambient steps %.3f" % [region, float(worst["ambient_energy"])])
	var noon := LooksLibrary.preset_at("greenhaven", 12 * 60)
	var midnight := LooksLibrary.preset_at("greenhaven", 0)
	assert_false(bool(noon["light_is_moon"]))
	assert_true(bool(midnight["light_is_moon"]))
	assert_true((noon["source_dir"] as Vector3).y > 0.6, "the sun is high at noon")
	var morning := LooksLibrary.preset_at("greenhaven", 8 * 60)
	assert_true((morning["source_dir"] as Vector3).x > 0.2, "the morning sun is in the east")


func test_low_stays_cheap_and_high_adds_the_rest() -> void:
	var env := Environment.new()
	var sun := DirectionalLight3D.new()
	var p := LooksLibrary.preset("mirefen", "dawn", "fog")
	LooksLibrary.apply(env, sun, p, "low")
	assert_false(env.volumetric_fog_enabled, "no volumetric fog on Low")
	assert_false(env.ssil_enabled or env.sdfgi_enabled or env.ssao_enabled, "no SSAO, SSIL or SDFGI on Low")
	assert_eq(env.sky.radiance_size, Sky.RADIANCE_SIZE_32, "small reflections on Low")
	assert_eq(env.tonemap_mode, Environment.TONE_MAPPER_AGX)
	var sky := env.sky
	LooksLibrary.apply(env, sun, p, "high")
	assert_true(env.volumetric_fog_enabled, "fog banks on High")
	assert_true(env.ssao_enabled and env.ssil_enabled)
	assert_false(env.sdfgi_enabled, "no SDFGI: the table is too small a world for it")
	assert_eq(env.sky, sky, "the sky is reused, not rebuilt")
	assert_almost(env.tonemap_exposure, float(p["exposure"]), 1e-5)
	var forward := -sun.basis.z
	assert_true(forward.is_equal_approx(-(p["source_dir"] as Vector3)), "the light shines from the sun's direction")
	assert_almost(sun.light_energy, float(p["light_energy"]), 1e-5)
	sun.free()


func test_caves_have_no_sky_light() -> void:
	var p := LooksLibrary.preset("greenhaven", "day", "clear", "cave")
	assert_eq(p["background"], "color")
	assert_almost(float(p["light_energy"]), 0.0, 1e-5)
	var env := Environment.new()
	var sun := DirectionalLight3D.new()
	LooksLibrary.apply(env, sun, p, "medium")
	assert_eq(env.background_mode, Environment.BG_COLOR)
	assert_false(sun.visible, "no sun underground")
	sun.free()


func test_night_storms_and_rooms_at_night_stay_readable() -> void:
	var floor_lum := float(LooksLibrary.data()["base"]["min_ambient"])
	for region: String in LooksLibrary.regions():
		for setting: String in ["outdoor", "interior"]:
			for weather: String in ["storm", "light_rain", "clear"]:
				var p := LooksLibrary.preset(region, "night", weather, setting)
				var c: Color = p["ambient_color"]
				var lum := (0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b) * float(p["ambient_energy"]) * (1.0 - minf(float(p["ambient_sky"]), 0.9))
				assert_true(lum >= floor_lum - 1e-4, "%s %s %s: ambient %.3f keeps the table readable" % [region, setting, weather, lum])
	var cave := LooksLibrary.preset("greenhaven", "night", "clear", "cave")
	var dark := LooksLibrary.from_sky_state("greenhaven", "outdoor", 0.0, {}, {"dark": 1.0}, 0.5)
	var night := LooksLibrary.preset("greenhaven", "night")
	assert_true(float(dark["ambient_energy"]) < float(night["ambient_energy"]), "the DM's darkness still dims it")
	assert_true(float(cave["ambient_energy"]) < 0.4, "caves stay torch-lit")
	var storm := LooksLibrary.preset("greenhaven", "night", "storm")
	var clear := LooksLibrary.preset("greenhaven", "night", "clear")
	assert_true(float(storm["exposure"]) > float(clear["exposure"]) + 0.2, "the eye adapts when a storm hides the moon")
	assert_true(float(LooksLibrary.preset("greenhaven", "day")["exposure"]) < 1.3, "daylight needs no adapting")


func test_every_powers_weather_and_light_has_a_look() -> void:
	var powers: Dictionary = _json(POWERS_SOURCE)
	var weather_map: Dictionary = LooksLibrary.data()["powers_weather"]
	for entry: Array in powers.get("weather", []):
		assert_true(weather_map.has(String(entry[0])), "a look for the weather '%s'" % entry[0])
	var light_map: Dictionary = LooksLibrary.data()["light_presets"]
	for entry: Array in powers.get("light", []):
		if String(entry[0]).is_empty():
			continue
		assert_true(light_map.has(String(entry[0])), "a look for the light '%s'" % entry[0])


func test_the_sky_state_drives_the_look() -> void:
	var storm := LooksLibrary.from_sky_state("greenhaven", "outdoor", 12 * 60, {"kind": "storm", "intensity": 1.0, "wind": 0.9, "lightning": true})
	assert_eq(storm["weather"], "storm")
	assert_almost(float(storm["wind"]), 0.9, 1e-5)
	assert_almost(float(storm["lightning"]), 1.0, 1e-5)
	var moon := LooksLibrary.from_sky_state("greenhaven", "outdoor", 12 * 60, {}, {"preset": "night_moon"})
	assert_true(bool(moon["light_is_moon"]), "the DM's moonlight wins over the noon clock")
	var bright := LooksLibrary.from_sky_state("greenhaven", "outdoor", 12 * 60)
	var dark := LooksLibrary.from_sky_state("greenhaven", "outdoor", 12 * 60, {}, {"dark": 1.0})
	assert_true(float(dark["light_energy"]) < float(bright["light_energy"]) * 0.5, "the DM can darken a map")
	var forge := LooksLibrary.from_sky_state("greenhaven", "outdoor", 12 * 60, {}, {"preset": "forge_embers"})
	assert_eq(forge["setting"], "cave")
	assert_eq(forge["region"], "drakonia")


func test_story_places_start_as_the_story_says() -> void:
	var clearing := LooksLibrary.story_default("session-7-clearing")
	assert_eq(clearing["time"], "night", "the ghoul ambush is by moonlight")
	assert_eq(clearing["region"], "greenhaven")
	var inn := LooksLibrary.story_default("wandering-stag-inn")
	assert_eq(inn["setting"], "interior")
	var nowhere := LooksLibrary.story_default("no-such-place")
	assert_eq(nowhere["setting"], "outdoor")
	assert_eq(nowhere["time"], "day")


func test_a_table_map_reads_its_look_from_the_state() -> void:
	var st := {}
	var clearing := LooksLibrary.for_map(st, "session-7-clearing")
	assert_true(bool(clearing["light_is_moon"]), "no calendar: the clearing starts at night, as the story says")
	var dungeon := LooksLibrary.for_map(st, "some-map", "dungeon_torchlight")
	assert_eq(dungeon["setting"], "cave", "a torch-lit dungeon map is underground")
	var dark := LooksLibrary.for_map(st, "road", "", "dark")
	var bright := LooksLibrary.for_map(st, "road")
	assert_true(float(dark["ambient_energy"]) < float(bright["ambient_energy"]), "a dark map is darker")
	st[PowersModule.ROOT] = {"casts": [], "weather": {"road": {"kind": "rain", "intensity": 0.8}}, "light": {}, "zones": {}, "seq": 0}
	var rain := LooksLibrary.for_map(st, "road")
	assert_eq(rain["weather"], "light_rain", "the DM's rain on that map")


## A026 / A027: cloud shadows over Greenhaven's fields and sunflecks under Emberwood's canopy, High and up only.
func test_extras_follow_the_look_and_the_tier() -> void:
	var extras := LooksExtras.new()
	tree.root.add_child(extras)
	var fields := LooksLibrary.preset("greenhaven", "day")
	assert_true(float(fields["cloud_shadows"]) > 0.0, "Greenhaven has cloud shadows")
	extras.apply(fields, "low")
	assert_false(extras.clouds.visible or extras.canopy.visible, "nothing extra on Low")
	extras.apply(fields, "high")
	assert_true(extras.clouds.visible, "cloud shadows on High")
	assert_true(extras.clouds.size.x >= extras.area.size.x, "the clouds cover the map")
	var forest := LooksLibrary.preset("emberwood", "day")
	extras.apply(forest, "ultra")
	assert_true(extras.canopy.visible, "sunflecks under the canopy")
	var night := LooksLibrary.preset("greenhaven", "night")
	extras.apply(night, "high")
	assert_false(extras.clouds.visible, "no cloud shadows by moonlight")
	extras.queue_free()
	await tree.process_frame


func test_the_director_eases_and_then_rests() -> void:
	var looks := LooksDirector.new()
	tree.root.add_child(looks)
	var env := Environment.new()
	var sun := DirectionalLight3D.new()
	tree.root.add_child(sun)
	looks.quality_tier = "medium"
	looks.bind(env, sun)
	var dusk := LooksLibrary.preset("sunreach", "dusk")
	var night := LooksLibrary.preset("sunreach", "night")
	looks.show_now(dusk)
	assert_almost(env.tonemap_exposure, float(dusk["exposure"]), 1e-5)
	looks.ease_to(night, 0.5)
	assert_true(looks.is_easing())
	looks._process(0.25)
	var mid := env.tonemap_exposure
	assert_true(mid > minf(float(dusk["exposure"]), float(night["exposure"])) - 1e-5 and mid < maxf(float(dusk["exposure"]), float(night["exposure"])) + 1e-5, "halfway between")
	looks._process(0.3)
	assert_false(looks.is_easing(), "arrived")
	assert_almost(env.tonemap_exposure, float(night["exposure"]), 1e-5)
	assert_false(looks.is_processing(), "no per-frame work once the look holds")
	looks.queue_free()
	sun.queue_free()
	await tree.process_frame
