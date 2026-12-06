extends TestCase
## Table assets (core/net/assets): a map picture imported by the DM reaches a player's PC by its sha256,
## in throttled chunks, over loopback and over a bad line; it resumes after a dropped connection; a damaged
## file is thrown away; a player never receives a file their own view of the table doesn't show; and the
## cache is reused next session. Time is simulated (a fake clock), so nothing here sleeps.

const SECRET_HEX := "c0ffee42"
const PLAYER_ID := "c_player0123456789"
const BURST := 4096
const CHUNK := 1024

var root := ""
var settings: Dictionary = {}
var now := 1000
var host_store: StateStore
var host_end: LoopbackTransport
var host: HostSession
var dm: ClientSession
var files: AssetStore
var heard: Dictionary[String, PackedStringArray] = {}
var _ends: Array[Transport] = []
var _clients: Array[AssetClient] = []


func registry() -> ActionRegistry:
	var reg := ActionRegistry.new()
	TableModule.register(reg)
	StoryModules.register_all(reg)
	ChatModule.register(reg)
	PresenceModule.register(reg)
	return reg


func before_each() -> void:
	root = "user://test_assets_%d/" % Time.get_ticks_usec()
	now = 1000
	settings = AssetRef.data().duplicate(true)
	var t: Dictionary = settings["transfer"]
	t["chunk_bytes"] = CHUNK
	t["peer_bytes_per_s"] = 32 * 1024
	t["total_bytes_per_s"] = 128 * 1024
	t["burst_bytes"] = BURST
	t["stall_ms"] = 2000
	t["scan_every_ms"] = 0
	heard.clear()
	_ends.clear()
	_clients.clear()
	open_table(root + "dm/")


func after_each() -> void:
	for c in _clients:
		c.bind(null)
	_clients.clear()
	for e in _ends:
		e.close()
	_ends.clear()
	heard.clear()
	dm = null
	host = null
	host_store = null
	host_end = null
	files = null
	_remove_tree(root)


func open_table(dm_folder: String) -> void:
	var state := {"format": 1}
	TableModule.initial(state)
	StoryModules.initial_all(state)
	ChatModule.initial(state)
	PresenceModule.initial(state)
	host_store = StateStore.new(registry(), state)
	host_end = LoopbackTransport.new()
	host = HostSession.new(host_store, host_end)
	host.lobby.secret = SECRET_HEX.hex_decode()
	files = AssetStore.new(dm_folder, PackedStringArray(), settings)
	host.assets = AssetHost.new(host, files, settings)
	host.assets.clock = func() -> int: return now
	_ends.append(host_end)
	dm = seat("Dee", "", host.dm_key)
	pump()


func seat(display_name: String, client_id: String, dm_key: String = "", lossy: bool = false) -> ClientSession:
	var end := LoopbackTransport.new()
	LoopbackTransport.link(host_end, end)
	var t: Transport = end
	if lossy:
		var l := LossyTransport.new(end, 7)
		l.clock = func() -> int: return now
		assert_true(l.use_preset("bench"))
		t = l
	_ends.append(t)
	heard[display_name] = PackedStringArray()
	t.message_received.connect(func(_p: int, text: String) -> void: heard[display_name].append(text))
	var join := {"secret": SECRET_HEX}
	if not client_id.is_empty():
		join["client_id"] = client_id
	return ClientSession.new(StateStore.new(registry()), t, display_name, dm_key, join)


func client_for(s: ClientSession, cache_folder: String) -> AssetClient:
	var c := AssetClient.new(AssetStore.new(root + cache_folder + "/", PackedStringArray(), settings), null, settings)
	c.clock = func() -> int: return now
	c.bind(s)
	_clients.append(c)
	return c


func pump(rounds: int = 6) -> void:
	for i in rounds:
		for e in _ends:
			e.poll()


## One simulated frame of `ms`: deliver, send what the throttle allows, let the clients ask.
func step(ms: int = 50) -> void:
	now += ms
	pump(2)
	host.assets.tick()
	for c in _clients:
		c.poll()
	pump(2)


