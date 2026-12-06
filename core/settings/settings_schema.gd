class_name SettingsSchema
extends RefCounted
## Every setting Lantern has: its default, its limits, and the words the Settings screen shows for it.
## The Settings screen is built from this list, so a new setting needs one entry here and one apply step
## in SettingsService. Values are checked here, so a hand-edited settings file can't break anything.
##
## Types: bool, float (min/max/step, shown as % when "percent"), choice (options + option_labels), key.
##
## The keyboard shortcuts (the Controls section) are data: core/settings/data/controls.json, one entry per
## input action, grouped as the Settings screen shows them. A new shortcut is one line there, and the code
## that listens for it asks for its action ("input/undo" is the action "lantern_undo").

## The settings file's format. 2 (December 2026): FSR 2.2 Quality, 60 fps cap. 3 (2026-12-06 evening): the
## owner's low defaults for the group's PCs (base quality Low, post-processing Low, FSR Balanced);
## SettingsMigration brings older files up to it once.
const FORMAT := 3
## display/max_fps values that aren't a number of frames.
const FPS_MONITOR := -1  # the monitor's own refresh rate (GraphicsService reads it, and again on a screen change)
const FPS_UNLOCKED := 0
const CONTROLS_FILE := "res://core/settings/data/controls.json"

static var _controls: Array[Dictionary] = []


static func entries() -> Array[Dictionary]:
	var out := _general()
	out.append_array(controls())
	out.append_array(_accessibility())
	return out


## Every keyboard shortcut (loaded once): "key" entries in the Controls section, each with its "group",
## its input "action" and the "also" keys that always do the same thing.
static func controls() -> Array[Dictionary]:
	if not _controls.is_empty():
		return _controls
	var r := JsonUtil.read_file(CONTROLS_FILE)
	if not r.ok or not r.value is Dictionary:
		push_error("Settings: the shortcuts couldn't be read (%s)." % (r.message if not r.ok else "not an object"))
		return _controls
	for g: Variant in (r.value as Dictionary).get("groups", []):
		var group := g as Dictionary
		for a: Variant in group.get("actions", []):
			var d := a as Dictionary
			var key := String(d["key"])
			var also := PackedStringArray()
			for extra: Variant in d.get("also", []):
				also.append(str(extra))
			_controls.append({"key": key, "section": "Controls", "group": String(group["name"]), "type": "key",
				"default": String(d["default"]), "label": String(d["label"]), "help": String(d.get("help", "")),
				"action": StringName("lantern_" + key.get_slice("/", 1)), "also": also})
	return _controls


## Setting key -> input action, for every shortcut ("input/undo" -> &"lantern_undo").
static func actions() -> Dictionary:
	var out := {}
	for e in controls():
		out[e["key"]] = e["action"]
	return out


