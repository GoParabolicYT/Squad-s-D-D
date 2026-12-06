extends TestCase
## The network test bench (MASTER_PLAN 3.14): the DM and 8 friends through LossyTransport, on top of
## Phase 1's transports and sessions, unchanged. The DM's own seat comes in over loopback and the friends
## over a bad network, both through the MuxTransport, as when hosting for real. Time is simulated, so two
## minutes of play at 200 ms and 5 % loss take a second or two.

var now := 0
var bench: Dictionary = {}
var host_store: StateStore
var host: HostSession
var mux: MuxTransport
var remote_host: LossyTransport
var dm: ClientSession
var friends: Array[ClientSession] = []
var _polled: Array[Transport] = []
var _lossy: Array[LossyTransport] = []
var _enet_tls: TLSOptions = null


func before_each() -> void:
	now = 0
	var r := JsonUtil.read_file(LossyTransport.DATA_PATH)
	bench = (r.value as Dictionary).get("bench", {}) if r.ok else {}
	friends.clear()
	_polled.clear()
	_lossy.clear()


func after_each() -> void:
	for t in _polled:
		t.close()
	_polled.clear()
	_lossy.clear()
	friends.clear()
	remote_host = null
	mux = null
	host = null
	dm = null


func lossy(t: Transport, seed_value: int) -> LossyTransport:
	var l := LossyTransport.new(t, seed_value)
	l.clock = func() -> int: return now
	_lossy.append(l)
	return l


## The DM's table as NetService builds it: a mux with the DM's own seat (loopback) and the friends (lossy).
func open_table(preset: String) -> void:
	host_store = StateStore.new(Modules.registry(), Modules.initial_state())
	mux = MuxTransport.new()
	var dm_link := LoopbackTransport.new()
	mux.add(dm_link)
	var remote_inner := LoopbackTransport.new()
	remote_host = lossy(remote_inner, int(bench.get("seed", 1)))
	assert_true(remote_host.use_preset(preset), "preset " + preset)
	mux.add(remote_host)
	host = HostSession.new(host_store, mux)
	host.lobby.setup["table/max_players"] = 8
	_polled.append(mux)
	var dm_end := LoopbackTransport.new()
	LoopbackTransport.link(dm_link, dm_end)
	_polled.append(dm_end)
	dm = ClientSession.new(StateStore.new(Modules.registry()), dm_end, "Dee", host.dm_key)
	for i in int(bench.get("clients", 8)):
		var inner := LoopbackTransport.new()
		LoopbackTransport.link(remote_inner, inner)
		var end := lossy(inner, int(bench.get("seed", 1)) + i + 1)
		end.use_preset(preset)
		_polled.append(end)
		friends.append(ClientSession.new(StateStore.new(Modules.registry()), end, "Friend %d" % (i + 1)))


func step(ms: int) -> void:
	now += ms
	for t in _polled:
		t.poll()
	if host != null:
		host.tick()  # fresh snapshots go out from tick(), at most one per player per HostSession.RESYNC_EVERY_MS (real time)
		if not host._resync_due.is_empty():
			OS.delay_msec(5)


func run_until(done: Callable, max_ms: int, step_ms: int = 20) -> bool:
	var spent := 0
	while spent < max_ms:
		step(step_ms)
		spent += step_ms
		if bool(done.call()):
			return true
	return false


func everyone_joined() -> bool:
	if not dm.is_joined():
		return false
	for f in friends:
		if not f.is_joined():
			return false
	return true


func in_step() -> bool:
	for s: ClientSession in friends + [dm]:
		if s.store.last_seq != host_store.last_seq or s.waiting_count() > 0:
			return false
	for l in _lossy:
		if l.in_flight() > 0:
			return false
	return true


func set_conditions(preset: String) -> void:
	for l in _lossy:
		l.use_preset(preset)


