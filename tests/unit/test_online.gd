extends TestCase
## Real connections: the host listens on UDP with DTLS encryption (EnetTransport + HostKey) and friends
## connect to 127.0.0.1, all in this process but through actual sockets. Covers joining with the code,
## stale codes, version mismatches, kicks and bans, reconnecting, an unreachable DM, the Net service's
## hosting, and a leak scan of every byte a player receives.

const TIMEOUT_MS := 6000

var port := 0
var host: HostSession
var lobby: TableLobby
var mux: MuxTransport
var host_direct: EnetTransport
var dm: ClientSession
var ends: Array[Transport] = []
var guests: Array[ClientSession] = []
var heard: Dictionary[String, PackedStringArray] = {}  # every message each guest received, for leak scans


func before_each() -> void:
	lobby = TableLobby.new()
	lobby.secret = PackedByteArray([7, 7, 7, 7])
	lobby.setup = TableSetup.preset(TableSetup.PRESET_OUR_CAMPAIGN)
	lobby.setup["table/dm_notes"] = "SECRET-DM-NOTE"
	lobby.setup["seats"] = TableSetup.validate_seats([{"id": "s1", "character": "Avander", "player": "Sam"}]).value
	lobby.code_text = "SECRET-CODE"
	mux = MuxTransport.new()
	var loop := LoopbackTransport.new()
	mux.add(loop)
	host_direct = EnetTransport.new()
	assert_ok(host_direct.listen(0, HostKey.server_options()))  # the OS picks a free port (QA-025: never fixed ports)
	port = host_direct.local_port()
	mux.add(host_direct)
	host = HostSession.new(StateStore.new(Modules.registry(), Modules.initial_state()), mux, lobby)
	var dm_end := LoopbackTransport.new()
	LoopbackTransport.link(loop, dm_end)
	dm = ClientSession.new(StateStore.new(Modules.registry()), dm_end, "Dee", host.dm_key)
	ends = [mux, dm_end]
	guests.clear()
	heard.clear()
	pump_until(func() -> bool: return dm.is_joined())


func after_each() -> void:
	for t in ends:
		t.close()
	pump(100)
	# Lambdas connected in the tests capture this test (a RefCounted): drop everything they hang on.
	ends.clear()
	guests.clear()
	heard.clear()
	host = null
	lobby = null
	mux = null
	host_direct = null
	dm = null


## A friend on "another PC": their own socket, their own identity.
func friend(display_name: String, client_id: String, secret: PackedByteArray = PackedByteArray([7, 7, 7, 7]), resume: String = "") -> ClientSession:
	var t := EnetTransport.new()
	assert_ok(t.connect_to("127.0.0.1", port))
	var s := ClientSession.new(StateStore.new(Modules.registry()), t, display_name, "", {"client_id": client_id, "secret": secret.hex_encode(), "resume": resume})
	heard[client_id] = PackedStringArray()
	t.message_received.connect(func(_p: int, text: String) -> void: heard[client_id].append(text))
	ends.append(t)
	guests.append(s)
	return s


func pump(ms: int) -> void:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		_poll_all()
		OS.delay_msec(4)


func pump_until(done: Callable, ms: int = TIMEOUT_MS) -> bool:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		_poll_all()
		if bool(done.call()):
			_poll_all()
			return true
		OS.delay_msec(4)
	return false


func _poll_all() -> void:
	for t in ends:
		t.poll()
	host.tick()


# ------------------------------------------------------------------------------------------------ tests

func test_two_friends_join_over_encrypted_udp_and_play() -> void:
	var sam := friend("Sam", "c_sam_000000001")
	var kim := friend("Kim", "c_kim_000000001")
	assert_true(pump_until(func() -> bool: return sam.is_joined() and kim.is_joined()), "both friends got in")
	assert_eq(host.people().size(), 3, "the DM and two friends")
	assert_eq(sam.lobby_role, TableLobby.ROLE_PLAYER)
	assert_eq(String(lobby.person("c_sam_000000001")["seat"]), "s1", "Sam got his reserved seat")
	sam.request(CounterModule.ADD, {"amount": 3})
	assert_true(pump_until(func() -> bool: return int(kim.store.get_value(CounterModule.PATH, 0)) == 3), "Kim sees Sam's change")
	assert_eq(int(dm.store.get_value(CounterModule.PATH, 0)), 3)
	assert_true(host_direct.ping(2) >= 0, "a ping is measured")


