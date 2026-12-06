extends TestCase
## The stress campaign's checks in one process (tools/dev/stress has the multi-process version over real
## UDP): a whole table (story, maps, interiors, heroes, a fight with a hidden monster, chat, whispers,
## handouts) played by the DM and three friends over a bad line, then every friend's replica is compared
## with the host's projection for them (desync) and everything a friend received is searched for DM-only
## text (the spoiler firewall). Plus the limits: a late joiner's snapshot stays bounded, malformed,
## oversized and deeply nested messages are ignored without hanging up on the sender, a flood is cut off,
## a second window with the same identity takes the seat, and chat and presence refuse garbage cleanly.

const SECRETS: Array[String] = ["STRESS-DM-ONLY-NOTE", "STRESSHIDDEN", "STRESS-SECRET-CELLAR", "STRESS-SECRET-HANDOUT",
	"smugglers' tunnels under the river", "not entirely human", "smugglers' ledger hidden inside the great bell",
	"Each dawn it remembers", "Agent of the Night Market", "The Founder's Return", "Her contract has a clause"]
const WHISPER_SAM := "STRESS-WHISPER-TO-SAM"
const SEATS := {"Sam": "avander", "Kim": "brisky", "Lee": "itachi"}

var now := 0
var host_store: StateStore
var host: HostSession
var mux: MuxTransport
var dm: ClientSession
var friends: Dictionary[String, ClientSession] = {}
var heard: Dictionary[String, Array] = {}
var _polled: Array[Transport] = []
var _lossy: Array[LossyTransport] = []
var _remote_inner: LoopbackTransport


func before_each() -> void:
	now = 0
	friends.clear()
	heard.clear()
	_polled.clear()
	_lossy.clear()


func after_each() -> void:
	if host != null:
		host.close_table()
	for t in _polled:
		t.close()
	_polled.clear()
	_lossy.clear()
	friends.clear()
	host = null
	mux = null
	dm = null
	_remote_inner = null


## The table as NetService builds it: the DM's seat over loopback, friends over `preset` (netbench.json).
func open_table(preset: String) -> void:
	host_store = StateStore.new(Modules.registry(), Modules.initial_state())
	mux = MuxTransport.new()
	var dm_link := LoopbackTransport.new()
	mux.add(dm_link)
	_remote_inner = LoopbackTransport.new()
	var remote := _lossy_of(_remote_inner, 11)
	remote.use_preset(preset)
	mux.add(remote)
	var lobby := TableLobby.new()
	var seats: Array = []
	for who: String in SEATS:
		seats.append({"id": SEATS[who], "character": String(SEATS[who]).capitalize(), "player": who})
	lobby.setup["seats"] = seats
	lobby.setup["table/dm_notes"] = "STRESS-DM-ONLY-NOTE"
	lobby.setup["table/spectators"] = true
	host = HostSession.new(host_store, mux, lobby)
	host.link_heroes()
	_polled.append(mux)
	var dm_end := LoopbackTransport.new()
	LoopbackTransport.link(dm_link, dm_end)
	_polled.append(dm_end)
	dm = ClientSession.new(StateStore.new(Modules.registry()), dm_end, "Dee", host.dm_key)


func add_friend(who: String, preset: String, join: Dictionary = {}) -> ClientSession:
	var inner := LoopbackTransport.new()
	LoopbackTransport.link(_remote_inner, inner)
	var end := _lossy_of(inner, 100 + friends.size())
	end.use_preset(preset)
	_polled.append(end)
	heard[who] = []
	end.message_received.connect(func(_p: int, text: String) -> void: heard[who].append(text))
	var s := ClientSession.new(StateStore.new(Modules.registry()), end, who, "", join)
	friends[who] = s
	return s


func _lossy_of(t: Transport, seed_value: int) -> LossyTransport:
	var l := LossyTransport.new(t, seed_value)
	l.clock = func() -> int: return now
	_lossy.append(l)
	return l


func step(ms: int = 20) -> void:
	now += ms
	for t in _polled:
		t.poll()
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


