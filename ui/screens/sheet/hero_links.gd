class_name HeroLinks
extends RefCounted
## Where the character screens get their SheetLink: the table's (through Store) while a table is open,
## otherwise this PC's own characters in a local CharacterSession, kept in user://characters/<id>/ with
## the Vault's CharacterLibrary (every save keeps the previous version).

static var _local: SheetLink = null
static var _library: CharacterLibrary = null


## The table's link when a table is open, else the local one.
static func current() -> SheetLink:
	if Store.is_open():
		var l := SheetLink.new()
		l.use_table()
		return l
	return local()


static func local() -> SheetLink:
	if _local == null:
		var s := CharacterSession.new("local", CommandContext.DM)
		_local = SheetLink.new()
		_local.use_session(s)
		_load_saved(s)
		_local.changed.connect(_on_local_changed)
	return _local


static func library() -> CharacterLibrary:
	if _library == null:
		_library = CharacterLibrary.new(AppPaths.characters_dir())
	return _library


static func _load_saved(s: CharacterSession) -> void:
	for entry: Dictionary in library().list():
		var r := library().load_character(String(entry["id"]))
		if not r.ok:
			continue
		var data: Variant = (r.value as Dictionary).get("data", {})
		if data is Dictionary and (data as Dictionary).has("sheet"):
			s.send(CharacterModule.CREATE, {"record": data, "new_id": String(entry["id"]), "owner": s.actor})


static func _on_local_changed(path: String) -> void:
	if not path.begins_with("heroes/characters/"):
		return
	var id := path.get_slice("/", 2)
	var rec := _local.record(id)
	if rec.is_empty():
		return
	var keep := rec.duplicate(true)
	(keep["meta"] as Dictionary).erase("audit")
	var r := library().save(id, CharacterOps.name_of(rec), keep, int(Time.get_unix_time_from_system() * 1000.0))
	if not r.ok:
		Log.warn("Couldn't save the character %s: %s" % [id, r.message])
