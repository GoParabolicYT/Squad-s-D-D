class_name NetService
extends Node
## Autoload `Net`: hosting and joining.
##
## - host_local(): a table inside this process only (the demo table and tests). Callers open the Store.
## - host_online(setup): the DM's real table. The DM's own seat joins over loopback; friends connect over
##   EnetTransport (encrypted UDP, straight to this PC). The router is asked to open the port (UPnP), and
##   the join code carries the best address found. Net opens the Store on the DM's seat.
## - join(code): a friend's seat at the DM's table, reconnecting by itself if the line drops. Net opens the
##   Store once the DM's table lets them in.
##
## Objects are never dropped in the middle of their own signal (a transport hanging up inside its poll):
## they're parked in a graveyard and released at the start of the next frame.

signal hosting_started
signal hosting_stopped
signal player_joined(display_name: String)
signal player_left(display_name: String)
signal lobby_changed(view: Dictionary)
signal code_changed(code_text: String)
signal reach_changed(reach: Dictionary)
## For a joining player: &"connecting", &"hello", &"waiting", &"joined", &"reconnecting", &"failed", &"left".
signal join_state_changed(state: StringName, text: String)
## Phase 6: a sheet button's roll came back from the DM's PC, in the sheet's own result shape (SheetRolls).
signal sheet_rolled(request: Dictionary, result: Dictionary)

enum Mode { OFFLINE, LOCAL, HOSTING, JOINING, JOINED }

const RECONNECT_DELAYS: PackedFloat32Array = [1.0, 2.0, 4.0, 8.0, 15.0]

var mode := Mode.OFFLINE
var host: HostSession
var host_store: StateStore
var lobby: TableLobby
## This PC's own seat: the DM's when hosting, the player's when joined.
var seat: ClientSession
var invite: InviteCode = null
var reach: Dictionary = {}
var test_players: Array[ClientSession] = []
var table_id := ""
var join_state: StringName = &""
var join_message := ""
## Set false to skip asking the router (tests do, through the test profile).
var allow_upnp := true
## Phase 3 asset transfer: maps and pictures for this PC's seat (core/net/assets/asset_client.gd).
## Net.assets.request(sha), .path_for(sha), .ready(sha), .progress(sha), .status_text(sha, "map").
var assets: AssetClient = AssetClient.new(AssetStore.for_cache())

var _host_end: LoopbackTransport
var _mux: MuxTransport
var _direct: EnetTransport
var _ends: Array[Transport] = []
var _opener: RouterDoor = null  # Phase 3: RouterDoor replaced PortOpener (same start/is_done/finish/close)
var _router_answered := false  # the current router check's answer has been handled (shown once)
## Phase 8: keeps the turn desk's spotlight on whoever's turn it is in combat, for the table's lifetime.
var _combat_link: CombatDeskLink = null
## Phase 6.7 in battle: heroes' opportunity attacks become reaction prompts for their controllers.
var _combat_reactions: CombatReactions = null
var _event_times: Array[int] = []
var _graveyard: Array[RefCounted] = []
var _join_code: InviteCode = null
var _join_name := ""
var _resume := ""
var _reconnect_try := 0
var _reconnect_at := 0
var _leaving := false
var _saved_setup_hash := 0
var _next_test := 1
## The sky's clock on the DM's PC (core/powers): how often time flow and weather patterns move on.
const SKY_TICK_S := 10.0
var _sky_check: PackedStringArray = []  # maps that may need the story's sky
var _sky_shift_min := 0.0  # calendar minutes to pass on to every map's clock
var _sky_acc := 0.0
var _sheet_waiting: Array[Dictionary] = []
var _secrets: Dictionary[String, PackedByteArray] = {}  # table -> its join secret, kept across restarts in this run  # sheet rolls this player asked for, oldest first
var _seen_rolls: Dictionary = {}  # free-roll ids already heard in the turn view
var _rolls_primed := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	allow_upnp = not AppPaths.profile().begins_with("test")  # any test profile ("test", "test-<copy>")


func _exit_tree() -> void:
	stop()  # tell every seat the table closed, release the port, and ask the router to forget it
	_graveyard.clear()


func _process(delta: float) -> void:
	_graveyard.clear()
	if host != null:
		host.tick()  # Net T1: due resyncs go out before this frame's messages are read
	poll()
	if host != null:
		tick_sky(delta)
	_poll_assets()  # Phase 3 asset transfer
	# Once per check: RouterDoor stays "done" after it answers (it's kept so stop() can close the forward), so
	# without the flag the answer, its toast and its sound repeated every frame (owner report, 2026-12-06).
	if _opener != null and not _router_answered and _opener.is_done():
		_router_answered = true
		_on_router_answer(_door_answer(_opener.finish()))  # Phase 3: RouterDoor's report, read as before
	if _reconnect_at > 0 and Time.get_ticks_msec() >= _reconnect_at:
		_reconnect_at = 0
		_connect(true)


func poll() -> void:
	for end in _ends:
		end.poll()


