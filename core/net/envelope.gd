class_name Envelope
extends RefCounted
## Every network message is one JSON object: {"v": 1, "kind": "command", "body": {...}} (ADR 0005).
## JSON, never Godot's binary Variant format, so a message can't smuggle objects or code.
##
## Kinds, client -> host: hello, command, sync, bye. Host -> client: welcome, events, rejected, snapshot.

const VERSION := 1
const MAX_BYTES := 1 << 20  # 1 MiB; Phase 3 streams maps and images separately


static func encode(kind: StringName, body: Dictionary = {}) -> String:
	return JsonUtil.stringify({"v": VERSION, "kind": String(kind), "body": body})


## The raw message without the version check, for the few messages every version must understand
## (a hello from another version, and the "join_refused" answer to it). {} when unreadable.
static func peek(text: String) -> Dictionary:
	if text.length() > MAX_BYTES:
		return {}
	var parsed := JsonUtil.parse_object(text)
	return parsed.value if parsed.ok else {}


## Result.value = {"kind": StringName, "body": Dictionary}
static func decode(text: String) -> Result:
	if text.length() > MAX_BYTES:
		return Result.fail(&"too_big", "A message was too large (%d KB), so it was ignored." % (text.length() / 1024))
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
