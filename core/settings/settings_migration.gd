class_name SettingsMigration
extends RefCounted
## Brings a settings file written by an older Lantern up to SettingsSchema.FORMAT. SettingsService runs it
## when it loads an older file and saves the result, so each step happens once. Pure: the stored values and
## the file's format in, the values to use out (tests/unit/test_settings_migration.gd).
##
## Format 2 (December 2026, the owner's new defaults). A file still holding an old default gets the new one;
## anything else the player chose stays:
## - display/max_fps: 0 (the old default, "No limit") becomes 60. The caps no longer offered move to the
##   nearest choice: 30 becomes 60; 144 and 240 become the monitor's own rate.
## - graphics/upscaler: "off" (the old default) becomes "quality" (FSR 2.2 Quality).
##
## Format 3 (2026-12-06 evening, the owner's low defaults: friends on older CPUs had poor frame rates).
## A file still holding a format 2 default gets the new one: base quality "high" becomes "low",
## post-processing "high" becomes "low", FSR "quality" becomes "balanced". Anything else stays.

## Old frame caps -> what they become in format 2.
const FPS_TO_2: Dictionary[int, int] = {0: 60, 30: 60, 144: SettingsSchema.FPS_MONITOR, 240: SettingsSchema.FPS_MONITOR}


static func migrate(stored: Dictionary, from_format: int) -> Dictionary:
	var out := stored.duplicate()
	if from_format < 2:
		var fps: Variant = out.get("display/max_fps")
		if (fps is int or fps is float) and FPS_TO_2.has(int(fps)):
			out["display/max_fps"] = FPS_TO_2[int(fps)]
		if out.get("graphics/upscaler") is String and String(out["graphics/upscaler"]) == "off":
			out["graphics/upscaler"] = "quality"
	if from_format < 3:
		for pair: Array in [["graphics/quality", "high", "low"], ["graphics/post", "high", "low"],
				["graphics/upscaler", "quality", "balanced"]]:
			if out.get(pair[0]) is String and String(out[pair[0]]) == pair[1]:
				out[pair[0]] = pair[2]
	return out
