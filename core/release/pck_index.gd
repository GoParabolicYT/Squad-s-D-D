class_name PckIndex
extends RefCounted
## Reads the table of contents of a Godot resource pack (.pck), so a build can be checked file by file
## before anyone gets it (tools/release/pck_check.gd, ReleaseCheck). Nothing is unpacked or loaded.
##
## Layout (Godot 4, little-endian): "GDPC", the pack format, the engine's major/minor/patch, pack flags, the
## files' base offset, then (format 3 and later) the directory's offset, 16 reserved words; the directory is
## a file count and, per file: path length (padded to 4), path (no "res://"), offset, size, MD5, flags.
## Format 2 has no directory offset: the directory follows the reserved words. A pack embedded in an .exe
## ends with its size and "GDPC". An encrypted directory or an unknown format is refused, never guessed.

const MAGIC := 0x43504447  # "GDPC"
const FORMATS := [2, 3, 4]
const DIR_ENCRYPTED := 1
const REL_FILEBASE := 2
const FILE_ENCRYPTED := 1
const RESERVED_WORDS := 16
const MAX_FILES := 2_000_000
const MAX_PATH_BYTES := 4096


## The pack's directory. Value: {"format", "engine" ("4.7.2"), "flags", "start", "base", "files":
## Array[Dictionary] of {"path", "offset", "size", "flags"}} with paths as stored (no "res://").
static func read(pck_path: String) -> Result:
	var f := FileAccess.open(pck_path, FileAccess.READ)
	if f == null:
		return Result.fail(&"unreadable", "Couldn't open the pack (%s)." % error_string(FileAccess.get_open_error()))
	var length := f.get_length()
	var start := 0
	if length < 4:
		return Result.fail(&"not_a_pack", "That file is too short to be a Godot pack.")
	f.seek(0)
	if f.get_32() != MAGIC:
		# An embedded pack: [... pack ...][u64 pack size][u32 "GDPC"] at the end of the executable.
		if length < 12:
			return Result.fail(&"not_a_pack", "That file isn't a Godot pack.")
		f.seek(length - 4)
		if f.get_32() != MAGIC:
			return Result.fail(&"not_a_pack", "That file isn't a Godot pack.")
		f.seek(length - 12)
		var embedded := f.get_64()
		start = length - 12 - embedded
		if start < 0:
			return Result.fail(&"damaged", "The pack's size doesn't fit the file.")
		f.seek(start)
		if f.get_32() != MAGIC:
			return Result.fail(&"damaged", "The embedded pack's header is missing.")
	var format := f.get_32()
	if not FORMATS.has(format):
		return Result.fail(&"unknown_format", "The pack uses format %d, which this check doesn't know, so it can't vouch for it." % format)
	var engine := "%d.%d.%d" % [f.get_32(), f.get_32(), f.get_32()]
	var flags := f.get_32()
	if flags & DIR_ENCRYPTED:
		return Result.fail(&"encrypted", "The pack's directory is encrypted, so its files can't be checked.")
	var base := f.get_64()
	var dir_offset := -1
	if format >= 3:
		dir_offset = f.get_64()
	for i in range(RESERVED_WORDS):
		f.get_32()
	if dir_offset >= 0:
		if start + dir_offset + 4 > length:
			return Result.fail(&"damaged", "The pack's directory is outside the file.")
		f.seek(start + dir_offset)
	var count := f.get_32()
	if count > MAX_FILES:
		return Result.fail(&"damaged", "The pack claims %d files, which can't be right." % count)
	var files: Array[Dictionary] = []
	for i in range(count):
		if f.get_position() + 4 > length:
			return Result.fail(&"damaged", "The pack's directory ends early (file %d of %d)." % [i + 1, count])
		var path_len := f.get_32()
		if path_len == 0 or path_len > MAX_PATH_BYTES or f.get_position() + path_len + 36 > length:
			return Result.fail(&"damaged", "The pack's directory is broken at file %d of %d." % [i + 1, count])
		var raw := f.get_buffer(path_len)
		var end := raw.find(0)
		var path := (raw if end < 0 else raw.slice(0, end)).get_string_from_utf8()
		var offset := f.get_64()
		var size := f.get_64()
		f.get_buffer(16)  # MD5
		var file_flags := f.get_32()
		files.append({"path": path, "offset": offset, "size": size, "flags": file_flags})
	var file_base := (start + base) if (flags & REL_FILEBASE) else base
	return Result.success({"format": format, "engine": engine, "flags": flags, "start": start, "base": file_base, "files": files})


## Just the paths, without "res://", in directory order.
static func paths(index: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	for e: Dictionary in index.get("files", []) as Array:
		out.append(String(e["path"]).trim_prefix("res://"))
	return out


## The bytes of one file in the pack (small files only: remaps and imports), or empty when it can't be read.
static func read_bytes(pck_path: String, index: Dictionary, entry: Dictionary, max_bytes: int = 1_048_576) -> PackedByteArray:
	if int(entry.get("flags", 0)) & FILE_ENCRYPTED or int(entry.get("size", 0)) > max_bytes:
		return PackedByteArray()
	var f := FileAccess.open(pck_path, FileAccess.READ)
	if f == null:
		return PackedByteArray()
	var at := int(index.get("base", 0)) + int(entry.get("offset", 0))
	if at < 0 or at + int(entry["size"]) > f.get_length():
		return PackedByteArray()
	f.seek(at)
	return f.get_buffer(int(entry["size"]))