func run_until(done: Callable, max_ms: int = 60000, ms: int = 50) -> bool:
	var waited := 0
	while waited < max_ms:
		if bool(done.call()):
			return true
		step(ms)
		waited += ms
	return bool(done.call())


## A noisy picture that doesn't compress: `side` x `side` pixels, a few KB to a few dozen.
static func picture(seed_value: int, side: int = 64) -> PackedByteArray:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var img := Image.create(side, side, false, Image.FORMAT_RGB8)
	for y in side:
		for x in side:
			img.set_pixel(x, y, Color(rng.randf(), rng.randf(), rng.randf()))
	return img.save_png_to_buffer()


func import_picture(seed_value: int, file_name: String, side: int = 64) -> Dictionary:
	var r := files.import_bytes(picture(seed_value, side), file_name)
	assert_ok(r)
	return r.value


func make_map(uri: String) -> void:
	assert_ok(dm.request(TableModule.MAP_CREATE, {"id": "m", "name": "Crypt", "cols": 10, "rows": 10, "ambient": "bright", "image": uri}))
	pump()


func count_ops(display_name: String, op: String, sha: String = "") -> int:
	var n := 0
	for line in heard[display_name]:
		if line.contains("\"op\":\"%s\"" % op) and (sha.is_empty() or line.contains(sha)):
			n += 1
	return n


# ------------------------------------------------------------------------------------------------ the transfer

func test_a_map_reaches_a_player_over_loopback() -> void:
	var a := import_picture(1, "Crypt Map.png", 96)
	var sha := String(a["hash"])
	assert_eq(String(a["uri"]), "asset://" + sha)
	assert_true(int(a["size"]) > 8 * CHUNK, "a picture big enough for many chunks")
	make_map(String(a["uri"]))
	var player := seat("Avander", PLAYER_ID)
	var mine := client_for(player, "cache_a")
	var arrived: Array[String] = []
	mine.ready.connect(func(h: String) -> void: arrived.append(h))
	var statuses: Array[String] = []
	var said_hi := false
	var chat_first := false
	var most_in_one_frame := 0
	var waited := 0
	while not arrived.has(sha) and waited < 60000:
		if not said_hi and player.is_joined():
			said_hi = true
			player.request(ChatModule.POST, {"kind": "say", "text": "Is the map coming?"})
		if ChatModule.log_of(host_store.state).size() == 1 and not arrived.has(sha):
			chat_first = true
		statuses.append(mine.status_text(sha, "map"))
		var before := host.assets.bytes_sent
		step()
		most_in_one_frame = maxi(most_in_one_frame, host.assets.bytes_sent - before)
		waited += 50
	assert_true(arrived.has(sha), "the map arrives")
	var path := mine.path_for(sha)
	assert_true(path.begins_with(root + "cache_a/"), "kept in the player's cache")
	assert_eq(AssetStore.sha256_file(path), sha)
	var img := Image.load_from_file(path)
	assert_eq(img.get_size(), Vector2i(96, 96), "and it opens as the picture")
	assert_true(count_ops("Avander", "chunk", sha) >= 8, "in chunks")
	assert_true(most_in_one_frame <= BURST, "throttled: never more than a burst at once (%d)" % most_in_one_frame)
	var loading := statuses.filter(func(s: String) -> bool: return s.begins_with("Loading map… ") and s.ends_with("%"))
	assert_true(not loading.is_empty(), "the board can say how far along it is")
	assert_true(chat_first, "chat went through while the map was still on its way")
	assert_eq(mine.resolve("asset://" + sha), path)
	assert_eq(mine.resolve("res://x.png"), "res://x.png", "other paths come back as they are")


