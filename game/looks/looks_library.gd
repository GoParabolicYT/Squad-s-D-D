class_name LooksLibrary
extends RefCounted
## Regional looks (Phase 10 "The Shine"): an environment preset for every region x time of day x weather x
## setting, built from game/looks/data/looks.json in layers (time -> region identity -> weather at its
## intensity -> setting), blended smoothly for day/night and weather cycles, and applied to an Environment and
## its sun within the Graphics tiers. Presentation only: nothing here changes the game.
##
##   var p := LooksLibrary.preset("greenhaven", "dusk", "light_rain", "outdoor", 0.7)
##   LooksLibrary.apply(env, sun, p)                     # "" = the Graphics tier; Graphics then scales it
##   var q := LooksLibrary.blend(p, LooksLibrary.preset("greenhaven", "night"), 0.4)
##   var now := LooksLibrary.preset_at("greenhaven", 20 * 60 + 15, "clear")   # the clock, eased
##   var live := LooksLibrary.from_sky_state("greenhaven", "outdoor", minutes, PowersModule.weather(st, map),
##           PowersModule.light(st, map))                 # phase1's sky state
##
## A preset is a flat Dictionary of Godot values: every key of "base" in looks.json (colours as Color, numbers as
## float, flags as bool, names as String) plus "source_dir" (unit vector toward the sun or moon). The one
## DirectionalLight3D is the sun by day and the moon by night ("light_is_moon"); blends hand it over at the
## darkest moment instead of sweeping it across the sky. Moving cloud shadows (A027) and light cookies (A026)
## are LooksExtras (game/looks/looks_extras.gd), a node the scene adds once.

const DATA := "res://game/looks/data/looks.json"
const SKY_SHADER := preload("res://game/looks/shaders/looks_sky.gdshader")
const TIMES: Array[String] = ["dawn", "day", "dusk", "night"]
const WEATHERS: Array[String] = ["clear", "overcast", "light_rain", "storm", "fog", "snow"]
const SETTINGS: Array[String] = ["outdoor", "interior", "cave"]
const TIERS: Array[String] = ["low", "medium", "high", "ultra"]
## Global shader inputs kept current when the project declares them (project.godot [shader_globals]); materials
## read them for wet ground, snow, wind and cloud shadows. Missing ones are skipped.
const GLOBALS := {"looks_wetness": "wetness", "looks_snow": "snow_cover", "looks_wind": "wind", "looks_cloud_shadows": "cloud_shadows"}
const META_GRADE := &"looks_grade"
## Clock minutes standing for a time of day when there's no calendar.
const TIME_MINUTES := {"dawn": 390.0, "day": 720.0, "dusk": 1110.0, "night": 0.0}
const CACHE_MAX := 512

static var _data: Dictionary = {}
static var _cache: Dictionary = {}
static var _globals_read := false
static var _globals_declared: Array[StringName] = []


## The parsed looks.json (read once per run).
static func data() -> Dictionary:
	if _data.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA))
		_data = parsed if parsed is Dictionary else {}
	return _data


## Forgets the data and every cached preset (after editing looks.json at run time).
static func reload() -> void:
	_data = {}
	_cache = {}


static func regions() -> Array[String]:
	var out: Array[String] = []
	for k: Variant in _dict(data().get("regions")).keys():
		if not String(k).begins_with("_"):
			out.append(String(k))
	return out


## {"name", "identity"} of a region, for menus and the DM's tools.
static func region_info(region: String) -> Dictionary:
	var r := _dict(_dict(data().get("regions")).get(region))
	return {"name": String(r.get("name", region.capitalize())), "identity": String(r.get("identity", ""))}


## The story's starting look for a place or map id (looks.json "story_defaults"): {region, setting, time,
## weather}; unknown ids get the default region, outdoors, by day.
static func story_default(place_id: String) -> Dictionary:
	var s := _dict(_dict(data().get("story_defaults")).get(place_id))
	return {"region": String(s.get("region", data().get("default_region", "greenhaven"))), "setting": String(s.get("setting", "outdoor")),
		"time": String(s.get("time", "day")), "weather": String(s.get("weather", "clear"))}


