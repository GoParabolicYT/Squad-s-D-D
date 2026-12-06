class_name SkyMath
extends RefCounted
## The sky's arithmetic (core/powers, the DM's day/night and weather system): phases of the day, weather
## patterns that evolve while the session runs, and the table look (game/table environment preset) a sky
## is closest to until the looks stream blends region x time x weather itself. Pure functions.

const PHASES: Array[String] = ["dawn", "day", "dusk", "night"]
## Weather patterns the DM can switch on. Each tick the host moves the pattern on by the real seconds that
## passed; `weather_of` says what the weather is at that point.
##   steady: as it is; showers: rain comes and goes; storm_building: clouds thicken into a thunderstorm;
##   clearing: whatever falls eases off to clear skies; rolling_fog: fog banks drift in and out.
const PATTERNS: Array[String] = ["steady", "showers", "storm_building", "clearing", "rolling_fog"]
const PATTERN_LABELS := {"steady": "Steady (as it is now)", "showers": "Showers come and go", "storm_building": "A storm builds",
	"clearing": "It clears up", "rolling_fog": "Fog rolls in and out"}
const INDOOR_PREFIX := "indoors"


static func wrap_hour(h: float) -> float:
	return fposmod(h, 24.0)


static func phase_of(hour: float) -> String:
	var h := wrap_hour(hour)
	if h >= 5.0 and h < 7.0:
		return "dawn"
	if h >= 7.0 and h < 17.5:
		return "day"
	if h >= 17.5 and h < 20.0:
		return "dusk"
	return "night"


## A phase's usual hour (what "Dawn", "Day", "Dusk", "Night" buttons set).
static func hour_of(phase: String) -> float:
	return float({"dawn": 6.0, "day": 12.0, "dusk": 18.5, "night": 23.0}.get(phase, 12.0))


static func hour_text(hour: float) -> String:
	var h := wrap_hour(hour)
	var m := int(roundf((h - floorf(h)) * 60.0)) % 60
	return "%02d:%02d" % [int(floorf(h)), m]


static func indoors(region: String) -> bool:
	return region.begins_with(INDOOR_PREFIX)


## The weather a pattern gives `elapsed_s` real seconds after it started, from `base` (the weather when the
## DM switched it on). Period: how long one cycle takes, in real seconds.
static func weather_of(pattern: Dictionary, base: Dictionary) -> Dictionary:
	var kind := String(pattern.get("kind", "steady"))
	var t := float(pattern.get("elapsed_s", 0.0))
	var period := maxf(float(pattern.get("period_s", 600.0)), 30.0)
	var w := base.duplicate(true)
	var strength := clampf(float(base.get("intensity", 0.6)), 0.2, 1.0)
	match kind:
		"showers":
			var k := 0.5 - 0.5 * cos(TAU * t / period)  # dry, building, pouring, easing, dry...
			if k < 0.18:
				return {}
			return {"kind": "rain", "intensity": snappedf(k * strength, 0.05), "wind": float(base.get("wind", 0.3)), "lightning": false}
		"storm_building":
			var k := clampf(t / period, 0.0, 1.0)
			if k < 0.35:
				return {"kind": "rain", "intensity": snappedf(0.2 + k * 1.2, 0.05), "wind": snappedf(0.2 + k, 0.05), "lightning": false}
			return {"kind": "storm", "intensity": snappedf(minf(0.5 + k * 0.5, 1.0), 0.05), "wind": snappedf(minf(0.4 + k * 0.6, 1.0), 0.05), "lightning": true}
		"clearing":
			var k := 1.0 - clampf(t / period, 0.0, 1.0)
			if base.is_empty() or k * strength < 0.12:
				return {}
			w["intensity"] = snappedf(k * strength, 0.05)
			w["lightning"] = bool(base.get("lightning", false)) and k > 0.6
			return w
		"rolling_fog":
			var k := 0.5 - 0.5 * cos(TAU * t / period)
			if k < 0.15:
				return {}
			return {"kind": "fog", "intensity": snappedf(0.2 + k * 0.7, 0.05), "wind": 0.15, "lightning": false}
	return w


## The table's environment preset closest to a sky (game/table/data/environment_presets.json), for outdoor
## maps until the looks stream blends its own. "" for indoors: the map keeps its own look.
static func table_preset(sky: Dictionary) -> String:
	if bool(sky.get("indoors", false)):
		return ""
	var w: Dictionary = sky.get("weather", {})
	var kind := String(w.get("kind", ""))
	var phase := String(sky.get("phase", "day"))
	if kind in ["snow", "blizzard"]:
		return "winter_snow"
	if kind in ["storm", "rain", "blood_rain"] and float(w.get("intensity", 0.0)) >= 0.45:
		return "storm_rain" if phase != "night" else "night_moon"
	match phase:
		"dawn":
			return "misty_morning"
		"dusk":
			return "golden_hour"
		"night":
			return "night_moon"
	return "misty_morning" if kind == "fog" else "day_clear"


## How much darker than its preset a moment should look (0..1): deep night, heavy storms.
static func extra_dark(sky: Dictionary) -> float:
	if bool(sky.get("indoors", false)):
		return 0.0
	var h := wrap_hour(float(sky.get("hour", 12.0)))
	var night := 0.0
	if h >= 22.0 or h < 4.0:
		night = 0.2
	var w: Dictionary = sky.get("weather", {})
	var storm := 0.15 * float(w.get("intensity", 0.0)) if String(w.get("kind", "")) == "storm" else 0.0
	return clampf(night + storm, 0.0, 0.35)