func is_hosting() -> bool:
	return host != null


func is_online_host() -> bool:
	return mode == Mode.HOSTING


func is_joined() -> bool:
	return mode == Mode.JOINED


## A table is open on this PC as the DM, or as a player connected (or reconnecting) to one.
func is_at_table() -> bool:
	return mode != Mode.OFFLINE


# ------------------------------------------------------------------------------------------------ local

## Starts a table on this machine only and returns the DM's own seat (already linked; joined after a poll).
func host_local(dm_name: String = "DM") -> ClientSession:
	stop()
	host_store = StateStore.new(Modules.registry(), Modules.initial_state())
	if Vault.is_open():  # Phase 2: continue the open campaign, and journal every event to disk first
		if host_store.load_snapshot(Vault.loaded).ok:
			Vault.attach(host_store)
	lobby = TableLobby.new()
	_host_end = LoopbackTransport.new()
	_ends = [_host_end]
	host = HostSession.new(host_store, _host_end, lobby)
	_wire_host()
	CharacterModule.control = CharacterModule.lobby_control(lobby)  # Phase 5: sheet rights follow the lobby
	_combat_link = CombatDeskLink.new(host.store, host.turns)  # Phase 8: the spotlight follows initiative
	_combat_reactions = CombatReactions.new(host.store, host.turns, lobby, host.dice)
	_combat_reactions.dice.rolled.connect(note_combat_roll)
	_use_table_dice()
	host.turns.spotlight_changed.connect(_on_spotlight)  # interiors: everyone's view follows whose turn it is
	_give_overland_reveals()
	_wire_sky()  # the DM's sky: story defaults, the calendar, time flow and weather patterns
	mode = Mode.LOCAL
	seat = _seat(dm_name, host.dm_key)
	_wire_seat(seat)  # the local table's seat drives Net.lobby_changed and notices, as online and joined seats do
	hosting_started.emit()
	return seat


## A pretend player on this machine, to see what a player sees and test permissions.
func add_test_player(display_name: String) -> ClientSession:
	assert(is_hosting(), "host first")
	var join := {"client_id": "test_player_%d" % _next_test, "secret": lobby.secret.hex_encode()}
	_next_test += 1
	var s := _seat(display_name, "", join)
	test_players.append(s)
	return s


func remove_test_player(s: ClientSession) -> void:
	s.leave()
	test_players.erase(s)


# ------------------------------------------------------------------------------------------------ hosting

## Opens the DM's table to the network with `setup` (TableSetup values). Ok: the DM's seat.
## `any_port`: let the OS pick a free port instead of the setup's (tests and rehearsals: never fixed ports,
## QA-025). The join code always carries the port actually opened.
func host_online(setup: Dictionary, profile_id: String = "", any_port: bool = false) -> Result:
	stop()
	var cleaned := TableSetup.clean(setup)
	var port := 0 if any_port else int(cleaned["connection/port"])
	var direct := EnetTransport.new()
	var listening := direct.listen(port, HostKey.server_options(), int(cleaned["table/max_players"]) + 6)
	if not listening.ok:
		return listening
	host_store = StateStore.new(Modules.registry(), Modules.initial_state())
	if Vault.is_open():  # Phase 2: continue the open campaign, and journal every event to disk first
		if host_store.load_snapshot(Vault.loaded).ok:
			Vault.attach(host_store)
	lobby = TableLobby.new()
	lobby.setup = cleaned
	lobby.secret = _secret_for(profile_id)  # Net T4: the same secret after a restart, so friends reconnect by themselves
	_mux = MuxTransport.new()
	_host_end = LoopbackTransport.new()
	_mux.add(_host_end)
	_mux.add(direct)
	_direct = direct
	_ends = [_mux]
	host = HostSession.new(host_store, _mux, lobby)
	_wire_host()
	# Phase 5: who may change which character follows the lobby (TableLobby.can_control): the seated player,
	# a stand-in (without the owner's private notes), the DM piloting a dropped player's hero.
	CharacterModule.control = CharacterModule.lobby_control(lobby)
	_combat_link = CombatDeskLink.new(host.store, host.turns)  # Phase 8: the spotlight follows initiative
	_combat_reactions = CombatReactions.new(host.store, host.turns, lobby, host.dice)
	_combat_reactions.dice.rolled.connect(note_combat_roll)
	_use_table_dice()
	host.turns.spotlight_changed.connect(_on_spotlight)  # interiors: everyone's view follows whose turn it is
	_give_overland_reveals()
	_wire_sky()  # the DM's sky: story defaults, the calendar, time flow and weather patterns
	mode = Mode.HOSTING
	seat = _seat(str(cleaned["table/dm_name"]), host.dm_key)
	_wire_seat(seat)
	Store.open(seat)
	_set_reach(_first_reach(cleaned))
	_make_code()
	if allow_upnp and bool(cleaned["connection/open_router"]) and String(cleaned["connection/address"]) in ["auto", "internet"]:
		_opener = RouterDoor.new()  # Phase 3
		_router_answered = false
		_opener.start(port)
	var saved := TableProfiles.save(cleaned, profile_id)
	host.link_heroes(String(cleaned["story/start"]) == "fresh")  # every seat gets its character (core/character)
	table_id = String(saved.value) if saved.ok else ""
	if not table_id.is_empty():
		_secrets[table_id] = lobby.secret  # a restart of this table (by its id) keeps the friends' invite working
		TableProfiles.keep_secret(table_id, lobby.secret.hex_encode())  # and so does an app restart
	_saved_setup_hash = JSON.stringify(cleaned).hash()
	lobby.changed.connect(_on_lobby_changed)  # from here on, setup edits in the lobby are saved
	hosting_started.emit()
	return Result.success(seat)


