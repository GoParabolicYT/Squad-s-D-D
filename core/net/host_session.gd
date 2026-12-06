class_name HostSession
extends RefCounted
## The DM's machine: owns the real state, runs every command, and tells everyone what happened.
##
## The DM's own screen is a ClientSession too, linked over loopback (MASTER_PLAN 1.8), so the DM and the
## players go through exactly the same path. Who sent something comes from the connection, never from the
## message itself (ADR 0005). A refusal goes back to the sender only; accepted events go to everyone in.
##
## The door: a newcomer must say hello within HELLO_TIMEOUT_MS, with the current join secret (or their
## resume token when coming back) and a compatible version. The lobby (TableLobby) decides the rest, and
## each person is sent only their own view of it.

signal player_joined(actor: String, display_name: String, role: StringName)
signal player_left(actor: String, display_name: String)
signal command_refused(actor: String, command_type: StringName, message: String)
signal problem(message: String)

const DM_ACTOR := "dm"
const MAX_NAME_LENGTH := 32
const HELLO_TIMEOUT_MS := 10000
const PING_EVERY_MS := 2000
const BUCKET_SIZE := 60.0     # messages someone may send in one burst
const BUCKET_REFILL := 30.0   # ...and per second after that
const FLOOD_LIMIT := 300      # messages dropped for flooding before we hang up on them

var store: StateStore
var transport: Transport
var lobby: TableLobby
## Turn declarations waiting for, or answered by, the DM (core/turns/turn_desk.gd).
var turns: TurnDesk = TurnDesk.new()
## Proves the DM's own seat is the DM. It never leaves this process.
var dm_key: String = Ids.make("key_")
var app_version := AppInfo.version()
var clock: Callable = func() -> int: return int(Time.get_unix_time_from_system() * 1000.0)
var commands_run := 0
var commands_refused := 0
var messages_dropped := 0
## Phase 3 spoiler firewall: what each person may be sent (core/net/visibility.gd).
var visibility: Visibility

var _client_of: Dictionary[int, String] = {}  # peer -> client id, once they've said hello
var _peer_of: Dictionary[String, int] = {}    # client id -> peer
var _pending: Dictionary[int, int] = {}       # peer -> ticks when they connected, until hello
var _bucket: Dictionary[int, Vector2] = {}    # peer -> (tokens, ticks at last refill)
var _flood: Dictionary[int, int] = {}
var _said_bye: Dictionary[int, bool] = {}
var _last_ping := 0


func _init(authoritative: StateStore, t: Transport, table_lobby: TableLobby = null) -> void:
	store = authoritative
	transport = t
	lobby = table_lobby if table_lobby != null else TableLobby.new()
	transport.peer_connected.connect(_on_peer_connected)
	transport.peer_disconnected.connect(_on_peer_disconnected)
	transport.message_received.connect(_on_message)
	store.events_applied.connect(_on_events_applied)
	lobby.changed.connect(_broadcast_lobby)
	lobby.notice.connect(_on_lobby_notice)
	lobby.admitted.connect(_on_admitted)
	lobby.removed.connect(_on_removed)
	lobby.changed.connect(_sync_turn_mode)
	turns.changed.connect(_broadcast_turns)
	turns.notice.connect(_on_turn_notice)
	_sync_turn_mode()
	# Phase 3 spoiler firewall: every module with project() is found through the registry.
	visibility = Visibility.new(store.registry)
	if OS.is_debug_build():
		for root in visibility.unprojected_roots(store.state):
			push_warning("Spoiler firewall: nothing projects state[\"%s\"], so every player gets the DM's copy of it. Give its module a static project(state, viewer) (core/net/visibility.gd)." % root)


## Everyone connected and let in: [{"actor", "name", "role" (for commands), "lobby_role", "peer"}].
func people() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for peer in _client_of:
		var p := lobby.person(_client_of[peer])
		if p.is_empty() or p["status"] == TableLobby.WAITING:
			continue
		out.append({"actor": p["actor"], "name": p["name"], "role": TableLobby.command_role(p["role"]), "lobby_role": p["role"], "peer": peer})
	return out


func peer_of(client_id: String) -> int:
	return _peer_of.get(client_id, -1)


## Call about once a frame: drops silent connections and refreshes everyone's ping.
func tick() -> void:
	var now := Time.get_ticks_msec()
	for peer: int in _pending.keys():
		if now - _pending[peer] > HELLO_TIMEOUT_MS:
			_pending.erase(peer)
			transport.disconnect_peer(peer)
	if now - _last_ping >= PING_EVERY_MS:
		_last_ping = now
		var pings := {}
		for peer in _client_of:
			pings[_client_of[peer]] = maxi(transport.ping(peer), 0)
		lobby.update_pings(pings)