## Every replica at the host's sequence and nothing on the wire. (Not ClientSession.waiting_count(): a
## command that changes nothing, or whose events reach a player inside a fresh snapshot, is never answered
## today, so that count only grows; the session test reports it.)
func settled() -> bool:
	for s: ClientSession in friends.values() + [dm]:
		if s.is_joined() and s.store.last_seq != host_store.last_seq:
			return false
	for l in _lossy:
		if l.in_flight() > 0:
			return false
	return true


func joined() -> bool:
	for s: ClientSession in friends.values() + [dm]:
		if not s.is_joined():
			return false
	return true


func dm_run(type: StringName, payload: Dictionary) -> void:
	assert_ok(dm.request(type, payload), "DM %s" % type)
	assert_true(run_until(settled, 20000), "settles after %s" % type)


func canon(v: Variant) -> String:
	return JSON.stringify(JSON.parse_string(JSON.stringify(v)), "", true)


## "" when equal, else the first root (and key under it) where they differ.
func diff(a: Dictionary, b: Dictionary) -> String:
	if canon(a) == canon(b):
		return ""
	var keys: Array = a.keys()
	for k: Variant in b.keys():
		if not keys.has(k):
			keys.append(k)
	keys.sort()
	for k: Variant in keys:
		if canon(a.get(k)) == canon(b.get(k)):
			continue
		if a.get(k) is Dictionary and b.get(k) is Dictionary:
			var da: Dictionary = a[k]
			var db: Dictionary = b[k]
			for k2: Variant in da.keys() + db.keys():
				if canon(da.get(k2)) != canon(db.get(k2)):
					return "%s/%s: host %s | replica %s" % [k, k2, canon(da.get(k2)).left(200), canon(db.get(k2)).left(200)]
		return "%s: host %s | replica %s" % [k, canon(a.get(k)).left(200), canon(b.get(k)).left(200)]
	return "?"


func actor_of(who: String) -> String:
	return friends[who].actor


# ------------------------------------------------------------------------------------------------ the session