## A new join code: the old one stops working for newcomers (people already in, and anyone reconnecting
## with their resume token, are unaffected).
func _secret_for(table: String) -> PackedByteArray:
	if table.is_empty():
		return InviteCode.new_secret()  # a new, unsaved table: its own secret (kept once it has an id)
	if not _secrets.has(table):
		var kept := TableProfiles.secret_of(table)  # the saved table's own, after an app restart
		_secrets[table] = kept.hex_decode() if not kept.is_empty() else InviteCode.new_secret()
	return _secrets[table]


func new_code() -> void:
	if mode != Mode.HOSTING:
		return
	lobby.secret = InviteCode.new_secret()
	_secrets[table_id] = lobby.secret
	TableProfiles.keep_secret(table_id, lobby.secret.hex_encode())  # a new code retires the old secret for good
	_make_code()


func listen_port() -> int:
	return _direct.local_port() if _direct != null and mode == Mode.HOSTING else 0


## The port friends connect to: the one actually opened (the setup's, or the OS's pick for any_port).
func _open_port() -> int:
	if _direct != null and _direct.local_port() > 0:
		return _direct.local_port()
	return int(lobby.setup.get("connection/port", InviteCode.DEFAULT_PORT)) if lobby != null else InviteCode.DEFAULT_PORT


func _make_code() -> void:
	var address := String(reach.get("address", "127.0.0.1"))
	var r := InviteCode.create(address, _open_port(), lobby.secret)
	if not r.ok:
		Bus.toast("The address %s can't go in a join code (%s). Using this PC's address instead." % [address, r.message], Bus.WARNING)
		r = InviteCode.create("127.0.0.1", _open_port(), lobby.secret)
	invite = r.value
	lobby.code_text = invite.text()
	lobby.changed.emit()
	code_changed.emit(invite.text())


## Where the code points before the router answers, and what to tell the DM about it.
func _first_reach(setup: Dictionary) -> Dictionary:
	var p := int(setup["connection/port"])
	var home := NetAddresses.home_address()
	match String(setup["connection/address"]):
		"this_pc":
			return _reach(&"this_pc", "127.0.0.1", "Testing mode: only this PC can join.", "Change Address in the join code under Connection to let friends in.")
		"custom":
			var custom := String(setup["connection/custom_address"])
			if NetAddresses.is_valid(custom):
				return _reach(&"custom", custom, "The code uses the address you chose: %s." % custom, "Friends connect to %s, port %d (UDP). Make sure that address reaches this PC." % [custom, p])
			Bus.toast("The address under Connection isn't a valid IP address, so the code uses your home network address.", Bus.WARNING)
	if home.is_empty():
		return _reach(&"no_network", "127.0.0.1", "This PC isn't on a network.", "Connect to your home network (Wi-Fi or cable) and host again.")
	if String(setup["connection/address"]) == "home" or not allow_upnp or not bool(setup["connection/open_router"]):
		return _reach(&"home", home, "Friends on your home network can join.", "To let friends join over the internet, open port %d (UDP) to this PC (%s) on your router. Connection help shows how." % [p, home])
	return _reach(&"checking", home, "Asking your router to open the door…", "Lantern is asking your router to forward port %d to this PC. Friends on your home network can already join." % p)


func _on_router_answer(r: Dictionary) -> void:
	_opener_result_logged(r)
	if mode != Mode.HOSTING:
		return
	var p := int(lobby.setup["connection/port"])
	var home := NetAddresses.home_address()
	var external := str(r.get("external", ""))
	var kind := NetAddresses.classify(external) if not external.is_empty() else NetAddresses.INVALID
	if bool(r.get("ok", false)) and kind == NetAddresses.PUBLIC:
		_set_reach(_reach(&"internet", external, "Friends anywhere can join with this code.", "Your router opened port %d and your internet address is %s. When a friend joins from outside, this turns into a tick." % [p, external]))
	elif kind == NetAddresses.CGNAT:
		_set_reach(_reach(&"cgnat", home, "Your internet provider shares your address with other homes.", "This is called carrier-grade NAT: friends can't reach your PC from the internet, whatever the router does. Options: ask your provider for a public IPv4 address, or use a virtual network your group already trusts and type its address under Connection. Friends on your home network can still join."))
	elif bool(r.get("ok", false)) and kind == NetAddresses.PRIVATE:
		_set_reach(_reach(&"double_nat", home, "Your router sits behind another router.", "Your router opened the port, but its own internet side is another private network (%s). Open port %d on the outer router too, or put one of them in bridge mode. Friends on your home network can join." % [external, p]))
	else:
		_set_reach(_reach(&"home", home, "Only people on your home network can join right now.", "%s To let friends join over the internet, open port %d (UDP) to this PC (%s) on your router, or turn on UPnP. Connection help shows how." % [str(r.get("detail", "")), p, home]))
	_make_code()
	if reach["state"] == &"internet":
		Bus.toast("Your router opened the door: friends anywhere can join with your code.", Bus.SUCCESS)
	else:
		Bus.toast(str(reach["headline"]), Bus.WARNING)


