class_name HomebrewPack
extends RefCounted
## Homebrew packs on disk (Phase 4.10): user://[profiles/<p>/]homebrew/<pack-id>/ with a manifest and one file
## per content type. They load after the SRD (load_order 100, depends on srd51), so an entry with an SRD id
## replaces the SRD version for the whole table.
##
## API:
##   HomebrewPack.root_dir()                         -> the homebrew folder for this profile
##   HomebrewPack.pack_dirs()                        -> every homebrew pack folder (for ContentLibrary.load_dirs)
##   HomebrewPack.default_manifest(id, name)         -> a manifest Dictionary
##   HomebrewPack.save_entry(pack_id, type, entry, library) -> Result: validated, written atomically
##   HomebrewPack.remove_entry(pack_id, type, id)    -> Result
##   HomebrewPack.duplicate_entry(entry, existing_ids) -> a copy with a fresh "<id>_homebrew" id and "(Homebrew)" name

const DEFAULT_PACK := "homebrew"


static func root_dir() -> String:
	return AppPaths.root() + "homebrew/"


static func pack_dir(pack_id: String) -> String:
	return root_dir() + pack_id


static func pack_dirs() -> PackedStringArray:
	var out := PackedStringArray()
	var root := root_dir()
	if not DirAccess.dir_exists_absolute(root):
		return out
	var names := Array(DirAccess.get_directories_at(root))
	names.sort()
	for d: String in names:
		if FileAccess.file_exists(root.path_join(d).path_join(ContentLibrary.MANIFEST)):
			out.append(root.path_join(d))
	return out


static func default_manifest(id: String = DEFAULT_PACK, name: String = "My homebrew") -> Dictionary:
	return {"id": id, "name": name, "version": "1.0.0", "license": "Homebrew (private to this table)", "depends": ["srd51"],
		"load_order": 100, "ruleset": "any", "schema_version": 1, "description": "Made in Lantern's homebrew editor."}


## A copy ready for "duplicate & modify": new id and name, so it doesn't silently replace the original.
## Keep the original id instead to deliberately override it.
static func duplicate_entry(entry: Dictionary, existing_ids: PackedStringArray = PackedStringArray()) -> Dictionary:
	var out := entry.duplicate(true)
	var base := String(entry.get("id", "entry")) + "_homebrew"
	var id := base
	var n := 2
	while existing_ids.has(id):
		id = "%s_%d" % [base, n]
		n += 1
	out["id"] = id
	out["name"] = "%s (Homebrew)" % String(entry.get("name", "Entry"))
	return out


## Validates `entry` against its schema (through `library`) and writes it into the pack's <type>.json,
## replacing an entry with the same id. Creates the pack (and its manifest) the first time.
static func save_entry(pack_id: String, type: String, entry: Dictionary, library: ContentLibrary) -> Result:
	var problems := library.check_entry(type, entry)
	if not problems.is_empty():
		return Result.fail(&"invalid", "Fix these first: %s" % " ".join(problems), {"problems": problems})
	var dir := pack_dir(pack_id)
	if DirAccess.make_dir_recursive_absolute(dir) != OK and not DirAccess.dir_exists_absolute(dir):
		return Result.fail(&"no_folder", "Couldn't create the homebrew folder. Check that the disk isn't full or read-only.")
	var mpath := dir.path_join(ContentLibrary.MANIFEST)
	if not FileAccess.file_exists(mpath):
		var w := AtomicFile.write_json(mpath, default_manifest(pack_id, "My homebrew" if pack_id == DEFAULT_PACK else pack_id.capitalize()))
		if not w.ok:
			return w
	var fpath := dir.path_join("%s.json" % type)
	var data := {"type": type, "entries": []}
	if FileAccess.file_exists(fpath):
		var r := JsonUtil.read_file(fpath)
		if r.ok and r.value is Dictionary and String((r.value as Dictionary).get("type", "")) == type:
			data = r.value
	var entries: Array = data.get("entries", [])
	var replaced := false
	for i in range(entries.size()):
		if entries[i] is Dictionary and String((entries[i] as Dictionary).get("id", "")) == String(entry["id"]):
			entries[i] = entry.duplicate(true)
			replaced = true
	if not replaced:
		entries.append(entry.duplicate(true))
	data["entries"] = entries
	var write := AtomicFile.write_json(fpath, data, "  ")
	if not write.ok:
		return write
	return Result.success({"path": fpath, "replaced": replaced})


static func remove_entry(pack_id: String, type: String, id: String) -> Result:
	var fpath := pack_dir(pack_id).path_join("%s.json" % type)
	var r := JsonUtil.read_file(fpath)
	if not r.ok or not (r.value is Dictionary):
		return Result.fail(&"missing", "That homebrew entry wasn't found.")
	var data: Dictionary = r.value
	var kept: Array = []
	for e: Variant in data.get("entries", []):
		if not (e is Dictionary and String((e as Dictionary).get("id", "")) == id):
			kept.append(e)
	data["entries"] = kept
	return AtomicFile.write_json(fpath, data, "  ")
