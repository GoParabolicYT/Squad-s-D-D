class_name CampaignBackups
extends RefCounted
## Phase 2.7: rolling backups of one campaign, as .lantern bundles in its `backups/` folder: hourly during
## play and at every session end, keeping the newest `keep` (30 by default, vault_defaults.json). An
## optional mirror folder (a OneDrive, Google Drive or Dropbox folder) gets a copy of each one, for free
## off-site backups. Restoring a backup imports it as a new campaign, so it never overwrites anything.
##
## Names sort by time: `2026-12-05_221530_hourly.lantern` (UTC).

const EXT := ".lantern"
const REASONS := ["hourly", "session_end", "manual", "before_restore", "before_upgrade"]

var dir: String
var keep: int


func _init(backups_dir: String, keep_count: int = VaultDefaults.number("backups", "keep")) -> void:
	dir = backups_dir if backups_dir.ends_with("/") else backups_dir + "/"
	keep = maxi(1, keep_count)


static func stamp(ms: int) -> String:
	var t := Time.get_datetime_dict_from_unix_time(int(ms / 1000.0))
	return "%04d-%02d-%02d_%02d%02d%02d" % [int(t["year"]), int(t["month"]), int(t["day"]), int(t["hour"]), int(t["minute"]), int(t["second"])]


## Backs up `campaign_dir` now. Value: the backup's path.
func make(campaign_dir: String, reason: String, now_ms: int) -> Result:
	var why := reason if reason in REASONS else "manual"
	var base := dir + "%s_%s" % [stamp(now_ms), why]
	var path := base + EXT
	var n := 2
	while FileAccess.file_exists(path):
		path = "%s_%d%s" % [base, n, EXT]
		n += 1
	var packed := Bundle.pack(campaign_dir, path, now_ms)
	if not packed.ok:
		return packed
	prune()
	return Result.success(path)


## Backups, newest first: {"path", "file", "reason", "at" (Unix ms), "size"}.
func list() -> Array[Dictionary]:
	return list_in(dir)


static func list_in(folder: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(folder):
		return out
	var d := folder if folder.ends_with("/") else folder + "/"
	for f: String in DirAccess.get_files_at(d):
		if not f.ends_with(EXT):
			continue
		var parts := f.trim_suffix(EXT).split("_")
		if parts.size() < 3:
			continue
		var when := Time.get_unix_time_from_datetime_string("%sT%s:%s:%s" % [parts[0], parts[1].substr(0, 2), parts[1].substr(2, 2), parts[1].substr(4, 2)])
		var handle := FileAccess.open(d + f, FileAccess.READ)
		out.append({"path": d + f, "file": f, "reason": "_".join(parts.slice(2)), "at": when * 1000, "size": handle.get_length() if handle != null else 0})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a["file"]) > String(b["file"]))
	return out


## Removes all but the newest `keep`. Returns how many went.
func prune() -> int:
	return prune_in(dir, keep)


static func prune_in(folder: String, keep_count: int) -> int:
	var all := list_in(folder)
	var removed := 0
	for i in range(keep_count, all.size()):
		if DirAccess.remove_absolute(String(all[i]["path"])) == OK:
			removed += 1
	return removed


## Copies a backup into `<mirror_root>/<campaign_id>/` and keeps the newest `keep_count` there too.
static func mirror(backup_path: String, mirror_root: String, campaign_id: String, keep_count: int) -> Result:
	if mirror_root.is_empty():
		return Result.success("")
	if not DirAccess.dir_exists_absolute(mirror_root):
		return Result.fail(&"mirror_missing", "Your mirror folder (%s) isn't there any more, so this backup wasn't copied off this PC. Choose it again in Backups." % mirror_root)
	var target_dir := mirror_root.path_join("Lantern").path_join(campaign_id)
	if DirAccess.make_dir_recursive_absolute(target_dir) != OK:
		return Result.fail(&"mirror_failed", "Couldn't write to your mirror folder (%s). Is it read-only or full?" % mirror_root)
	var target := target_dir.path_join(backup_path.get_file())
	var err := DirAccess.copy_absolute(backup_path, target + AtomicWriter.TMP)
	if err != OK:
		return Result.fail(&"mirror_failed", "Couldn't copy the backup to your mirror folder (%s)." % error_string(err))
	var placed := AtomicWriter.replace(target + AtomicWriter.TMP, target)
	if not placed.ok:
		return placed
	prune_in(target_dir, keep_count)
	return Result.success(target)
