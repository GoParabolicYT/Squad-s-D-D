class_name PlayerIdentity
extends RefCounted
## Who this install is: a private client id (so the DM's table recognises you when you reconnect), the
## name you join with, and the last table you joined (for "Rejoin"). Kept in identity.json in the user
## folder, so each `--profile` is a different person (run a host and a player on one PC).
##
## No account and no server: the id is made on this PC and only ever sent to tables you join.

const FILE := "identity.json"


static func client_id() -> String:
	var d := _read()
	var id := str(d.get("client_id", ""))
	if id.length() < 12:
		id = "c_" + Crypto.new().generate_random_bytes(10).hex_encode()
		d["client_id"] = id
		_write(d)
	return id


static func display_name() -> String:
	return str(_read().get("name", ""))


static func set_display_name(value: String) -> void:
	var d := _read()
	d["name"] = value.strip_edges().left(TableLobby.MAX_NAME)
	_write(d)


## The last join code that worked and the table's name, for a one-click rejoin. {} if none.
static func last_table() -> Dictionary:
	var v: Variant = _read().get("last_table", {})
	return v as Dictionary if v is Dictionary else {}


static func remember_table(code_text: String, table_name: String, resume: String) -> void:
	var d := _read()
	d["last_table"] = {"code": code_text, "name": table_name, "resume": resume, "at": int(Time.get_unix_time_from_system())}
	_write(d)


static func _path() -> String:
	return AppPaths.root() + FILE


static func _read() -> Dictionary:
	if not FileAccess.file_exists(_path()):
		return {}
	var r := JsonUtil.read_file(_path())
	return r.value as Dictionary if r.ok and r.value is Dictionary else {}


static func _write(d: Dictionary) -> void:
	var r := AtomicFile.write_json(_path(), d)
	if not r.ok:
		push_warning(r.message)