func test_a_stale_code_is_refused_with_a_reason() -> void:
	var eve := friend("Eve", "c_eve_000000001", PackedByteArray([1, 1, 1, 1]))
	var why := [""]
	eve.join_refused.connect(func(_c: StringName, m: String) -> void: why[0] = m)
	assert_true(pump_until(func() -> bool: return not String(why[0]).is_empty()))
	assert_has(String(why[0]), "new code")
	assert_false(eve.is_joined())


func test_a_different_version_hears_both_version_numbers() -> void:
	var old := friend("Old", "c_old_000000001")
	old.app_version = "9.4.0"
	var why := [""]
	old.join_refused.connect(func(_c: StringName, m: String) -> void: why[0] = m)
	assert_true(pump_until(func() -> bool: return not String(why[0]).is_empty()))
	assert_has(String(why[0]), "9.4.0")
	assert_has(String(why[0]), AppInfo.version())


func test_kicked_and_banned_friends_are_told_and_kept_out() -> void:
	var sam := friend("Sam", "c_sam_000000001")
	assert_true(pump_until(func() -> bool: return sam.is_joined()))
	var told := [""]
	var line := sam.transport  # captured instead of sam, so sam's own signal doesn't keep sam alive
	sam.kicked.connect(func(m: String) -> void:
		told[0] = m
		line.close())  # as Net does: a removed seat hangs up at once
	dm.lobby_request("ban", {"who": sam.actor})
	assert_true(pump_until(func() -> bool: return not String(told[0]).is_empty()))
	assert_has(String(told[0]), "removed you")
	var again := friend("Sam", "c_sam_000000001")
	var why := [""]
	again.join_refused.connect(func(code: StringName, _m: String) -> void: why[0] = String(code))
	assert_true(pump_until(func() -> bool: return not String(why[0]).is_empty()))
	assert_eq(why[0], "banned")


func test_a_dropped_friend_comes_back_to_the_same_seat_even_after_a_new_code() -> void:
	var sam := friend("Sam", "c_sam_000000001")
	assert_true(pump_until(func() -> bool: return sam.is_joined()))
	var actor := sam.actor
	var resume := sam.resume
	sam.transport.close()  # the cable is pulled
	assert_true(pump_until(func() -> bool: return lobby.person("c_sam_000000001")["status"] == TableLobby.AWAY), "the host notices")
	lobby.secret = PackedByteArray([8, 8, 8, 8])  # the DM made a new code meanwhile
	var back := friend("Sam", "c_sam_000000001", PackedByteArray([7, 7, 7, 7]), resume)
	assert_true(pump_until(func() -> bool: return back.is_joined()), "the resume token lets him back in")
	assert_eq(back.actor, actor, "same actor, so his undo history is still his")
	assert_eq(String(lobby.person("c_sam_000000001")["seat"]), "s1")


func test_the_lobby_reaches_players_without_anything_private() -> void:
	lobby.setup["table/approve_joins"] = true
	var sam := friend("Sam", "c_sam_000000001")
	var waited := [false]
	sam.waiting_at_door.connect(func(_m: String) -> void: waited[0] = true)
	assert_true(pump_until(func() -> bool: return bool(waited[0])), "Sam waits at the door")
	dm.lobby_request("let_in", {"who": String(lobby.person("c_sam_000000001")["actor"])})
	assert_true(pump_until(func() -> bool: return sam.is_joined()))
	var wanda := friend("Wanda", "c_wan_000000001")  # stays at the door
	pump_until(func() -> bool: return not (dm.lobby.get("waiting", []) as Array).is_empty())
	sam.lobby_request("x_card")
	dm.lobby_request("set_setup", {"key": "play/fudging", "value": "privately"})
	dm.lobby_request("start")
	assert_true(pump_until(func() -> bool: return String(sam.lobby.get("phase", "")) == "playing"), "the start reaches Sam")
	var all := "\n".join(heard["c_sam_000000001"])
	for secret: String in ["SECRET-DM-NOTE", "SECRET-CODE", "c_wan_000000001", "Wanda", "privately", "c_sam_000000001", "x_cards", String(lobby.person("c_wan_000000001").get("resume", "none"))]:
		assert_false(all.contains(secret), "nothing sent to Sam contains %s" % secret)
	assert_true(all.contains(String(lobby.person("c_sam_000000001")["resume"])), "his own resume token, yes")
	assert_true(wanda != null)