## One look: region x time x weather (at `intensity` 0..1) x setting. Unknown names fall back to the default
## region, day, clear and outdoor. `extra`: more operations at the weather's intensity (magical weather).
static func preset(region: String, time: String = "day", weather: String = "clear", setting: String = "outdoor", intensity: float = 1.0, extra: Dictionary = {}) -> Dictionary:
	var k := snappedf(clampf(intensity, 0.0, 1.0), 0.01)
	var key := "%s|%s|%s|%s|%.2f|%d" % [region, time, weather, setting, k, extra.hash()]
	if _cache.has(key):
		return (_cache[key] as Dictionary).duplicate()
	var p := _finish(_raw(region, time, weather, setting, k, extra))
	if _cache.size() >= CACHE_MAX:
		_cache.clear()
	_cache[key] = p
	return p.duplicate()


## The look at a time of day (`minutes` since midnight): the four times blended with eased transitions
## (looks.json "clock"), the sun following the clock between sunrise and sunset, the moon by night.
static func preset_at(region: String, minutes: float, weather: String = "clear", setting: String = "outdoor", intensity: float = 1.0, extra: Dictionary = {}, moon_phase: float = 0.5) -> Dictionary:
	var clock := _dict(data().get("clock"))
	var anchors: Array = clock.get("anchors", [[0, "day"], [1440, "day"]])
	var m := fposmod(minutes, 1440.0)
	var a: Array = anchors[0]
	var b: Array = anchors[anchors.size() - 1]
	for i in range(anchors.size() - 1):
		var x: Array = anchors[i]
		var y: Array = anchors[i + 1]
		if m >= float(x[0]) and m <= float(y[0]):
			a = x
			b = y
			break
	var span := maxf(float(b[0]) - float(a[0]), 1.0)
	var f := smoothstep(0.0, 1.0, (m - float(a[0])) / span)
	var p := blend(preset(region, String(a[1]), weather, setting, intensity, extra), preset(region, String(b[1]), weather, setting, intensity, extra), f)
	if not bool(p.get("light_is_moon", false)):
		var rise := float(clock.get("sunrise", 330))
		var set_m := float(clock.get("sunset", 1170))
		var day_el := float(preset(region, "day", "clear", "outdoor").get("sun_elevation", 50.0))
		var u := clampf((m - rise) / maxf(set_m - rise, 1.0), 0.0, 1.0)
		var el := maxf(day_el * sin(PI * u), 1.5)
		var az := lerpf(90.0, 270.0, u)
		p["sun_elevation"] = el
		p["sun_azimuth"] = az
		p["source_dir"] = direction(el, az)
	p["minutes"] = m
	p["moon_phase"] = clampf(moon_phase, 0.0, 1.0)
	return p


