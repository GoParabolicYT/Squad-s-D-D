class_name DmPack
extends RefCounted
## The DM campaign pack (.lanterndm): how the DM's private campaign files reach the DM's own copy of Lantern,
## since the installer everyone gets never holds them. tools/release/make_dm_pack.py makes one; the DM loads
## it from the Campaigns screen (ui/screens/vault/dm_pack_import.gd) and it unpacks into
## <user folder>/campaign/, where CampaignFiles finds it.
##
## A pack is a zip with one top folder, campaign/, and a manifest (lantern_dm_pack.json: kind, format, and
## every file's size and SHA-256). It is treated as hostile until proven otherwise: before anything is
## unpacked, its table of contents (ZipInspector) is checked for files outside campaign/, paths that climb
## out (".."), absolute paths, drive letters, backslashes, device names, symbolic links, encryption, zip64,
## duplicates and the size limits below. Files go into a fresh staging folder, every checksum is verified,
## and only then is the staging folder swapped in; the old folder is kept as campaign.previous/.
##
## Messages never name a file: the names themselves are the DM's secrets. Counts and sizes only.

const EXT := ".lanterndm"
const KIND := "lantern.dm_pack"
const FORMAT := 1
const MANIFEST := "lantern_dm_pack.json"
const TOP := "campaign/"
const INCOMING_SUFFIX := ".incoming"
const PREVIOUS_SUFFIX := ".previous"
## Keep in step with tools/release/make_dm_pack.py.
const LIMITS := {
	"max_archive_bytes": 2_000_000_000,
	"max_total_bytes": 1_900_000_000,
	"max_entry_bytes": 1_000_000_000,
	"max_entries": 20_000,
	"max_path_length": 240,
	"max_depth": 12,
	"max_manifest_bytes": 16_000_000,
}
const RESERVED := ["CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
	"LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"]
const FORBIDDEN_CHARS := "<>\"|?*"
const METHODS := [0, 8]  # stored, deflate


## Checks a pack without unpacking anything. Value: {"entries": the campaign files' central-directory entries,
## "count", "bytes"}. `limits` overrides keys of LIMITS (tests).
static func inspect(pack_path: String, limits: Dictionary = {}) -> Result:
	var lim := LIMITS.merged(limits, true)
	var probe := FileAccess.open(pack_path, FileAccess.READ)
	if probe == null:
		return Result.fail(&"unreadable", "Couldn't open that file (%s)." % error_string(FileAccess.get_open_error()))
	var length := probe.get_length()
	probe.close()
	if length > int(lim["max_archive_bytes"]):
		return Result.fail(&"too_large", "That DM pack is larger than Lantern accepts (%s), so nothing was loaded." % String.humanize_size(int(lim["max_archive_bytes"])))
	var listed := ZipInspector.entries(pack_path)
	if not listed.ok:
		match listed.code:
			&"too_large":
				return Result.fail(&"too_large", "That DM pack is larger than Lantern accepts, so nothing was loaded.")
			&"damaged":
				return Result.fail(&"damaged", "That DM pack is damaged (its table of contents is broken), so nothing was loaded. Ask for a fresh copy.")
			&"unreadable":
				return listed
		return Result.fail(&"not_a_pack", "That file isn't a Lantern DM campaign pack (%s)." % EXT)
	var all: Array[Dictionary] = listed.value
	if all.size() > int(lim["max_entries"]) + 1:
		return Result.fail(&"too_many_files", "That DM pack holds %d files; Lantern accepts at most %d." % [all.size(), int(lim["max_entries"])])
	var out: Array[Dictionary] = []
	var seen := {}
	var total := 0
	var manifest_entry := {}
	var outside := 0
	for e in all:
		var entry_name := String(e["name"])
		if bool(e["bad_name"]):
			return Result.fail(&"unsafe_path", "That DM pack contains a file with an unreadable name, so nothing was loaded.")
		if bool(e["symlink"]):
			return Result.fail(&"unsafe_link", "That DM pack contains a shortcut (a symbolic link), which a DM pack never has. Nothing was loaded.")
		if not safe_name(entry_name, int(lim["max_path_length"]), int(lim["max_depth"])):
			return Result.fail(&"unsafe_path", "That DM pack tries to put a file outside Lantern's campaign folder, so nothing was loaded.")
		if bool(e["dir"]):
			if not entry_name.begins_with(TOP):
				outside += 1
			continue
		if int(e["flags"]) & 1:
			return Result.fail(&"encrypted", "That DM pack is password-protected, which Lantern can't open.")
		if bool(e["zip64"]) or int(e["size"]) > int(lim["max_entry_bytes"]):
			return Result.fail(&"too_large", "A file in that DM pack is larger than Lantern accepts (%s), so nothing was loaded." % String.humanize_size(int(lim["max_entry_bytes"])))
		if not METHODS.has(int(e["method"])):
			return Result.fail(&"unsupported", "That DM pack uses a kind of compression Lantern can't read. Make it again with tools/release/make_dm_pack.py.")
		var key := entry_name.to_lower()
		if seen.has(key):
			return Result.fail(&"duplicate", "That DM pack lists the same file twice, so nothing was loaded.")
		seen[key] = true
		if entry_name == MANIFEST:
			if int(e["size"]) > int(lim["max_manifest_bytes"]):
				return Result.fail(&"too_large", "That DM pack's list of contents is too large, so nothing was loaded.")
			manifest_entry = e
			continue
		if not entry_name.begins_with(TOP):
			outside += 1
			continue
		total += int(e["size"])
		if total > int(lim["max_total_bytes"]):
			return Result.fail(&"too_large", "That DM pack unpacks to more than Lantern accepts (%s), so nothing was loaded." % String.humanize_size(int(lim["max_total_bytes"])))
		out.append(e)
	if outside > 0:
		return Result.fail(&"unexpected_files", "That file isn't a Lantern DM campaign pack: %d of its files are outside its campaign folder. Nothing was loaded." % outside)
	if manifest_entry.is_empty():
		return Result.fail(&"not_a_pack", "That file isn't a Lantern DM campaign pack: it has no list of contents (%s)." % MANIFEST)
	if out.is_empty():
		return Result.fail(&"empty", "That DM pack has no campaign files in it, so there was nothing to load.")
	if out.size() > int(lim["max_entries"]):
		return Result.fail(&"too_many_files", "That DM pack holds %d files; Lantern accepts at most %d." % [out.size(), int(lim["max_entries"])])
	return Result.success({"entries": out, "count": out.size(), "bytes": total})


