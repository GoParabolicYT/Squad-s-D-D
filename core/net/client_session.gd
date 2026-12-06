class_name ClientSession
extends RefCounted
## One seat at the table (the DM's own screen included). Keeps a replica of the state that only changes
## when the host sends events; sending a command is a request the host may refuse.

signal joined(actor: String, role: StringName)
signal refused(command_type: StringName, code: StringName, message: String)
signal left
signal problem(message: String)

var store: StateStore
var transport: Transport
var display_name: String
var actor := ""
var role: StringName = &""
var host_peer := -1

var _dm_key: String
var _waiting: Dictionary[String, StringName] = {}  # command id -> type, until the host answers


func _init(replica: StateStore, t: Transport, name_to_show: String, dm_key: String = "") -> void:
	store = replica
	transport = t
	display_name = name_to_show
	_dm_key = dm_key
	transport.peer_connected.connect(_on_connected)
	transport.peer_disconnected.connect(_on_disconnected)
	transport.message_received.connect(_on_message)


func is_joined() -> bool:
	return not actor.is_empty()


func is_dm() -> bool:
	return role == CommandContext.DM


func waiting_count() -> int:
	return _waiting.size()


## Asks the host to run `cmd`. Ok means "sent"; the result arrives later as events or as refused().
func send(cmd: Command) -> Result:
	if not is_joined():
		return Result.fail(&"not_joined", "Still connecting to the table. Try again in a moment.")
	cmd.actor = actor
	if not transport.send(host_peer, Envelope.encode(&"command", cmd.to_dict())):
		return Result.fail(&"not_connected", "Lost the connection to the table.")
	_waiting[cmd.id] = cmd.type
	return Result.success(cmd.id)


func request(command_type: StringName, payload: Dictionary = {}) -> Result:
	return send(Command.create(command_type, payload))


func undo() -> Result:
	return request(StateStore.UNDO)


func redo() -> Result:
	return request(StateStore.REDO)


## What Undo would do for this person right now: a label for the button, or why it's unavailable.
func undo_label() -> Result:
	var target := store.undo_target(actor, role)
	return Result.success("Undo: %s" % store.describe_tx(target.value as Dictionary)) if target.ok else target


func redo_label() -> Result:
	var target := store.redo_target(actor)
	return Result.success("Redo: %s" % store.describe_tx(target.value as Dictionary)) if target.ok else target


func leave() -> void:
	if host_peer != -1:
		transport.send(host_peer, Envelope.encode(&"bye"))


func _on_connected(peer: int) -> void:
	host_peer = peer
	var hello := {"name": display_name}
	if not _dm_key.is_empty():
		hello["dm_key"] = _dm_key
	transport.send(peer, Envelope.encode(&"hello", hello))


func _on_disconnected(peer: int) -> void:
	if peer == host_peer:
		host_peer = -1
		actor = ""
		_waiting.clear()
		left.emit()


func _on_message(_peer: int, text: String) -> void:
	var decoded := Envelope.decode(text)
	if not decoded.ok:
		problem.emit(decoded.message)
		return
	var msg: Dictionary = decoded.value
	var body: Dictionary = msg["body"]
	match StringName(msg["kind"]):
		&"welcome":
			var loaded := _load(body.get("snapshot", {}))
			if loaded:
				actor = String(body.get("actor", ""))
				role = StringName(String(body.get("role", "")))
				joined.emit(actor, role)
		&"snapshot":
			_load(body.get("snapshot", {}))
		&"events":
			_on_events(body.get("events", []))
		&"rejected":
			_waiting.erase(String(body.get("id", "")))
			refused.emit(StringName(String(body.get("type", ""))), StringName(String(body.get("code", ""))), String(body.get("message", "")))


func _load(snapshot: Variant) -> bool:
	var r := store.load_snapshot(snapshot as Dictionary if snapshot is Dictionary else {})
	if not r.ok:
		problem.emit(r.message)
	return r.ok


func _on_events(raw: Variant) -> void:
	var evts: Array[GameEvent] = []
	for d: Variant in (raw as Array if raw is Array else []):
		var r := GameEvent.from_dict(d as Dictionary if d is Dictionary else {})
		if not r.ok:
			problem.emit(r.message)
			return
		var e: GameEvent = r.value
		if e.seq > store.last_seq:  # skip what a fresh snapshot already contained
			evts.append(e)
	if evts.is_empty():
		return
	var applied := store.apply_events(evts)
	if not applied.ok:
		# Missed something: ask for the whole picture again instead of guessing.
		problem.emit(applied.message)
		transport.send(host_peer, Envelope.encode(&"sync"))
		return
	for e in evts:
		_waiting.erase(e.tx)