func test_a_map_named_by_its_image_hash_reaches_a_player() -> void:
	# How the table imports a map: the DM's own copy under user://, and the map names it by sha256.
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(root + "maps/"))
	var own := root + "maps/crypt.png"
	var f := FileAccess.open(own, FileAccess.WRITE)
	f.store_buffer(picture(12))
	f.close()
	var sha := AssetStore.sha256_file(own)
	assert_false(files.has(sha), "not in the asset store yet")
	assert_ok(dm.request(TableModule.MAP_CREATE, {"id": "m", "name": "Crypt", "cols": 10, "rows": 10, "image": own, "image_hash": sha}))
	var liar := "9f".repeat(32)
	assert_ok(dm.request(TableModule.MAP_CREATE, {"id": "m2", "name": "Not that", "cols": 10, "rows": 10, "image": own, "image_hash": liar, "activate": false}))
	pump()
	var mine := client_for(seat("Avander", PLAYER_ID), "cache_i")
	assert_true(run_until(func() -> bool: return mine.has(sha) and mine.is_failed(liar)), "found by its hash, next to the DM's own copy")
	assert_true(files.has(sha), "and kept in the DM's asset store from then on")
	assert_eq(AssetStore.sha256_file(mine.path_for(sha)), sha)
	assert_eq(count_ops("Avander", "begin", liar), 0, "a file that doesn't match its hash is never sent")
	var src := AssetRef.find_sources({"maps": {"a": {"image": "C:/Temp/secret.png", "image_hash": sha}, "b": {"image": "user://../x.png", "image_hash": sha}}})
	assert_eq(src.size(), 0, "the host only ever shares from Lantern's own user:// folder")


func test_a_map_reaches_a_player_over_a_bad_line() -> void:
	var a := import_picture(2, "cave.png")
	var sha := String(a["hash"])
	make_map(String(a["uri"]))
	var player := seat("Avander", PLAYER_ID, "", true)
	var mine := client_for(player, "cache_b")
	assert_true(run_until(func() -> bool: return mine.has(sha)), "over 200 ms and 5 % loss (reliable channel)")
	assert_eq(AssetStore.sha256_file(mine.path_for(sha)), sha)


func test_lost_chunks_are_asked_for_again() -> void:
	var a := import_picture(3, "ruins.png")
	var sha := String(a["hash"])
	make_map(String(a["uri"]))
	var player := seat("Avander", PLAYER_ID, "", true)
	var line: LossyTransport = _ends.back()
	var mine := client_for(player, "cache_c")
	assert_true(run_until(func() -> bool: return player.is_joined()))
	line.configure({"reliable": false, "loss": 0.25, "reorder": 0.1, "duplicate": 0.05, "latency_ms": 40, "jitter_ms": 30})
	assert_true(run_until(func() -> bool: return mine.has(sha), 120000), "gaps, repeats and reordering are mended (%s)" % mine.status_text(sha))
	assert_eq(AssetStore.sha256_file(mine.path_for(sha)), sha)


func test_a_dropped_connection_resumes_where_it_stopped() -> void:
	var a := import_picture(4, "keep.png", 96)
	var sha := String(a["hash"])
	var size := int(a["size"])
	make_map(String(a["uri"]))
	var first := seat("Avander", PLAYER_ID)
	var mine := client_for(first, "cache_d")
	assert_true(run_until(func() -> bool: return mine.progress(sha) > 0.4), "part of it arrives")
	var had := mine.cache.part_size(sha)
	assert_true(had > 0 and had < size)
	first.transport.close()  # the Wi-Fi drops
	step()
	step()
	assert_false(mine.has(sha))
	var again := seat("Avander", PLAYER_ID)
	mine.bind(again)
	assert_true(run_until(func() -> bool: return mine.has(sha)), "back in, it carries on")
	assert_true(host.assets.sent_to[PLAYER_ID] < size + 2 * CHUNK, "without starting over (%d of %d bytes sent)" % [host.assets.sent_to[PLAYER_ID], size])
	assert_eq(AssetStore.sha256_file(mine.path_for(sha)), sha)


func test_a_damaged_file_is_thrown_away() -> void:
	var a := import_picture(5, "bridge.png")
	var sha := String(a["hash"])
	var f := FileAccess.open(files.path_for(sha), FileAccess.READ_WRITE)
	f.seek(200)
	f.store_buffer(PackedByteArray([1, 2, 3, 4, 5, 6, 7, 8]))  # same size, different bytes
	f.close()
	make_map(String(a["uri"]))
	settings["transfer"]["max_tries"] = 2
	var mine := client_for(seat("Avander", PLAYER_ID), "cache_e")
	var why: Array[String] = []
	mine.failed.connect(func(_h: String, message: String) -> void: why.append(message))
	assert_true(run_until(func() -> bool: return not why.is_empty()))
	assert_eq(mine.mismatches, 2, "checked, thrown away, fetched again, thrown away again")
	assert_false(mine.has(sha), "never kept")
	assert_eq(mine.cache.part_size(sha), 0, "and nothing half-written left behind")
	assert_eq(why[0], AssetRef.say("gave_up"))
	assert_true(mine.is_failed(sha))


