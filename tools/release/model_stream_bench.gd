extends SceneTree
## How long campaign models take to reach the players over the DM's upload, and how much the stream delays
## the table's own messages meanwhile (ModelShare over core/net/assets).
##
##   Godot --headless --path <mirror> --script res://tools/release/model_stream_bench.gd -- [--mbps=10]
##       [--players=5] [--model-mb=12.4] [--models=1] [--latency-ms=30] [--total-kbs=384 --peer-kbs=192 [--only-fixed=1]]
##
## The real host, seats, asset host and asset clients run on a simulated clock. Everything the DM's PC sends
## to the players goes through one simulated upload link (first in, first out, like a home connection's
## upload queue): each message costs its zstd-compressed size (Lantern's ENet compresses) plus 69 bytes per
## 1200-byte datagram (IP, UDP, DTLS, ENet), at the given rate, then the one-way latency. Every 100 ms each
## player is also sent a 300-byte game message (a token move's size); its delay is the "table lag".
## The model is a sealed file (ModelSeal) of random bytes, the size of a real 2K-texture monster (the
## campaign's models are 9.7 to 16.9 MB, 12.4 MB the median). Two throttle settings are compared: the
## current core/net/assets/data/assets.json, and one sized for the given upload.

class ShapedLink extends Transport:
	var inner: Transport
	var rate := 1.0           # bytes per ms
	var latency := 0
	var exempt: Array[int] = []
	var now := 0
	var busy_until := 0.0
	var queue: Array[Array] = []   # [deliver_at, peer, text, sent_at, probe]
	var probe_delays: Array[int] = []
	var wire_bytes := 0

	func _init(t: Transport, bytes_per_s: float, latency_ms: int) -> void:
		inner = t
		rate = bytes_per_s / 1000.0
		latency = latency_ms
		inner.peer_connected.connect(func(p: int) -> void: peer_connected.emit(p))
		inner.peer_disconnected.connect(func(p: int) -> void: peer_disconnected.emit(p))
		inner.message_received.connect(func(p: int, text: String) -> void: message_received.emit(p, text))

	func send(peer: int, text: String) -> bool:
		if exempt.has(peer):
			return inner.send(peer, text)
		_enqueue(peer, text, false)
		return inner.peers().has(peer)

	func probe(peer: int) -> void:
		_enqueue(peer, "x".repeat(300), true)

	func _enqueue(peer: int, text: String, is_probe: bool) -> void:
		var raw := text.to_utf8_buffer()
		var cost := raw.compress(FileAccess.COMPRESSION_ZSTD).size() + 69 * ceili(float(raw.size()) / 1200.0)
		wire_bytes += cost
		var start := maxf(float(now), busy_until)
		busy_until = start + float(cost) / rate
		queue.append([busy_until + float(latency), peer, text, now, is_probe])

	func peers() -> PackedInt32Array:
		return inner.peers()

	func poll() -> void:
		inner.poll()
		while not queue.is_empty() and float(queue[0][0]) <= float(now):
			var item: Array = queue.pop_front()
			if bool(item[4]):
				probe_delays.append(int(float(item[0]) - float(item[3])))
			else:
				inner.send(int(item[1]), String(item[2]))

	func disconnect_peer(peer: int) -> void:
		inner.disconnect_peer(peer)


const SECRET_HEX := "c0ffee42"

var work_dir := ""
var now := 0