func test_a_whole_session_over_a_bad_line_stays_in_step_and_keeps_the_dms_secrets() -> void:
	open_table("bench")
	for who: String in SEATS:
		add_friend(who, "bench")
	assert_true(run_until(joined, 20000), "the DM and three friends join over 200 ms and 5 % loss")
	# The DM's prep, on the DM's PC: a story full of secrets, two maps with a door and a hidden hatch.
	assert_eq(StorySample.fill(host_store, 1_700_000_000_000).size(), 0, "the sample story builds")
	dm_run(TableModule.MAP_CREATE, {"id": "street", "name": "Street", "cols": 30, "rows": 20, "activate": true})
	dm_run(TableModule.MAP_CREATE, {"id": "inn", "name": "Inn", "cols": 12, "rows": 10, "activate": false})
	dm_run(InteriorModule.SPACE_SET, {"map": "inn", "name": "The Gilded Goose", "kind": "tavern"})
	dm_run(InteriorModule.PORTAL_SET, {"portal": {"id": "cellar", "name": "STRESS-SECRET-CELLAR hatch", "kind": "trapdoor", "hidden": true, "a": {"space": "street", "at": [14.5, 12.5]}, "b": {"space": "inn", "at": [1.5, 1.5]}}})
	var i := 0
	for who: String in SEATS:
		dm_run(TokenModule.CREATE, {"map": "street", "token": {"id": "tok_" + SEATS[who], "name": who, "hero": SEATS[who], "at": [4.5 + i, 10.5], "size": "medium", "hp": {"cur": 30, "max": 30}}})
		i += 1
	dm_run(HandoutModule.CREATE, {"id": "ho_secret", "kind": "letter", "title": "STRESS-SECRET-HANDOUT", "body": "Only the DM reads this."})
	# Play: chat, whispers, rolls, moves, an interior change and back, a handout, a fight with a hidden foe.
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261206
	for n in 40:
		var who: String = SEATS.keys()[n % 3]
		var f := friends[who]
		f.request(ChatModule.POST, {"kind": "say", "text": "line %d" % n})
		f.request(TokenModule.MOVE, {"map": "street", "id": "tok_" + SEATS[who], "path": [[4.5 + rng.randi_range(0, 8), 9.5 + rng.randi_range(0, 3)]]})
		if n % 10 == 0:
			dm.request(ChatModule.POST, {"kind": "whisper", "text": WHISPER_SAM + " a loose stone", "to": [actor_of("Sam")]})
		match n % 5:
			0: dm.request(ChatModule.POST, {"kind": ["ooc", "broadcast", "say"][n % 3], "text": "The DM describes beat %d." % n})
			1: f.request(ChatModule.POST, {"kind": "roll", "expr": "1d20+3"})
			2: f.request(ChatModule.POST, {"kind": "emote", "text": "shrugs"})
			3: friends["Kim"].request(ChatModule.POST, {"kind": "whisper", "text": "psst", "to": [actor_of("Lee")]})
			4: f.request(PresenceModule.TYPING, {"on": true})
		step(60)
	assert_true(run_until(settled, 30000))
	dm_run(InteriorModule.PLACE, {"heroes": SEATS.values(), "space": "inn", "at": [5.5, 5.5]})
	dm_run(HandoutModule.REVEAL, {"id": "ho_map", "to": Vis.everyone()})
	dm_run(InteriorModule.PLACE, {"heroes": SEATS.values(), "space": "street", "at": [8.5, 10.5]})
	var specs: Array = []
	for who: String in SEATS:
		specs.append(CombatRunner.token_spec(dm.store.state, "street", "tok_" + SEATS[who]))
	var monsters: Array = CombatRunner.monster_specs("goblin", 2, true, dm.store.state, false)
	var hidden: Array = CombatRunner.monster_specs("cultist", 1, false, dm.store.state, true)
	(hidden[0] as Dictionary)["name"] = "Veiled Stalker STRESSHIDDEN"
	monsters.append_array(hidden)
	specs.append_array(CombatPlacement.place(dm.store.state, monsters, "street", Vector2(20.5, 10.5), func(_id: String) -> String: return ""))
	var runner := CombatRunner.new(CombatDice.new(host.dice), func() -> Dictionary: return dm.store.state, func(t: StringName, p: Dictionary) -> Result: return dm.request(t, p))
	assert_ok(runner.start(specs, "Street fight"))
	assert_true(run_until(settled, 20000))
	for turn in 8:
		assert_ok(runner.next_turn(), "turn %d" % turn)
		assert_true(run_until(settled, 20000))
	assert_true(CombatState.is_active(dm.store.state), "the fight is on")
	# Desync: every replica equals the host's projection for that friend.
	for who: String in SEATS:
		var f := friends[who]
		var v := host.visibility.viewer(host_store.state, f.actor, "player")
		assert_eq(f.store.last_seq, host_store.last_seq, "%s caught up" % who)
		assert_eq(diff(host.visibility.project_state(host_store.state, v), f.store.state), "", "%s's replica is the host's projection for them" % who)
	assert_eq(diff(host_store.state, dm.store.state), "", "the DM's replica is the table")
	# Same picture for everyone (phase 14): the host's fingerprint of each friend's view matches their copy,
	# and a token that drifted on one PC shows up.
	for who: String in SEATS:
		var f := friends[who]
		var v := host.visibility.viewer(host_store.state, f.actor, "player")
		assert_eq(host.visibility.checksum(host_store.state, v), Visibility.replica_checksum(f.store.state), "%s's picture matches the host's" % who)
	var sam_copy: Dictionary = friends["Sam"].store.state.duplicate(true)
	var sam_tok: Dictionary = (((sam_copy["table"] as Dictionary)["maps"] as Dictionary)["street"] as Dictionary)["tokens"]["tok_" + SEATS["Sam"]]
	sam_tok["at"] = [1.5, 1.5]
	var sam_v := host.visibility.viewer(host_store.state, actor_of("Sam"), "player")
	assert_ne(host.visibility.checksum(host_store.state, sam_v), Visibility.replica_checksum(sam_copy), "a token in the wrong place is caught")
	assert_ne(host.visibility.checksum(host_store.state, sam_v), host.visibility.checksum(host_store.state, host.visibility.viewer(host_store.state, "dm", "dm")), "the DM's picture (hidden foe included) isn't a player's")
	var stuck := PackedStringArray()
	for who: String in SEATS:
		stuck.append("%s %d" % [who, friends[who].waiting_count()])
	print("    commands the host ran that a friend's PC still waits for: %s (DM %d)" % [", ".join(stuck), dm.waiting_count()])
	# The firewall: no DM-only text in anything a friend received; the whisper only reached Sam.
	for who: String in SEATS:
		var all_text := "\n".join(PackedStringArray(heard[who]))
		for secret in SECRETS:
			assert_false(all_text.contains(secret), "%s never receives \"%s\"" % [who, secret])
		assert_eq(all_text.contains(WHISPER_SAM), who == "Sam", "the DM's whisper reaches Sam only (%s)" % who)
	var resent := 0
	for l in _lossy:
		resent += int(l.counters["resent"])
	assert_true(resent > 0, "the line really lost packets")
	print("    stress session: %d events, %d resends" % [host_store.last_seq, resent])