func _opener_result_logged(r: Dictionary) -> void:
	Log.info("Router check: ok=%s reason=%s" % [str(r.get("ok", false)), str(r.get("reason", ""))])


## Phase 3: RouterDoor's answer in the shape _on_router_answer reads (PortOpener's). "ok" means the router
## made the forward (RouterDoor's "mapped"), as it did for PortOpener; what the outside address means is
## still decided above. The report is r.value when the door opened, else r.details.
static func _door_answer(r: Result) -> Dictionary:
	var raw: Variant = r.value if r.ok else r.details
	var report: Dictionary = raw if raw is Dictionary else {}
	return {"ok": r.ok or bool(report.get("mapped", false)), "external": str(report.get("external_address", "")),
		"reason": str(report.get("verdict", r.code)), "detail": r.message, "guide": str(report.get("guide", ""))}


func _reach(state: StringName, address: String, headline: String, detail: String) -> Dictionary:
	return {"state": state, "address": address, "headline": headline, "detail": detail, "port": _open_port(),
		"home": NetAddresses.home_address(), "confirmed": bool(reach.get("confirmed", false))}


func _set_reach(r: Dictionary) -> void:
	reach = r
	if lobby != null:
		lobby.reach = r
		lobby.changed.emit()
	reach_changed.emit(r)


func _on_lobby_changed() -> void:
	if mode != Mode.HOSTING:
		return
	SessionRoster.sync(host_store, lobby)  # story: seated players become the story roster (give-to menus, party vitals)
	var h := JSON.stringify(lobby.setup).hash()
	if h != _saved_setup_hash:
		_saved_setup_hash = h
		var saved := TableProfiles.save(lobby.setup, table_id)
		if saved.ok:
			table_id = String(saved.value)


# ------------------------------------------------------------------------------------------------ joining

## Connects to the DM's table. Progress arrives through join_state_changed; once in, the Store is open.
func join(code: InviteCode, display_name: String) -> Result:
	stop()
	_join_code = code
	_join_name = display_name
	_resume = ""
	var last := PlayerIdentity.last_table()
	if str(last.get("code", "")) == code.text():
		_resume = str(last.get("resume", ""))  # rejoining the same table: come back to the same seat
	_reconnect_try = 0
	return _connect(false)


## Leaves the DM's table on purpose (no reconnecting).
func leave() -> void:
	if mode == Mode.JOINING or mode == Mode.JOINED:
		_leaving = true
		if seat != null:
			seat.leave()
		_set_join_state(&"left", "You left the table.")
	stop()


func cancel_join() -> void:
	leave()


func _connect(reconnecting: bool) -> Result:
	_retire_ends()
	var direct := EnetTransport.new()
	var r := direct.connect_to(_join_code.host, _join_code.port)
	if not r.ok:
		_join_failed(r.code, r.message)
		return r
	direct.connection_failed.connect(_on_connection_failed)
	direct.peer_connected.connect(func(_p: int) -> void: _set_join_state(&"hello", "Connected. Checking your code with the DM's table…"))
	_direct = direct
	_ends = [direct]
	var join_info := {"client_id": PlayerIdentity.client_id(), "secret": _join_code.secret.hex_encode(), "resume": _resume}
	seat = ClientSession.new(StateStore.new(Modules.registry()), direct, _join_name, "", join_info)
	_wire_seat(seat)
	seat.joined.connect(_on_joined)
	seat.left.connect(_on_seat_left)
	seat.waiting_at_door.connect(func(message: String) -> void: _set_join_state(&"waiting", message))
	seat.join_refused.connect(func(_c: StringName, message: String) -> void: _join_failed(_c, message))
	seat.kicked.connect(func(message: String) -> void: _join_failed(&"kicked", message))
	mode = Mode.JOINING
	if reconnecting:
		_set_join_state(&"reconnecting", "Reconnecting to the DM's table (try %d of %d)…" % [_reconnect_try, RECONNECT_DELAYS.size()])
	else:
		_set_join_state(&"connecting", "Reaching the DM's PC at %s…" % _join_code.host)
	return Result.success()


