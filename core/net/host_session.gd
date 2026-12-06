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
## Phase 3 asset transfer: sends players the files their view of the table points at (core/net/assets).
var assets: AssetHost = null
## Phase 3: the table's one dice host (core/dice): every roll at this table (the battle through
## CombatDice.new(host.dice), chat /r and random tables later) is committed, rolled and logged by it.
var dice: DiceHost = DiceHost.new()

var _client_of: Dictionary[int, String] = {}  # peer -> client id, once they've said hello
var _peer_of: Dictionary[String, int] = {}    # client id -> peer
var _pending: Dictionary[int, int] = {}       # peer -> ticks when they connected, until hello
var _bucket: Dictionary[int, Vector2] = {}    # peer -> (tokens, ticks at last refill)
var _flood: Dictionary[int, int] = {}
var _said_bye: Dictionary[int, bool] = {}
var _last_ping := 0
var _last_tick := 0
## Net T1: a player whose view needs a fresh snapshot gets at most one per RESYNC_EVERY_MS; events that come
## in between ride in it (a resync storm cost the DM's PC a third of its CPU).
const RESYNC_EVERY_MS := 250
var _resync_due: Dictionary[int, bool] = {}
var _resync_sent: Dictionary[int, int] = {}
## Net T8: every SUM_EVERY batches a player is sent a checksum of what they should have, to catch drift.
const SUM_EVERY := 50
var _sum_count: Dictionary[int, int] = {}
## A gap between ticks longer than this is a stalled main thread (a table loading), not people being slow.
const STALL_MS := 1500
var _syncing := false


func _init(authoritative: StateStore, t: Transport, table_lobby: TableLobby = null) -> void:
	store = authoritative
	transport = t
	lobby = table_lobby if table_lobby != null else TableLobby.new()
	TablePermissions.use_lobby(lobby)  # who may move a hero's token: seat holder, stand-in or DM (held weakly)
	turns.dice = dice  # Phase 3: declarations and the battle share one committed roll sequence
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
	turns.modifiers_for = _hero_modifiers  # a method Callable: no reference cycle (see TurnDesk.modifiers_for)
	lobby.start_over_requested.connect(link_heroes.bind(true))
	lobby.seat_removed.connect(_on_seat_removed)
	store.events_applied.connect(_on_character_events)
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
	turns.tick()  # Phase 6.7: reaction prompts pass when their timer runs out
	var now := Time.get_ticks_msec()
	if _last_tick > 0 and now - _last_tick > STALL_MS:
		for peer: int in _pending.keys():
			_pending[peer] += now - _last_tick  # a stall on this PC doesn't count against a newcomer's hello
	_last_tick = now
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
	for peer: int in _resync_due.keys():
		if not _client_of.has(peer):
			_resync_due.erase(peer)
		elif now - int(_resync_sent.get(peer, 0)) >= RESYNC_EVERY_MS:
			_resync_due.erase(peer)
			_resync_sent[peer] = now
			transport.send(peer, Envelope.encode(&"snapshot", {"snapshot": _snapshot_for(_client_of[peer])}))
	if assets != null:
		assets.tick()  # Phase 3 asset transfer


## Versions that can play together: the same major and minor number (patches may differ).
static func compatible(a: String, b: String) -> bool:
	var pa := a.split(".")
	var pb := b.split(".")
	return pa.size() >= 2 and pb.size() >= 2 and pa[0] == pb[0] and pa[1] == pb[1]


## Tells everyone the DM is closing the table, so nobody's Lantern tries to reconnect. Call before closing
## the transport.
func close_table(message: String = "The DM closed the table. Thanks for playing!") -> void:
	TablePermissions.use_lobby(null)  # the table's rules go back to token owners
	for peer in _client_of:
		if _client_of[peer] != TableLobby.DM_CLIENT:
			transport.send(peer, Envelope.encode(&"kicked", {"message": message, "closed": true}))


# ------------------------------------------------------------------------------------------------ messages