## Versions that can play together: the same major and minor number (patches may differ).
static func compatible(a: String, b: String) -> bool:
	var pa := a.split(".")
	var pb := b.split(".")
	return pa.size() >= 2 and pb.size() >= 2 and pa[0] == pb[0] and pa[1] == pb[1]


## Tells everyone the DM is closing the table, so nobody's Lantern tries to reconnect. Call before closing
## the transport.
func close_table(message: String = "The DM closed the table. Thanks for playing!") -> void:
	for peer in _client_of:
		if _client_of[peer] != TableLobby.DM_CLIENT:
			transport.send(peer, Envelope.encode(&"kicked", {"message": message, "closed": true}))


# ------------------------------------------------------------------------------------------------ messages

func _on_message(peer: int, text: String) -> void:
	if not _take_token(peer):
		return
	var decoded := Envelope.decode(text)
	if not decoded.ok:
		if decoded.code == &"wrong_version" and str(Envelope.peek(text).get("kind", "")) == "hello":
			_refuse_other_version(peer, text)
		else:
			problem.emit(decoded.message)
		return
	var msg: Dictionary = decoded.value
	var kind := StringName(msg["kind"])
	var body: Dictionary = msg["body"]
	if not _client_of.has(peer):
		if kind == &"hello":
			_on_hello(peer, body)
		elif kind == &"bye":
			transport.disconnect_peer(peer)
		return
	var client_id := _client_of[peer]
	var who := lobby.person(client_id)
	if who.is_empty():
		return
	if kind == &"bye":
		_said_bye[peer] = true
		transport.disconnect_peer(peer)
		return
	if who["status"] == TableLobby.WAITING:
		return  # at the door: nothing to do until they're let in
	match kind:
		&"command":
			_on_command(peer, who, body)
		&"lobby":
			_on_lobby(peer, client_id, body)
		&"turn":
			_on_turn(peer, who, body)
		&"sync":
			transport.send(peer, Envelope.encode(&"snapshot", {"snapshot": _snapshot_for(client_id)}))  # Phase 3 spoiler firewall


func _on_hello(peer: int, body: Dictionary) -> void:
	_pending.erase(peer)
	var their_app := str(body.get("app", ""))
	if not their_app.is_empty() and not compatible(their_app, app_version):
		_refuse_join(peer, &"version", _version_message(their_app))
		return
	var display_name := str(body.get("name", "")).strip_edges().left(MAX_NAME_LENGTH)
	var client_id := ""
	if not dm_key.is_empty() and str(body.get("dm_key", "")) == dm_key:
		client_id = TableLobby.DM_CLIENT
		if lobby.person(client_id).is_empty():
			lobby.add_dm(display_name)
		else:
			lobby.person(client_id)["status"] = TableLobby.HERE
	else:
		client_id = str(body.get("client_id", ""))
		var r := lobby.admit(client_id, display_name, str(body.get("secret", "")), str(body.get("resume", "")))
		if not r.ok:
			_refuse_join(peer, r.code, r.message)
			return
	# One connection per person: joining again (a second window, or a reconnect before the old link timed
	# out) replaces the old connection.
	if _peer_of.has(client_id) and _peer_of[client_id] != peer:
		var old := _peer_of[client_id]
		_client_of.erase(old)
		transport.send(old, Envelope.encode(&"kicked", {"message": "You joined this table from another window, so this one was disconnected."}))
		transport.disconnect_peer(old)
	_client_of[peer] = client_id
	_peer_of[client_id] = peer
	if lobby.person(client_id)["status"] == TableLobby.WAITING:
		transport.send(peer, Envelope.encode(&"waiting", {"message": "You're at the door. The DM will let you in shortly.", "table": str(lobby.setup.get("table/campaign_name", ""))}))
	else:
		_welcome(peer, client_id)


func _welcome(peer: int, client_id: String) -> void:
	var p := lobby.person(client_id)
	var role := TableLobby.command_role(p["role"])
	transport.send(peer, Envelope.encode(&"welcome", {
		"actor": p["actor"], "role": String(role), "lobby_role": String(p["role"]), "name": p["name"],
		"resume": p["resume"], "host_app": app_version, "snapshot": _snapshot_for(client_id), "lobby": lobby.view_for(client_id),
		"turns": turns.view_for(String(p["actor"]), TableLobby.is_dm_role(p["role"]))}))
	player_joined.emit(String(p["actor"]), String(p["name"]), role)
	_broadcast_lobby()