## The look phase1's sky state asks for: the DM's light preset (PowersModule.light, e.g. "night_moon") wins over
## the clock; the DM's weather (PowersModule.weather: kind, intensity, wind) sets the weather; "tint" and
## "dark" from the light state colour and dim the result.
static func from_sky_state(region: String, setting: String, minutes: float, weather_state: Dictionary = {}, light_state: Dictionary = {}, moon_phase: float = 0.5) -> Dictionary:
	var kinds := _dict(data().get("powers_weather"))
	var kind := String(weather_state.get("kind", ""))
	var map := _dict(kinds.get(kind, kinds.get("", {})))
	var weather := String(map.get("look", "clear"))
	var intensity := clampf(float(weather_state.get("intensity", 1.0)), 0.0, 1.0) if not kind.is_empty() else 1.0
	var extra := _dict(map.get("extra"))
	var lp := _dict(_dict(data().get("light_presets")).get(String(light_state.get("preset", ""))))
	var p: Dictionary
	if lp.is_empty():
		p = preset_at(region, minutes, weather, setting, intensity, extra, moon_phase)
	else:
		var w := String(lp.get("weather", weather)) if weather == "clear" else weather
		var k := float(lp.get("intensity", intensity)) if weather == "clear" else intensity
		p = preset(String(lp.get("region", region)), String(lp.get("time", "day")), w, String(lp.get("setting", setting)), k, extra)
		p["moon_phase"] = clampf(moon_phase, 0.0, 1.0)
	if weather_state.has("wind"):
		p["wind"] = clampf(float(weather_state["wind"]), 0.0, 1.0)
	if weather_state.has("lightning"):
		p["lightning"] = 1.0 if bool(weather_state["lightning"]) else 0.0
	var tint_text := String(light_state.get("tint", ""))
	if Color.html_is_valid(tint_text):
		var tint := Color.html(tint_text)
		for key: String in ["light_color", "ambient_color", "fog_color", "sky_horizon"]:
			var c: Color = p[key]
			p[key] = Color(c.r * tint.r, c.g * tint.g, c.b * tint.b)
	var dark := clampf(float(light_state.get("dark", 0.0)), 0.0, 1.0)
	if dark > 0.0:
		p["light_energy"] = float(p["light_energy"]) * (1.0 - 0.85 * dark)
		p["ambient_energy"] = float(p["ambient_energy"]) * (1.0 - 0.6 * dark)
		p["sky_energy"] = float(p["sky_energy"]) * (1.0 - 0.7 * dark)
	return p


## The look for a table map right now, everything from the shared state: where the map is (looks.json
## "story_defaults" for its id; its own environment preset, e.g. "dungeon_torchlight", can make it a cave), the
## calendar's time of day and first moon, and phase1's sky state for the map (PowersModule weather and light).
## Without a calendar the map's preset or the story's time stands in for the clock. `ambient` "dim" or "dark"
## (the map's light level) darkens it.
static func for_map(state: Dictionary, map_id: String, environment_id: String = "", ambient: String = "") -> Dictionary:
	var start := story_default(map_id)
	var lp := _dict(_dict(data().get("light_presets")).get(environment_id))
	var setting := String(lp.get("setting", start["setting"]))
	var region := String(lp.get("region", start["region"]))
	var minutes := float(TIME_MINUTES.get(String(lp.get("time", start["time"])), 720.0))
	var moon := 0.5
	if state.has(CalendarModule.ROOT):
		var def := CalendarModule.definition(state)
		var now := CalendarModule.now(state)
		var d := CalendarMath.date(def, now)
		var per_day := float(maxi(CalendarMath.minutes_per_day(def), 1))
		minutes = (float(d.get("hour", 12)) * 60.0 + float(d.get("minute", 0))) * 1440.0 / per_day
		var moons := CalendarMath.moons_on(def, now)
		if not moons.is_empty():
			moon = float((moons[0] as Dictionary).get("fraction", 0.5))
	var light_state := PowersModule.light(state, map_id).duplicate()
	var dim := float({"dim": 0.3, "dark": 0.6}.get(ambient, 0.0))
	light_state["dark"] = maxf(float(light_state.get("dark", 0.0)), dim)
	return from_sky_state(region, setting, minutes, PowersModule.weather(state, map_id), light_state, moon)


## A blend between two presets at `t` (0 = from, 1 = to): numbers and colours (in linear light) ease straight
## across, directions turn on the sphere, names and flags switch halfway. When the light changes hands (sun to
## moon or back) it fades out, swaps at the midpoint and fades in, so it never sweeps across the sky.
static func blend(from: Dictionary, to: Dictionary, t: float) -> Dictionary:
	var k := clampf(t, 0.0, 1.0)
	var out: Dictionary = {}
	for key: Variant in to.keys():
		var y: Variant = to[key]
		var x: Variant = from.get(key, y)
		if x is float and y is float:
			out[key] = lerpf(x, y, k)
		elif x is Color and y is Color:
			out[key] = (x as Color).srgb_to_linear().lerp((y as Color).srgb_to_linear(), k).linear_to_srgb()
		elif x is Vector3 and y is Vector3:
			out[key] = _turn(x, y, k)
		else:
			out[key] = y if k >= 0.5 else x
	for key: Variant in from.keys():
		if not out.has(key):
			out[key] = from[key]
	if bool(from.get("light_is_moon", false)) != bool(to.get("light_is_moon", false)):
		var first := k < 0.5
		var fade := 1.0 - smoothstep(0.0, 0.5, k) if first else smoothstep(0.5, 1.0, k)
		var side: Dictionary = from if first else to
		for key: String in ["source_dir", "light_color", "light_angular", "light_is_moon", "disc_color", "disc_size", "disc_glow", "sun_elevation", "sun_azimuth"]:
			if side.has(key):
				out[key] = side[key]
		out["light_energy"] = float(side.get("light_energy", 0.0)) * fade
		out["disc_energy"] = float(side.get("disc_energy", 0.0)) * fade
	return out