## Is `entry_name` a safe relative path for a pack entry? (No "..", no absolute path, drive letter,
## backslash, control or forbidden character, device name, or trailing dot or space.)
static func safe_name(entry_name: String, max_length: int = 240, max_depth: int = 12) -> bool:
	if entry_name.is_empty() or entry_name.length() > max_length:
		return false
	if entry_name.begins_with("/") or entry_name.contains("\\") or entry_name.contains(":") or entry_name.begins_with("~"):
		return false
	var parts := entry_name.trim_suffix("/").split("/")
	if parts.size() > max_depth:
		return false
	for part in parts:
		if part.is_empty() or part == "." or part == ".." or part.ends_with(".") or part.ends_with(" ") or part.begins_with(" "):
			return false
		for i in range(part.length()):
			var c := part.unicode_at(i)
			if c < 32 or c == 127 or FORBIDDEN_CHARS.contains(part[i]):
				return false
		if part.get_slice(".", 0).to_upper() in RESERVED:
			return false
	return true


## Checks `pack_path`, unpacks it next to `dest_dir`, verifies every file against the manifest, then swaps
## it in as `dest_dir` (an existing folder is kept as <dest_dir>.previous/, replacing an older one). On any
## problem nothing changes. Value: {"files", "bytes", "replaced" (bool), "created" (the pack's date)}.
static func install(pack_path: String, dest_dir: String, limits: Dictionary = {}) -> Result:
	var checked := inspect(pack_path, limits)
	if not checked.ok:
		return checked
	var info: Dictionary = checked.value
	var dest := dest_dir.trim_suffix("/")
	if dest.get_file() != TOP.trim_suffix("/"):
		return Result.fail(&"bad_destination", "Lantern can only load a DM pack into its own campaign folder.")
	var staging := dest + INCOMING_SUFFIX + "/"
	FileTree.remove(staging)
	var r := _extract(pack_path, staging, info["entries"] as Array[Dictionary])
	if not r.ok:
		FileTree.remove(staging)
		return r
	var created := String((r.value as Dictionary).get("created", ""))
	var replaced := DirAccess.dir_exists_absolute(dest)
	if replaced:
		var previous := dest + PREVIOUS_SUFFIX
		var gone := FileTree.remove(previous)
		if not gone.ok or DirAccess.rename_absolute(dest, previous) != OK:
			FileTree.remove(staging)
			return Result.fail(&"in_use", "Couldn't move the DM data that's already on this PC out of the way (is a file from it open?). Nothing was changed.")
	if DirAccess.rename_absolute(staging.trim_suffix("/"), dest) != OK:
		if replaced:
			DirAccess.rename_absolute(dest + PREVIOUS_SUFFIX, dest)
		FileTree.remove(staging)
		return Result.fail(&"write_failed", "Couldn't put the DM pack in place. Nothing was changed; check there's free disk space and try again.")
	return Result.success({"files": int(info["count"]), "bytes": int(info["bytes"]), "replaced": replaced, "created": created})