# ------------------------------------------------------------------------------------------------ limits

func test_a_late_joiner_gets_a_bounded_snapshot_after_thousands_of_events() -> void:
	open_table("same_pc")
	add_friend("Sam", "same_pc")
	assert_true(run_until(joined, 5000))
	var ctx := CommandContext.new("dm", CommandContext.DM, 1_700_000_000_000)
	for n in 3000:
		host_store.dispatch(Command.create(ChatModule.POST,{"kind": "say", "text": "Line %d of a long evening at the table." % n}, "dm"), ctx)
	assert_true(run_until(settled, 20000))
	var late := add_friend("Kim", "same_pc")
	var sizes: Array[int] = []
	(_polled.back() as Transport).message_received.connect(func(_p: int, text: String) -> void:
		if text.contains("\"kind\":\"welcome\""):
			sizes.append(text.length()))
	assert_true(run_until(func() -> bool: return late.is_joined(), 5000), "the late friend gets in")
	assert_eq(sizes.size(), 1)
	var keep := int(host.visibility.config.get("snapshot_history", 200))
	assert_true(late.store.history.size() <= keep, "a player's snapshot carries at most %d events of history (got %d)" % [keep, late.store.history.size()])
	assert_true(sizes[0] < Envelope.MAX_BYTES / 4, "the welcome stays small: %d chars" % sizes[0])
	assert_eq(late.store.last_seq, host_store.last_seq)
	var full := JSON.stringify(host_store.to_snapshot()).length()
	var dm_view := host.visibility.viewer(host_store.state, "dm", "dm")
	var capped := host.visibility.snapshot_for(host_store, dm_view)
	var capped_chars := JSON.stringify(capped).length()
	assert_true((capped["history"] as Array).size() <= int(host.visibility.config.get("dm_snapshot_history", 1000)), "a DM's snapshot carries a bounded history too")
	assert_true(capped_chars < Envelope.MAX_BYTES, "and fits in one message: %d chars" % capped_chars)
	assert_eq(canon(capped["state"]), canon(host_store.state), "with the whole state")
	print("    late join after %d events: a player's welcome %d chars; the DM's full snapshot %d chars (%d events of history), capped %d chars" % [host_store.last_seq, sizes[0], full, host_store.history.size(), capped_chars])


