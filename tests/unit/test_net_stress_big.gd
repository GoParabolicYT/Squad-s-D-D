extends TestCase
## D2-SYS-74, "can't join for no reason": the join welcome is one message holding the whole table (the DM's
## pack: 37 maps, the story, the latest history), and a 1 MiB cap used to drop anything bigger without a word.
## Over real UDP with DTLS on this PC, a friend joins tables whose welcome is over 3 MB and about 20 MB; a
## table past the limit is refused with a reason on both sides, never left hanging.

const TIMEOUT_MS := 60000

var lobby: TableLobby
var host: HostSession
var mux: MuxTransport
var host_direct: EnetTransport
var port := 0
var ends: Array[Transport] = []
var problems: PackedStringArray = []


func before_each() -> void:
	lobby = TableLobby.new()
	lobby.secret = PackedByteArray([9, 9, 9, 9])
	lobby.setup = TableSetup.preset(TableSetup.PRESET_OUR_CAMPAIGN)
	lobby.setup["seats"] = TableSetup.validate_seats([{"id": "s1", "character": "Avander", "player": "Sam"}]).value
	mux = MuxTransport.new()
	host_direct = EnetTransport.new()
	assert_ok(host_direct.listen(0, HostKey.server_options()))
	port = host_direct.local_port()
	mux.add(host_direct)
	host = HostSession.new(StateStore.new(Modules.registry(), Modules.initial_state()), mux, lobby)
	problems.clear()
	host.problem.connect(func(m: String) -> void: problems.append(m))
	ends = [mux]


func after_each() -> void:
	for t in ends:
		t.close()
	ends.clear()
	host = null
	lobby = null
	mux = null
	host_direct = null


## A world as big as `mb` megabytes in what every player may see ("demo" is a public root: the firewall
## passes it as it is), made of many map-sized parts like a DM's pack.
func fill_world(mb: float) -> void:
	var part := "x".repeat(64 * 1024)
	var world := {}
	for i in int(mb * 16.0):
		world["map_%03d" % i] = {"name": "Map %d" % i, "tiles": part}
	host.store.state["demo"] = world


func friend() -> ClientSession:
	var t := EnetTransport.new()
	assert_ok(t.connect_to("127.0.0.1", port))
	ends.append(t)
	return ClientSession.new(StateStore.new(Modules.registry()), t, "Sam", "", {"client_id": "c_big_sam", "secret": lobby.secret.hex_encode()})


func pump_until(done: Callable, ms: int = TIMEOUT_MS) -> bool:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		for t in ends:
			t.poll()
		host.tick()
		if bool(done.call()):
			return true
		OS.delay_msec(2)
	return false


func join_and_measure(mb: float) -> Dictionary:
	fill_world(mb)
	var sam := friend()
	var refused := {"code": "", "message": ""}
	sam.join_refused.connect(func(code: StringName, message: String) -> void:
		refused["code"] = String(code)
		refused["message"] = message)
	var t0 := Time.get_ticks_msec()
	var joined := pump_until(func() -> bool: return sam.is_joined() or not String(refused["code"]).is_empty())
	return {"sam": sam, "joined": joined and sam.is_joined(), "ms": Time.get_ticks_msec() - t0, "refused": refused}


func test_a_welcome_over_3_mb_arrives_whole() -> void:
	var r := join_and_measure(3.5)
	var sam: ClientSession = r["sam"]
	assert_true(bool(r["joined"]), "Sam joins a 3.5 MB table (refused: %s)" % r["refused"])
	assert_eq(((sam.store.state.get("demo", {}) as Dictionary)).size(), 56, "every part of the world arrived")
	print("    a 3.5 MB welcome over DTLS on this PC: joined in %d ms" % int(r["ms"]))


func test_a_20_mb_welcome_arrives_whole() -> void:
	var r := join_and_measure(20.0)
	var sam: ClientSession = r["sam"]
	assert_true(bool(r["joined"]), "Sam joins a 20 MB table (refused: %s)" % r["refused"])
	assert_eq(((sam.store.state.get("demo", {}) as Dictionary)).size(), 320, "every part of the world arrived")
	print("    a 20 MB welcome over DTLS on this PC: joined in %d ms" % int(r["ms"]))


func test_a_table_past_the_limit_is_refused_with_a_reason_not_dropped() -> void:
	var r := join_and_measure(float(Envelope.MAX_FROM_HOST >> 20) + 1.0)
	assert_false(bool(r["joined"]))
	assert_eq(String((r["refused"] as Dictionary)["code"]), "too_big", "Sam is told why: %s" % r["refused"])
	assert_true(String((r["refused"] as Dictionary)["message"]).contains("too big"))
	assert_eq(problems.size(), 1, "the DM's log says who couldn't join and why")
	assert_true(problems.size() > 0 and problems[0].contains("Sam couldn't join"))


func test_too_much_from_a_player_is_refused_with_a_reason_on_both_sides() -> void:
	var r := join_and_measure(0.1)
	var sam: ClientSession = r["sam"]
	assert_true(bool(r["joined"]))
	var told: Array[String] = []
	sam.notice.connect(func(text: String, _kind: StringName) -> void: told.append(text))
	sam.transport.send(sam.host_peer, Envelope.encode(&"command", {"id": Ids.make("cmd_"), "type": "chat.message.post", "payload": {"kind": "say", "text": "é".repeat(600_000)}}))
	assert_true(pump_until(func() -> bool: return not told.is_empty(), 20000), "Sam hears that it didn't arrive")
	assert_true(told.size() > 0 and told[0].contains("too big"), str(told))
	assert_true(problems.size() > 0 and problems[0].contains("Sam sent something too big"), "the DM's log says who: %s" % problems)
	assert_true(sam.is_joined(), "and Sam stays at the table")


func test_sizes_count_bytes_not_characters() -> void:
	var accents := "é".repeat(400_000)  # 400k characters, 800 KB in UTF-8
	assert_eq(Envelope.byte_size(accents, 1 << 20), 800_000)
	assert_eq(Envelope.byte_size("short", 1 << 20), 5)
	assert_err(Envelope.decode(Envelope.encode(&"chat", {"t": "é".repeat(600_000)})), &"too_big", "1.2 MB from a player is too big")
	assert_ok(Envelope.decode(Envelope.encode(&"chat", {"t": "é".repeat(600_000)}), Envelope.MAX_FROM_HOST), "from the host it's fine")