## Applies a preset to an Environment and its sun/moon light. `quality_tier`: "low".."ultra" forces that tier
## (the caller has told Graphics to leave the environment alone); "" uses the Graphics tier and then lets
## Graphics scale the result to the player's settings. `sun` may be null (an interior lit only by lamps).
static func apply(env: Environment, sun: DirectionalLight3D, p: Dictionary, quality_tier: String = "") -> void:
	if env == null or p.is_empty():
		return
	var tier_name := quality_tier if TIERS.has(quality_tier) else _graphics_tier()
	var tier := tier_settings(tier_name)
	var sky_bg := String(p.get("background", "sky")) == "sky"
	env.background_mode = Environment.BG_SKY if sky_bg else Environment.BG_COLOR
	env.background_color = _c(p, "bg_color")
	_apply_sky(env, p, int(tier.get("radiance", 128)))
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY if sky_bg else Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = _c(p, "ambient_color")
	env.ambient_light_energy = _f(p, "ambient_energy")
	env.ambient_light_sky_contribution = clampf(_f(p, "ambient_sky"), 0.0, 1.0)
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY if sky_bg else Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = _f(p, "exposure")
	env.tonemap_white = _f(p, "agx_white")
	if "tonemap_agx_white" in env:
		env.set("tonemap_agx_white", _f(p, "agx_white"))
	if "tonemap_agx_contrast" in env:
		env.set("tonemap_agx_contrast", _f(p, "agx_contrast"))
	env.glow_enabled = true
	env.glow_normalized = false
	env.glow_intensity = _f(p, "glow_intensity")
	env.glow_strength = 1.0
	env.glow_bloom = _f(p, "glow_bloom")
	env.glow_hdr_threshold = _f(p, "glow_threshold")
	env.glow_hdr_luminance_cap = 6.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	var levels: Array = tier.get("glow_levels", [])
	for i in range(mini(levels.size(), 7)):
		env.set_glow_level(i, float(levels[i]))
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = _c(p, "fog_color")
	env.fog_light_energy = 1.0
	env.fog_density = _f(p, "fog_density")
	env.fog_aerial_perspective = clampf(_f(p, "fog_aerial"), 0.0, 1.0)
	env.fog_sky_affect = clampf(_f(p, "fog_sky_affect"), 0.0, 1.0)
	env.fog_sun_scatter = _f(p, "fog_sun_scatter")
	env.fog_height = _f(p, "fog_height")
	env.fog_height_density = _f(p, "fog_height_density")
	var vol := _f(p, "vol_density") * float(tier.get("vol_scale", 1.0))
	env.volumetric_fog_enabled = bool(tier.get("volumetric", false)) and vol > 0.0001
	env.volumetric_fog_density = vol
	env.volumetric_fog_albedo = _c(p, "vol_albedo")
	env.volumetric_fog_anisotropy = clampf(_f(p, "vol_anisotropy"), -0.9, 0.9)
	env.volumetric_fog_length = _f(p, "vol_length")
	env.volumetric_fog_ambient_inject = _f(p, "vol_ambient_inject")
	env.volumetric_fog_sky_affect = 0.15
	env.ssao_enabled = bool(tier.get("ssao", false))
	env.ssil_enabled = bool(tier.get("ssil", false))
	env.sdfgi_enabled = bool(tier.get("sdfgi", false))
	env.adjustment_enabled = true
	env.adjustment_contrast = _f(p, "contrast")
	env.adjustment_saturation = _f(p, "saturation")
	env.adjustment_brightness = _f(p, "brightness")
	env.adjustment_color_correction = _grade(env, p)
	_apply_sun(sun, p, bool(tier.get("light_shadows", true)))
	_set_globals(p, bool(tier.get("extras", false)))
	if quality_tier.is_empty():
		var g := _graphics()
		if g != null and g.has_method("apply_to_environment"):
			g.call("apply_to_environment", env, true)