func _on_joined(_actor: String, _role: StringName) -> void:
	mode = Mode.JOINED
	var again := _reconnect_try > 0
	_reconnect_try = 0
	_resume = seat.resume
	PlayerIdentity.remember_table(_join_code.text(), str((seat.lobby.get("setup", {}) as Dictionary).get("table/campaign_name", "")), _resume)
	Store.open(seat)
	_set_join_state(&"joined", "Back at the table." if again else "You're in!")


func _on_seat_left() -> void:
	if _leaving or mode == Mode.OFFLINE or seat == null or seat.sent_away:
		return
	if mode == Mode.JOINED or _reconnect_try > 0:
		_schedule_reconnect()
	else:
		_join_failed(&"dropped", "The DM's table closed the connection before you got in. Try again in a moment.")


func _on_connection_failed(reason: StringName) -> void:
	if _leaving or mode == Mode.OFFLINE:
		return
	if _reconnect_try > 0:
		_schedule_reconnect()
		return
	match reason:
		&"timeout":
			_join_failed(reason, "Couldn't reach the DM's PC. Check that the DM is hosting right now. If they are, their router may not be letting Lantern through yet: the DM can open Connection help in their lobby.")
		&"refused":
			_join_failed(reason, "The DM's PC turned the connection down. The DM may have just stopped hosting: ask them to check their lobby.")
		_:
			_join_failed(reason, "The connection failed. Check your internet connection, then try again.")


func _schedule_reconnect() -> void:
	if _reconnect_try >= RECONNECT_DELAYS.size():
		_join_failed(&"lost", "Couldn't get back to the DM's table. Check your internet connection, then join again: you'll get your seat back.")
		return
	var delay := RECONNECT_DELAYS[_reconnect_try]
	_reconnect_try += 1
	_retire_ends()
	mode = Mode.JOINING
	_reconnect_at = Time.get_ticks_msec() + int(delay * 1000.0)
	_set_join_state(&"reconnecting", "Lost the connection to the DM. Trying again in %d s (try %d of %d)…" % [int(delay), _reconnect_try, RECONNECT_DELAYS.size()])


func _join_failed(code: StringName, message: String) -> void:
	join_message = message
	Log.info("Join ended: %s" % code)
	stop()
	_set_join_state(&"failed", message)


func _set_join_state(state: StringName, text: String) -> void:
	join_state = state
	join_message = text
	join_state_changed.emit(state, text)


# ------------------------------------------------------------------------------------------------ shared

func stop() -> void:
	_reconnect_at = 0
	var was_hosting := host != null
	mode = Mode.OFFLINE  # first, so hang-ups heard while closing don't start a reconnect or a second stop
	if _opener != null:
		_opener.close()
		_opener = null
	if host != null and _mux != null:
		host.close_table()
	if _host_end != null and _mux == null:
		_host_end.close()
	if _mux != null:
		_mux.close()
	if _direct != null:
		_direct.close()
	poll()
	_retire(_combat_link)
	_combat_link = null
	_retire(_combat_reactions)
	_combat_reactions = null
	TableDice.clear()  # the table closed: chat and random tables fall back to their own dice
	_drop_hero_keeper()
	_sheet_waiting.clear()
	_sky_check.clear()
	_sky_shift_min = 0.0
	_sky_acc = 0.0
	_seen_rolls.clear()
	_rolls_primed = false
	RandomTableModule.use_dice(Callable())
	OverlandModule.set_reveal_table({})  # the table closed: no hidden places held any more
	_retire(host)
	Vault.detach()  # not close_campaign(): host_local/host_online call stop() right after opening one
	CharacterModule.reset_control()  # the table closed: no lobby decides sheet rights any more
	_retire(host_store)
	_retire(lobby)
	_retire(seat)
	_retire(_host_end)
	_retire(_mux)
	_retire(_direct)
	for t in test_players:
		_retire(t)
	for e in _ends:
		_retire(e)
	host = null
	host_store = null
	lobby = null
	seat = null
	_host_end = null
	_mux = null
	_direct = null
	_ends = []
	test_players = []
	_event_times.clear()
	invite = null
	reach = {}
	table_id = ""
	_leaving = false
	if was_hosting:
		hosting_stopped.emit()


func events_per_second() -> int:
	var cutoff := Time.get_ticks_msec() - 1000
	while not _event_times.is_empty() and _event_times[0] < cutoff:
		_event_times.pop_front()
	return _event_times.size()


func stats() -> Dictionary:
	if mode == Mode.JOINED or mode == Mode.JOINING:
		var s := _direct.stats() if _direct != null else {}
		s["hosting"] = false
		s["joined"] = mode == Mode.JOINED
		return s
	if not is_hosting():
		return {"hosting": false}
	var s := _mux.stats() if _mux != null else _host_end.stats()
	s["hosting"] = true
	s["online"] = mode == Mode.HOSTING
	s["events"] = host_store.last_seq
	s["events_per_second"] = events_per_second()
	s["commands_run"] = host.commands_run
	s["commands_refused"] = host.commands_refused
	s["dropped"] = host.messages_dropped
	return s


