class_name ClientSession
extends RefCounted
## One seat at the table (the DM's own screen included). Keeps a replica of the state that only changes
## when the host sends events; sending a command is a request the host may refuse.
##
## Joining: hello carries this install's client id, the join secret from the code (or the resume token
## from an earlier welcome, when reconnecting), and the app version. The host answers with welcome,
## waiting (at the door), or join_refused with a plain reason.

signal joined(actor: String, role: StringName)
signal refused(command_type: StringName, code: StringName, message: String)
signal left
signal problem(message: String)
signal lobby_changed(view: Dictionary)
signal waiting_at_door(message: String)
signal join_refused(code: StringName, message: String)
signal kicked(message: String)
signal notice(text: String, kind: StringName)
signal turns_changed(view: Dictionary)
## Phase 3 asset transfer: an "asset" message from the host, for AssetClient (core/net/assets).
signal asset_message(body: Dictionary)

var store: StateStore
var transport: Transport
var display_name: String
var actor := ""
var role: StringName = &""
var lobby_role: StringName = &""
var host_peer := -1
var client_id := ""
var secret_hex := ""
## Given by the host in welcome; lets this seat back in after a dropped connection, even with a new code.
var resume := ""
var host_app := ""
var app_version := AppInfo.version()
## The latest lobby view from the host (TableLobby.view_for).
var lobby: Dictionary = {}
## The latest turn-declarations view from the host (TurnDesk.view_for).
var turns: Dictionary = {}
## True once the host turned this seat away or removed it: don't try to reconnect.
var sent_away := false

var _dm_key: String
var _waiting: Dictionary[String, StringName] = {}  # command id -> type, until the host answers


## `join` may carry "client_id", "secret" (hex) and "resume"; a missing client id gets a fresh one.
func _init(replica: StateStore, t: Transport, name_to_show: String, dm_key: String = "", join: Dictionary = {}) -> void:
	store = replica
	if dm_key.is_empty():
		store.history_keep = StateStore.PLAYER_HISTORY_KEEP  # the DM's seat keeps the long history (recaps)
	transport = t
	display_name = name_to_show
	_dm_key = dm_key
	client_id = str(join.get("client_id", ""))
	if client_id.is_empty():
		client_id = "c_" + Crypto.new().generate_random_bytes(8).hex_encode()
	secret_hex = str(join.get("secret", ""))
	resume = str(join.get("resume", ""))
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


## Turn declarations (TurnDesk): "submit", "withdraw"; for the DM "approve", "change", "revise", "decline",
## "done", "spotlight".
func turn_request(op: String, args: Dictionary = {}) -> Result:
	if not is_joined():
		return Result.fail(&"not_joined", "Still connecting to the table. Try again in a moment.")
	if not transport.send(host_peer, Envelope.encode(&"turn", {"op": op, "args": args})):
		return Result.fail(&"not_connected", "Lost the connection to the table.")
	return Result.success()


## Asks the lobby for something (TableLobby.handle): "ready", "claim_seat", "let_in", "start"...
func lobby_request(op: String, args: Dictionary = {}) -> Result:
	if not is_joined():
		return Result.fail(&"not_joined", "Still connecting to the table. Try again in a moment.")
	if not transport.send(host_peer, Envelope.encode(&"lobby", {"op": op, "args": args})):
		return Result.fail(&"not_connected", "Lost the connection to the table.")
	return Result.success()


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
	var hello := {"name": display_name, "client_id": client_id, "app": app_version, "protocol": Envelope.VERSION, "build": AppInfo.build()}
	if not secret_hex.is_empty():
		hello["secret"] = secret_hex
	if not resume.is_empty():
		hello["resume"] = resume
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
	var decoded := Envelope.decode(text, Envelope.MAX_FROM_HOST)  # the DM's PC sends the whole table
	if not decoded.ok:
		var raw := Envelope.peek(text)
		if str(raw.get("kind", "")) == "join_refused" and raw.get("body") is Dictionary:
			var b := raw["body"] as Dictionary
			sent_away = true
			join_refused.emit(StringName(str(b.get("code", "version"))), str(b.get("message", decoded.message)))
		elif decoded.code == &"too_big" and not is_joined():
			sent_away = true  # trying again would only fetch the same table: say why instead of waiting forever
			join_refused.emit(&"too_big", "The DM's table didn't fit in one message (%s) Ask the DM to send you the latest Lantern." % decoded.message)
		else:
			problem.emit(decoded.message)
		return
	var msg: Dictionary = decoded.value
	var body: Dictionary = msg["body"]
	match StringName(msg["kind"]):
		&"welcome":
			var loaded := _load(body.get("snapshot", {}))
			if loaded:
				actor = str(body.get("actor", ""))
				role = StringName(str(body.get("role", "")))
				lobby_role = StringName(str(body.get("lobby_role", "")))
				resume = str(body.get("resume", resume))
				host_app = str(body.get("host_app", ""))
				var named := str(body.get("name", ""))
				if not named.is_empty():
					display_name = named
				_take_lobby(body.get("lobby", {}))
				_take_turns(body.get("turns", {}))
				joined.emit(actor, role)
		&"waiting":
			waiting_at_door.emit(str(body.get("message", "")))
		&"join_refused":
			sent_away = true
			join_refused.emit(StringName(str(body.get("code", ""))), str(body.get("message", "")))
		&"kicked":
			sent_away = true
			kicked.emit(str(body.get("message", "")))
		&"lobby":
			_take_lobby(body.get("lobby", {}))
		&"turns":
			_take_turns(body.get("turns", {}))
		&"notice":
			notice.emit(str(body.get("text", "")), StringName(str(body.get("kind", "info"))))
		&"snapshot":
			if _load(body.get("snapshot", {})):
				for e in store.history:
					_waiting.erase(e.tx)  # commands whose events came inside the snapshot
		&"events":
			_on_events(body.get("events", []))
			_check_sum(body)
		&"done":
			_waiting.erase(str(body.get("id", "")))  # it worked, with nothing to show
		&"asset":
			asset_message.emit(body)  # Phase 3 asset transfer
		&"rejected":
			_waiting.erase(str(body.get("id", "")))
			refused.emit(StringName(str(body.get("type", ""))), StringName(str(body.get("code", ""))), str(body.get("message", "")))


func _take_lobby(raw: Variant) -> void:
	if not (raw is Dictionary):
		return
	lobby = raw as Dictionary
	var you: Variant = lobby.get("you", {})
	if you is Dictionary and not (you as Dictionary).is_empty():
		lobby_role = StringName(str((you as Dictionary).get("role", lobby_role)))
		role = TableLobby.command_role(lobby_role)
		display_name = str((you as Dictionary).get("name", display_name))
	lobby_changed.emit(lobby)


func _take_turns(raw: Variant) -> void:
	if raw is Dictionary and not (raw as Dictionary).is_empty():
		turns = raw as Dictionary
		turns_changed.emit(turns)


func _load(snapshot: Variant) -> bool:
	var r := store.load_snapshot(snapshot as Dictionary if snapshot is Dictionary else {})
	if not r.ok:
		problem.emit(r.message)
	return r.ok


## Net T8: now and then the host sends a checksum of what this player should have. A mismatch means the
## copy drifted: say so in the log and ask for the whole picture again (silent for the player).
func _check_sum(body: Dictionary) -> void:
	if not body.has("sum") or store.last_seq != int(body.get("at", -1)):
		return
	if Visibility.replica_checksum(store.state) != int(body["sum"]):
		problem.emit("out of sync at #%d" % store.last_seq)
		transport.send(host_peer, Envelope.encode(&"sync"))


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
