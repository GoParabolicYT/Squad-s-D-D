class_name ZipInspector
extends RefCounted
## Reads a zip file's table of contents (its central directory) without unpacking anything, so a .lantern
## bundle can be checked before a single byte of it is extracted: names, sizes, symbolic links.
## Godot's ZIPReader can't report sizes or link flags, and it unpacks a file whole, so a "zip bomb" has to
## be stopped here.

const EOCD := 0x06054b50
const CENTRAL := 0x02014b50
const EOCD_SIZE := 22
const MAX_COMMENT := 65535
const MAX_DIRECTORY := 64 * 1024 * 1024
const ZIP64_MARK := 0xFFFFFFFF
const UNIX_HOST := 3
const S_IFMT := 0xF000
const S_IFLNK := 0xA000


## Every entry: {"name", "size", "packed", "method", "flags", "symlink", "dir", "zip64", "bad_name"}.
static func entries(path: String) -> Result:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return Result.fail(&"unreadable", "Couldn't open that file (%s)." % error_string(FileAccess.get_open_error()))
	var length := f.get_length()
	if length < EOCD_SIZE:
		return Result.fail(&"not_a_bundle", "That file isn't a Lantern campaign (.lantern) file.")
	var tail_len := mini(length, EOCD_SIZE + MAX_COMMENT)
	f.seek(length - tail_len)
	var tail := f.get_buffer(tail_len)
	var at := -1
	for i in range(tail_len - EOCD_SIZE, -1, -1):
		if tail[i] == 0x50 and tail.decode_u32(i) == EOCD:
			at = i
			break
	if at < 0:
		return Result.fail(&"not_a_bundle", "That file isn't a Lantern campaign (.lantern) file.")
	var total := tail.decode_u16(at + 10)
	var cd_size := tail.decode_u32(at + 12)
	var cd_offset := tail.decode_u32(at + 16)
	if total == 0xFFFF or cd_size == ZIP64_MARK or cd_offset == ZIP64_MARK:
		return Result.fail(&"too_large", "That file is larger than Lantern accepts.")
	if cd_size > MAX_DIRECTORY or cd_offset + cd_size > length:
		return Result.fail(&"damaged", "That file is damaged (its table of contents is broken).")
	f.seek(cd_offset)
	var cd := f.get_buffer(cd_size)
	var out: Array[Dictionary] = []
	var p := 0
	for n in range(total):
		if p + 46 > cd.size() or cd.decode_u32(p) != CENTRAL:
			return Result.fail(&"damaged", "That file is damaged (its table of contents is broken).")
		var made_by := cd.decode_u16(p + 4)
		var flags := cd.decode_u16(p + 8)
		var method := cd.decode_u16(p + 10)
		var packed := cd.decode_u32(p + 20)
		var size := cd.decode_u32(p + 24)
		var name_len := cd.decode_u16(p + 28)
		var extra_len := cd.decode_u16(p + 30)
		var comment_len := cd.decode_u16(p + 32)
		var external := cd.decode_u32(p + 38)
		if p + 46 + name_len > cd.size():
			return Result.fail(&"damaged", "That file is damaged (its table of contents is broken).")
		var name_bytes := cd.slice(p + 46, p + 46 + name_len)
		var entry_name := name_bytes.get_string_from_utf8()
		out.append({
			"name": entry_name, "size": size, "packed": packed, "method": method, "flags": flags,
			"symlink": (made_by >> 8) == UNIX_HOST and ((external >> 16) & S_IFMT) == S_IFLNK,
			"dir": entry_name.ends_with("/"), "zip64": size == ZIP64_MARK or packed == ZIP64_MARK,
			"bad_name": name_bytes.has(0) or name_bytes.size() != entry_name.to_utf8_buffer().size(),
		})
		p += 46 + name_len + extra_len + comment_len
	return Result.success(out)