func _on_command(peer: int, who: Dictionary, body: Dictionary) -> void:
	var role := TableLobby.command_role(who["role"])
	var parsed := Command.from_dict(body)
	if not parsed.ok:
		_refuse(peer, str(body.get("id", "")), StringName(str(body.get("type", ""))), parsed)
		return
	var cmd: Command = parsed.value
	if role == CommandContext.SPECTATOR and not _spectators_may(cmd.type):
		_refuse(peer, cmd.id, cmd.type, Result.fail(&"spectator", "Spectators can watch but can't change anything. Ask the DM for a seat."))
		return
	cmd.actor = String(who["actor"])  # whatever the message claimed
	var ctx := CommandContext.new(cmd.actor, role, int(clock.call()))
	var done := store.dispatch(cmd, ctx)
	if done.ok:
		commands_run += 1
	else:
		_refuse(peer, cmd.id, cmd.type, done)


func _on_lobby(peer: int, client_id: String, body: Dictionary) -> void:
	var op := str(body.get("op", ""))
	var args: Variant = body.get("args", {})
	var r := lobby.handle(client_id, op, args as Dictionary if args is Dictionary else {})
	if not r.ok:
		_refuse(peer, "", StringName("lobby." + op), r)


func _on_turn(peer: int, who: Dictionary, body: Dictionary) -> void:
	var op := str(body.get("op", ""))
	var raw: Variant = body.get("args", {})
	var args: Dictionary = raw as Dictionary if raw is Dictionary else {}
	var actor := String(who["actor"])
	var dm := TableLobby.is_dm_role(who["role"])
	var r: Result
	match op:
		"submit":
			if who["role"] == TableLobby.ROLE_SPECTATOR:
				r = Result.fail(&"spectator", "Spectators watch; they don't take turns. Ask the DM for a seat.")
			else:
				r = turns.submit(actor, String(who["name"]), args)
		"withdraw":
			r = turns.withdraw(actor, str(args.get("id", "")))
		"approve", "change", "revise", "decline", "done":
			r = turns.answer(op, str(args.get("id", "")), args) if dm else Result.fail(&"dm_only", "Only the DM answers declarations.")
		"spotlight":
			if dm:
				turns.set_spotlight(str(args.get("actor", "")), bool(args.get("combat", false)))
				r = Result.success()
			else:
				r = Result.fail(&"dm_only", "Only the DM moves the spotlight.")
		_:
			r = Result.fail(&"unknown", "Lantern doesn't know how to \"%s\" a turn." % op)
	if not r.ok:
		_refuse(peer, "", StringName("turn." + op), r)


func _sync_turn_mode() -> void:
	turns.mode = str(lobby.setup.get("play/declarations", "always"))


func _broadcast_turns() -> void:
	for peer in _client_of:
		var p := lobby.person(_client_of[peer])
		if p.is_empty() or p["status"] == TableLobby.WAITING:
			continue
		transport.send(peer, Envelope.encode(&"turns", {"turns": turns.view_for(String(p["actor"]), TableLobby.is_dm_role(p["role"]))}))


func _on_turn_notice(to: String, text: String, kind: StringName) -> void:
	var body := {"text": text, "kind": String(kind)}
	for peer in _client_of:
		var p := lobby.person(_client_of[peer])
		if p.is_empty() or p["status"] == TableLobby.WAITING:
			continue
		var dm := TableLobby.is_dm_role(p["role"])
		if to == "all" or (to == "dm" and dm) or to == String(p["actor"]):
			transport.send(peer, Envelope.encode(&"notice", body))


func _refuse(peer: int, cmd_id: String, command_type: StringName, why: Result) -> void:
	commands_refused += 1
	transport.send(peer, Envelope.encode(&"rejected", {"id": cmd_id, "type": String(command_type), "code": String(why.code), "message": why.message}))
	var who := lobby.person(_client_of.get(peer, ""))
	command_refused.emit(str(who.get("actor", "")), command_type, why.message)


func _refuse_join(peer: int, code: StringName, message: String) -> void:
	transport.send(peer, Envelope.encode(&"join_refused", {"code": String(code), "message": message, "host_app": app_version}))
	transport.disconnect_peer(peer)


## Someone on a different protocol says hello: answer in a form every version can read (Envelope.peek).
func _refuse_other_version(peer: int, text: String) -> void:
	var raw := Envelope.peek(text)
	var body: Variant = raw.get("body", {})
	var their_app := str((body as Dictionary).get("app", "another version")) if body is Dictionary else "another version"
	_refuse_join(peer, &"version", _version_message(their_app))


func _version_message(their_app: String) -> String:
	return "The DM is on Lantern %s and you're on %s. Everyone needs the same version to play together: ask the DM for the Lantern %s installer." % [app_version, their_app, app_version]


# ------------------------------------------------------------------------------------------------ lobby out

