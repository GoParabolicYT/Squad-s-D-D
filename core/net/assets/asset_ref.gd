class_name AssetRef
extends RefCounted
## How the table state points at a file without carrying it (core/net/assets): by its sha256.
##
##   "image_hash": "<64 hex>" beside "image"  the table's maps: "X_hash" next to an "X" field (the DM's own
##                                            copy, a user:// path, which the host shares from)
##   "asset://<64 hex>"                       in any text field (a handout's "image", an NPC's "portrait")
##   {"hash", "size", "kind", "name"}         a descriptor, where a module wants the details in the state
##
## find_all(value) lists every hash a piece of state points at; the host sends a player only those found in
## their own projected state. find_sources(state) finds the DM's own files for "X_hash" references. Kinds and extensions, limits and texts: res://core/net/assets/data/assets.json.
## Files are only ever read as data (an image, a sound, a model): nothing is executed, and a file must look
## like what its extension says (sniff()).

const DATA_PATH := "res://core/net/assets/data/assets.json"
const PREFIX := "asset://"
const HASH_LENGTH := 64


static func data() -> Dictionary:
	var r := JsonUtil.read_file(DATA_PATH)
	return r.value if r.ok and r.value is Dictionary else {}


static func uri(sha: String) -> String:
	return PREFIX + sha


## The hash in an "asset://" reference, or "" when `text` isn't one.
static func hash_of(text: String) -> String:
	if not text.begins_with(PREFIX):
		return ""
	var h := text.substr(PREFIX.length())
	return h if is_hash(h) else ""


static func is_uri(text: String) -> bool:
	return not hash_of(text).is_empty()


## 64 lowercase hex characters.
static func is_hash(text: String) -> bool:
	if text.length() != HASH_LENGTH:
		return false
	for i in text.length():
		var c := text.unicode_at(i)
		if not ((c >= 48 and c <= 57) or (c >= 97 and c <= 102)):
			return false
	return true


## Every hash `value` refers to, through "asset://" strings or {"hash", "kind"} descriptors. At the top of
## the state, roots in `skip_roots` are left out (chat lines are typed text, not table content).
static func find_all(value: Variant, skip_roots: Array = []) -> Dictionary[String, bool]:
	var out: Dictionary[String, bool] = {}
	if value is Dictionary:
		for k: Variant in value:
			if not skip_roots.has(str(k)):
				_scan((value as Dictionary)[k], out)
	else:
		_scan(value, out)
	return out


static func _scan(value: Variant, out: Dictionary[String, bool]) -> void:
	if value is String:
		var h := hash_of(value as String)
		if not h.is_empty():
			out[h] = true
	elif value is Dictionary:
		var d: Dictionary = value
		if d.get("hash") is String and d.has("kind") and is_hash(String(d["hash"])):
			out[String(d["hash"])] = true
		for k: Variant in d:
			var key := str(k)
			if key.ends_with("_hash") and d.has(key.trim_suffix("_hash")) and d[k] is String and is_hash(String(d[k])):
				out[String(d[k])] = true
			_scan(d[k], out)
	elif value is Array:
		for item: Variant in value:
			_scan(item, out)


## hash -> the DM's own files that "X_hash" references name in "X" (user:// paths only: the host never
## reads anything else on the DM's PC on a player's behalf).
static func find_sources(value: Variant) -> Dictionary[String, PackedStringArray]:
	var out: Dictionary[String, PackedStringArray] = {}
	_sources(value, out)
	return out


static func _sources(value: Variant, out: Dictionary[String, PackedStringArray]) -> void:
	if value is Dictionary:
		var d: Dictionary = value
		for k: Variant in d:
			var key := str(k)
			if key.ends_with("_hash") and d[k] is String and is_hash(String(d[k])):
				var path: Variant = d.get(key.trim_suffix("_hash"))
				if path is String and (path as String).begins_with("user://") and not (path as String).contains(".."):
					var list: PackedStringArray = out.get(String(d[k]), PackedStringArray())
					if not list.has(path as String):
						list.append(path as String)
					out[String(d[k])] = list
			_sources(d[k], out)
	elif value is Array:
		for item: Variant in value:
			_sources(item, out)


## "image", "audio" or "gltf" for a file extension; "" when Lantern doesn't share that kind of file.
static func kind_for(ext: String, settings: Dictionary = {}) -> String:
	var kinds: Dictionary = (settings if not settings.is_empty() else data()).get("kinds", {})
	var e := ext.to_lower()
	for kind: Variant in kinds:
		if (kinds[kind] as Array).has(e):
			return String(kind)
	return ""


## A safe display name: no folders, no odd characters, kept short, with its extension.
static func clean_name(raw: String, max_len: int = 120) -> String:
	var n := raw.get_file().validate_filename().strip_edges()
	if n.length() > max_len:
		var ext := n.get_extension()
		n = n.left(max_len - ext.length() - 1) + "." + ext
	return n


## Does `head` (the first bytes of a file) look like a file with extension `ext`?
static func sniff(head: PackedByteArray, ext: String) -> bool:
	var e := ext.to_lower()
	match e:
		"png":
			return _starts(head, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
		"jpg", "jpeg":
			return _starts(head, [0xFF, 0xD8, 0xFF])
		"webp":
			return _starts(head, [0x52, 0x49, 0x46, 0x46]) and head.size() >= 12 and head.slice(8, 12).get_string_from_ascii() == "WEBP"
		"wav":
			return _starts(head, [0x52, 0x49, 0x46, 0x46]) and head.size() >= 12 and head.slice(8, 12).get_string_from_ascii() == "WAVE"
		"ogg":
			return _starts(head, [0x4F, 0x67, 0x67, 0x53])
		"mp3":
			return _starts(head, [0x49, 0x44, 0x33]) or (head.size() >= 2 and head[0] == 0xFF and (head[1] & 0xE0) == 0xE0)
		"glb":
			return _starts(head, [0x67, 0x6C, 0x54, 0x46])
		"gltf":
			var text := head.get_string_from_utf8().strip_edges()
			return text.begins_with("{")
	return false


static func _starts(head: PackedByteArray, magic: Array) -> bool:
	if head.size() < magic.size():
		return false
	for i in magic.size():
		if head[i] != int(magic[i]):
			return false
	return true


## A sentence from assets.json "text", with {fields} filled in.
static func say(key: String, fields: Dictionary = {}, settings: Dictionary = {}) -> String:
	var texts: Dictionary = (settings if not settings.is_empty() else data()).get("text", {})
	return String(texts.get(key, key)).format(fields)