## Only a look's light and colour, for a world with its own sky shader and its own fog distances (the overland,
## kilometres across, keeps its fog densities and volumetrics by altitude): the sun or moon, ambient, exposure and
## tonemap, fog and haze colours, the grade. Returns the sky's colours for the caller's sky shader:
## {"zenith", "horizon", "glow", "ground", "cloud_lit", "cloud_shade", "cloud_cover", "stars", "night"}.
static func apply_light(env: Environment, sun: DirectionalLight3D, p: Dictionary) -> Dictionary:
	if env != null and not p.is_empty():
		env.ambient_light_color = _c(p, "ambient_color")
		env.ambient_light_energy = _f(p, "ambient_energy")
		env.tonemap_mode = Environment.TONE_MAPPER_AGX
		env.tonemap_exposure = _f(p, "exposure")
		if "tonemap_agx_contrast" in env:
			env.set("tonemap_agx_contrast", _f(p, "agx_contrast"))
		env.fog_light_color = _c(p, "fog_color")
		env.fog_sun_scatter = _f(p, "fog_sun_scatter")
		env.volumetric_fog_albedo = _c(p, "vol_albedo")
		env.adjustment_enabled = true
		env.adjustment_contrast = _f(p, "contrast")
		env.adjustment_saturation = _f(p, "saturation")
		env.adjustment_brightness = _f(p, "brightness")
		env.adjustment_color_correction = _grade(env, p)
	_apply_sun(sun, p, true)
	return {"zenith": _c(p, "sky_zenith"), "horizon": _c(p, "sky_horizon"), "glow": _c(p, "sky_glow"), "ground": _c(p, "sky_ground"),
		"cloud_lit": _c(p, "cloud_lit"), "cloud_shade": _c(p, "cloud_shade"), "cloud_cover": _f(p, "cloud_cover"), "stars": _f(p, "stars"),
		"night": _f(p, "night")}


## What a Graphics tier switches on (looks.json "tiers"); unknown names get "high".
static func tier_settings(tier_name: String) -> Dictionary:
	var tiers := _dict(data().get("tiers"))
	return _dict(tiers.get(tier_name, tiers.get("high", {})))


## Unit vector toward a light at `elevation` degrees above the horizon and `azimuth` degrees from north (-Z)
## toward east (+X).
static func direction(elevation: float, azimuth: float) -> Vector3:
	var el := deg_to_rad(elevation)
	var az := deg_to_rad(azimuth)
	return Vector3(sin(az) * cos(el), sin(el), -cos(az) * cos(el)).normalized()


## A storm's lightning flash on the sky (0..1), for the weather VFX (A029); honour the reduced-flash setting.
static func flash(env: Environment, amount: float) -> void:
	if env != null and env.sky != null and env.sky.sky_material is ShaderMaterial:
		(env.sky.sky_material as ShaderMaterial).set_shader_parameter("lightning", clampf(amount, 0.0, 1.0))


# ------------------------------------------------------------------------------------------------ building