## T10 against QA's soak baseline (docs/qa/soak_2026-12-06.md: 2.00 objects and about 15 KB of static memory
## per event, forever): once the stores hold HISTORY_KEEP events, the host, the DM's seat and a friend stop
## growing. Every command makes exactly one event (a chat line, or the counter going up then down). A store
## trims back to HISTORY_KEEP when it passes HISTORY_KEEP + 500, so every 501 events each history is back at
## the same size, and what's left over is growth. (What the test itself keeps, every message Sam heard, is
## cleared as it goes.)
func test_memory_stops_growing_past_the_history_the_stores_keep() -> void:
	open_table("same_pc")
	add_friend("Sam", "same_pc")
	assert_true(run_until(joined, 5000))
	var ctx := CommandContext.new("dm", CommandContext.DM, 1_700_000_000_000)
	var play := func(n: int) -> void:
		for i in n:
			var cmd := Command.create(CounterModule.ADD, {"amount": 1 if i % 4 == 1 else -1}, "dm")
			if i % 2 == 0:
				cmd = Command.create(ChatModule.POST, {"kind": "say", "text": "Line %d of a long evening." % i}, "dm")
			assert_true(host_store.dispatch(cmd, ctx).ok)
			if i % 250 == 249:
				run_until(settled, 20000)
				heard["Sam"].clear()
		run_until(settled, 20000)
		heard["Sam"].clear()
	play.call(StateStore.HISTORY_KEEP + 1000)  # warm-up: every store is trimming from here on
	var sizes0 := [host_store.history.size(), dm.store.history.size(), friends["Sam"].store.history.size()]
	var objects0 := Performance.get_monitor(Performance.OBJECT_COUNT)
	var static0 := Performance.get_monitor(Performance.MEMORY_STATIC)
	var seq0 := host_store.last_seq
	play.call(501 * 6)
	var events := float(host_store.last_seq - seq0)
	var per_event := (Performance.get_monitor(Performance.OBJECT_COUNT) - objects0) / events
	var kb_per_1000 := (Performance.get_monitor(Performance.MEMORY_STATIC) - static0) / 1024.0 / events * 1000.0
	assert_true(settled(), "everyone kept up")
	assert_eq(int(events), 501 * 6)
	assert_eq([host_store.history.size(), dm.store.history.size(), friends["Sam"].store.history.size()], sizes0, "each history is back at the same size")
	assert_true(host_store.history.size() <= StateStore.HISTORY_KEEP + 500, "the host keeps %d events (%d)" % [StateStore.HISTORY_KEEP, host_store.history.size()])
	assert_true(per_event < 0.05, "objects per event past the trim: %.3f (the soak: 2.00)" % per_event)
	assert_true(kb_per_1000 < 1024.0, "static memory per 1000 events past the trim: %.0f KB (the soak: about 15,200)" % kb_per_1000)
	print("    past the trim: %.1f objects and %.1f KB of static memory per 1000 events (%d events); the histories hold %s events" % [per_event * 1000.0, kb_per_1000, int(events), str(sizes0)])


## A friend's PC keeps PLAYER_HISTORY_KEEP events, the DM's seat HISTORY_KEEP: the same 7000 events, each
## arriving over the wire (its own copy, as from JSON), cost a player's store a fraction of the DM's memory.
func test_a_players_pc_keeps_a_shorter_history() -> void:
	var source := StateStore.new(Modules.registry(), Modules.initial_state())
	source.strict = false  # 7000 deep copies would only slow the test down
	var ctx := CommandContext.new("dm", CommandContext.DM, 1_700_000_000_000)
	var made: Array[Dictionary] = []
	for i in 7000:
		var cmd := Command.create(CounterModule.ADD, {"amount": 1 if i % 4 == 1 else -1}, "dm")
		if i % 2 == 0:
			cmd = Command.create(ChatModule.POST, {"kind": "say", "text": "Line %d of a long evening at the table." % i}, "dm")
		var r := source.dispatch(cmd, ctx)
		assert_true(r.ok)
		for e: GameEvent in r.value:
			made.append(e.to_dict())
	var grow := func(keep: int) -> float:
		var m0 := Performance.get_monitor(Performance.MEMORY_STATIC)
		var replica := StateStore.new(Modules.registry(), Modules.initial_state())
		replica.strict = false
		replica.history_keep = keep
		for d: Dictionary in made:
			var one: Array[GameEvent] = [GameEvent.from_dict(d).value]
			replica.apply_events(one)
		var mb := (Performance.get_monitor(Performance.MEMORY_STATIC) - m0) / 1048576.0
		assert_true(replica.history.size() <= keep + 500, "keeps %d (%d)" % [keep, replica.history.size()])
		return mb
	var player_mb: float = grow.call(StateStore.PLAYER_HISTORY_KEEP)
	var dm_mb: float = grow.call(StateStore.HISTORY_KEEP)
	assert_true(player_mb < dm_mb * 0.4, "a player's store: %.1f MB, the DM's seat: %.1f MB" % [player_mb, dm_mb])
	var sam := ClientSession.new(StateStore.new(Modules.registry()), LoopbackTransport.new(), "Sam")
	var dee := ClientSession.new(StateStore.new(Modules.registry()), LoopbackTransport.new(), "Dee", "key_dm")
	assert_eq(sam.store.history_keep, StateStore.PLAYER_HISTORY_KEEP, "a player's seat keeps the short history")
	assert_eq(dee.store.history_keep, StateStore.HISTORY_KEEP, "the DM's seat keeps the long one")
	print("    after 7000 events: a player's store %.1f MB, the DM's seat %.1f MB (%.1f MB saved on each friend's PC)" % [player_mb, dm_mb, dm_mb - player_mb])


