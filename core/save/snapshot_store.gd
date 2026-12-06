class_name SnapshotStore
extends RefCounted
## Phase 2.4: zstd-compressed copies of the whole state, so loading never replays more than a few
## thousand actions: loading = the newest snapshot that checks out + the journal after it.
##
## File `snapshots/00004200.json.zst` (the state after action #4200):
##   line 1: a JSON header (schema: core/save/schemas/snapshot_header.schema.json) with the action number,
##           the journal hash at that action, sizes and SHA-256 checksums of the packed and unpacked state,
##           and `check`, a checksum of the header itself;
##   then:   the state as canonical JSON, compressed with zstd.
## Every checksum is verified before the data is used, so a damaged snapshot is skipped (and the one
## before it used) instead of loading something wrong.

const SCHEMA := 1
const KIND := "lantern.snapshot"
const EXT := ".json.zst"
const MAX_HEADER := 4096
const MAX_STATE_BYTES := 1 << 30

var dir: String
var schema_version := SCHEMA


func _init(snapshot_dir: String) -> void:
	dir = snapshot_dir if snapshot_dir.ends_with("/") else snapshot_dir + "/"


func path_for(seq: int) -> String:
	return dir + "%08d%s" % [seq, EXT]


## Action numbers that have a snapshot file, oldest first.
func seqs() -> Array[int]:
	var out: Array[int] = []
	if not DirAccess.dir_exists_absolute(dir):
		return out
	for f: String in DirAccess.get_files_at(dir):
		if f.ends_with(EXT):
			var stem := f.trim_suffix(EXT)
			if stem.is_valid_int():
				out.append(stem.to_int())
	out.sort()
	return out


func write(seq: int, chain_hash: String, state: Dictionary, branch: String, at_ms: int) -> Result:
	var raw := JsonUtil.stringify(state).to_utf8_buffer()
	var packed := raw.compress(FileAccess.COMPRESSION_ZSTD)
	var header := {
		"kind": KIND, "schema_version": schema_version, "seq": seq, "hash": chain_hash, "branch": branch,
		"at_ms": at_ms, "codec": "zstd", "raw_size": raw.size(), "raw_sha256": HashChain.sha256_bytes(raw),
		"packed_size": packed.size(), "packed_sha256": HashChain.sha256_bytes(packed),
	}
	header["check"] = HashChain.sha256_text(JsonUtil.stringify(header))
	var bytes := (JsonUtil.stringify(header) + "\n").to_utf8_buffer()
	bytes.append_array(packed)
	return AtomicWriter.write_bytes(path_for(seq), bytes)


## Reads and verifies one snapshot. Value: {"seq", "hash", "state", "schema_version", "header"}.
func read(seq: int) -> Result:
	var path := path_for(seq)
	AtomicWriter.recover(path, is_complete)
	if not FileAccess.file_exists(path):
		return Result.fail(&"missing", "The snapshot after action #%d is missing." % seq)
	return decode(FileAccess.get_file_as_bytes(path))


## The newest snapshot with min_seq <= seq <= max_seq (-1: no upper limit) that checks out. Damaged ones
## are skipped and listed in `value["skipped"]` (or `details["skipped"]` when none is usable).
func newest_valid(max_seq: int = -1, min_seq: int = 0) -> Result:
	var skipped: Array[Dictionary] = []
	var all := seqs()
	for i in range(all.size() - 1, -1, -1):
		var s := all[i]
		if s < min_seq or (max_seq >= 0 and s > max_seq):
			continue
		var r := read(s)
		if r.ok:
			var snap: Dictionary = r.value
			if int(snap["seq"]) == s:
				snap["skipped"] = skipped
				return Result.success(snap)
		skipped.append({"file": path_for(s), "seq": s, "reason": r.message if not r.ok else "its number doesn't match its name"})
	return Result.fail(&"no_snapshot", "No usable snapshot.", {"skipped": skipped})


## Removes old snapshots: keeps the newest `keep_recent`, #0 and every action number in `pinned`.
func prune(keep_recent: int, pinned: Dictionary) -> int:
	var all := seqs()
	var removed := 0
	for i in range(all.size() - keep_recent):
		var s := all[i]
		if s == 0 or pinned.has(s):
			continue
		if DirAccess.remove_absolute(path_for(s)) == OK:
			removed += 1
	return removed


## Finishes or discards interrupted snapshot writes (see AtomicWriter.recover).
func recover_interrupted() -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f: String in DirAccess.get_files_at(dir):
		if f.ends_with(EXT + AtomicWriter.TMP):
			AtomicWriter.recover(dir + f.trim_suffix(AtomicWriter.TMP), is_complete)


static func is_complete(bytes: PackedByteArray) -> bool:
	return decode(bytes).ok


static func decode(bytes: PackedByteArray) -> Result:
	var nl := bytes.find(10)
	if nl <= 0 or nl > MAX_HEADER or bytes[0] != 123:
		return Result.fail(&"damaged", "its header is unreadable")
	var hp := JsonUtil.parse_object(bytes.slice(0, nl).get_string_from_utf8())
	if not hp.ok:
		return Result.fail(&"damaged", "its header is unreadable")
	var header: Dictionary = hp.value
	var check: Variant = header.get("check")
	header.erase("check")
	if not (check is String) or HashChain.sha256_text(JsonUtil.stringify(header)) != String(check):
		return Result.fail(&"damaged", "its header is damaged")
	if String(header.get("kind", "")) != KIND or String(header.get("codec", "")) != "zstd":
		return Result.fail(&"damaged", "it isn't a Lantern snapshot")
	var version := int(header.get("schema_version", 0))
	var raw_size := int(header.get("raw_size", 0))
	if version <= 0 or raw_size <= 0 or raw_size > MAX_STATE_BYTES:
		return Result.fail(&"damaged", "its header is damaged")
	var packed := bytes.slice(nl + 1)
	if packed.size() != int(header.get("packed_size", -1)) or HashChain.sha256_bytes(packed) != String(header.get("packed_sha256", "")):
		return Result.fail(&"damaged", "its contents are damaged")
	var raw := packed.decompress(raw_size, FileAccess.COMPRESSION_ZSTD)
	if raw.size() != raw_size or HashChain.sha256_bytes(raw) != String(header.get("raw_sha256", "")):
		return Result.fail(&"damaged", "its contents are damaged")
	var sp := JsonUtil.parse_object(raw.get_string_from_utf8())
	if not sp.ok:
		return Result.fail(&"damaged", "its contents are damaged")
	return Result.success({
		"seq": int(header.get("seq", -1)), "hash": String(header.get("hash", "")), "state": sp.value,
		"schema_version": version, "header": header,
	})