static func _raw(region: String, time: String, weather: String, setting: String, k: float, extra: Dictionary) -> Dictionary:
	var d := data()
	var v: Dictionary = _dict(d.get("base")).duplicate(true)
	var t := time if TIMES.has(time) else "day"
	var regs := _dict(d.get("regions"))
	var rid := region if regs.has(region) else String(d.get("default_region", "greenhaven"))
	var w := weather if _dict(d.get("weathers")).has(weather) else "clear"
	var s := setting if _dict(d.get("settings")).has(setting) else "outdoor"
	_ops(v, _dict(_dict(d.get("times")).get(t)), 1.0)
	var r := _dict(regs.get(rid))
	_ops(v, _dict(r.get("all")), 1.0)
	_ops(v, _dict(r.get(t)), 1.0)
	_ops(v, _dict(_dict(d.get("weathers")).get(w)), k)
	if not extra.is_empty():
		_ops(v, extra, k)
	_ops(v, _dict(_dict(d.get("settings")).get(s)), 1.0)
	v["region"] = rid
	v["time"] = t
	v["weather"] = w
	v["setting"] = s
	v["intensity"] = k
	return v


## One layer of operations (looks.json "ops_help"), scaled by `k` (weather intensity; 1 for the others).
static func _ops(v: Dictionary, layer: Dictionary, k: float) -> void:
	if k <= 0.0 or layer.is_empty():
		return
	var sets := _dict(layer.get("set"))
	for key: Variant in sets.keys():
		var target: Variant = sets[key]
		if k >= 0.999 or not (target is float or target is int or target is Array):
			v[key] = (target as Array).duplicate() if target is Array else target
		else:
			v[key] = _mix_raw(v.get(key), target, k)
	var muls := _dict(layer.get("mul"))
	for key: Variant in muls.keys():
		v[key] = _mul_raw(v.get(key), muls[key], k)
	var adds := _dict(layer.get("add"))
	for key: Variant in adds.keys():
		v[key] = float(v.get(key, 0.0)) + float(adds[key]) * k
	var mixes := _dict(layer.get("mix"))
	for key: Variant in mixes.keys():
		var pair: Variant = mixes[key]
		if pair is Array and (pair as Array).size() == 2:
			v[key] = _mix_raw(v.get(key), (pair as Array)[0], float((pair as Array)[1]) * k)
	var desats := _dict(layer.get("desat"))
	for key: Variant in desats.keys():
		var c: Variant = v.get(key)
		if c is Array and (c as Array).size() >= 3:
			var a: Array = c
			var lum := 0.2126 * float(a[0]) + 0.7152 * float(a[1]) + 0.0722 * float(a[2])
			var amt := clampf(float(desats[key]) * k, 0.0, 1.0)
			v[key] = [lerpf(float(a[0]), lum, amt), lerpf(float(a[1]), lum, amt), lerpf(float(a[2]), lum, amt)]


static func _mul_raw(cur: Variant, f: Variant, k: float) -> Variant:
	if cur is Array:
		var a: Array = cur
		var out: Array = []
		for i in range(a.size()):
			var fi := float((f as Array)[mini(i, (f as Array).size() - 1)]) if f is Array else float(f)
			out.append(float(a[i]) * lerpf(1.0, fi, k))
		return out
	if cur is float or cur is int:
		return float(cur) * lerpf(1.0, float(f), k)
	return cur


static func _mix_raw(cur: Variant, target: Variant, a: float) -> Variant:
	var amt := clampf(a, 0.0, 1.0)
	if cur is Array and target is Array:
		var x: Array = cur
		var y: Array = target
		var out: Array = []
		for i in range(mini(x.size(), y.size())):
			out.append(lerpf(float(x[i]), float(y[i]), amt))
		return out
	if (cur is float or cur is int) and (target is float or target is int):
		return lerpf(float(cur), float(target), amt)
	return target if amt >= 0.5 else cur