func _on_message(peer: int, text: String) -> void:
	if _client_of.get(peer, "") != TableLobby.DM_CLIENT and not _take_token(peer):
		return  # the DM's own seat is never throttled (a burst of DM commands was being dropped)
	var decoded := Envelope.decode(text)
	if not decoded.ok:
		if decoded.code == &"wrong_version" and str(Envelope.peek(text).get("kind", "")) == "hello":
			_refuse_other_version(peer, text)
		elif decoded.code == &"too_big" and _client_of.has(peer):
			var who_sent := str(lobby.person(_client_of[peer]).get("name", "A player"))
			problem.emit("%s sent something too big to take: %s" % [who_sent, decoded.message])
			transport.send(peer, Envelope.encode(&"notice", {"text": "What you just sent was too big for the DM's PC to take, so it didn't arrive. %s" % decoded.message, "kind": "warning"}))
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
		&"asset":
			if assets != null:
				assets.on_message(peer, client_id, body)  # Phase 3 asset transfer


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
	# Builds come every 30 minutes and Envelope.VERSION already guards the wire format, so a different build is
	# never refused: the player is told where to get the DM's.
	var their_build := str(body.get("build", ""))
	var my_build := AppInfo.build()
	if not their_build.is_empty() and not my_build.is_empty() and their_build != my_build:
		transport.send(peer, Envelope.encode(&"notice", {"text": "The DM is on build %s and you're on build %s: download the latest from the group's link." % [my_build, their_build], "kind": "warning"}))
	if lobby.person(client_id)["status"] == TableLobby.WAITING:
		transport.send(peer, Envelope.encode(&"waiting", {"message": "You're at the door. The DM will let you in shortly.", "table": str(lobby.setup.get("table/campaign_name", ""))}))
	else:
		_welcome(peer, client_id)


func _welcome(peer: int, client_id: String) -> void:
	var p := lobby.person(client_id)
	var role := TableLobby.command_role(p["role"])
	var text := Envelope.encode(&"welcome", {
		"actor": p["actor"], "role": String(role), "lobby_role": String(p["role"]), "name": p["name"],
		"resume": p["resume"], "host_app": app_version, "snapshot": _snapshot_for(client_id), "lobby": lobby.view_for(client_id),
		"turns": turns.view_for(String(p["actor"]), TableLobby.is_dm_role(p["role"]))})
	# Never a silent no-show (D2-SYS-74): a table too big to send, or a send that fails, is said to both sides.
	var size := Envelope.byte_size(text, Envelope.MAX_FROM_HOST)
	if size > Envelope.MAX_FROM_HOST:
		var why := "The table is too big to send in one go (%d MB; the limit is %d MB)." % [size >> 20, Envelope.MAX_FROM_HOST >> 20]
		problem.emit("%s couldn't join: %s" % [p["name"], why])
		transport.send(peer, Envelope.encode(&"join_refused", {"code": "too_big", "message": why + " Ask the DM to check the campaign's size."}))
		return
	if not transport.send(peer, text):
		problem.emit("Couldn't send the table to %s (%d KB): they'll get it when they reconnect." % [p["name"], size >> 10])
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
	if lobby.phase == TableLobby.PHASE_PREP and role != CommandContext.DM and not _allowed_during_prep(cmd.type):
		# The DM is building the next scene: players wait (the map is hidden), but can still talk and sort
		# their own sheet and inventory. Refused here on the host, not just hidden in the UI.
		_refuse(peer, cmd.id, cmd.type, Result.fail(&"setting_scene", "The DM is setting the scene. Hang tight!"))
		return
	cmd.actor = String(who["actor"])  # whatever the message claimed
	var ctx := CommandContext.new(cmd.actor, role, int(clock.call()))
	var done := store.dispatch(cmd, ctx)
	if done.ok:
		commands_run += 1
		if done.value is Array and (done.value as Array).is_empty():
			transport.send(peer, Envelope.encode(&"done", {"id": cmd.id}))  # nothing to broadcast: say so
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
				var hero := str(args.get("hero", ""))
				if not hero.is_empty() and not lobby.can_control(actor, hero):
					r = Result.fail(&"not_yours", "You can't act for that hero right now. The DM can make you their stand-in.")
				else:
					var shown := String(who["name"])
					if not hero.is_empty():
						var hname := lobby.hero_name(hero)
						shown = hname if String(who["seat"]) == hero else "%s (played by %s)" % [hname, who["name"]]
					r = turns.submit(actor, shown, args)
		"withdraw":
			r = turns.withdraw(actor, str(args.get("id", "")))
		"approve", "change", "revise", "decline", "done", "roll", "contested", "hold", "ride", "resolve":
			r = turns.answer(op, str(args.get("id", "")), args) if dm else Result.fail(&"dm_only", "Only the DM answers declarations.")
		"call":
			# Phase 6.6: the DM asks one, several or everyone for a roll (secret, group, DC).
			if dm:
				r = turns.call_for_rolls(_call_targets(args.get("who", ["all"])), args)
			else:
				r = Result.fail(&"dm_only", "Only the DM asks for rolls.")
		"call_roll":
			# The asked player rolls; the DM may roll for someone ("who") who can't right now.
			var by := str(args.get("who", actor)) if dm else actor
			r = turns.answer_call(str(args.get("id", "")), by, str(args.get("seed", "")).left(64))
		"override":
			# Phase 6.9: the DM changes a total, as the table's "Changing a die result" rule allows.
			if dm:
				var where := {}
				if args.has("call"):
					where = {"call": str(args["call"]), "who": str(args.get("who", ""))}
				else:
					where = {"declaration": str(args.get("id", "")), "side": str(args.get("side", "player"))}
				r = turns.override(where, int(args.get("total", 0)), str(args.get("note", "")))
			else:
				r = Result.fail(&"dm_only", "Only the DM can change a roll.")
		"react":
			# Phase 6.7: the player answers a reaction prompt (Use it / Let it pass).
			if dm and bool(args.get("for_player", false)):
				r = turns.answer_reaction_for(str(args.get("id", "")), StringName(str(args.get("choice", "pass"))))
			else:
				r = turns.answer_reaction(actor, str(args.get("id", "")), StringName(str(args.get("choice", "pass"))))
		"react_pref":
			r = turns.set_reaction_pref(actor, str(args.get("kind", "")), str(args.get("mode", "ask")))
		"free_roll":
			# A sheet button's roll (Phase 6): rolled here with the table's dice, never on the player's PC.
			var req: Variant = args.get("request", {})
			r = turns.free_roll(actor, String(who["name"]), req as Dictionary if req is Dictionary else {}, str(args.get("seed", "")).left(64), bool(args.get("hidden", false)))
		"call_close":
			r = turns.close_call(str(args.get("id", ""))) if dm else Result.fail(&"dm_only", "Only the DM closes a roll.")
		"roll_now":
			# The player (or whoever controls the hero right now) rolls what the DM asked for.
			var d := turns.declaration(str(args.get("id", "")))
			var hero := str(d.get("hero", ""))
			if d.is_empty() or not (String(d["actor"]) == actor or (not hero.is_empty() and lobby.can_control(actor, hero))):
				r = Result.fail(&"not_yours", "That roll isn't yours to make.")
			else:
				r = turns.player_roll(str(args.get("id", "")), str(args.get("seed", "")).left(64))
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