## Phase 9 overland: the host needs the world's reveal table (what to draw for a place the DM reveals), even
## if the DM never opens the overland screen. world/ can be missing (helper mirrors, a player's install), so
## its scripts are loaded by path and the step is skipped quietly without them. WorldSecrets.read() looks in
## the DM's user data first, then res://. The table never leaves the DM's PC: OverlandModule projects per player.
func _give_overland_reveals() -> void:
	_give_world_reveals()
	OverlandSecrets.host_setup(host.store)  # the world's DM-only reveals: its reveal table, and what the party already knows (once)


func _give_world_reveals() -> void:
	const SECRETS := "res://world/scripts/world_secrets.gd"
	const DATA := "res://world/scripts/world_data.gd"
	if not ResourceLoader.exists(SECRETS) or not ResourceLoader.exists(DATA):
		return
	var ws := load(SECRETS) as GDScript
	var wd := load(DATA) as GDScript
	if ws == null or wd == null:
		return
	var world: Object = wd.new()
	if world == null or not bool(world.call(&"load_world")):
		return
	var table: Variant = ws.call(&"reveal_table", ws.call(&"read"), world)
	if table is Dictionary:
		OverlandModule.set_reveal_table(table as Dictionary)


## Every roll outside the battle and the turn desk (chat's /r, random tables) uses the table's one dice host.
func _use_table_dice() -> void:
	TableDice.use(host.dice)
	RandomTableModule.use_dice(_table_die)


## Whose turn it is changed: the interiors' "turn" camera follows that hero (dispatched as the DM, once per change).
func _on_spotlight(actor: String, _combat: bool) -> void:
	if host == null:
		return
	var r := host.store.dispatch(LobbyHeroes.turn_command(lobby, actor), CommandContext.new(HostSession.DM_ACTOR, CommandContext.DM, int(Time.get_unix_time_from_system() * 1000.0)))
	if not r.ok and r.code != &"no_change":
		Log.warn("Interiors couldn't follow the turn: %s" % r.message)


func _table_die(sides: int) -> int:
	return TableDice.die(sides)


func _wire_host() -> void:
	host.player_joined.connect(_on_host_player_joined)
	host.player_left.connect(func(_actor: String, display_name: String) -> void: player_left.emit(display_name))
	host_store.events_applied.connect(_count_events)
	host.assets = AssetHost.new(host, AssetStore.for_table())  # Phase 3 asset transfer: the DM's files


func _on_host_player_joined(actor: String, display_name: String, _role: StringName) -> void:
	player_joined.emit(display_name)
	if mode != Mode.HOSTING or bool(reach.get("confirmed", false)):
		return
	# The first friend from outside proves the door is open (MASTER_PLAN 3.12, no outside server needed).
	for p in host.people():
		if String(p["actor"]) == actor and NetAddresses.classify(_mux.address_of(int(p["peer"]))) == NetAddresses.PUBLIC:
			reach["confirmed"] = true
			_set_reach(reach)


func _wire_seat(s: ClientSession) -> void:
	if s == null or s.has_meta(&"net_wired"):
		return  # once per seat (tests and screens may wire a seat that hosting already wired)
	s.set_meta(&"net_wired", true)
	s.lobby_changed.connect(_on_seat_lobby)
	s.notice.connect(_on_notice)
	s.turns_changed.connect(_on_seat_turns)
	s.refused.connect(_on_seat_refused)
	HandoutNotifier.watch(s)  # story: "New handout" toasts when the DM gives this player one


## A sheet button's roll (a RollHook request) at a table: rolled on the DM's PC with the table's dice
## (TurnDesk.free_roll), never on a player's PC. On the DM's PC the result comes back at once; on a player's
## PC this returns {"pending": true, ...} and `sheet_rolled` brings the result. {} with no table, or for what
## the table's dice don't roll this way (ability scores): the sheet keeps its own roll. `hidden`: only you and
## the DM see it.
func sheet_roll(hook: Dictionary, hidden: bool = false) -> Dictionary:
	var req := SheetRolls.to_request(hook)
	if req == null or seat == null:
		return {}
	var seed := Crypto.new().generate_random_bytes(8).hex_encode()
	if host != null:
		var who := seat.actor if not seat.actor.is_empty() else HostSession.DM_ACTOR
		var r := host.turns.free_roll(who, seat.display_name, req.to_dict(), seed, hidden)
		if not r.ok:
			Bus.toast(r.message, Bus.WARNING)
			return {}
		var out := SheetRolls.to_hook_result(r.value, hook)
		sheet_rolled.emit(hook, out)
		return out
	if mode != Mode.JOINED:
		return {}
	var sent := seat.turn_request("free_roll", {"request": req.to_dict(), "seed": seed, "hidden": hidden})
	if not sent.ok:
		Bus.toast(sent.message, Bus.WARNING)
		return {}
	_sheet_waiting.append(hook)
	return {"pending": true, "label": String(hook.get("label", "")), "formula": String(hook.get("formula", ""))}