func _initialize() -> void:
	var args := {"mbps": 10.0, "players": 5, "model-mb": 12.4, "models": 1, "latency-ms": 30, "total-kbs": 0.0, "peer-kbs": 0.0, "only-fixed": 0.0}
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var k := a.substr(2).get_slice("=", 0)
			if args.has(k):
				args[k] = float(a.get_slice("=", 1))
	var mbps := float(args["mbps"])
	var uplink := mbps * 1000000.0 / 8.0
	var current: Dictionary = (AssetRef.data()["transfer"] as Dictionary).duplicate()
	var sized := sized_for(uplink, int(args["players"]))
	print("Link: %.0f Mbps upload (%.2f MB/s), %d ms one way; %d players; %d model(s) of %.1f MB." % [mbps, uplink / 1e6, int(args["latency-ms"]), int(args["players"]), int(args["models"]), float(args["model-mb"])])
	var setups: Array = [["current assets.json", current], ["sized for this upload", sized]]
	if float(args["total-kbs"]) > 0.0:
		var fixed := sized.duplicate()
		fixed["total_bytes_per_s"] = int(float(args["total-kbs"]) * 1024.0)
		fixed["peer_bytes_per_s"] = int(float(args["peer-kbs"]) * 1024.0) if float(args["peer-kbs"]) > 0.0 else int(fixed["total_bytes_per_s"])
		if float(args["only-fixed"]) > 0.0:
			setups.clear()
		setups.append(["fixed throttle", fixed])
	for setup: Array in setups:
		var r := run(setup[1] as Dictionary, uplink, int(args["latency-ms"]), int(args["players"]), int(args["models"]), float(args["model-mb"]))
		print("%-22s chunk %3d KB, per player %4d KB/s, all players %4d KB/s:" % [setup[0], int((setup[1] as Dictionary)["chunk_bytes"]) >> 10,
			int((setup[1] as Dictionary)["peer_bytes_per_s"]) >> 10, int((setup[1] as Dictionary)["total_bytes_per_s"]) >> 10])
		print("    first player has it after %.1f s, the last after %.1f s (%s)" % [float(r["first_ms"]) / 1000.0, float(r["last_ms"]) / 1000.0, "all arrived" if bool(r["done"]) else "NOT ALL ARRIVED"])
		print("    table lag while streaming: median %d ms, 95th percentile %d ms, worst %d ms; upload busy %d%%" % [int(r["p50"]), int(r["p95"]), int(r["max"]), int(r["busy_pct"])])
	print("BENCH: DONE")
	quit(0)


## A throttle for `uplink` bytes per second: assets get at most 60% of it (sealed files don't compress, and
## base64 inside JSON costs about as much as zstd wins back), split evenly, in 16 KB pieces.
static func sized_for(uplink: float, players: int) -> Dictionary:
	var t: Dictionary = (AssetRef.data()["transfer"] as Dictionary).duplicate()
	var total := int(uplink * 0.6)
	t["total_bytes_per_s"] = total
	t["peer_bytes_per_s"] = maxi(int(float(total) * 2.0 / float(maxi(players, 1))), 32768)
	t["chunk_bytes"] = 16384
	t["burst_bytes"] = 65536
	return t