## The roller's bonuses for a check, from their hero's character (core/character's derived numbers).
func _hero_modifiers(decl: Dictionary, label: String) -> Array:
	var hero := str(decl.get("hero", ""))
	if hero.is_empty():
		for p in lobby.people():
			if String(p["actor"]) == str(decl.get("actor", "")):
				hero = String(p["seat"])
	var chr := str(LobbyHeroes.linked(store.state).get(hero, ""))
	return LobbyHeroes.check_modifiers(store.state, chr, label) if not chr.is_empty() else []


func _sync_turn_mode() -> void:
	turns.mode = str(lobby.setup.get("play/declarations", "always"))
	turns.fudging = str(lobby.setup.get("play/fudging", "never"))


func _broadcast_turns() -> void:
	for peer in _client_of:
		var p := lobby.person(_client_of[peer])
		if p.is_empty() or p["status"] == TableLobby.WAITING:
			continue
		var dm_view := TableLobby.is_dm_role(p["role"])
		var view := turns.view_for(String(p["actor"]), dm_view)
		if dm_view:
			view["passives"] = _passives()  # Phase 6.6: the DM's passive-scores panel
		transport.send(peer, Envelope.encode(&"turns", {"turns": view}))


## Who a roll call goes to: ["all"] = every player here, else the actors given. [{"actor", "name", "hero"}]
func _call_targets(raw: Variant) -> Array:
	var wanted: Array = raw as Array if raw is Array else ["all"]
	var out: Array = []
	for p in lobby.people():
		if p["role"] != TableLobby.ROLE_PLAYER or p["status"] != TableLobby.HERE:
			continue
		if wanted.has("all") or wanted.has(String(p["actor"])):
			out.append({"actor": p["actor"], "name": p["name"], "hero": p["seat"]})
	return out


## Passive Perception, Insight and Investigation (10 + the check's modifier) per seated hero, for the DM.
func _passives() -> Dictionary:
	var out := {}
	var linked := LobbyHeroes.linked(store.state)
	for hero: String in linked:
		var row := {"name": lobby.hero_name(hero)}
		for check: String in ["Perception", "Insight", "Investigation"]:
			var total := 10
			for m: Variant in LobbyHeroes.check_modifiers(store.state, String(linked[hero]), check):
				total += int((m as Dictionary).get("value", 0))
			row[check.to_lower()] = total
		out[hero] = row
	return out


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