func test_a_ten_second_stall_on_either_pc_drops_nobody() -> void:
	var sam := friend("Sam", "c_sam0000000001")
	assert_true(pump_until(func() -> bool: return sam.is_joined()), "Sam joins")
	var sam_end := ends.back() as EnetTransport
	var dropped := [0]
	sam.left.connect(func() -> void: dropped[0] += 1)
	host_direct.peer_disconnected.connect(func(_p: int) -> void: dropped[0] += 1)
	# The DM's PC loads a table: its main thread services nothing for 10 s while Sam's PC carries on.
	var until := Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < until:
		sam_end.poll()
		OS.delay_msec(20)
	pump(1500)
	assert_eq(dropped[0], 0, "a stalled DM's PC drops nobody")
	assert_true(sam.is_joined())
	# Now Sam's PC stalls for 10 s while the DM's carries on.
	until = Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < until:
		for t in ends:
			if t != sam_end:
				t.poll()
		host.tick()
		OS.delay_msec(20)
	pump(1500)
	assert_eq(dropped[0], 0, "nor does a stalled player's PC")
	sam.request(CounterModule.ADD, {"amount": 3})
	assert_true(pump_until(func() -> bool: return int(StateStore.read(host.store.state, CounterModule.PATH, 0)) == 3), "and the table still answers")


func test_an_unreachable_dm_times_out_with_a_reason() -> void:
	var t := EnetTransport.new()
	t.connect_timeout_ms = 1200
	assert_ok(t.connect_to("127.0.0.1", _free_port()))  # nobody listens there
	var reason := [&""]
	t.connection_failed.connect(func(r: StringName) -> void: reason[0] = r)
	ends.append(t)
	assert_true(pump_until(func() -> bool: return reason[0] != &"", 4000))
	assert_true(reason[0] in [&"timeout", &"refused", &"error"], str(reason[0]))


func test_a_port_in_use_is_explained() -> void:
	var second := EnetTransport.new()
	var r: Result = expect_errors(func() -> Result: return second.listen(port))
	assert_err(r, &"port_in_use")
	assert_has(r.message, str(port))


func test_the_net_service_hosts_for_real_and_a_friend_joins_with_its_code() -> void:
	var setup := TableSetup.preset(TableSetup.PRESET_ONE_SHOT)
	setup["connection/address"] = "this_pc"
	var r := Net.host_online(setup, "", true)
	assert_ok(r)
	if not r.ok:
		return
	assert_true(Net.is_online_host())
	assert_not_null(Net.invite)
	assert_eq(Net.invite.host, "127.0.0.1")
	assert_eq(String(Net.reach["state"]), "this_pc")
	var t := EnetTransport.new()
	assert_ok(t.connect_to(Net.invite.host, Net.invite.port))
	var s := ClientSession.new(StateStore.new(Modules.registry()), t, "Sam", "", {"client_id": "c_net_000000001", "secret": Net.invite.secret.hex_encode()})
	var until := Time.get_ticks_msec() + TIMEOUT_MS
	while Time.get_ticks_msec() < until and not s.is_joined():
		Net.poll()
		Net.host.tick()
		t.poll()
		OS.delay_msec(4)
	assert_true(s.is_joined(), "a friend joined the Net service's table with its code")
	assert_true(Store.is_open(), "the DM's own screen is open on the table")
	var people: Array = s.lobby.get("people", [])
	assert_eq(people.size(), 2)
	var left := [false]
	var told := [""]
	s.left.connect(func() -> void: left[0] = true)
	s.kicked.connect(func(m: String) -> void: told[0] = m)
	Net.stop()
	until = Time.get_ticks_msec() + TIMEOUT_MS
	while Time.get_ticks_msec() < until and not bool(left[0]):
		t.poll()
		OS.delay_msec(4)
	assert_true(bool(left[0]), "stopping hangs up on the friend")
	# The "The DM closed the table" notice needs the friend to acknowledge while the host is closing, which
	# one thread can't do; tools/dev/net_smoke.ps1 checks it between two real processes.
	t.close()
	TableProfiles.delete(TableProfiles.list()[0]["id"] if not TableProfiles.list().is_empty() else "")