func test_dm_and_eight_friends_at_200ms_and_5_percent_loss() -> void:
	open_table("bench")
	assert_true(run_until(everyone_joined, 20000), "the DM and 8 friends join over the bad network")
	var rng := RandomNumberGenerator.new()
	rng.seed = int(bench.get("seed", 1))
	var total_ms := int(float(bench.get("simulated_minutes", 2)) * 60000.0)
	var every := int(bench.get("command_every_ms", 250))
	var step_ms := int(bench.get("step_ms", 20))
	var sent := 0
	var t := 0
	var next := 0
	while t < total_ms:
		while next <= t:
			next += every
			var who: ClientSession = friends[rng.randi_range(0, friends.size() - 1)] if rng.randf() < 0.9 else dm
			if who.request(CounterModule.ADD, {"amount": [-2, -1, 1, 2, 3][rng.randi_range(0, 4)]}).ok:
				sent += 1
		step(step_ms)
		t += step_ms
	assert_true(run_until(in_step, 30000), "every replica catches up and every command is answered")
	var value := CounterModule.value(host_store.state)
	for s: ClientSession in friends + [dm]:
		assert_eq(CounterModule.value(s.store.state), value, "%s agrees with the DM's table" % s.display_name)
	assert_eq(host.commands_run + host.commands_refused, sent, "every command reached the DM")
	var resent := 0
	var delay := 0.0
	for l in _lossy:
		resent += int(l.counters["resent"])
		delay = maxf(delay, l.average_delay_ms())
	assert_true(resent > 0, "packets were lost (and resent)")
	assert_true(delay >= 200.0, "messages took the simulated time (%.0f ms on average)" % delay)
	print("    bench: %d commands, %d events, %d resends, avg one-way delay %.0f ms" % [sent, host_store.last_seq, resent, delay])


func test_raw_drops_reorders_and_repeats_heal_by_resync() -> void:
	open_table("same_pc")
	assert_true(run_until(everyone_joined, 5000))
	set_conditions("raw_udp_storm")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in 200:
		var who: ClientSession = friends[rng.randi_range(0, friends.size() - 1)]
		who.request(CounterModule.ADD, {"amount": 1})
		dm.request(CounterModule.ADD, {"amount": -1})
		step(40)
	var lost := 0
	for l in _lossy:
		lost += int(l.counters["lost"])
	assert_true(lost > 0, "the storm really dropped messages")
	set_conditions("same_pc")
	run_until(func() -> bool: return false, 2000)  # let the storm's leftovers land
	assert_ok(dm.request(CounterModule.ADD, {"amount": 5}))  # one more update: anyone with a gap resyncs
	var agreed := func() -> bool:
		for s: ClientSession in friends + [dm]:
			if s.store.last_seq != host_store.last_seq:
				return false
		return true
	assert_true(run_until(agreed, 10000), "every replica healed")
	var value := CounterModule.value(host_store.state)
	for s: ClientSession in friends:
		assert_eq(CounterModule.value(s.store.state), value, "%s agrees after the storm" % s.display_name)


func test_same_seed_same_network() -> void:
	var a := LossyTransport.new(LoopbackTransport.new(), 42)
	var b := LossyTransport.new(LoopbackTransport.new(), 42)
	for l: LossyTransport in [a, b]:
		l.use_preset("bad_wifi")
		l.clock = func() -> int: return 0
		for i in 50:
			l._on_inner_message(2, "m%d" % i)
	assert_eq(a.counters, b.counters)
	assert_true(a.in_flight() >= 50)


func test_eight_friends_over_real_udp_on_a_slow_link() -> void:
	# The real thing underneath: ENet + DTLS on this PC's loopback address, slowed by LossyTransport.
	var enet := EnetTransport.new()
	var r := enet.listen(0, _tls())
	assert_ok(r)
	if not r.ok:
		return
	var port := enet.local_port()
	host_store = StateStore.new(Modules.registry(), Modules.initial_state())
	host = HostSession.new(host_store, enet)
	host.lobby.setup["table/max_players"] = 8
	_polled.append(enet)
	for i in 8:
		var client := EnetTransport.new()
		assert_ok(client.connect_to("127.0.0.1", port))
		var slow := LossyTransport.new(client, 100 + i)
		slow.configure({"latency_ms": 25, "jitter_ms": 10, "loss": 0.02, "reliable": true})
		_polled.append(slow)
		friends.append(ClientSession.new(StateStore.new(Modules.registry()), slow, "Friend %d" % (i + 1)))
	assert_true(_real_until(func() -> bool:
		for f in friends:
			if not f.is_joined():
				return false
		return true, 15000), "8 friends join over UDP")
	for i in 24:
		friends[i % 8].request(CounterModule.ADD, {"amount": 1})
	assert_true(_real_until(func() -> bool:
		for f in friends:
			if CounterModule.value(f.store.state) != 24:
				return false
		return true, 15000), "24 commands reach all 8 replicas")


func _real_until(done: Callable, max_ms: int) -> bool:
	var until := Time.get_ticks_msec() + max_ms
	while Time.get_ticks_msec() < until:
		for t in _polled:
			t.poll()
		if bool(done.call()):
			return true
		OS.delay_msec(2)
	return false


func _tls() -> TLSOptions:
	if _enet_tls == null:
		var crypto := Crypto.new()
		var key := crypto.generate_rsa(2048)
		_enet_tls = TLSOptions.server(key, crypto.generate_self_signed_certificate(key, "CN=%s,O=Lantern,C=US" % EnetTransport.TLS_NAME))
	return _enet_tls