## Gives every seat its character in the game state (LobbyHeroes): the one linked already, or a new one
## from the party's starter file; `fresh` resets linked ones ("Start over"). Runs as the DM.
func link_heroes(fresh: bool = false) -> void:
	var ctx := CommandContext.new(DM_ACTOR, CommandContext.DM, int(clock.call()))
	var names := {}
	for s: Variant in lobby.setup.get("seats", []):
		names[String((s as Dictionary).get("id", ""))] = String((s as Dictionary).get("character", ""))
	var cmds := LobbyHeroes.setup_commands(store.state, _seat_ids(), fresh, names, int(lobby.setup.get("rules/starting_level", 1)))
	var pol := LobbyHeroes.policy_command(lobby.setup)  # D2-SYS-68: the setup's levelling rule applies to the campaign
	if pol != null:
		cmds.append(pol)
	for cmd in cmds:
		var r := store.dispatch(cmd, ctx)
		if not r.ok and r.code != &"no_change":
			problem.emit(r.message)
	_broadcast_lobby()


## A hero's seat was removed: its character is unlinked (kept, with its sheet, in the campaign's characters,
## so the DM can bring it back or delete it from the Characters screen). The table drops its token on
## `hero_removed`.
signal hero_removed(hero_id: String, character_id: String)


func _on_seat_removed(hero: String) -> void:
	var chr := str(LobbyHeroes.linked(store.state).get(hero, ""))
	if not chr.is_empty():
		var ctx := CommandContext.new(DM_ACTOR, CommandContext.DM, int(clock.call()))
		store.dispatch(Command.create(LobbyHeroes.CLAIM, {"id": chr, "owner": "", "seat": ""}), ctx)
	hero_removed.emit(hero, chr)


func _seat_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for s: Variant in lobby.setup.get("seats", []):
		out.append(String((s as Dictionary).get("id", "")))
	return out


## Who sits in a seat owns its character (character.claim, as the DM), so sheet rights follow the lobby;
## then the lobby's public cards are refreshed from the characters.
func _sync_heroes() -> void:
	var seats := _seat_ids()
	var cards := LobbyHeroes.cards(store.state, seats)
	var ctx := CommandContext.new(DM_ACTOR, CommandContext.DM, int(clock.call()))
	var view := lobby.view_for(TableLobby.DM_CLIENT)
	for s: Variant in view.get("seats", []):
		var hero := String((s as Dictionary)["id"])
		if not cards.has(hero):
			continue
		var want := String((s as Dictionary).get("taken_by", ""))
		if want != String((cards[hero] as Dictionary).get("owner", "")):
			var cmd := LobbyHeroes.claim_command(store.state, hero, want)
			if cmd != null:
				store.dispatch(cmd, ctx)
	lobby.hero_cards = LobbyHeroes.cards(store.state, seats)


func _on_character_events(applied: Array[GameEvent]) -> void:
	for e in applied:
		if String(e.type).begins_with("character."):
			lobby.hero_cards = LobbyHeroes.cards(store.state, _seat_ids())
			return


func _broadcast_lobby() -> void:
	if not _syncing:
		_syncing = true
		_sync_heroes()
		_syncing = false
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
	_resync_due.erase(peer)
	_resync_sent.erase(peer)
	_sum_count.erase(peer)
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
			if bool(shown["resync"]) or _resync_due.has(peer):
				_resync_due[peer] = true  # sent from tick(), at most one per RESYNC_EVERY_MS; later events ride in it
			else:
				var body := {"events": shown["events"]}
				_sum_count[peer] = int(_sum_count.get(peer, 0)) + 1
				if _sum_count[peer] % SUM_EVERY == 0:
					body["sum"] = visibility.checksum(store.state, v)
					body["at"] = store.last_seq
				transport.send(peer, Envelope.encode(&"events", body))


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
## What players may still do while the DM sets the scene (TableLobby.PHASE_PREP): talk, show they're typing
## or away, and manage their own sheet's inventory, coins and notes. Lobby and seat requests and the X-card
## aren't commands, so they're never stopped here.
static func _allowed_during_prep(command_type: StringName) -> bool:
	return _spectators_may(command_type) or command_type == PresenceModule.SET_STATUS or command_type in [
		CharacterModule.ITEM_ADD, CharacterModule.ITEM_REMOVE, CharacterModule.ITEM_UPDATE, CharacterModule.COINS, CharacterModule.EDIT]


static func _spectators_may(command_type: StringName) -> bool:
	return ChatModule.ALWAYS_ALLOWED.has(command_type) or command_type == PresenceModule.TYPING
