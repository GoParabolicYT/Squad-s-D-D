class_name Envelope
extends RefCounted
## Every network message is one JSON object: {"v": 1, "kind": "command", "body": {...}} (ADR 0005).
## JSON, never Godot's binary Variant format, so a message can't smuggle objects or code.
##
## Kinds, client -> host: hello, command, sync, bye. Host -> client: welcome, events, rejected, snapshot.

const VERSION := 1
## From a player's PC: nothing a player sends comes near this, so more is a broken or hostile client.
const MAX_BYTES := 1 << 20  # 1 MiB
## From the DM's PC: the welcome and a fresh snapshot carry the whole table (the DM's pack: 37 maps, the
## story, the latest history), several MB. A player's PC trusts its host; this only stops a runaway, and it
## stays under ENet's 32 MiB packet limit. Over it, the host refuses the join with a reason (HostSession).
const MAX_FROM_HOST := 30 << 20  # 30 MiB


static func encode(kind: StringName, body: Dictionary = {}) -> String:
	return JsonUtil.stringify({"v": VERSION, "kind": String(kind), "body": body})


## The raw message without the version check, for the few messages every version must understand
## (a hello from another version, and the "join_refused" answer to it). {} when unreadable.
static func peek(text: String, max_bytes: int = MAX_BYTES) -> Dictionary:
	if byte_size(text, max_bytes) > max_bytes:
		return {}
	var parsed := JsonUtil.parse_object(text)
	return parsed.value if parsed.ok else {}


## The size of `text` on the wire (UTF-8 bytes), worked out only when it could matter: a character is at
## most 4 bytes, so short text needs no count. Above `limit` it may stop early.
static func byte_size(text: String, limit: int) -> int:
	var n := text.length()
	if n > limit or n * 4 <= limit:
		return n
	return text.to_utf8_buffer().size()


## Result.value = {"kind": StringName, "body": Dictionary}. `max_bytes`: MAX_BYTES for what players send
## (the host's side), MAX_FROM_HOST for what the DM's PC sends (a player's side).
static func decode(text: String, max_bytes: int = MAX_BYTES) -> Result:
	var size := byte_size(text, max_bytes)
	if size > max_bytes:
		return Result.fail(&"too_big", "A message was too large (%d KB, the limit is %d KB), so it was ignored." % [size / 1024, max_bytes / 1024])
	var parsed := JsonUtil.parse_object(text)
	if not parsed.ok:
		return Result.fail(&"unreadable", "A message couldn't be read, so it was ignored.")
	var d: Dictionary = parsed.value
	if int(d.get("v", 0)) != VERSION:
		return Result.fail(&"wrong_version", "Someone is using a different version of Lantern. Everyone needs the same version to play together.")
	var kind := String(d.get("kind", ""))
	var body: Variant = d.get("body", {})
	if kind.is_empty() or not (body is Dictionary):
		return Result.fail(&"unreadable", "A message couldn't be read, so it was ignored.")
	return Result.success({"kind": StringName(kind), "body": body})