## Raw JSON values -> Godot values, plus "source_dir".
static func _finish(raw: Dictionary) -> Dictionary:
	# The table stays readable at any hour and in any weather: the ambient colour's share of the ambient light
	# (energy x the colour's luminance x (1 - the sky's share); a night sky adds almost nothing) never drops below
	# "min_ambient" (night is blue and dim, never black). The DM's darkness powers dim the look after this
	# (from_sky_state), so they still can.
	var floor_lum := float(raw.get("min_ambient", 0.0))
	var amb: Variant = raw.get("ambient_color")
	if floor_lum > 0.0 and amb is Array and (amb as Array).size() == 3:
		var c: Array = amb
		var lum := (0.2126 * float(c[0]) + 0.7152 * float(c[1]) + 0.0722 * float(c[2])) * (1.0 - clampf(float(raw.get("ambient_sky", 0.0)), 0.0, 0.9))
		var energy := float(raw.get("ambient_energy", 0.0))
		if lum > 0.001 and energy * lum < floor_lum:
			raw["ambient_energy"] = floor_lum / lum
		# The eye adapts: when the ambient (colour and sky) plus a quarter of the sun or moon (a rough "how lit is the ground")
		# falls below "min_light" (a night storm hides the moon), exposure rises to make up for it, at most 2.5x.
		var target := float(raw.get("min_light", 0.0))
		var lc: Variant = raw.get("light_color")
		if target > 0.0 and lc is Array and (lc as Array).size() == 3:
			var l: Array = lc
			var key_lum := maxf(float(raw.get("light_energy", 0.0)), 0.0) * (0.2126 * float(l[0]) + 0.7152 * float(l[1]) + 0.0722 * float(l[2]))
			var sky := 0.0
			var z: Variant = raw.get("sky_zenith")
			var h: Variant = raw.get("sky_horizon")
			if z is Array and h is Array and (z as Array).size() == 3 and (h as Array).size() == 3:
				var za: Array = z
				var ha: Array = h
				sky = 0.5 * (0.2126 * (float(za[0]) + float(ha[0])) + 0.7152 * (float(za[1]) + float(ha[1])) + 0.0722 * (float(za[2]) + float(ha[2])))
				sky *= float(raw.get("sky_energy", 1.0)) * clampf(float(raw.get("ambient_sky", 0.0)), 0.0, 1.0)
			var lit := float(raw.get("ambient_energy", 0.0)) * (lum + sky) + 0.25 * key_lum
			if lit > 0.0001 and lit < target:
				raw["exposure"] = float(raw.get("exposure", 1.0)) * minf(target / lit, 2.5)
	var out: Dictionary = {}
	for key: Variant in raw.keys():
		var v: Variant = raw[key]
		if v is Array and (v as Array).size() == 3:
			var a: Array = v
			out[key] = Color(float(a[0]), float(a[1]), float(a[2]))
		elif v is int:
			out[key] = float(v)
		else:
			out[key] = v
	out["source_dir"] = direction(float(out.get("sun_elevation", 50.0)), float(out.get("sun_azimuth", 160.0)))
	return out


static func _turn(x: Vector3, y: Vector3, k: float) -> Vector3:
	var a := x.normalized()
	var b := y.normalized()
	if a.dot(b) < -0.999:
		return a if k < 0.5 else b
	return a.slerp(b, k).normalized()


# ------------------------------------------------------------------------------------------------ applying

## The one directional light: the sun by day, the moon by night (hidden when it gives no light).
static func _apply_sun(sun: DirectionalLight3D, p: Dictionary, shadows: bool) -> void:
	if sun == null:
		return
	var e := maxf(_f(p, "light_energy"), 0.0)
	sun.visible = e > 0.0005
	sun.light_energy = e
	sun.light_color = _c(p, "light_color")
	sun.light_angular_distance = clampf(_f(p, "light_angular"), 0.0, 20.0)
	sun.shadow_enabled = shadows and e > 0.01
	sun.shadow_opacity = clampf(_f(p, "shadow_opacity"), 0.0, 1.0)
	sun.light_volumetric_fog_energy = _f(p, "light_vol_energy")
	var src: Vector3 = p.get("source_dir", Vector3.UP)
	var up := Vector3.UP if absf(src.normalized().y) < 0.995 else Vector3.FORWARD
	sun.basis = Basis.looking_at(-src.normalized(), up)