func run(transfer: Dictionary, uplink: float, latency_ms: int, players: int, models: int, model_mb: float) -> Dictionary:
	work_dir = "user://bench_models_%d/" % Time.get_ticks_usec()
	now = 0
	var settings: Dictionary = AssetRef.data().duplicate(true)
	settings["transfer"] = transfer.duplicate()
	(settings["transfer"] as Dictionary)["scan_every_ms"] = 0
	var reg := registry()
	var state := {"format": 1}
	TableModule.initial(state)
	ChatModule.initial(state)
	PresenceModule.initial(state)
	ModelPrefetchModule.initial(state)
	var store := StateStore.new(reg, state)
	var host_end := LoopbackTransport.new()
	var link := ShapedLink.new(host_end, uplink, latency_ms)
	var host := HostSession.new(store, link)
	host.lobby.secret = SECRET_HEX.hex_decode()
	var files := AssetStore.new(work_dir + "dm/", PackedStringArray(), settings)
	host.assets = AssetHost.new(host, files, settings)
	host.assets.clock = func() -> int: return now
	var ends: Array[Transport] = [link]
	var dm_end := LoopbackTransport.new()
	LoopbackTransport.link(host_end, dm_end)
	link.exempt.append(2)  # the DM's own seat is on this PC: not on the upload
	ends.append(dm_end)
	var dm := ClientSession.new(StateStore.new(registry()), dm_end, "Dee", host.dm_key, {"secret": SECRET_HEX})
	var seats: Array[ClientSession] = []
	var clients: Array[AssetClient] = []
	for i in players:
		var e := LoopbackTransport.new()
		LoopbackTransport.link(host_end, e)
		ends.append(e)
		var s := ClientSession.new(StateStore.new(registry()), e, "P%d" % i, "", {"secret": SECRET_HEX, "client_id": "c_bench%02d_abcdefgh" % i})
		seats.append(s)
		var c := AssetClient.new(AssetStore.new(work_dir + "p%d/" % i, PackedStringArray(), settings), null, settings)
		c.clock = func() -> int: return now
		c.bind(s)
		clients.append(c)
	var step := func(ms: int) -> void:
		now += ms
		link.now = now
		for e in ends:
			e.poll()
		host.assets.tick()
		for c in clients:
			c.poll()
		for e in ends:
			e.poll()
	var joined := func() -> bool:
		for s in seats:
			if not s.is_joined():
				return false
		return dm.is_joined()
	while not bool(joined.call()) and now < 60000:
		step.call(10)
	# The models: sealed files of the right size, listed for prefetch.
	var uris: Array[String] = []
	var hashes: Array[String] = []
	for m in models:
		var fake := PackedByteArray([0x67, 0x6C, 0x54, 0x46, 2, 0, 0, 0, 0, 0, 0, 0])
		fake.append_array(Crypto.new().generate_random_bytes(int(model_mb * 1048576.0)))
		var sealed := ModelSeal.seal(fake, "bench secret, thirty-two bytes!!".to_utf8_buffer())
		var r := files.import_bytes(sealed["bytes"] as PackedByteArray, "model.glb")
		uris.append(String((r.value as Dictionary)["uri"]))
		hashes.append(String((r.value as Dictionary)["hash"]))
	dm.request(ModelPrefetchModule.SET, {"models": uris})
	var started := now
	var done_at: Array[int] = []
	done_at.resize(players)
	done_at.fill(-1)
	var busy_from := link.busy_until
	var next_probe := now
	link.probe_delays.clear()
	while now - started < 1800000:
		step.call(10)
		if now >= next_probe:
			next_probe = now + 100
			for i in players:
				link.probe(3 + i)
		var all_done := true
		for i in players:
			if done_at[i] < 0:
				var have := true
				for h in hashes:
					have = have and clients[i].has(h)
				if have:
					done_at[i] = now - started
				else:
					all_done = false
		if all_done:
			break
	var delays := link.probe_delays.duplicate()
	delays.sort()
	var first := 1 << 30
	var last := 0
	var done := true
	for t in done_at:
		if t < 0:
			done = false
		else:
			first = mini(first, t)
			last = maxi(last, t)
	var elapsed := maxi(now - started, 1)
	var out := {"first_ms": first if first < (1 << 30) else -1, "last_ms": last, "done": done,
		"p50": delays[delays.size() >> 1] if not delays.is_empty() else 0,
		"p95": delays[mini(delays.size() - 1, int(delays.size() * 0.95))] if not delays.is_empty() else 0,
		"max": delays.back() if not delays.is_empty() else 0,
		"busy_pct": clampi(int(100.0 * (link.busy_until - maxf(busy_from, float(started))) / float(elapsed)), 0, 100)}
	for c in clients:
		c.bind(null)
	for e in ends:
		e.close()
	_remove(work_dir)
	return out


func registry() -> ActionRegistry:
	var reg := ActionRegistry.new()
	TableModule.register(reg)
	ChatModule.register(reg)
	PresenceModule.register(reg)
	ModelPrefetchModule.register(reg)
	return reg


func _remove(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for sub in DirAccess.get_directories_at(path):
		_remove(path.path_join(sub) + "/")
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)
