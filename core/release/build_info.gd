class_name BuildInfo
extends RefCounted
## Which build of Lantern this is: the stamp tools/release/publish_cycle.sh writes into the game it exports,
## res://build_info.json ({"version", "build", "commit"}). A copy run from the project has no stamp, and
## every answer here is "" there.
##
##   BuildInfo.build()   # "2026-12-06 04:28", or ""
##   BuildInfo.label()   # "build 2026-12-06 04:28 (a1b2c3d)", or "": for the menu, next to the version
##
## The stamp is read each time (it's tiny, and a static cache would outlive the tests). Whatever is in it is
## cleaned before it's shown: short, plain characters only.

const PATH := "res://build_info.json"
const MAX_LENGTH := 40
const _ALLOWED := "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 .:-_+()"


## {"version", "build", "commit"} (each "" when missing), or {} when there's no readable stamp.
static func read(path: String = PATH) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var json := JSON.new()  # parse(), not parse_string(): a damaged stamp is quietly no stamp, not a logged error
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not (json.data is Dictionary):
		return {}
	var v: Variant = json.data
	var out := {}
	for k: String in ["version", "build", "commit"]:
		var raw: Variant = (v as Dictionary).get(k, "")
		out[k] = clean(raw if raw is String else "")
	return out


## The build stamp ("2026-12-06 04:28"), or "".
static func build(path: String = PATH) -> String:
	return String(read(path).get("build", ""))


## The commit it was built from (short hash), or "".
static func commit(path: String = PATH) -> String:
	return String(read(path).get("commit", ""))


## "build 2026-12-06 04:28 (a1b2c3d)", "build 2026-12-06 04:28", or "" for an unstamped copy.
static func label(path: String = PATH) -> String:
	var info := read(path)
	var b := String(info.get("build", ""))
	if b.is_empty():
		return ""
	var c := String(info.get("commit", ""))
	return "build %s (%s)" % [b, c] if not c.is_empty() else "build %s" % b


## `text` with only plain characters, trimmed, at most MAX_LENGTH long.
static func clean(text: String) -> String:
	var out := ""
	for i in range(text.length()):
		if _ALLOWED.contains(text[i]):
			out += text[i]
	return out.strip_edges().left(MAX_LENGTH)