static func _general() -> Array[Dictionary]:
	return [
		# Display
		{"key": "display/ui_scale_auto", "section": "Display", "type": "bool", "default": true,
			"label": "Size text and buttons automatically",
			"help": "Lantern picks a comfortable size from your screen's resolution and Windows scaling."},
		{"key": "display/ui_scale", "section": "Display", "type": "float", "default": 1.0, "min": 0.75, "max": 2.0, "step": 0.05, "percent": true,
			"label": "Interface size",
			"help": "Makes all text and buttons bigger or smaller. Used when automatic sizing is off."},
		{"key": "display/vsync", "section": "Display", "type": "bool", "default": true,
			"label": "Match the monitor's refresh rate (V-Sync)",
			"help": "Stops the picture tearing when the camera moves. Leave it on unless the table feels sluggish."},
		{"key": "display/max_fps", "section": "Display", "type": "choice", "default": 60,
			"options": [60, 120, FPS_MONITOR, FPS_UNLOCKED], "option_labels": ["60", "120", "Monitor rate", "Unlocked"],
			"label": "Frame rate limit",
			"help": "60 is smooth for a tabletop and keeps a laptop cooler and quieter. Monitor rate matches your screen (144 Hz, say). Unlocked draws as fast as it can, but V-Sync still holds it to your monitor's rate while it's on."},
		# Graphics (the Settings screen draws this section itself: see SettingsGraphicsTab; GraphicsService applies it)
		{"key": "display/window_mode", "section": "Graphics", "type": "choice", "default": "borderless",
			"options": ["windowed", "borderless", "exclusive"], "option_labels": ["Windowed", "Windowed full screen", "Exclusive full screen"],
			"aliases": {"maximized": "windowed", "fullscreen": "borderless"},  # values written by earlier versions
			"label": "Display mode",
			"help": "Windowed full screen fills the screen and still lets you Alt+Tab to Discord instantly. Exclusive full screen can have a little less input lag. F11 switches at any time."},
		{"key": "display/resolution", "section": "Graphics", "type": "choice", "default": "auto",
			"options": ["auto", "720p", "900p", "1080p", "1440p", "2160p"], "option_labels": ["Match my monitor", "720p (1280 x 720)", "900p (1600 x 900)", "1080p", "1440p", "4K"],
			"label": "Resolution",
			"help": "In a window this is the window's size. In full screen the 3D table renders at this resolution and is scaled to your screen, while text and menus stay sharp."},
		{"key": "display/menu_background", "section": "Graphics", "type": "choice", "default": "auto",
			"options": ["auto", "cabin", "sky"], "option_labels": ["Automatic (3D cabin, 2D sky on Low)", "3D cabin", "2D night sky"],
			"label": "Main menu background",
			"help": "What the main menu shows behind it. The 3D cabin is a firelit room your group sits down in, and Host and Join carry you to its table. The 2D night sky is much lighter for slower PCs. Automatic shows the cabin unless Base quality is Low."},
		{"key": "graphics/upscaler", "section": "Graphics", "type": "choice", "default": "balanced",
			"options": ["off", "ultra_quality", "quality", "balanced", "performance"],
			"option_labels": ["Off", "Ultra quality", "Quality", "Medium", "Low"],
			"label": "AMD FSR 2.2 upscaling",
			"help": "Renders the 3D table at a lower resolution and rebuilds a sharp image from several frames. Lower settings run faster but look softer. FSR does its own anti-aliasing, so MSAA turns off."},
		{"key": "graphics/msaa", "section": "Graphics", "type": "choice", "default": 8,
			"options": [8, 4], "option_labels": ["8×", "4×"],
			"label": "Anti-aliasing (MSAA)",
			"help": "Smooths jagged edges on tokens and walls. Available when FSR is off. 4× is faster."},
		{"key": "graphics/post", "section": "Graphics", "type": "choice", "default": "low",
			"options": ["high", "low", "off"], "option_labels": ["High", "Low", "Off"],
			"label": "Post-processing",
			"help": "Glow, ambient shadows in corners, bounce light, reflections, volumetric fog, depth of field, heat shimmer, god rays and the colour grade. Low dials them all back a lot. Off removes them completely."},
		{"key": "graphics/quality", "section": "Graphics", "type": "choice", "default": "low",
			"options": ["high", "medium", "low"], "option_labels": ["High", "Medium", "Low"],
			"label": "Base quality",
			"help": "Shadows, texture sharpness, detail at a distance and particles. Each step down cuts about 30 % to help slower PCs."},
		{"key": "graphics/cinematic_bars", "section": "Graphics", "type": "bool", "default": true,
			"label": "Cinematic bars",
			"help": "Thin black bars above and below the 3D table and world on screens narrower than 21:9. Lantern draws only the widescreen band between them and spends the pixels it saves on a sharper picture, so it costs nothing."},
		{"key": "graphics/vfx", "section": "Graphics", "type": "bool", "default": true,
			"label": "Spell and attack effects",
			"help": "Fire, lightning, blasts and their shockwaves when someone casts, hits or explodes something. Off keeps the table calm; every roll and result still shows."},
		# Audio
		{"key": "audio/master", "section": "Audio", "type": "float", "default": 0.8, "min": 0.0, "max": 1.0, "step": 0.05, "percent": true,
			"label": "Overall volume", "help": "Everything Lantern plays. Voice chat stays in Discord."},
		{"key": "audio/music", "section": "Audio", "type": "float", "default": 0.6, "min": 0.0, "max": 1.0, "step": 0.05, "percent": true,
			"label": "Music", "help": "Background music the DM plays."},
		{"key": "audio/ambience", "section": "Audio", "type": "float", "default": 0.6, "min": 0.0, "max": 1.0, "step": 0.05, "percent": true,
			"label": "Ambience", "help": "Rain, taverns, campfires: the sound of the place you're in."},
		{"key": "audio/effects", "section": "Audio", "type": "float", "default": 0.8, "min": 0.0, "max": 1.0, "step": 0.05, "percent": true,
			"label": "Effects", "help": "Dice, spells, doors and footsteps."},
		{"key": "audio/interface", "section": "Audio", "type": "float", "default": 0.6, "min": 0.0, "max": 1.0, "step": 0.05, "percent": true,
			"label": "Interface", "help": "Clicks and notification sounds."},
	]


