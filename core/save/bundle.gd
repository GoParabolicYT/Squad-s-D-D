class_name Bundle
extends RefCounted
## Phase 2.10: `.lantern` campaign bundles (a zip) for moving, sharing, archiving and backups.
##
## Export packs a campaign folder plus `lantern_bundle.json` (schema: core/save/schemas/bundle_manifest
## .schema.json): every file's size and SHA-256. Symbolic links, the LOCK, temp files and (unless asked)
## backups are left out.
##
## Import treats the file as hostile until proven otherwise. Before anything is unpacked it reads the zip's
## table of contents (ZipInspector) and refuses: paths that climb out (`..`), absolute paths, drive letters,
## backslashes, Windows device names, names outside a campaign's known folders, symbolic links, encrypted or
## zip64 entries, duplicate names, and anything over the size limits (core/save/data/vault_defaults.json).
## Files go into a fresh staging folder under names Lantern builds itself, and every checksum is verified.

const MANIFEST := "lantern_bundle.json"
const KIND := "lantern.bundle"
const EXT := ".lantern"
const TOP_FILES := ["campaign.json", "genesis.json", "branches.json", "checkpoints.json", "sessions.json", MANIFEST]
const TOP_DIRS := ["journal", "snapshots", "branches", "packs", "assets"]
const RESERVED := ["CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
	"LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"]
const FORBIDDEN_CHARS := "<>\"|?*"


## Which files of a campaign folder go into a bundle.
static func include(rel: String, with_backups: bool) -> bool:
	if rel == "LOCK" or rel.ends_with(AtomicWriter.TMP) or rel == MANIFEST:
		return false
	if rel.begins_with("backups/"):
		return with_backups
	return true


## Packs `campaign_dir` into `dest_path`. Value: {"path", "files", "bytes"}.
static func pack(campaign_dir: String, dest_path: String, now_ms: int, with_backups: bool = false) -> Result:
	var root := campaign_dir if campaign_dir.ends_with("/") else campaign_dir + "/"
	var m := AtomicWriter.read_json(root + "campaign.json")
	if not m.ok:
		return Result.fail(&"not_a_campaign", "That campaign's details (campaign.json) couldn't be read, so it wasn't exported.")
	var manifest: Dictionary = m.value
	var rels := FileTree.files(root, func(rel: String) -> bool: return not include(rel, with_backups))
	var dir := dest_path.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir) and DirAccess.make_dir_recursive_absolute(dir) != OK:
		return Result.fail(&"no_folder", "Couldn't create the folder %s." % dir)
	var tmp := dest_path + AtomicWriter.TMP
	if FileAccess.file_exists(tmp):
		DirAccess.remove_absolute(tmp)
	var zp := ZIPPacker.new()
	var err := zp.open(tmp)
	if err != OK:
		return Result.fail(&"write_failed", "Couldn't create %s (%s). Check the folder isn't read-only." % [dest_path.get_file(), error_string(err)])
	var listing: Array = []
	var total := 0
	for rel in rels:
		var bytes := FileAccess.get_file_as_bytes(root + rel)
		err = _add(zp, rel, bytes)
		if err != OK:
			zp.close()
			DirAccess.remove_absolute(tmp)
			return Result.fail(&"write_failed", "Couldn't write %s into the bundle (%s). Check there's free disk space." % [rel, error_string(err)])
		listing.append({"path": rel, "size": bytes.size(), "sha256": HashChain.sha256_bytes(bytes)})
		total += bytes.size()
	var info := {
		"kind": KIND, "schema_version": SaveMigrations.CURRENT, "campaign_id": String(manifest.get("id", "")),
		"name": String(manifest.get("name", "")), "exported": now_ms, "app_version": AppInfo.version(),
		"campaign_schema_version": int(manifest.get("schema_version", 0)), "files": listing,
	}
	err = _add(zp, MANIFEST, (JsonUtil.stringify(info, "\t") + "\n").to_utf8_buffer())
	zp.close()
	if err != OK:
		DirAccess.remove_absolute(tmp)
		return Result.fail(&"write_failed", "Couldn't finish %s (%s)." % [dest_path.get_file(), error_string(err)])
	var placed := AtomicWriter.replace(tmp, dest_path)
	if not placed.ok:
		return placed
	return Result.success({"path": dest_path, "files": rels.size(), "bytes": total})