func _broadcast_lobby() -> void:
	for peer in _client_of:
		var id := _client_of[peer]
		var p := lobby.person(id)
		if p.is_empty() or p["status"] == TableLobby.WAITING:
			continue
		transport.send(peer, Envelope.encode(&"lobby", {"lobby": lobby.view_for(id)}))


func _on_lobby_notice(to: String, text: String, kind: StringName) -> void:
	var body := {"text": text, "kind": String(kind)}
	for peer in _client_of:
		var id := _client_of[peer]
		var p := lobby.person(id)
		if p.is_empty() or (p["status"] == TableLobby.WAITING and to != id):
			continue
		var dm := TableLobby.is_dm_role(p["role"])
		var wanted := false
		match to:
			"all": wanted = true
			"dm": wanted = dm
			"players": wanted = not dm
			_: wanted = id == to
		if wanted:
			transport.send(peer, Envelope.encode(&"notice", body))


func _on_admitted(client_id: String) -> void:
	var peer := peer_of(client_id)
	if peer != -1:
		_welcome(peer, client_id)


func _on_removed(client_id: String, message: String) -> void:
	var peer := peer_of(client_id)
	if peer == -1:
		return
	transport.send(peer, Envelope.encode(&"kicked", {"message": message}))
	_client_of.erase(peer)
	_peer_of.erase(client_id)
	transport.disconnect_peer(peer)


# ------------------------------------------------------------------------------------------------ links

func _on_peer_connected(peer: int) -> void:
	_pending[peer] = Time.get_ticks_msec()
	_bucket[peer] = Vector2(BUCKET_SIZE, Time.get_ticks_msec())


func _on_peer_disconnected(peer: int) -> void:
	_pending.erase(peer)
	_bucket.erase(peer)
	_flood.erase(peer)
	var bye: bool = _said_bye.get(peer, false)
	_said_bye.erase(peer)
	if not _client_of.has(peer):
		return
	var id := _client_of[peer]
	_client_of.erase(peer)
	if _peer_of.get(id, -1) == peer:
		_peer_of.erase(id)
	var p := lobby.person(id)
	var was_in: bool = not p.is_empty() and p["status"] != TableLobby.WAITING
	lobby.disconnected(id, bye)
	if was_in:
		player_left.emit(String(p["actor"]), String(p["name"]))


func _take_token(peer: int) -> bool:
	var now := Time.get_ticks_msec()
	var b: Vector2 = _bucket.get(peer, Vector2(BUCKET_SIZE, now))
	var tokens := minf(BUCKET_SIZE, b.x + (now - b.y) / 1000.0 * BUCKET_REFILL)
	if tokens < 1.0:
		messages_dropped += 1
		_flood[peer] = int(_flood.get(peer, 0)) + 1
		_bucket[peer] = Vector2(tokens, now)
		if _flood[peer] > FLOOD_LIMIT:
			transport.disconnect_peer(peer)
		return false
	_bucket[peer] = Vector2(tokens - 1.0, now)
	return true


func _on_events_applied(applied: Array[GameEvent]) -> void:
	var list: Array = []
	for e in applied:
		list.append(e.to_dict())
	var text := Envelope.encode(&"events", {"events": list})
	for peer in _client_of:
		var p := lobby.person(_client_of[peer])
		if not p.is_empty() and p["status"] != TableLobby.WAITING:
			if TableLobby.is_dm_role(p["role"]):
				transport.send(peer, text)
				continue
			# Phase 3 spoiler firewall: each player gets their own projection of the events, or a fresh
			# projected snapshot when what they may see changed.
			var v := _viewer_of(_client_of[peer])
			var shown := visibility.project_events(list, v, store.state)
			if bool(shown["resync"]):
				transport.send(peer, Envelope.encode(&"snapshot", {"snapshot": visibility.snapshot_for(store, v)}))
			else:
				transport.send(peer, Envelope.encode(&"events", {"events": shown["events"]}))


# ------------------------------------------------------------------------------------------------ Phase 3 spoiler firewall

## Who `client_id` is to the firewall (the DM and co-DMs see everything).
func _viewer_of(client_id: String) -> Dictionary:
	var p := lobby.person(client_id)
	return visibility.viewer(store.state, str(p.get("actor", "")), str(p.get("role", "")))


## The snapshot `client_id` may receive: the DM's own for the DM and co-DMs, a projection for everyone else.
func _snapshot_for(client_id: String) -> Dictionary:
	var p := lobby.person(client_id)
	if p.is_empty() or TableLobby.is_dm_role(p["role"]):
		return store.to_snapshot()
	return visibility.snapshot_for(store, _viewer_of(client_id))


## Spectators watch, but may still talk out of character (and show they're typing).
static func _spectators_may(command_type: StringName) -> bool:
	return ChatModule.ALWAYS_ALLOWED.has(command_type) or command_type == PresenceModule.TYPING
