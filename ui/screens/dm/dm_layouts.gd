class_name DmLayouts
extends RefCounted
## The command center's layouts (Phase 9.2): the built-in ones (ui/screens/dm/data/dm_layouts.json) and the
## DM's own, saved beside the settings (dm_layouts.json): {"version", "current": name, "last": layout,
## "saved": {name: layout}}. "last" is the layout as the DM left it, restored next time.

const FILE := "res://ui/screens/dm/data/dm_layouts.json"
const USER_FILE := "dm_layouts.json"
const MAX_SAVED := 24

static var _builtin: Dictionary = {}
static var _default := "Live"


## Built-in layouts by name.
static func builtin() -> Dictionary:
	if _builtin.is_empty():
		var r := JsonUtil.read_file(FILE)
		if r.ok and r.value is Dictionary:
			var d: Dictionary = r.value
			_builtin = d.get("layouts", {})
			_default = String(d.get("default", "Live"))
		if _builtin.is_empty():
			_builtin = {"Live": {"columns": [{"width": 1.0, "areas": [{"height": 1.0, "tabs": ["session", "notes", "codex"]}]}], "popped": []}}
	return _builtin


static func default_name() -> String:
	builtin()
	return _default if builtin().has(_default) else String(builtin().keys()[0])


static func user_path() -> String:
	return AppPaths.root() + USER_FILE


## The DM's saved layouts ({} parts when there's no file yet or it can't be read).
static func load_user(path: String = "") -> Dictionary:
	var p := path if not path.is_empty() else user_path()
	var out := {"version": 1, "current": "", "last": {}, "saved": {}}
	if not FileAccess.file_exists(p):
		return out
	var r := JsonUtil.read_file(p)
	if not r.ok or not (r.value is Dictionary):
		return out
	var d: Dictionary = r.value
	out["current"] = String(d.get("current", ""))
	out["last"] = d.get("last", {}) if is_layout(d.get("last")) else {}
	var saved: Dictionary = d.get("saved", {}) if d.get("saved") is Dictionary else {}
	var kept: Dictionary = out["saved"]
	for name: Variant in saved:
		if is_layout(saved[name]) and kept.size() < MAX_SAVED:
			kept[String(name).left(40)] = saved[name]
	return out


static func save_user(data: Dictionary, path: String = "") -> Result:
	return AtomicFile.write_json(path if not path.is_empty() else user_path(), data)


## A layout by name: the DM's own first, then the built-ins ({} if none).
static func find(name: String, user: Dictionary) -> Dictionary:
	var saved: Dictionary = user.get("saved", {})
	if saved.has(name):
		return saved[name]
	return builtin().get(name, {})


## Names for the menu: built-ins, then the DM's own.
static func names(user: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for n: Variant in builtin():
		out.append(String(n))
	for n: Variant in user.get("saved", {}):
		if not out.has(String(n)):
			out.append(String(n))
	return out


static func is_layout(raw: Variant) -> bool:
	return raw is Dictionary and (raw as Dictionary).get("columns") is Array and not ((raw as Dictionary)["columns"] as Array).is_empty()


## Every panel id a layout shows (docked or popped).
static func panel_ids(layout: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for c: Variant in layout.get("columns", []):
		for a: Variant in (c as Dictionary).get("areas", []):
			for t: Variant in (a as Dictionary).get("tabs", []):
				out.append(String(t))
	for p: Variant in layout.get("popped", []):
		out.append(String(p))
	return out
