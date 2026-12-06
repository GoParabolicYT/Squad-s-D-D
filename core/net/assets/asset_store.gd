class_name AssetStore
extends RefCounted
## Files kept by their sha256 (core/net/assets): <hash>.<ext> with <hash>.json beside it ({hash, size, kind,
## name, ext}). The DM's PC keeps the table's assets in the open campaign's assets/ folder, or user://assets/
## with no campaign open (for_table()); a player's PC keeps what it received in user://cache/assets/
## (for_cache()), so a map crosses the network once and is reused next session.
##
##   var r := AssetStore.for_table().import_file(picked_path)   # r.value: {hash, size, kind, name, uri}
##   payload["image"] = r.value["uri"]                          # "asset://<sha256>" goes in the state
##
## A download grows as <hash>.part and becomes <hash>.<ext> only once its size, its sha256 and its first
## bytes (sniff) all check out. File names come from the hash, never from what someone typed.

const _HEAD_BYTES := 16
const _HASH_PIECE := 1 << 20

## Where new files go.
var dir := ""
## Where files are looked for, `dir` first.
var read_dirs := PackedStringArray()
var settings: Dictionary = {}

var _found: Dictionary[String, String] = {}  # hash -> folder it was found in


func _init(write_dir: String, also_read: PackedStringArray = PackedStringArray(), settings_override: Dictionary = {}) -> void:
	settings = settings_override if not settings_override.is_empty() else AssetRef.data()
	dir = _slash(write_dir)
	read_dirs.append(dir)
	for d in also_read:
		var s := _slash(d)
		if not s.is_empty() and not read_dirs.has(s):
			read_dirs.append(s)


## The DM's asset library: the open campaign's assets/ folder (so backups and bundles carry it), else
## user://assets/. Files imported before a campaign was opened are still found there.
static func for_table() -> AssetStore:
	var general := String((AssetRef.data().get("folders", {}) as Dictionary).get("host", "user://assets/"))
	var campaign := campaign_assets_dir()
	if campaign.is_empty():
		return AssetStore.new(general)
	return AssetStore.new(campaign, PackedStringArray([general]))


## A player's cache of what tables sent them.
static func for_cache() -> AssetStore:
	return AssetStore.new(String((AssetRef.data().get("folders", {}) as Dictionary).get("cache", "user://cache/assets/")))


## The open campaign's assets/ folder (the Vault autoload), or "".
static func campaign_assets_dir() -> String:
	var tree := Engine.get_main_loop() as SceneTree
	var vault: Node = tree.root.get_node_or_null("Vault") if tree != null else null
	if vault == null or not bool(vault.call("is_open")):
		return ""
	var session: Variant = vault.get("session")
	return (session as CampaignSession).layout.assets_dir() if session is CampaignSession else ""


# ------------------------------------------------------------------------------------------------ reading

func has(sha: String) -> bool:
	return not path_for(sha).is_empty()


## The file for `sha` on this PC ("user://…/<hash>.png"), or "" when it isn't here (yet).
func path_for(sha: String) -> String:
	if not AssetRef.is_hash(sha):
		return ""
	var at := String(_found.get(sha, ""))
	var candidates := PackedStringArray([at]) if not at.is_empty() else read_dirs
	for d in candidates:
		var m := _read_meta(d, sha)
		var ext := String(m.get("ext", ""))
		if not ext.is_empty() and FileAccess.file_exists(d + sha + "." + ext):
			_found[sha] = d
			return d + sha + "." + ext
	_found.erase(sha)
	return "" if at.is_empty() else path_for(sha)


## {hash, size, kind, name} for a file that's here, or {}.
func descriptor(sha: String) -> Dictionary:
	if path_for(sha).is_empty():
		return {}
	var m := _read_meta(String(_found[sha]), sha)
	return {"hash": sha, "size": int(m.get("size", 0)), "kind": String(m.get("kind", "")), "name": String(m.get("name", ""))}


## `n` bytes from `at` (fewer at the end of the file).
func read(sha: String, at: int, n: int) -> PackedByteArray:
	var path := path_for(sha)
	var f := FileAccess.open(path, FileAccess.READ) if not path.is_empty() else null
	if f == null:
		return PackedByteArray()
	f.seek(at)
	var out := f.get_buffer(n)
	f.close()
	return out


# ------------------------------------------------------------------------------------------------ adding

## Copies a file the DM picked into the store. Value: {hash, size, kind, name, uri}.
func import_file(src: String, display_name: String = "") -> Result:
	var f := FileAccess.open(src, FileAccess.READ)
	if f == null:
		return Result.fail(&"unreadable", AssetRef.say("unreadable", {}, settings))
	var size := f.get_length()
	var head := f.get_buffer(_HEAD_BYTES)
	f.close()
	var ext := src.get_extension().to_lower()
	var checked := _check(ext, size, head)
	if not checked.ok:
		return checked
	var sha := sha256_file(src)
	var name := AssetRef.clean_name(display_name if not display_name.is_empty() else src.get_file(), _limit("max_name", 120))
	if has(sha):
		return Result.success(_value(descriptor(sha)))
	if not _ensure_dir():
		return Result.fail(&"unwritable", AssetRef.say("unwritable", {}, settings))
	var dest := dir + sha + "." + ext
	if DirAccess.copy_absolute(ProjectSettings.globalize_path(src), ProjectSettings.globalize_path(dest)) != OK:
		return Result.fail(&"unwritable", AssetRef.say("unwritable", {}, settings))
	return _write_meta(sha, size, String(checked.value), name, ext)