static func _apply_sky(env: Environment, p: Dictionary, radiance: int) -> void:
	var mat: ShaderMaterial = null
	if env.sky != null and env.sky.sky_material is ShaderMaterial and (env.sky.sky_material as ShaderMaterial).shader == SKY_SHADER:
		mat = env.sky.sky_material
	else:
		mat = ShaderMaterial.new()
		mat.shader = SKY_SHADER
		var sky := Sky.new()
		sky.sky_material = mat
		sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
		env.sky = sky
	var size := Sky.RADIANCE_SIZE_128
	match radiance:
		32:
			size = Sky.RADIANCE_SIZE_32
		64:
			size = Sky.RADIANCE_SIZE_64
		256:
			size = Sky.RADIANCE_SIZE_256
	if env.sky.radiance_size != size:
		env.sky.radiance_size = size
	var pairs := {"zenith": "sky_zenith", "horizon": "sky_horizon", "ground": "sky_ground", "glow_col": "sky_glow", "disc_col": "disc_color",
		"cloud_lit": "cloud_lit", "cloud_shade": "cloud_shade", "aurora_col": "aurora_color"}
	for u: String in pairs:
		mat.set_shader_parameter(u, _c(p, pairs[u]))
	for u: String in ["glow_width", "sky_energy", "disc_energy", "disc_size", "disc_glow", "moon_phase", "stars", "aurora", "cloud_cover", "cloud_scale"]:
		var key: String = {"glow_width": "sky_glow_width"}.get(u, u)
		mat.set_shader_parameter(u, _f(p, key))
	mat.set_shader_parameter("disc_dir", p.get("source_dir", Vector3.UP))
	mat.set_shader_parameter("is_moon", 1.0 if bool(p.get("light_is_moon", false)) else 0.0)


## The colour grade: a per-channel curve through four stops (black lifted toward navy/violet). One texture per
## Environment, updated in place, so a cycle doesn't make a new texture every frame.
static func _grade(env: Environment, p: Dictionary) -> GradientTexture1D:
	var tex: GradientTexture1D = env.get_meta(META_GRADE) if env.has_meta(META_GRADE) else null
	if tex == null:
		tex = GradientTexture1D.new()
		tex.width = 256
		tex.gradient = Gradient.new()
		env.set_meta(META_GRADE, tex)
	tex.gradient.offsets = PackedFloat32Array([0.0, 0.2, 0.5, 1.0])
	tex.gradient.colors = PackedColorArray([_c(p, "grade_black"), _c(p, "grade_shadow"), _c(p, "grade_mid"), _c(p, "grade_high")])
	return tex


static func _set_globals(p: Dictionary, extras: bool) -> void:
	# Which of GLOBALS the project declares ([shader_globals] in project.godot), read once per run. The engine's
	# global_shader_parameter_get_list() is editor-only and slow (an exported game gets an error and an empty
	# list), so it was failing on every apply() (perf, 2026-12-06).
	if not _globals_read:
		_globals_read = true
		for g: String in GLOBALS:
			if ProjectSettings.has_setting("shader_globals/" + g):
				_globals_declared.append(StringName(g))
	for g: String in GLOBALS:
		if _globals_declared.has(StringName(g)):
			var value := _f(p, GLOBALS[g])
			if g == "looks_cloud_shadows" and not extras:
				value = 0.0
			RenderingServer.global_shader_parameter_set(StringName(g), value)


static func _graphics() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null("Graphics") if tree != null else null


## The Graphics autoload's tier ("low".."ultra"), or "high" without it.
static func current_tier() -> String:
	return _graphics_tier()


static func _graphics_tier() -> String:
	var g := _graphics()
	if g != null and g.has_method("tier"):
		var t := String(g.call("tier"))
		if TIERS.has(t):
			return t
	return "high"


# ------------------------------------------------------------------------------------------------ helpers

static func _dict(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}


static func _f(p: Dictionary, key: String) -> float:
	var v: Variant = p.get(key, 0.0)
	return float(v) if (v is float or v is int) else 0.0


static func _c(p: Dictionary, key: String) -> Color:
	var v: Variant = p.get(key, Color.BLACK)
	return v if v is Color else Color.BLACK