static func _add(zp: ZIPPacker, rel: String, bytes: PackedByteArray) -> Error:
	var err := zp.start_file(rel)
	if err != OK:
		return err
	if not bytes.is_empty():
		err = zp.write_file(bytes)
	var closed := zp.close_file()
	return err if err != OK else closed


## Checks and unpacks `bundle_path` into `staging_dir` (which must not exist yet). On any problem nothing
## is left behind. Value: {"manifest": campaign.json's contents, "bundle": lantern_bundle.json's or {},
## "files", "bytes"}. `limits` overrides keys of vault_defaults.json's "bundle_limits".
static func unpack(bundle_path: String, staging_dir: String, limits: Dictionary = {}) -> Result:
	var lim := VaultDefaults.section("bundle_limits").merged(limits, true)
	var staging := staging_dir if staging_dir.ends_with("/") else staging_dir + "/"
	var checked := inspect(bundle_path, lim)
	if not checked.ok:
		return checked
	var entries: Array[Dictionary] = checked.value
	if DirAccess.dir_exists_absolute(staging):
		return Result.fail(&"exists", "Lantern's import folder is in use. Try again.")
	var r := _extract(bundle_path, staging, entries)
	if not r.ok:
		FileTree.remove(staging)
	return r


## The checks import makes before unpacking anything. Value: the file entries to extract.
static func inspect(bundle_path: String, lim: Dictionary) -> Result:
	var probe := FileAccess.open(bundle_path, FileAccess.READ)
	if probe == null:
		return Result.fail(&"unreadable", "Couldn't open that file (%s)." % error_string(FileAccess.get_open_error()))
	if probe.get_length() > int(lim["max_archive_bytes"]):
		return Result.fail(&"too_large", "That file is larger than Lantern accepts (%s)." % String.humanize_size(int(lim["max_archive_bytes"])))
	probe.close()
	var listed := ZipInspector.entries(bundle_path)
	if not listed.ok:
		return listed
	var all: Array[Dictionary] = listed.value
	if all.size() > int(lim["max_entries"]):
		return Result.fail(&"too_many_files", "That file holds more files (%d) than a campaign can." % all.size())
	var out: Array[Dictionary] = []
	var seen := {}
	var total := 0
	var has_manifest := false
	for e in all:
		var entry_name := String(e["name"])
		if bool(e["bad_name"]):
			return Result.fail(&"unsafe_path", "That file contains a file with an unreadable name, so it wasn't imported.")
		if bool(e["symlink"]):
			return Result.fail(&"unsafe_link", "That file contains a shortcut (a symbolic link: \"%s\"), which a campaign never has. It wasn't imported." % entry_name)
		var safe := safe_name(entry_name, int(lim["max_path_length"]), int(lim["max_depth"]))
		if not safe.ok:
			return safe
		if bool(e["dir"]):
			continue
		if bool(e["zip64"]) or int(e["size"]) > int(lim["max_entry_bytes"]):
			return Result.fail(&"too_large", "\"%s\" in that file is larger than Lantern accepts (%s), so nothing was imported." % [entry_name, String.humanize_size(int(lim["max_entry_bytes"]))])
		if int(e["flags"]) & 1:
			return Result.fail(&"encrypted", "That file is password-protected, which Lantern can't open.")
		total += int(e["size"])
		if total > int(lim["max_total_bytes"]):
			return Result.fail(&"too_large", "That campaign unpacks to more than Lantern accepts (%s), so nothing was imported." % String.humanize_size(int(lim["max_total_bytes"])))
		var key := entry_name.to_lower()
		if seen.has(key):
			return Result.fail(&"duplicate", "That file lists \"%s\" twice, so it wasn't imported." % entry_name)
		seen[key] = true
		has_manifest = has_manifest or entry_name == "campaign.json"
		out.append(e)
	if not has_manifest:
		return Result.fail(&"not_a_campaign", "That file isn't a Lantern campaign: it has no campaign.json.")
	return Result.success(out)


