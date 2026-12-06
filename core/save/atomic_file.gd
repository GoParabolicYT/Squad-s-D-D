class_name AtomicFile
extends RefCounted
## Writes a file so a crash can never leave it half-written: write a temp file beside it, flush, then rename
## it over the target in one step. A reader sees either the old file or the new one, never a mix.
## Settings use it now; the Phase 2 journal and snapshots build on it.


static func write_text(path: String, text: String) -> Result:
	var dir := path.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir):
		var mk := DirAccess.make_dir_recursive_absolute(dir)
		if mk != OK:
			return Result.fail(&"no_folder", "Couldn't create the folder for %s (%s)." % [path.get_file(), error_string(mk)])
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return Result.fail(&"write_failed", "Couldn't save %s (%s). Check there's free disk space and the folder isn't read-only." % [path.get_file(), error_string(FileAccess.get_open_error())])
	f.store_string(text)
	f.flush()
	var write_err := f.get_error()
	f.close()
	if write_err != OK:
		DirAccess.remove_absolute(tmp)
		return Result.fail(&"write_failed", "Couldn't finish saving %s (%s). The previous version is still there." % [path.get_file(), error_string(write_err)])
	var err := DirAccess.rename_absolute(tmp, path)
	if err != OK:
		return Result.fail(&"replace_failed", "Saved %s, but couldn't put it in place (%s). The previous version is still there." % [path.get_file(), error_string(err)])
	return Result.success(path)


static func write_json(path: String, data: Variant, indent: String = "\t") -> Result:
	return write_text(path, JsonUtil.stringify(data, indent))


## Leftover temp files mean a write was interrupted. The target itself is still intact.
static func has_interrupted_write(path: String) -> bool:
	return FileAccess.file_exists(path + ".tmp")