# ------------------------------------------------------------------------------------------------ the sky

func _wire_sky() -> void:
	host_store.events_applied.connect(_on_host_sky_events)
	var maps: Variant = StateStore.read(host_store.state, "table/maps", {})
	if maps is Dictionary:
		for id: Variant in maps:
			_sky_check.append(String(id))


func _on_host_sky_events(events: Array[GameEvent]) -> void:
	for e in events:
		match e.type:
			TableModule.MAP_ADDED:
				_sky_check.append(String((e.payload.get("map", {}) as Dictionary).get("id", "")))
			TableModule.ACTIVE_CHANGED:
				_sky_check.append(String(e.payload.get("after", "")))
			CalendarModule.ADVANCED:
				_sky_shift_min += float(e.payload.get("by", 0))  # an undone advance comes back negative


## Called every frame on the DM's PC (tests call it with their own delta): gives new maps the story's sky,
## passes calendar time on to every map's clock, and moves time flow and weather patterns on every
## SKY_TICK_S. All of it as ambient events every PC receives.
func tick_sky(delta: float) -> void:
	if host == null or host_store == null:
		return
	if not _sky_check.is_empty():
		var ids := _sky_check
		_sky_check = PackedStringArray()
		for id in ids:
			_apply_story_sky(id)
	_sky_acc += delta
	var dt := 0.0
	if _sky_acc >= SKY_TICK_S:
		dt = _sky_acc
		_sky_acc = 0.0
	var shift := _sky_shift_min
	_sky_shift_min = 0.0
	if dt <= 0.0 and is_zero_approx(shift):
		return
	var st := host_store.state
	var rate := PowersModule.flow_rate(st)
	var maps := {}
	var skies: Variant = StateStore.read(st, PowersModule.ROOT + "/sky", {})
	if not skies is Dictionary:
		return
	for id: Variant in skies:
		var entry: Dictionary = (skies as Dictionary)[id]
		var v := {}
		var hours := shift / 60.0 + rate * dt / 3600.0
		if not is_zero_approx(hours):
			v["hour"] = float(entry.get("hour", 12.0)) + hours
		var p: Variant = entry.get("pattern", {})
		if p is Dictionary and not (p as Dictionary).is_empty() and dt > 0.0:
			var pat := (p as Dictionary).duplicate(true)
			pat["elapsed_s"] = float(pat.get("elapsed_s", 0.0)) + dt
			v["elapsed_s"] = pat["elapsed_s"]
			var w := SkyMath.weather_of(pat, pat.get("base", {}) as Dictionary)
			if JsonUtil.round_trip(w) != JsonUtil.round_trip(PowersModule.weather(st, String(id))):
				v["weather"] = w
		if not v.is_empty():
			maps[String(id)] = v
	if maps.is_empty():
		return
	var r := host_store.dispatch(Command.create(PowersModule.SKY_TICK, {"maps": maps}), CommandContext.new(HostSession.DM_ACTOR, CommandContext.DM, int(Time.get_unix_time_from_system() * 1000.0)))
	if not r.ok and r.code != &"no_change":
		Log.warn("The sky couldn't move on: %s" % r.message)


## The story's own sky (SkyStory) for a map the first time it's on the table. Maps the story says nothing
## about keep their own look until the DM sets a sky.
func _apply_story_sky(map_id: String) -> void:
	if map_id.is_empty() or not PowersModule.sky_entry(host_store.state, map_id).is_empty():
		return
	var m: Variant = StateStore.read(host_store.state, "table/maps/" + map_id, {})
	if not m is Dictionary or (m as Dictionary).is_empty():
		return
	var d := SkyStory.default_for(map_id, String((m as Dictionary).get("name", "")))
	if d.is_empty():
		return
	var sky := {"hour": float(d.get("hour", 12.0)), "region": String(d.get("region", "")), "label": String(d.get("label", "")), "note": String(d.get("note", ""))}
	if d.get("pattern") is Dictionary:
		sky["pattern"] = d["pattern"]
	var r := host_store.dispatch(Command.create(PowersModule.SKY_DEFAULT, {"map": map_id, "sky": sky, "weather": d.get("weather", {})}),
		CommandContext.new(HostSession.DM_ACTOR, CommandContext.DM, int(Time.get_unix_time_from_system() * 1000.0)))
	if not r.ok and r.code != &"no_change":
		Log.warn("The story's sky for %s didn't apply: %s" % [map_id, r.message])


## Every roll the battle's dice make on the DM's PC joins the table's recent rolls (TurnDesk.note_roll), so
## players see combat dice too. Hidden rolls show them only that the DM rolled. Connect any host-side
## CombatDice here: `dice.rolled.connect(Net.note_combat_roll)`.
func note_combat_roll(r: RollResult, hidden: bool) -> void:
	if host == null or r == null:
		return
	var who := r.request.actor if r.request != null and not r.request.actor.is_empty() else HostSession.DM_ACTOR
	host.turns.note_roll(who, _roller_name(who), r.to_dict(), hidden)