# ------------------------------------------------------------------------------------------------ the firewall

func test_a_player_never_gets_a_hidden_or_unused_file() -> void:
	var shown := import_picture(6, "tavern.png")
	var lair := import_picture(7, "SECRET_lair_handout.png")
	var unused := import_picture(8, "unused_dragon.png")
	var lurker := import_picture(9, "lurker_skin.png")
	make_map(String(shown["uri"]))
	assert_ok(dm.request(HandoutModule.CREATE, {"title": "Lair sketch", "kind": "image", "image": String(lair["uri"])}))
	assert_ok(dm.request(TokenModule.CREATE, {"map": "m", "token": {"id": "lurker", "name": "Lurker", "at": [3.5, 3.5], "hidden": true, "model": String(lurker["uri"])}}))
	pump()
	var dm_files := AssetClient.new(AssetStore.new(root + "dm_cache/", PackedStringArray(), settings), files, settings)
	assert_true(dm_files.has(String(lair["hash"])), "the DM's own seat reads the DM's files: nothing to send")
	var mine := client_for(seat("Avander", PLAYER_ID), "cache_f")
	assert_true(run_until(func() -> bool: return mine.has(String(shown["hash"]))), "the open map arrives")
	var missing := "ab".repeat(32)
	for sha: String in [String(lair["hash"]), String(unused["hash"]), String(lurker["hash"]), missing]:
		assert_false(mine.request(sha))
	assert_true(run_until(func() -> bool:
		return mine.is_failed(String(lair["hash"])) and mine.is_failed(String(unused["hash"])) and mine.is_failed(String(lurker["hash"])) and mine.is_failed(missing)))
	for sha: String in [String(lair["hash"]), String(unused["hash"]), String(lurker["hash"])]:
		assert_eq(count_ops("Avander", "begin", sha), 0, "not one byte of a file the player can't see")
		assert_false(mine.has(sha))
		assert_eq(mine.status_text(sha), mine.status_text(missing), "the same answer as a file that doesn't exist")
	assert_false("\n".join(heard["Avander"]).contains("SECRET_lair"), "not even its name")
	assert_false(host.assets.sent_to.has(TableLobby.DM_CLIENT), "the DM's seat never asked")
	# The DM shows the handout: now it's theirs, and it comes by itself.
	var handout_id := String((StateStore.read(host_store.state, "story/handouts", {}) as Dictionary).keys()[0])
	assert_ok(dm.request(HandoutModule.REVEAL, {"id": handout_id}))
	assert_true(run_until(func() -> bool: return mine.has(String(lair["hash"]))), "revealed, so sent")
	assert_false(mine.has(String(lurker["hash"])), "the hidden token's model still isn't")


func test_the_cache_is_reused_next_session() -> void:
	var a := import_picture(10, "harbour.png")
	var sha := String(a["hash"])
	make_map(String(a["uri"]))
	var mine := client_for(seat("Avander", PLAYER_ID), "cache_g")
	assert_true(run_until(func() -> bool: return mine.has(sha)))
	var path := mine.path_for(sha)
	# Next week: a new table on the DM's PC (same files), and a new Lantern on the player's.
	for c in _clients:
		c.bind(null)
	_clients.clear()
	for e in _ends:
		e.close()
	_ends.clear()
	open_table(root + "dm/")
	make_map(String(a["uri"]))
	var later := client_for(seat("Avander", PLAYER_ID), "cache_g")
	assert_eq(later.resolve(String(a["uri"])), path, "already here: no waiting")
	var arrived: Array[String] = []
	later.ready.connect(func(h: String) -> void: arrived.append(h))
	for i in 20:
		step()
	assert_eq(host.assets.bytes_sent, 0, "nothing was sent again")
	assert_eq(count_ops("Avander", "queued") + count_ops("Avander", "begin"), 0, "not even asked for")
	assert_eq(later.status_text(sha), "")