## The plain-English result for the DM: counts and sizes only.
static func describe(value: Dictionary) -> String:
	var n := int(value.get("files", 0))
	var text := "Loaded the DM campaign pack: %d %s (%s)." % [n, "file" if n == 1 else "files", String.humanize_size(int(value.get("bytes", 0)))]
	if bool(value.get("replaced", false)):
		text += " The DM data that was here before is kept as a backup."
	return text + " Restart Lantern if the world map is already open."


static func _extract(pack_path: String, staging: String, entries: Array[Dictionary]) -> Result:
	var zr := ZIPReader.new()
	if zr.open(pack_path) != OK:
		return Result.fail(&"damaged", "That DM pack is damaged and couldn't be opened. Ask for a fresh copy.")
	var names := {}
	for n: String in zr.get_files():
		if not n.ends_with("/") and n != MANIFEST:
			names[n] = true
	var wanted := {}
	for e in entries:
		wanted[String(e["name"])] = int(e["size"])
	if names.size() != wanted.size() or not names.has_all(wanted.keys()) or not zr.file_exists(MANIFEST):
		zr.close()
		return Result.fail(&"damaged", "That DM pack's table of contents doesn't add up, so nothing was loaded. Ask for a fresh copy.")
	var parsed := JsonUtil.parse_object(zr.read_file(MANIFEST).get_string_from_utf8())
	if not parsed.ok or String((parsed.value as Dictionary).get("kind", "")) != KIND:
		zr.close()
		return Result.fail(&"not_a_pack", "That file isn't a Lantern DM campaign pack: its list of contents can't be read.")
	var manifest: Dictionary = parsed.value
	if int(manifest.get("format", 0)) > FORMAT:
		zr.close()
		return Result.fail(&"unsupported", "That DM pack was made for a newer Lantern. Update Lantern, then load it again.")
	var sums := {}
	for item: Variant in manifest.get("files", []):
		if item is Dictionary:
			sums[String((item as Dictionary).get("path", ""))] = item
	if sums.size() != wanted.size() or not sums.has_all(wanted.keys()):
		zr.close()
		return Result.fail(&"damaged", "That DM pack's list of contents doesn't match its files, so nothing was loaded. Ask for a fresh copy.")
	if DirAccess.make_dir_recursive_absolute(staging) != OK:
		zr.close()
		return Result.fail(&"no_folder", "Couldn't make a folder to load the DM pack into. Check there's free disk space.")
	var root := staging.simplify_path() + "/"
	var bad := 0
	for e in entries:
		var entry_name := String(e["name"])
		var bytes := zr.read_file(entry_name)
		var expect: Dictionary = sums[entry_name]
		if bytes.size() != int(e["size"]) or bytes.size() != int(expect.get("size", -1)) or HashChain.sha256_bytes(bytes) != String(expect.get("sha256", "")):
			bad += 1
			continue
		var target := (staging + entry_name.trim_prefix(TOP)).simplify_path()
		if not target.begins_with(root):
			zr.close()
			return Result.fail(&"unsafe_path", "That DM pack tries to put a file outside Lantern's campaign folder, so nothing was loaded.")
		DirAccess.make_dir_recursive_absolute(target.get_base_dir())
		var f := FileAccess.open(target, FileAccess.WRITE)
		if f == null:
			zr.close()
			return Result.fail(&"write_failed", "Couldn't unpack the DM pack (%s). Check there's free disk space." % error_string(FileAccess.get_open_error()))
		f.store_buffer(bytes)
		f.close()
	zr.close()
	if bad > 0:
		return Result.fail(&"damaged", "That DM pack is damaged: %d of its %d files don't match their checksums, so nothing was loaded. Ask for a fresh copy." % [bad, entries.size()])
	return Result.success({"created": String(manifest.get("created", ""))})
