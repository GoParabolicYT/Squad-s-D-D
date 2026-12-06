class_name JsonUtil
extends RefCounted
## JSON helpers for saves, settings and network messages (ADR 0005).
##
## Godot parses every JSON number as a float: a level 3 comes back as 3.0, and integers past 2^53 lose
## digits. parse() turns whole numbers back into ints. Keep ids and other huge numbers as strings.

const MAX_SAFE_INT := 9007199254740992.0  # 2^53: larger whole floats are no longer exact


static func parse(text: String) -> Result:
	var json := JSON.new()
	var err := json.parse(text)
	if err != OK:
		return Result.fail(&"json_invalid", "This data isn't valid JSON (line %d: %s)." % [json.get_error_line() + 1, json.get_error_message()])
	return Result.success(restore_ints(json.data))


## parse(), but the top level must be an object (a Dictionary).
static func parse_object(text: String) -> Result:
	var r := parse(text)
	if r.ok and not (r.value is Dictionary):
		return Result.fail(&"json_not_object", "This data should be a JSON object ({...}).")
	return r


## Whole-number floats become ints, recursively. Other values are returned as they are.
static func restore_ints(v: Variant) -> Variant:
	match typeof(v):
		TYPE_FLOAT:
			var f: float = v
			if is_finite(f) and f == floorf(f) and absf(f) <= MAX_SAFE_INT:
				return int(f)
			return f
		TYPE_DICTIONARY:
			var d: Dictionary = v
			var out := {}
			for k: Variant in d:
				out[k] = restore_ints(d[k])
			return out
		TYPE_ARRAY:
			var a: Array = v
			var out_a := []
			for item: Variant in a:
				out_a.append(restore_ints(item))
			return out_a
	return v


## Sorted keys, so the same data always gives the same text (stable diffs; hashes in Phase 2).
static func stringify(v: Variant, indent: String = "") -> String:
	return JSON.stringify(v, indent, true)


## A deep copy that only keeps JSON types, as the data would look after a save and load.
static func round_trip(v: Variant) -> Variant:
	return parse(stringify(v)).value


static func read_file(path: String) -> Result:
	if not FileAccess.file_exists(path):
		return Result.fail(&"file_missing", "%s doesn't exist yet." % path.get_file())
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty() and FileAccess.get_open_error() != OK:
		return Result.fail(&"file_unreadable", "Couldn't read %s (%s)." % [path.get_file(), error_string(FileAccess.get_open_error())])
	return parse(text)
