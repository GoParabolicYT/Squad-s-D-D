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
	var stamp := BuildInfo.label()
	return "Lantern %s%s (%s) on Godot %s" % [version(), (" " + stamp) if not stamp.is_empty() else "", PHASE, engine_version()]


## This copy's build stamp (res://build_info.json, written by the publish cycle), "" for a development copy.
static func build() -> String:
	return BuildInfo.build()