func _roller_name(actor: String) -> String:
	if lobby != null:
		for p in lobby.people():
			if String(p["actor"]) == actor:
				return String(p["name"])
	return "DM"  # the DM's own rolls and the monsters'


## The DM's world powers (PowersPalette): a save for every hero caught in an area, asked of whoever holds
## each hero right now (its player or stand-in; a hero nobody holds is left to the DM). DC shown.
func ask_saves(heroes: Array, label: String, dc: int) -> Result:
	if host == null or seat == null or lobby == null:
		return Result.fail(&"not_hosting", "Only the DM's table asks for saves.")
	var who: Array = []
	for h: Variant in heroes:
		for actor in lobby.controllers_of(String(h)):
			if actor != HostSession.DM_ACTOR and not who.has(actor):
				who.append(actor)
	if who.is_empty():
		return Result.fail(&"no_one", "No player holds those heroes right now.")
	return seat.turn_request("call", {"who": who, "label": label, "dc": dc, "dc_hidden": false})


## A player's PC: the DM's PC rolled one of our sheet rolls (it shows up in the turn view's "rolls").
func _on_seat_turns(view: Dictionary) -> void:
	if mode != Mode.JOINED or seat == null:
		return
	for e: Variant in view.get("rolls", []):
		if not e is Dictionary:
			continue
		var entry: Dictionary = e
		var id := str(entry.get("id", ""))
		if id.is_empty() or _seen_rolls.has(id):
			continue
		_seen_rolls[id] = true
		if _rolls_primed and str(entry.get("actor", "")) == seat.actor and not _sheet_waiting.is_empty():
			var hook: Dictionary = _sheet_waiting.pop_front()
			var res: Variant = entry.get("result", {})
			sheet_rolled.emit(hook, SheetRolls.to_hook_result(res as Dictionary if res is Dictionary else {}, hook))
	_rolls_primed = true


func _on_seat_refused(command_type: StringName, _code: StringName, _message: String) -> void:
	if command_type == &"turn.free_roll" and not _sheet_waiting.is_empty():
		_sheet_waiting.pop_front()  # that roll never happened: don't pair the next result with it


func _on_seat_lobby(view: Dictionary) -> void:
	if mode == Mode.JOINED:
		_keep_my_hero(view)
		_ensure_hero_keeper()
	lobby_changed.emit(view)


## Phase 14 (sheet_ui's HeroCopy): a player's PC keeps versioned copies of their own heroes while seated
## (HeroCopyKeeper, 1.5 s after each change and when the seat closes). The DM's PC has the host's saves.
var _hero_keeper: Node = null


func _ensure_hero_keeper() -> void:
	if seat == null or seat.actor.is_empty():
		return
	if _hero_keeper != null and is_instance_valid(_hero_keeper):
		if _hero_keeper.get("store") == seat.store:
			return
		_drop_hero_keeper()  # a reconnect made a new seat: keep copies from its store
	_hero_keeper = HeroCopyKeeper.new(seat.store, seat.actor)
	add_child(_hero_keeper)


func _drop_hero_keeper() -> void:
	if _hero_keeper != null and is_instance_valid(_hero_keeper):
		_hero_keeper.queue_free()  # it keeps one last copy as it leaves
	_hero_keeper = null


## A player keeps a copy of their character's save file on their own PC (MASTER_PLAN 4.4), in the
## heroes stream's export format (CharacterIO), under characters/tables/ so it never collides with the
## characters they keep themselves.
func _keep_my_hero(_view: Dictionary) -> void:
	if seat == null or seat.actor.is_empty():
		return
	for rec in CharacterModule.owned_by(seat.store.state, seat.actor):
		var w := AtomicFile.write_text(AppPaths.characters_dir() + "tables/%s.json" % String(rec["id"]), CharacterIO.to_json(rec))
		if not w.ok:
			Log.warn(w.message)


func _on_notice(text: String, kind: StringName) -> void:
	Bus.toast(text, kind)


func _seat(display_name: String, dm_key: String = "", join_info: Dictionary = {}) -> ClientSession:
	var end := LoopbackTransport.new()
	LoopbackTransport.link(_host_end, end)
	_ends.append(end)
	return ClientSession.new(StateStore.new(Modules.registry()), end, display_name, dm_key, join_info)


func _count_events(applied: Array[GameEvent]) -> void:
	var now := Time.get_ticks_msec()
	for i in applied.size():
		_event_times.append(now)


func _retire_ends() -> void:
	for e in _ends:
		e.close()
		_retire(e)
	_ends = []
	_retire(seat)
	_retire(_direct)
	_direct = null


func _retire(o: RefCounted) -> void:
	if o != null:
		_graveyard.append(o)


## Phase 3 asset transfer: this PC's seat fetches what its table points at; the DM's own seat reads the
## DM's files directly. Every frame, from _process.
func _poll_assets() -> void:
	assets.local = host.assets.files if host != null and host.assets != null else null
	if assets.seat != seat:
		assets.bind(seat)
	assets.poll()