func test_hosting_wires_the_dms_seat_to_the_dms_files() -> void:
	var dm_seat := Net.host_local("Dee")
	for i in 6:
		Net.poll()
	await wait_frames(2)
	assert_not_null(Net.host.assets, "the DM's table sends files")
	assert_eq(Net.assets.seat, dm_seat, "this PC's seat fetches what its table shows")
	assert_eq(Net.assets.local, Net.host.assets.files, "and the DM's own seat reads the DM's files")
	Net.stop()
	await wait_frames(2)
	assert_null(Net.assets.seat)
	assert_null(Net.assets.local)


# ------------------------------------------------------------------------------------------------ limits

func test_only_pictures_sounds_and_models_and_never_too_big() -> void:
	assert_err(files.import_bytes("extends Node".to_utf8_buffer(), "trojan.gd"), &"bad_kind")
	assert_err(files.import_bytes("not a picture at all".to_utf8_buffer(), "fake.png"), &"not_what_it_says")
	assert_err(files.import_bytes(PackedByteArray(), "empty.png"), &"too_big")
	var small := settings.duplicate(true)
	small["limits"]["max_asset_bytes"] = 1000
	assert_err(AssetStore.new(root + "small/", PackedStringArray(), small).import_bytes(picture(11), "big.png"), &"too_big")
	var ogg := PackedByteArray([0x4F, 0x67, 0x67, 0x53, 0, 2, 0, 0])
	assert_ok(files.import_bytes(ogg, "drip.ogg"))
	assert_eq(AssetRef.kind_for("glb"), "gltf")
	assert_eq(AssetRef.kind_for("exe"), "")
	# A host that lies about a file is turned away before anything is written.
	var mine := client_for(seat("Avander", PLAYER_ID), "cache_h")
	var fake := "cd".repeat(32)
	mine.request(fake)
	mine._on_message({"op": "begin", "hash": fake, "size": 128 << 20, "kind": "image", "name": "huge.png", "from": 0})
	assert_true(mine.is_failed(fake), "over the size limit")
	var fake2 := "ef".repeat(32)
	mine.request(fake2)
	mine._on_message({"op": "begin", "hash": fake2, "size": 100, "kind": "image", "name": "run_me.exe", "from": 0})
	assert_true(mine.is_failed(fake2), "not a kind Lantern shares")
	mine._on_message({"op": "begin", "hash": "12".repeat(32), "size": 100, "kind": "image", "name": "x.png", "from": 0})
	assert_eq(mine.progress("12".repeat(32)), -1.0, "nothing nobody asked for is taken")


func test_references_are_found_anywhere_but_typed_chat() -> void:
	var h1 := "a1".repeat(32)
	var h2 := "b2".repeat(32)
	var h3 := "c3".repeat(32)
	var h4 := "d4".repeat(32)
	var state := {"table": {"maps": {"m": {"image": "asset://" + h1}, "n": {"image": "user://maps/n.png", "image_hash": h4}}},
		"story": {"npcs": [{"portrait": {"hash": h2, "kind": "image", "size": 1, "name": "p.png"}}]},
		"journal": {"last_hash": "e5".repeat(32)}, "chat": {"log": [{"text": "asset://" + h3}]}}
	var found := AssetRef.find_all(state, ["chat", "presence"])
	assert_eq(found.keys(), [h1, h4, h2], "not a hash with no field beside it, nor typed chat")
	assert_eq(AssetRef.hash_of("asset://" + h1), h1)
	assert_eq(AssetRef.hash_of("asset://not-a-hash"), "")
	assert_eq(AssetRef.hash_of("user://maps/x.png"), "")


# ------------------------------------------------------------------------------------------------ inside

func _remove_tree(path: String) -> void:
	var full := ProjectSettings.globalize_path(path)
	var d := DirAccess.open(full)
	if d == null:
		return
	for sub in d.get_directories():
		_remove_tree(path.path_join(sub) + "/")
	for f in d.get_files():
		DirAccess.remove_absolute(full.path_join(f))
	DirAccess.remove_absolute(full)
