class_name AtomicWriter
extends RefCounted
## Phase 2.2: whole-file writes that a crash can never leave half done, for bytes as well as text, and the
## clean-up after a crash. (AtomicFile does the same for text and stays as it is; this is its successor for
## the Vault, which also writes compressed snapshots and bundles.)
##
## A write goes to `<file>.tmp`, is flushed, then renamed over the file. On Windows, Godot's rename removes
## the old file and then moves the new one into place (two steps, tests/unit/test_vault_atomic.gd shows it
## replacing), so a crash can stop it at three points:
##   1. while writing the temp file: the old file is intact; the unfinished temp file is discarded;
##   2. after the temp file is complete: both exist; the temp file is the newer complete version;
##   3. after the old file is removed: only the complete temp file is left.
## recover() tells these apart with a validator (does the temp file hold a complete version?) and finishes
## or discards the write. Every reader in the Vault calls it before reading.
##
## Limit: Godot's flush() hands the data to the operating system but can't force it onto the disk, so a
## process crash or kill loses nothing, but a power cut in the last moments might.

const TMP := ".tmp"
const RENAME_TRIES := 4


static func write_bytes(path: String, bytes: PackedByteArray) -> Result:
	var dir := path.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir):
		var mk := DirAccess.make_dir_recursive_absolute(dir)
		if mk != OK:
			return Result.fail(&"no_folder", "Couldn't create the folder for %s (%s)." % [path.get_file(), error_string(mk)])
	var tmp := path + TMP
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return Result.fail(&"write_failed", "Couldn't save %s (%s). Check there's free disk space and the folder isn't read-only." % [path.get_file(), error_string(FileAccess.get_open_error())])
	f.store_buffer(bytes)
	f.flush()
	var written := f.get_length()
	f.close()
	if written != bytes.size():
		DirAccess.remove_absolute(tmp)
		return Result.fail(&"write_failed", "Couldn't finish saving %s (is the disk full?). The previous version is still there." % path.get_file())
	return replace(tmp, path)


static func write_text(path: String, text: String) -> Result:
	return write_bytes(path, text.to_utf8_buffer())


static func write_json(path: String, data: Variant, indent: String = "\t") -> Result:
	return write_text(path, JsonUtil.stringify(data, indent) + "\n")


## Renames `from` over `to`. Another program (antivirus, a sync client) can hold a file for a moment, so
## it tries a few times before giving up.
static func replace(from: String, to: String) -> Result:
	var err := OK
	for i in range(RENAME_TRIES):
		err = DirAccess.rename_absolute(from, to)
		if err == OK:
			return Result.success(to)
		OS.delay_msec(15 * (i + 1))
	return Result.fail(&"replace_failed", "Saved %s, but couldn't put it in place (%s). The previous version is still there." % [to.get_file(), error_string(err)])


## Finishes or discards a write a crash interrupted. `valid(bytes: PackedByteArray) -> bool` says whether
## the temp file holds a complete version. Returns "" (nothing to do), "promoted" (the complete temp file
## became the file) or "discarded" (an unfinished temp file was removed; the file itself is untouched).
static func recover(path: String, valid: Callable) -> String:
	var tmp := path + TMP
	if not FileAccess.file_exists(tmp):
		return ""
	var bytes := FileAccess.get_file_as_bytes(tmp)
	if bool(valid.call(bytes)):
		return "promoted" if replace(tmp, path).ok else ""
	DirAccess.remove_absolute(tmp)
	return "discarded"


## Validator for JSON files: a complete version parses as an object with a schema_version.
static func is_json_object(bytes: PackedByteArray) -> bool:
	if bytes.is_empty() or bytes[0] != 123:  # "{"
		return false
	var r := JsonUtil.parse_object(bytes.get_string_from_utf8())
	return r.ok and (r.value as Dictionary).has("schema_version")


## Reads a JSON object file, first finishing any interrupted write of it.
static func read_json(path: String) -> Result:
	recover(path, is_json_object)
	if not FileAccess.file_exists(path):
		return Result.fail(&"file_missing", "%s is missing." % path.get_file())
	var r := JsonUtil.parse_object(FileAccess.get_file_as_string(path))
	if not r.ok:
		return Result.fail(&"file_damaged", "%s is damaged and couldn't be read." % path.get_file())
	return r