func test_turn_declarations_cross_the_network_and_secret_ones_stay_secret() -> void:
	var sam := friend("Sam", "c_sam_000000001")
	var kim := friend("Kim", "c_kim_000000001")
	assert_true(pump_until(func() -> bool: return sam.is_joined() and kim.is_joined()))
	sam.turn_request("submit", {"intent": "SECRET-LIFT the letter", "private": true, "steps": [{"kind": "action", "text": "Sleight of Hand"}]})
	kim.turn_request("submit", {"intent": "Distract the clerk", "steps": [{"kind": "talk", "text": "Ask about the weather"}]})
	assert_true(pump_until(func() -> bool: return (dm.turns.get("declarations", []) as Array).size() == 2), "the DM sees both plans")
	var secret_id := ""
	for d: Variant in dm.turns["declarations"]:
		if bool((d as Dictionary)["private"]):
			secret_id = String((d as Dictionary)["id"])
	dm.turn_request("approve", {"id": secret_id, "note": "Roll Sleight of Hand"})
	assert_true(pump_until(func() -> bool:
		for d: Variant in sam.turns.get("declarations", []):
			if String((d as Dictionary)["status"]) == "approved":
				return true
		return false), "Sam hears the approval")
	pump(150)
	assert_false("\n".join(heard["c_kim_000000001"]).contains("SECRET-LIFT"), "no byte sent to Kim mentions Sam's secret plan")
	kim.turn_request("approve", {"id": secret_id})
	var refused := [""]
	kim.refused.connect(func(_t: StringName, _c: StringName, m: String) -> void: refused[0] = m)
	assert_true(pump_until(func() -> bool: return not String(refused[0]).is_empty()))
	assert_has(String(refused[0]), "Only the DM")


func test_a_player_drops_out_and_back_in_during_the_session() -> void:
	lobby.setup["seats/absent"] = "dm_pilots"
	var sam := friend("Sam", "c_sam_000000001")
	assert_true(pump_until(func() -> bool: return sam.is_joined()))
	dm.lobby_request("start")
	assert_true(pump_until(func() -> bool: return String(sam.lobby.get("phase", "")) == "playing"))
	var resume := sam.resume
	sam.transport.close()  # Wi-Fi drops
	assert_true(pump_until(func() -> bool:
		for s: Variant in dm.lobby.get("seats", []):
			if String((s as Dictionary)["id"]) == "s1" and String((s as Dictionary)["controller"]) == "dm":
				return true
		return false), "the DM's screen shows they're playing Avander meanwhile")
	dm.turn_request("submit", {"intent": "Avander holds the door", "hero": "s1", "steps": [{"kind": "action", "text": "Dodge"}]})
	assert_true(pump_until(func() -> bool: return (dm.turns.get("declarations", []) as Array).size() == 1), "the DM acts as the hero")
	assert_has(String((dm.turns["declarations"] as Array)[0]["name"]), "Avander")
	var back := friend("Sam", "c_sam_000000001", PackedByteArray([7, 7, 7, 7]), resume)
	assert_true(pump_until(func() -> bool: return back.is_joined()), "Sam drops back in")
	assert_eq(String(back.lobby.get("phase", "")), "playing", "straight into the running session")
	assert_eq(String((back.lobby["you"] as Dictionary)["seat"]), "s1", "with his hero")
	var kim := friend("Kim", "c_kim_000000001")
	assert_true(pump_until(func() -> bool: return kim.is_joined()), "a newcomer can join mid-session too")
	var why := [""]
	kim.refused.connect(func(_t: StringName, _c: StringName, m: String) -> void: why[0] = m)
	kim.turn_request("submit", {"intent": "Kim tries to move Avander", "hero": "s1", "steps": [{"kind": "move", "text": "away"}]})
	assert_true(pump_until(func() -> bool: return not String(why[0]).is_empty()))
	assert_has(String(why[0]), "can't act for that hero")


func test_while_the_dm_sets_the_scene_players_wait_but_the_dm_works() -> void:
	var sam := friend("Sam", "c_sam_000000001")
	assert_true(pump_until(func() -> bool: return sam.is_joined()))
	dm.lobby_request("start")
	dm.lobby_request("set_scene", {"note": "two minutes"})
	assert_true(pump_until(func() -> bool: return String(sam.lobby.get("phase", "")) == "prep"))
	var why := [""]
	sam.refused.connect(func(_t: StringName, _c: StringName, m: String) -> void: why[0] = m)
	sam.request(CounterModule.ADD, {"amount": 1})
	assert_true(pump_until(func() -> bool: return not String(why[0]).is_empty()), "refused on the host, not just hidden")
	assert_has(String(why[0]), "setting the scene")
	dm.request(CounterModule.ADD, {"amount": 2})
	assert_true(pump_until(func() -> bool: return int(sam.store.get_value(CounterModule.PATH, 0)) == 2), "the DM keeps working")
	dm.lobby_request("reveal_scene")
	assert_true(pump_until(func() -> bool: return String(sam.lobby.get("phase", "")) == "playing"))
	sam.request(CounterModule.ADD, {"amount": 1})
	assert_true(pump_until(func() -> bool: return int(dm.store.get_value(CounterModule.PATH, 0)) == 3), "after the reveal, players act again")


