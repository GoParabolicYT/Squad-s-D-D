class_name SettingsSchema
extends RefCounted
## Every setting Lantern has: its default, its limits, and the words the Settings screen shows for it.
## The Settings screen is built from this list, so a new setting needs one entry here and one apply step
## in SettingsService. Values are checked here, so a hand-edited settings file can't break anything.
##
## Types: bool, float (min/max/step, shown as % when "percent"), choice (options + option_labels), key.

const FORMAT := 1


static func entries() -> Array[Dictionary]:
	return [
		# Display
		{"key": "display/ui_scale_auto", "section": "Display", "type": "bool", "default": true,
			"label": "Size text and buttons automatically",
			"help": "Lantern picks a comfortable size from your screen's resolution and Windows scaling."},
		{"key": "display/ui_scale", "section": "Display", "type": "float", "default": 1.0, "min": 0.75, "max": 2.0, "step": 0.05, "percent": true,
			"label": "Interface size",
			"help": "Makes all text and buttons bigger or smaller. Used when automatic sizing is off."},
		{"key": "display/window_mode", "section": "Display", "type": "choice", "default": "maximized",
			"options": ["windowed", "maximized", "fullscreen"], "option_labels": ["Window", "Maximized window", "Full screen"],
			"label": "Window", "help": "Full screen hides the taskbar. F11 switches at any time."},
		{"key": "display/vsync", "section": "Display", "type": "bool", "default": true,
			"label": "Match the monitor's refresh rate (V-Sync)",
			"help": "Stops the picture tearing when the camera moves. Leave it on unless the table feels sluggish."},
		{"key": "display/max_fps", "section": "Display", "type": "choice", "default": 0,
			"options": [0, 30, 60, 120, 144, 240], "option_labels": ["No limit", "30", "60", "120", "144", "240"],
			"label": "Frame rate limit", "help": "A lower limit keeps a laptop cooler and quieter."},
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
		# Controls
		{"key": "input/undo", "section": "Controls", "type": "key", "default": "Ctrl+Z",
			"label": "Undo", "help": "Takes back your last action (the DM can take back anyone's)."},
		{"key": "input/redo", "section": "Controls", "type": "key", "default": "Ctrl+Y",
			"label": "Redo", "help": "Puts back what you just undid."},
		{"key": "input/fullscreen", "section": "Controls", "type": "key", "default": "F11",
			"label": "Full screen on or off", "help": ""},
		{"key": "input/diagnostics", "section": "Controls", "type": "key", "default": "F3",
			"label": "Show performance and diagnostics", "help": "Frame rate, network traffic and a button to copy a report for bug reports."},
		# Accessibility
		{"key": "access/reduce_motion", "section": "Accessibility", "type": "bool", "default": false,
			"label": "Reduce motion", "help": "Turns off fades, slides and camera sweeps."},
		{"key": "access/high_contrast", "section": "Accessibility", "type": "bool", "default": false,
			"label": "High contrast", "help": "Brighter text and stronger outlines on panels and buttons."},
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
