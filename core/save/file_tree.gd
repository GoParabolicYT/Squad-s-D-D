class_name FileTree
extends RefCounted
## Folder helpers for the Vault: list, copy, size and remove whole folders. Symbolic links are never
## followed or copied, so a link inside a campaign folder can't pull outside files into a backup.


## Every file under `dir`, as paths relative to it ("journal/00000001.jsonl"), sorted. `skip(rel) -> bool`
## leaves out files and folders (folders are passed with a trailing "/").
static func files(dir: String, skip: Callable = Callable()) -> PackedStringArray:
	var out := PackedStringArray()
	_collect(_slash(dir), "", skip, out)
	out.sort()
	return out


static func size_of(dir: String) -> int:
	var total := 0
	var root := _slash(dir)
	for rel in files(root):
		var f := FileAccess.open(root + rel, FileAccess.READ)
		if f != null:
			total += f.get_length()
	return total


static func copy(src: String, dst: String, skip: Callable = Callable()) -> Result:
	var from := _slash(src)
	var to := _slash(dst)
	for rel in files(from, skip):
		var target := to + rel
		DirAccess.make_dir_recursive_absolute(target.get_base_dir())
		var err := DirAccess.copy_absolute(from + rel, target)
		if err != OK:
			return Result.fail(&"copy_failed", "Couldn't copy %s (%s). Check there's free disk space." % [rel, error_string(err)])
	return Result.success(to)


## Deletes a folder and everything in it. Only for Lantern's own temporary and trash folders.
static func remove(dir: String) -> Result:
	var root := _slash(dir)
	if not DirAccess.dir_exists_absolute(root):
		return Result.success()
	var d := DirAccess.open(root)
	if d == null:
		return Result.fail(&"remove_failed", "Couldn't remove %s." % root.trim_suffix("/").get_file())
	d.include_hidden = true
	for sub: String in d.get_directories():
		if d.is_link(sub):
			DirAccess.remove_absolute(root + sub)
		else:
			var r := remove(root + sub)
			if not r.ok:
				return r
	for f: String in d.get_files():
		DirAccess.remove_absolute(root + f)
	var err := DirAccess.remove_absolute(root.trim_suffix("/"))
	if err != OK:
		return Result.fail(&"remove_failed", "Couldn't remove %s (%s)." % [root.trim_suffix("/").get_file(), error_string(err)])
	return Result.success()


static func _collect(root: String, rel_dir: String, skip: Callable, out: PackedStringArray) -> void:
	var d := DirAccess.open(root + rel_dir)
	if d == null:
		return
	d.include_hidden = true
	for sub: String in d.get_directories():
		var rel := rel_dir + sub + "/"
		if d.is_link(sub) or (skip.is_valid() and bool(skip.call(rel))):
			continue
		_collect(root, rel, skip, out)
	for f: String in d.get_files():
		var rel := rel_dir + f
		if d.is_link(f) or (skip.is_valid() and bool(skip.call(rel))):
			continue
		out.append(rel)


static func _slash(dir: String) -> String:
	return dir if dir.ends_with("/") else dir + "/"
