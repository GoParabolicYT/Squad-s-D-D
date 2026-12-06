class_name HostSession
extends RefCounted
## The DM's machine: owns the real state, runs every command, and tells everyone what happened.
##
## The DM's own screen is a ClientSession too, linked over loopback (MASTER_PLAN 1.8), so the DM and the
## players go through exactly the same path. Who sent a command comes from the connection, never from the
## message itself (ADR 0005). A refusal goes back to the sender only; accepted events go to everyone.

signal player_joined(actor: String, display_name: String, role: StringName)
signal player_left(actor: String, display_name: String)
signal command_refused(actor: String, command_type: StringName, message: String)
signal problem(message: String)

const DM_ACTOR := "dm"
const MAX_NAME_LENGTH := 32

var store: StateStore
var transport: Transport
## Proves the DM's own client is the DM. It never leaves this process (Phase 3 adds real identities).
var dm_key: String = Ids.make("key_")
var clock: Callable = func() -> int: return int(Time.get_unix_time_from_system() * 1000.0)
var commands_run := 0
var commands_refused := 0

var _people: Dictionary[int, Dictionary] = {}  # peer -> {"actor", "name", "role"}


func _init(authoritative: StateStore, t: Transport) -> void:
	store = authoritative
	transport = t
	transport.peer_disconnected.connect(_on_peer_disconnected)
	transport.message_received.connect(_on_message)
	store.events_applied.connect(_on_events_applied)


func people() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for peer in _people:
		out.append(_people[peer].merged({"peer": peer}))
	return out


func _on_message(peer: int, text: String) -> void:
	var decoded := Envelope.decode(text)
	if not decoded.ok:
		problem.emit(decoded.message)
		return
	var msg: Dictionary = decoded.value
	var body: Dictionary = msg["body"]
	match StringName(msg["kind"]):
		&"hello":
			_on_hello(peer, body)
		&"command":
			_on_command(peer, body)
		&"sync":
			if _people.has(peer):
				transport.send(peer, Envelope.encode(&"snapshot", {"snapshot": store.to_snapshot()}))
		&"bye":
			transport.disconnect_peer(peer)


func _on_hello(peer: int, body: Dictionary) -> void:
	if _people.has(peer):
		return
	var display_name := String(body.get("name", "")).strip_edges().left(MAX_NAME_LENGTH)
	if display_name.is_empty():
		display_name = "Player %d" % (peer - 1)
	var is_dm := String(body.get("dm_key", "")) == dm_key
	var actor := DM_ACTOR if is_dm else "player_%d" % peer
	var role := CommandContext.DM if is_dm else CommandContext.PLAYER
	_people[peer] = {"actor": actor, "name": display_name, "role": role}
	transport.send(peer, Envelope.encode(&"welcome", {"actor": actor, "role": String(role), "name": display_name, "snapshot": store.to_snapshot()}))
	player_joined.emit(actor, display_name, role)


func _on_command(peer: int, body: Dictionary) -> void:
	if not _people.has(peer):
		_refuse(peer, "", &"", Result.fail(&"not_joined", "Join the table before doing anything."))
		return
	var who: Dictionary = _people[peer]
	var parsed := Command.from_dict(body)
	if not parsed.ok:
		_refuse(peer, String(body.get("id", "")), StringName(String(body.get("type", ""))), parsed)
		return
	var cmd: Command = parsed.value
	cmd.actor = String(who["actor"])  # whatever the message claimed
	var ctx := CommandContext.new(cmd.actor, StringName(who["role"]), int(clock.call()))
	var done := store.dispatch(cmd, ctx)
	if done.ok:
		commands_run += 1
	else:
		_refuse(peer, cmd.id, cmd.type, done)


func _refuse(peer: int, cmd_id: String, command_type: StringName, why: Result) -> void:
	commands_refused += 1
	transport.send(peer, Envelope.encode(&"rejected", {"id": cmd_id, "type": String(command_type), "code": String(why.code), "message": why.message}))
	var who: Dictionary = _people.get(peer, {})
	command_refused.emit(String(who.get("actor", "")), command_type, why.message)


func _on_events_applied(applied: Array[GameEvent]) -> void:
	var list: Array = []
	for e in applied:
		list.append(e.to_dict())
	var text := Envelope.encode(&"events", {"events": list})
	for peer in _people:
		transport.send(peer, text)


func _on_peer_disconnected(peer: int) -> void:
	var who: Dictionary = _people.get(peer, {})
	_people.erase(peer)
	if not who.is_empty():
		player_left.emit(String(who["actor"]), String(who["name"]))
