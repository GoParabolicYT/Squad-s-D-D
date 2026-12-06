class_name CommandContext
extends RefCounted
## What a command handler may know besides the state: who is asking, in which role, and the time.
## Handlers take the time from here, never from Time directly, so tests can pin it.

const DM := &"dm"
const PLAYER := &"player"
const SPECTATOR := &"spectator"

var actor: String
var role: StringName
var now_ms: int


func _init(who: String = "", as_role: StringName = PLAYER, now: int = 0) -> void:
	actor = who
	role = as_role
	now_ms = now


func is_dm() -> bool:
	return role == DM