## Is `entry_name` a safe relative path inside a campaign folder? Plain-English failure when it isn't.
static func safe_name(entry_name: String, max_length: int = 240, max_depth: int = 12) -> Result:
	var bad := Result.fail(&"unsafe_path", "That file tries to write \"%s\", outside a campaign folder, so it wasn't imported." % entry_name.left(80))
	if entry_name.is_empty() or entry_name.length() > max_length:
		return bad
	if entry_name.begins_with("/") or entry_name.contains("\\") or entry_name.contains(":") or entry_name.begins_with("~"):
		return bad  # absolute paths, drive letters, UNC paths, backslashes and alternate streams
	var is_dir := entry_name.ends_with("/")
	var parts := entry_name.trim_suffix("/").split("/")
	if parts.size() > max_depth:
		return bad
	for part in parts:
		if part.is_empty() or part == "." or part == ".." or part.ends_with(".") or part.ends_with(" ") or part.begins_with(" "):
			return bad
		for i in range(part.length()):
			var c := part.unicode_at(i)
			if c < 32 or c == 127 or FORBIDDEN_CHARS.contains(part[i]):
				return bad
		if part.get_slice(".", 0).to_upper() in RESERVED:
			return bad
	if parts.size() == 1 and not is_dir:
		return Result.success() if parts[0] in TOP_FILES else bad
	return Result.success() if parts[0] in TOP_DIRS else bad


static func _extract(bundle_path: String, staging: String, entries: Array[Dictionary]) -> Result:
	var zr := ZIPReader.new()
	if zr.open(bundle_path) != OK:
		return Result.fail(&"damaged", "That file is damaged and couldn't be opened.")
	var names := {}
	for n: String in zr.get_files():
		if not n.ends_with("/"):
			names[n] = true
	var wanted := {}
	for e in entries:
		wanted[String(e["name"])] = true
	if names.size() != wanted.size() or not names.has_all(wanted.keys()):
		zr.close()
		return Result.fail(&"damaged", "That file's table of contents doesn't add up, so it wasn't imported.")
	if DirAccess.make_dir_recursive_absolute(staging) != OK:
		zr.close()
		return Result.fail(&"no_folder", "Couldn't make a folder to import into. Check there's free disk space.")
	var sums := {}
	var total := 0
	for e in entries:
		var rel := String(e["name"])
		var bytes := zr.read_file(rel)
		if bytes.size() != int(e["size"]):
			zr.close()
			return Result.fail(&"damaged", "\"%s\" in that file is damaged, so nothing was imported." % rel)
		var target := (staging + rel).simplify_path()
		if not target.begins_with(staging.simplify_path() + "/"):
			zr.close()
			return Result.fail(&"unsafe_path", "That file tries to write \"%s\", outside a campaign folder, so it wasn't imported." % rel)
		DirAccess.make_dir_recursive_absolute(target.get_base_dir())
		var f := FileAccess.open(target, FileAccess.WRITE)
		if f == null:
			zr.close()
			return Result.fail(&"write_failed", "Couldn't unpack \"%s\" (%s). Check there's free disk space." % [rel, error_string(FileAccess.get_open_error())])
		f.store_buffer(bytes)
		f.close()
		sums[rel] = HashChain.sha256_bytes(bytes)
		total += bytes.size()
	zr.close()
	var bundle_info := {}
	if sums.has(MANIFEST):
		var bm := JsonUtil.parse_object(FileAccess.get_file_as_string(staging + MANIFEST))
		if not bm.ok or String((bm.value as Dictionary).get("kind", "")) != KIND:
			return Result.fail(&"damaged", "That file's list of contents is damaged, so it wasn't imported.")
		bundle_info = bm.value
		for item: Variant in bundle_info.get("files", []):
			var it: Dictionary = item if item is Dictionary else {}
			var rel := String(it.get("path", ""))
			if not sums.has(rel) or String(sums[rel]) != String(it.get("sha256", "")):
				return Result.fail(&"damaged", "\"%s\" in that file is damaged or missing (its checksum doesn't match), so nothing was imported." % rel)
		DirAccess.remove_absolute(staging + MANIFEST)
	var m := AtomicWriter.read_json(staging + "campaign.json")
	if not m.ok or String((m.value as Dictionary).get("kind", "")) != CampaignManifest.KIND:
		return Result.fail(&"not_a_campaign", "That file isn't a Lantern campaign: its campaign.json can't be read.")
	return Result.success({"manifest": m.value, "bundle": bundle_info, "files": sums.size(), "bytes": total})