func test_malformed_oversized_and_deep_messages_are_ignored_and_the_sender_stays() -> void:
	open_table("same_pc")
	var sam := add_friend("Sam", "same_pc")
	assert_true(run_until(joined, 5000))
	var problems: Array[String] = []
	host.problem.connect(func(m: String) -> void: problems.append(m))
	var t := sam.transport
	# (A body with "type": 5 is left out: Command.from_dict raises a script error on it; that's ticketed and
	# the stress campaign's hostile client sends it over real UDP.)
	for text: String in ["{", "null", "[]", "{\"v\":1}", "{\"v\":1,\"kind\":\"command\",\"body\":[]}", "{\"v\":1,\"kind\":\"command\",\"body\":{}}",
			"{\"v\":1,\"kind\":\"nope\",\"body\":{}}", "{\"v\":99,\"kind\":\"command\",\"body\":{}}",
			"{\"v\":1,\"kind\":\"lobby\",\"body\":{\"op\":\"set_name\",\"args\":[1,2]}}", "{\"v\":1,\"kind\":\"turn\",\"body\":{\"op\":\"submit\",\"args\":{\"steps\":\"x\"}}}",
			"{\"v\":1,\"kind\":\"asset\",\"body\":{\"op\":\"want\",\"hash\":{}}}"]:
		t.send(sam.host_peer, text)
	t.send(sam.host_peer, Envelope.encode(&"command", {"id": "big", "type": "chat.message.post", "payload": {"kind": "say", "text": "A".repeat(Envelope.MAX_BYTES + 10)}}))
	t.send(sam.host_peer, "{\"v\":1,\"kind\":\"command\",\"body\":{\"type\":\"chat.message.post\",\"payload\":" + "[".repeat(20000) + "]".repeat(20000) + "}}")
	t.send(sam.host_peer, Envelope.encode(&"command", {"id": "long", "type": "chat.message.post", "payload": {"kind": "say", "text": "B".repeat(900 * 1024)}}))
	run_until(func() -> bool: return false, 500)
	assert_true(sam.is_joined(), "the sender is still at the table")
	assert_true(problems.size() >= 3, "the host noticed (%d problems)" % problems.size())
	assert_ok(sam.request(ChatModule.POST, {"kind": "say", "text": "still here"}))
	assert_true(run_until(func() -> bool: return ChatModule.log_of(sam.store.state).size() == 1, 3000), "and can still talk")