## The same for bytes made on this PC (a painted map, a test picture). `display_name` carries the extension.
func import_bytes(bytes: PackedByteArray, display_name: String) -> Result:
	var ext := display_name.get_extension().to_lower()
	var checked := _check(ext, bytes.size(), bytes.slice(0, _HEAD_BYTES))
	if not checked.ok:
		return checked
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	var sha := ctx.finish().hex_encode()
	if has(sha):
		return Result.success(_value(descriptor(sha)))
	if not _ensure_dir():
		return Result.fail(&"unwritable", AssetRef.say("unwritable", {}, settings))
	var f := FileAccess.open(dir + sha + "." + ext, FileAccess.WRITE)
	if f == null:
		return Result.fail(&"unwritable", AssetRef.say("unwritable", {}, settings))
	f.store_buffer(bytes)
	f.close()
	return _write_meta(sha, bytes.size(), String(checked.value), AssetRef.clean_name(display_name, _limit("max_name", 120)), ext)


## Is a file with this extension, size and first bytes something Lantern shares? Value: its kind.
func _check(ext: String, size: int, head: PackedByteArray) -> Result:
	var kind := AssetRef.kind_for(ext, settings)
	if kind.is_empty():
		return Result.fail(&"bad_kind", AssetRef.say("bad_kind", {}, settings))
	var most := _limit("max_asset_bytes", 64 << 20)
	if size > most or size <= 0:
		return Result.fail(&"too_big", AssetRef.say("too_big", {"mb": size >> 20, "max": most >> 20}, settings))
	if not AssetRef.sniff(head, ext):
		return Result.fail(&"not_what_it_says", AssetRef.say("not_what_it_says", {"ext": ext.to_upper()}, settings))
	return Result.success(kind)


# ------------------------------------------------------------------------------------------------ downloads

func part_size(sha: String) -> int:
	var path := dir + sha + ".part"
	if not AssetRef.is_hash(sha) or not FileAccess.file_exists(path):
		return 0
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return 0
	var n := f.get_length()
	f.close()
	return n


## Adds `bytes` at `at`, which must be where the partial file ends. False if it isn't, or on a disk error.
func append_part(sha: String, at: int, bytes: PackedByteArray) -> bool:
	if not AssetRef.is_hash(sha) or at != part_size(sha) or not _ensure_dir():
		return false
	var path := dir + sha + ".part"
	var f := FileAccess.open(path, FileAccess.READ_WRITE) if FileAccess.file_exists(path) else FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.seek_end()
	f.store_buffer(bytes)
	f.close()
	return true


func drop_part(sha: String) -> void:
	if AssetRef.is_hash(sha) and FileAccess.file_exists(dir + sha + ".part"):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(dir + sha + ".part"))


## Turns a finished download into the file, if its size, hash and first bytes match `desc` ({hash, size,
## kind, name}). On any mismatch the partial file is thrown away. Value: {hash, size, kind, name, uri}.
func finish_part(sha: String, desc: Dictionary) -> Result:
	var path := dir + sha + ".part"
	var ext := String(desc.get("name", "")).get_extension().to_lower()
	var size := part_size(sha)
	var head := PackedByteArray()
	var f := FileAccess.open(path, FileAccess.READ)
	if f != null:
		head = f.get_buffer(_HEAD_BYTES)
		f.close()
	var checked := _check(ext, size, head)
	var ok := checked.ok and String(checked.value) == String(desc.get("kind", "")) and size == int(desc.get("size", -1)) and sha256_file(path) == sha
	if not ok:
		drop_part(sha)
		return Result.fail(&"mismatch", AssetRef.say("mismatch", {}, settings))
	var dest := dir + sha + "." + ext
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(path), ProjectSettings.globalize_path(dest)) != OK:
		drop_part(sha)
		return Result.fail(&"unwritable", AssetRef.say("unwritable", {}, settings))
	return _write_meta(sha, size, String(checked.value), AssetRef.clean_name(String(desc.get("name", "")), _limit("max_name", 120)), ext)


## Deletes a file and its descriptor (tests, and a corrupt file found later).
func remove(sha: String) -> void:
	var path := path_for(sha)
	if path.is_empty():
		return
	var d := String(_found.get(sha, dir))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(d + sha + ".json"))
	_found.erase(sha)


static func sha256_file(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	while f.get_position() < f.get_length():
		ctx.update(f.get_buffer(_HASH_PIECE))
	f.close()
	return ctx.finish().hex_encode()


# ------------------------------------------------------------------------------------------------ inside

func _write_meta(sha: String, size: int, kind: String, name: String, ext: String) -> Result:
	var f := FileAccess.open(dir + sha + ".json", FileAccess.WRITE)
	if f == null:
		return Result.fail(&"unwritable", AssetRef.say("unwritable", {}, settings))
	f.store_string(JsonUtil.stringify({"hash": sha, "size": size, "kind": kind, "name": name, "ext": ext}))
	f.close()
	_found[sha] = dir
	return Result.success(_value({"hash": sha, "size": size, "kind": kind, "name": name}))


static func _value(desc: Dictionary) -> Dictionary:
	var out := desc.duplicate()
	out["uri"] = AssetRef.uri(String(desc.get("hash", "")))
	return out


static func _read_meta(folder: String, sha: String) -> Dictionary:
	if not FileAccess.file_exists(folder + sha + ".json"):
		return {}
	var r := JsonUtil.read_file(folder + sha + ".json")
	if not r.ok or not (r.value is Dictionary):
		return {}
	var m: Dictionary = r.value
	var ext := String(m.get("ext", "")).to_lower()
	return m if not AssetRef.kind_for(ext).is_empty() else {}


func _ensure_dir() -> bool:
	return DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir)) == OK


func _limit(key: String, fallback: int) -> int:
	return int((settings.get("limits", {}) as Dictionary).get(key, fallback))


static func _slash(d: String) -> String:
	if d.is_empty():
		return ""
	return d if d.ends_with("/") else d + "/"
