class_name CampaignFiles
extends RefCounted
## Where the DM's private campaign files are on this PC (MASTER_PLAN §7, ADR 0007).
##
## The installer everyone gets never holds campaign/ (tools/release/build.ps1 proves it), so the DM's copy of
## Lantern gets the files from a DM campaign pack (.lanterndm, ui/screens/vault/dm_pack_import.gd), which
## unpacks into <user folder>/campaign/. Every reader of campaign data resolves a file the same way:
##   1. <user folder>/campaign/<rel> (AppPaths.root(), so a --profile has its own), then
##   2. res://campaign/<rel> (the git-ignored folder on a development PC; never in an exported build).
## Nothing here prints or logs a file name.

const FOLDER := "campaign/"
const DEV_ROOT := "res://"


## The DM pack's folder on this PC (it may not exist yet).
static func user_dir() -> String:
	return AppPaths.root() + FOLDER


## The development copy (res://campaign/), which exported builds never have.
static func dev_dir() -> String:
	return DEV_ROOT + FOLDER


## The path to read `rel` (e.g. "iknoxia_secrets.json") from: the user folder's copy, else the development
## copy, else the user folder's path where a DM pack would put it (so a path worked out before the DM loads a
## pack still finds the file afterwards). Callers check FileAccess.file_exists as usual. "" for a bad `rel`.
static func path(rel: String) -> String:
	return resolve(rel, user_dir(), dev_dir())


## Like path(), but "" when neither copy exists.
static func find(rel: String) -> String:
	var p := path(rel)
	return p if not p.is_empty() and FileAccess.file_exists(p) else ""


## Is there a copy of `rel` in either place?
static func exists(rel: String) -> bool:
	return not find(rel).is_empty()


## Has a DM pack been loaded on this PC (the user folder has campaign files)?
static func has_pack() -> bool:
	var dir := user_dir()
	return DirAccess.dir_exists_absolute(dir) and (DirAccess.get_files_at(dir).size() > 0 or DirAccess.get_directories_at(dir).size() > 0)


## The resolver itself, with the two folders given (tests use temporary ones).
static func resolve(rel: String, user_folder: String, dev_folder: String) -> String:
	var clean := clean_rel(rel)
	if clean.is_empty():
		return ""
	var mine := _slash(user_folder) + clean
	if FileAccess.file_exists(mine):
		return mine
	var dev := _slash(dev_folder) + clean
	if FileAccess.file_exists(dev):
		return dev
	return mine


## `rel` as a plain relative path inside campaign/: a leading "campaign/" or "res://campaign/" is dropped,
## backslashes become slashes, and anything that could climb out ("..", absolute paths, drive letters) gives "".
static func clean_rel(rel: String) -> String:
	var r := rel.strip_edges().replace("\\", "/")
	r = r.trim_prefix(DEV_ROOT).trim_prefix(FOLDER)
	if r.is_empty() or r.begins_with("/") or r.contains(":") or r.ends_with("/"):
		return ""
	for part in r.split("/"):
		if part.is_empty() or part == "." or part == "..":
			return ""
	return r


static func _slash(dir: String) -> String:
	return dir if dir.ends_with("/") else dir + "/"