func test_a_flood_is_dropped_and_the_flooder_cut_off() -> void:
	open_table("same_pc")
	var sam := add_friend("Sam", "same_pc")
	var kim := add_friend("Kim", "same_pc")
	assert_true(run_until(joined, 5000))
	var before := host_store.last_seq
	for n in 1000:
		sam.transport.send(sam.host_peer, Envelope.encode(&"command", Command.create(ChatModule.POST, {"kind": "ooc", "text": "flood %d" % n}).to_dict()))
	var t0 := Time.get_ticks_usec()
	step()
	var took_ms := (Time.get_ticks_usec() - t0) / 1000.0
	run_until(func() -> bool: return not sam.is_joined(), 2000)
	assert_false(sam.is_joined(), "the flooder is cut off")
	assert_true(host.messages_dropped > HostSession.FLOOD_LIMIT, "dropped %d" % host.messages_dropped)
	var refill := int(HostSession.BUCKET_REFILL * took_ms / 1000.0)  # tokens refill while the host works through the burst
	assert_true(host_store.last_seq - before <= int(HostSession.BUCKET_SIZE) + refill + 2, "at most a burst got through (%d)" % (host_store.last_seq - before))
	assert_true(kim.is_joined(), "everyone else stays")
	assert_ok(kim.request(ChatModule.POST, {"kind": "say", "text": "phew"}))
	assert_true(run_until(settled, 3000))
	print("    flood of 1000: %d ran, %d dropped, the host's frame took %.1f ms" % [host_store.last_seq - before, host.messages_dropped, took_ms])


func test_the_dms_own_burst_is_measured() -> void:
	# The DM's own seat goes through the same flood guard. A burst of 100 DM clicks in one frame (a big
	# encounter, a pasted list): how many run? (Measured for the stress report; see the ticket if < 100.)
	open_table("same_pc")
	assert_true(run_until(joined, 5000))
	var before := host_store.last_seq
	for n in 100:
		dm.request(ChatModule.POST, {"kind": "ooc", "text": "prep %d" % n})
	run_until(settled, 3000)
	var ran := host_store.last_seq - before
	assert_true(ran >= int(HostSession.BUCKET_SIZE), "at least a full burst runs")
	print("    the DM's burst of 100 commands in one frame: %d ran, %d dropped by the flood guard" % [ran, host.messages_dropped])


func test_a_second_window_with_the_same_identity_takes_the_seat() -> void:
	open_table("same_pc")
	var first := add_friend("Sam", "same_pc", {"client_id": "c_same_person"})
	assert_true(run_until(joined, 5000))
	var who := first.actor
	var kicked: Array[String] = []
	first.kicked.connect(func(m: String) -> void: kicked.append(m))
	var second := add_friend("Sam", "same_pc", {"client_id": "c_same_person"})
	assert_true(run_until(func() -> bool: return second.is_joined(), 5000), "the second window gets in")
	run_until(func() -> bool: return not kicked.is_empty(), 2000)
	assert_eq(kicked.size(), 1, "the first window is told why")
	assert_true(kicked[0].contains("another window"))
	assert_true(first.sent_away, "and doesn't reconnect by itself")
	assert_eq(second.actor, who, "the same person, the same actor")
	assert_eq(String((second.lobby.get("you", {}) as Dictionary).get("seat", "")), "avander", "in the same seat")
	assert_eq(host.people().filter(func(p: Dictionary) -> bool: return String(p["name"]).begins_with("Sam")).size(), 1, "one Sam at the table")


func test_chat_and_presence_refuse_garbage_without_errors_or_changes() -> void:
	var s := StateStore.new(Modules.registry(), Modules.initial_state())
	var values: Array = [null, -1, 1e308, "", "x".repeat(5000), [], {}, [[1, "a"]], {"k": {}}, true]
	var keys: Array[String] = ["kind", "text", "to", "expr", "hidden", "id", "emoji", "on", "status", "note", "message"]
	var ran := 0
	for t: StringName in [ChatModule.POST, ChatModule.REMOVE, ChatModule.REACT, PresenceModule.TYPING, PresenceModule.SET_STATUS]:
		for k in keys:
			for v: Variant in values:
				for as_dm: bool in [false, true]:
					var ctx := CommandContext.new("dm" if as_dm else "p1", CommandContext.DM if as_dm else CommandContext.PLAYER, 1000 + ran)
					var before := s.state.hash()
					var r := s.dispatch(Command.create(t, {k: v}, ctx.actor), ctx)
					ran += 1
					assert_not_null(r, "%s {%s: %s} answers with a Result" % [t, k, v])
					if r != null and not r.ok:
						assert_eq(s.state.hash(), before, "a refused %s {%s} leaves the table alone" % [t, k])
	assert_true(ran > 1000)
