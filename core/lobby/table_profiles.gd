class_name TableProfiles
extends RefCounted
## The DM's saved tables: a whole TableSetup kept on the DM's PC, so next week is "pick your table, Host".
## One JSON file per table in tables/ under the user folder, written atomically. Phase 2 moves these into
## full campaign files; the setup inside stays the same shape.

const DIR := "tables/"


## Saved tables, most recently used first: [{"id", "name", "session", "used_at"}].
static func list() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var dir := AppPaths.root() + DIR
	if not DirAccess.dir_exists_absolute(dir):
		return out
	for file in DirAccess.get_files_at(dir):
		if not file.ends_with(".json"):
			continue
		var r := JsonUtil.read_file(dir + file)
		if not r.ok or not (r.value is Dictionary):
			continue
		var d := r.value as Dictionary
		var setup: Variant = d.get("setup", {})
		if not (setup is Dictionary):
			continue
		out.append({"id": file.get_basename(), "name": str((setup as Dictionary).get("table/campaign_name", file.get_basename())),
			"session": int((setup as Dictionary).get("table/session_number", 0)), "used_at": int(d.get("used_at", 0))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["used_at"]) > int(b["used_at"]))
	return out


## Ok: the cleaned setup. Unknown or bad values fall back to defaults (and are listed in the message).
static func load_setup(id: String) -> Result:
	var r := JsonUtil.read_file(_path(id))
	if not r.ok or not (r.value is Dictionary):
		return Result.fail(&"unreadable", "That saved table couldn't be read.")
	var raw: Variant = (r.value as Dictionary).get("setup", {})
	var problems := PackedStringArray()
	var setup := TableSetup.clean(raw as Dictionary if raw is Dictionary else {}, problems)
	return Result.success(setup)


## Saves under `id` (made from the campaign name when empty). Ok: the id.
static func save(setup: Dictionary, id: String = "") -> Result:
	if id.is_empty():
		id = make_id(str(setup.get("table/campaign_name", "table")))
	var data := {"version": TableSetup.VERSION, "used_at": int(Time.get_unix_time_from_system()), "setup": setup}
	var secret := secret_of(id)
	if not secret.is_empty():
		data["secret"] = secret  # saving the setup never forgets the table's join secret
	var w := AtomicFile.write_json(_path(id), data)
	return Result.success(id) if w.ok else w


## The table's join secret (hex), kept beside its setup so friends' saved invites still work after the DM's
## app restarts (Net T4). "" when the table has none yet.
static func secret_of(id: String) -> String:
	if id.is_empty() or not FileAccess.file_exists(_path(id)):
		return ""
	var r := JsonUtil.read_file(_path(id))
	if not r.ok or not (r.value is Dictionary):
		return ""
	var hex := str((r.value as Dictionary).get("secret", ""))
	return hex if hex.length() % 2 == 0 and hex.is_valid_hex_number() else ""


static func keep_secret(id: String, secret_hex: String) -> bool:
	if id.is_empty() or not FileAccess.file_exists(_path(id)):
		return false
	var r := JsonUtil.read_file(_path(id))
	if not r.ok or not (r.value is Dictionary):
		return false
	var data := r.value as Dictionary
	data["secret"] = secret_hex
	return AtomicFile.write_json(_path(id), data).ok


static func delete(id: String) -> bool:
	return DirAccess.remove_absolute(_path(id)) == OK


## Letters, digits and _ only: safe in a file name.
static func make_slug(table_name: String) -> String:
	var base := ""
	for ch: String in table_name.to_lower():
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9"):
			base += ch
		elif not base.ends_with("_"):
			base += "_"
	base = base.strip_edges().trim_prefix("_").trim_suffix("_").left(40)
	return base if not base.is_empty() else "table"


## A file-safe id from a name, unique among the saved tables.
static func make_id(table_name: String) -> String:
	var base := make_slug(table_name)
	var id := base
	var n := 2
	while FileAccess.file_exists(_path(id)):
		id = "%s_%d" % [base, n]
		n += 1
	return id


static func _path(id: String) -> String:
	return AppPaths.root() + DIR + id + ".json"
