class_name VaultDefaults
extends RefCounted
## The Vault's tunable numbers (journal segment size, snapshot cadence, backup interval and retention,
## bundle size limits), read once from res://core/save/data/vault_defaults.json so they live in one place
## (schema: core/save/schemas/vault_defaults.schema.json).
##
## Anything missing or of the wrong type in that file falls back to BUILT_IN, so a bad edit can never stop
## the app from saving.

const PATH := "res://core/save/data/vault_defaults.json"
const BUILT_IN := {
	"journal": {"events_per_segment": 2000, "history_for_undo": 200},
	"snapshots": {"every_events": 1000, "keep_recent": 10},
	"backups": {"every_minutes": 60, "keep": 30, "at_session_end": true},
	"bundle_limits": {
		"max_archive_bytes": 4294967295, "max_entry_bytes": 536870912, "max_total_bytes": 4294967296,
		"max_entries": 100000, "max_path_length": 240, "max_depth": 12,
	},
	"trash": {"keep_days": 30},
}

static var _cache: Dictionary = {}


## Every section, file values over the built-in ones.
static func all() -> Dictionary:
	if _cache.is_empty():
		_cache = merge(BUILT_IN, _read_file())
	return _cache


static func section(name: String) -> Dictionary:
	var s: Variant = all().get(name, {})
	return (s as Dictionary).duplicate(true) if s is Dictionary else {}


## A whole number from a section, e.g. VaultDefaults.number("snapshots", "every_events").
static func number(section_name: String, key: String) -> int:
	var s: Dictionary = all().get(section_name, {})
	return int(s.get(key, 0))


static func flag(section_name: String, key: String) -> bool:
	var s: Dictionary = all().get(section_name, {})
	return bool(s.get(key, false))


## `base` with each known key replaced by `over`'s value when that has the same type (ints stay ints, and a
## positive number can't be replaced by zero or less).
static func merge(base: Dictionary, over: Dictionary) -> Dictionary:
	var out: Dictionary = base.duplicate(true)
	for sec: String in base:
		var b: Dictionary = base[sec]
		var o: Variant = over.get(sec, {})
		if not (o is Dictionary):
			continue
		var od: Dictionary = o
		var target: Dictionary = out[sec]
		for key: String in b:
			if not od.has(key) or typeof(od[key]) != typeof(b[key]):
				continue
			if od[key] is int and int(od[key]) <= 0:
				continue
			target[key] = od[key]
	return out


static func _read_file() -> Dictionary:
	if not FileAccess.file_exists(PATH):
		return {}
	var r := JsonUtil.parse_object(FileAccess.get_file_as_string(PATH))
	return r.value if r.ok else {}