static func _accessibility() -> Array[Dictionary]:
	return [
		{"key": "access/reduce_motion", "section": "Accessibility", "type": "bool", "default": false,
			"label": "Reduce motion", "help": "Turns off fades, slides and camera sweeps."},
		{"key": "access/high_contrast", "section": "Accessibility", "type": "bool", "default": false,
			"label": "High contrast", "help": "Brighter text and stronger outlines on panels and buttons."},
		{"key": "access/reduce_flashes", "section": "Accessibility", "type": "bool", "default": false,
			"label": "Fewer bright flashes", "help": "Lightning, explosions and critical hits flash less."},
	]


static func sections() -> PackedStringArray:
	var out := PackedStringArray()
	for e in entries():
		var s := String(e["section"])
		if not out.has(s):
			out.append(s)
	return out


static func entry(key: String) -> Dictionary:
	for e in entries():
		if String(e["key"]) == key:
			return e
	return {}


static func defaults() -> Dictionary:
	var out := {}
	for e in entries():
		out[e["key"]] = e["default"]
	return out


## Checks a value for `key`. Result.value is the value to store: numbers are clamped and snapped,
## so a hand-edited 250% interface size becomes 200% instead of an error.
static func check(key: String, value: Variant) -> Result:
	var e := entry(key)
	if e.is_empty():
		return Result.fail(&"unknown_setting", "There's no setting called \"%s\"." % key)
	match String(e["type"]):
		"bool":
			if value is bool:
				return Result.success(value)
			return Result.fail(&"bad_value", "%s should be on or off." % e["label"])
		"float":
			if not (value is float or value is int) or not is_finite(float(value)):
				return Result.fail(&"bad_value", "%s should be a number." % e["label"])
			var v := snappedf(clampf(float(value), float(e["min"]), float(e["max"])), float(e["step"]))
			return Result.success(("%.4f" % v).to_float())  # 0.6, not 0.6000000000000001
		"choice":
			var options: Array = e["options"]
			var wanted: Variant = JsonUtil.restore_ints(value)
			var aliases: Dictionary = e.get("aliases", {})
			if wanted is String and aliases.has(wanted):
				wanted = aliases[wanted]
			for o: Variant in options:
				if typeof(o) == typeof(wanted) and o == wanted:
					return Result.success(o)
			return Result.fail(&"bad_value", "%s can't be \"%s\"." % [e["label"], str(value)])
		"key":
			var parsed := KeyCombo.parse(str(value))
			if not parsed.ok:
				return parsed
			return Result.success(KeyCombo.describe(parsed.value))
	return Result.fail(&"bad_schema", "Setting %s has an unknown type." % key)


## The interface size Lantern would pick by itself for a screen.
static func auto_ui_scale(dpi: int, screen_height: int) -> float:
	var by_dpi := dpi / 96.0 if dpi > 0 else 1.0
	var by_size := screen_height / 1440.0
	return clampf(snappedf(maxf(by_dpi, by_size), 0.05), 1.0, 2.0)


## The smallest room, in interface pixels, that every screen is laid out for.
const MIN_ROOM := Vector2(1280, 720)


## The automatic size made to fit the window: never so large that the interface has less than MIN_ROOM.
## (A 4K monitor's 150% in a 1366 × 768 window would push buttons off the bottom.) Rounded down to 5 %.
static func fit_ui_scale(scale: float, window: Vector2i) -> float:
	if window.x <= 0 or window.y <= 0:
		return scale
	var room := minf(window.x / MIN_ROOM.x, window.y / MIN_ROOM.y)
	return clampf(minf(scale, floorf(room * 20.0 + 0.0001) / 20.0), 0.75, 2.0)
