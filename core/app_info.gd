class_name AppInfo
extends RefCounted
## Version facts shown in About, diagnostics and logs.

const ENGINE_PIN := "4.7.2"  # docs/adr/0001-pin-godot-4.7.2.md
const PHASE := "Phase 1 · Bedrock"


static func version() -> String:
	return String(ProjectSettings.get_setting("application/config/version", "0.0.0"))


static func engine_version() -> String:
	var v := Engine.get_version_info()
	return "%d.%d.%d-%s" % [int(v["major"]), int(v["minor"]), int(v["patch"]), String(v["status"])]


static func engine_matches_pin() -> bool:
	var v := Engine.get_version_info()
	return "%d.%d.%d" % [int(v["major"]), int(v["minor"]), int(v["patch"])] == ENGINE_PIN


static func summary() -> String:
	return "Lantern %s (%s) on Godot %s" % [version(), PHASE, engine_version()]