func test_the_dm_asks_for_a_roll_and_only_its_player_can_make_it() -> void:
	var sam := friend("Sam", "c_sam_000000001")
	var kim := friend("Kim", "c_kim_000000001")
	assert_true(pump_until(func() -> bool: return sam.is_joined() and kim.is_joined()))
	sam.turn_request("submit", {"intent": "Pick the lock", "steps": [{"kind": "action", "text": "Thieves' tools"}]})
	assert_true(pump_until(func() -> bool: return (dm.turns.get("declarations", []) as Array).size() == 1))
	var id := String((dm.turns["declarations"] as Array)[0]["id"])
	dm.turn_request("roll", {"id": id, "label": "Dexterity check", "dc": 14, "dc_hidden": true})
	assert_true(pump_until(func() -> bool: return String((sam.turns.get("declarations", [{}]) as Array)[0].get("status", "")) == "roll"))
	var why := [""]
	kim.refused.connect(func(_t: StringName, _c: StringName, m: String) -> void: why[0] = m)
	kim.turn_request("roll_now", {"id": id})
	assert_true(pump_until(func() -> bool: return not String(why[0]).is_empty()))
	assert_has(String(why[0]), "isn't yours")
	sam.turn_request("roll_now", {"id": id, "seed": "abc"})
	assert_true(pump_until(func() -> bool:
		for d: Variant in dm.turns.get("declarations", []):
			if String((d as Dictionary)["status"]) == "rolled":
				return true
		return false), "the DM sees the roll")
	pump(100)
	assert_false("\n".join(heard["c_sam_000000001"]).contains("\"dc\":14"), "the hidden DC never went to Sam's PC")


func test_the_dm_asks_everyone_for_a_roll_over_the_network() -> void:
	var sam := friend("Sam", "c_sam_000000001")
	var kim := friend("Kim", "c_kim_000000001")
	assert_true(pump_until(func() -> bool: return sam.is_joined() and kim.is_joined()))
	dm.turn_request("call", {"who": ["all"], "label": "Arcana", "secret": true})
	dm.turn_request("call", {"who": ["all"], "label": "Perception", "dc": 12, "dc_hidden": true})
	assert_true(pump_until(func() -> bool: return (sam.turns.get("calls", []) as Array).size() == 1), "Sam is asked once (the secret one never reaches him)")
	var id := String((sam.turns["calls"] as Array)[0]["id"])
	sam.turn_request("call_roll", {"id": id, "seed": "s"})
	kim.turn_request("call_roll", {"id": id, "seed": "k"})
	assert_true(pump_until(func() -> bool:
		for c: Variant in dm.turns.get("calls", []):
			if String((c as Dictionary)["id"]) == id and String((c as Dictionary)["status"]) == "closed":
				return true
		return false), "both rolled; the DM sees it closed")
	pump(100)
	var all := "\n".join(heard["c_sam_000000001"])
	assert_false(all.contains("Arcana"), "nothing about the secret roll reached Sam's PC")
	assert_false(all.contains("\"dc\":12"), "nor the hidden DC")
	var passives: Dictionary = dm.turns.get("passives", {})
	assert_true(passives is Dictionary, "the DM gets the passive-scores panel")


func test_a_reaction_prompt_reaches_the_player_over_the_network() -> void:
	var sam := friend("Sam", "c_sam_000000001")
	assert_true(pump_until(func() -> bool: return sam.is_joined()))
	var got := [&""]
	host.turns.reaction_answered.connect(func(_i: String, _a: String, choice: StringName, _t: Dictionary) -> void: got[0] = choice)
	host.turns.prompt_reaction(sam.actor, {"kind": "opportunity_attack", "text": "The guard leaves your reach: opportunity attack?"})
	assert_true(pump_until(func() -> bool: return (sam.turns.get("reactions", []) as Array).size() == 1), "Sam is asked")
	var id := String((sam.turns["reactions"] as Array)[0]["id"])
	sam.turn_request("react", {"id": id, "choice": "use"})
	assert_true(pump_until(func() -> bool: return got[0] == &"use"), "the host (and the battle) hear his answer")


## A port nobody is listening on: bound by the OS for a moment, then released.
static func _free_port() -> int:
	var u := PacketPeerUDP.new()
	u.bind(0, "127.0.0.1")
	var p := u.get_local_port()
	u.close()
	return p
