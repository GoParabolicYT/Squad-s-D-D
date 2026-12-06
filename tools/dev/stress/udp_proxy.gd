extends Node
## A bad line per friend, for the stress campaign (tools/dev/stress/stress_campaign.ps1): one UDP port per
## friend on this PC, forwarding to the DM's real port with that friend's round trip, jitter, loss and
## bandwidth cap (tools/dev/stress/data/stress.json "network"). It sits under ENet and DTLS, so the game
## sees a real bad internet line: ENet resends, reorders and times out by itself.
##
## User args: --dir=WORK (shared folder). Reads WORK/dm_port.txt (the DM writes it, and again after a
## save and resume); writes WORK/proxy_ports.json {name: port}. A file WORK/cut_<name>.txt holding seconds
## cuts that friend's line completely for that long (a pulled cable). Stops when WORK/stop.txt appears.
## Prints "STRESS PROXY {json}" with each line's traffic every 10 s and at the end.

const DATA := "res://tools/dev/stress/data/stress.json"
const UP := 0
const DOWN := 1

var dir := ""
var dm_port := 0
var lanes: Dictionary[String, Dictionary] = {}
var rng := RandomNumberGenerator.new()
var _next_scan := 0
var _next_report := 0
var _started := 0
var _done := false


func _ready() -> void:
	Engine.max_fps = 1000
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() == 2 and kv[0] == "dir":
			dir = kv[1]
	rng.seed = 20261206
	_started = Time.get_ticks_msec()
	var cfg: Dictionary = JsonUtil.read_file(DATA).value
	var ports := {}
	var net: Dictionary = cfg.get("network", {})
	for who: String in net:
		var sock := PacketPeerUDP.new()
		if sock.bind(0, "127.0.0.1", 1 << 20) != OK:
			print("STRESS PROXY FAIL couldn't open a port for %s" % who)
			get_tree().quit(1)
			return
		var p: Dictionary = net[who]
		lanes[who] = {"listen": sock, "ups": {}, "conf": p, "q": [[], []], "bucket": [0.0, 0.0], "at": [0, 0], "fifo": [[], []],
			"stats": {"up_bytes": 0, "down_bytes": 0, "up_packets": 0, "down_packets": 0, "lost": 0, "cut": 0, "queue_drops": 0, "max_queue_ms": 0},
			"cut_until": 0}
		ports[who] = sock.get_local_port()
	var f := FileAccess.open(dir.path_join("proxy_ports.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(ports))
	f.close()
	print("STRESS PROXY ready %s" % JSON.stringify(ports))


func _process(_d: float) -> void:
	if _done:
		return
	var now := Time.get_ticks_msec()
	if now >= _next_scan:
		_next_scan = now + 250
		_scan(now)
	for who: String in lanes:
		_pump(who, lanes[who], now)
	if now >= _next_report:
		_next_report = now + 10000
		_report("")


func _scan(now: int) -> void:
	var port_file := dir.path_join("dm_port.txt")
	if FileAccess.file_exists(port_file):
		var p := FileAccess.get_file_as_string(port_file).strip_edges().to_int()
		if p > 0 and p != dm_port:
			dm_port = p
			for who: String in lanes:  # a new table: old links are gone
				(lanes[who]["ups"] as Dictionary).clear()
			print("STRESS PROXY the DM listens on %d" % dm_port)
	for who: String in lanes:
		var cut := dir.path_join("cut_%s.txt" % who)
		if FileAccess.file_exists(cut):
			var s := FileAccess.get_file_as_string(cut).strip_edges().to_float()
			DirAccess.remove_absolute(cut)
			lanes[who]["cut_until"] = now + int(s * 1000.0)
			print("STRESS PROXY cutting %s's line for %.0f s" % [who, s])
	if FileAccess.file_exists(dir.path_join("stop.txt")) or now - _started > 3600000:
		_done = true
		_report("final ")
		get_tree().quit(0)


func _pump(who: String, lane: Dictionary, now: int) -> void:
	var listen: PacketPeerUDP = lane["listen"]
	var ups: Dictionary = lane["ups"]
	while listen.get_available_packet_count() > 0:
		var pkt := listen.get_packet()
		var key := "%s:%d" % [listen.get_packet_ip(), listen.get_packet_port()]
		if not ups.has(key) and dm_port > 0:
			var up := PacketPeerUDP.new()
			up.bind(0, "127.0.0.1", 1 << 20)
			up.set_dest_address("127.0.0.1", dm_port)
			ups[key] = {"sock": up, "ip": listen.get_packet_ip(), "port": listen.get_packet_port()}
		if ups.has(key):
			_take(lane, UP, key, pkt, now)
	for key: String in ups:
		var up: PacketPeerUDP = (ups[key] as Dictionary)["sock"]
		while up.get_available_packet_count() > 0:
			_take(lane, DOWN, key, up.get_packet(), now)
	for dirn: int in [UP, DOWN]:
		_release(lane, dirn, now)
		_deliver(lane, dirn, now)


## A packet arrives at the line: cut, lost, or queued behind the bandwidth cap.
func _take(lane: Dictionary, dirn: int, key: String, pkt: PackedByteArray, now: int) -> void:
	var st: Dictionary = lane["stats"]
	if now < int(lane["cut_until"]):
		st["cut"] = int(st["cut"]) + 1
		return
	var conf: Dictionary = lane["conf"]
	if rng.randf() < float(conf.get("loss", 0.0)):
		st["lost"] = int(st["lost"]) + 1
		return
	var fifo: Array = (lane["fifo"] as Array)[dirn]
	var cap := float(conf.get("kbytes_per_s", 0)) * 1024.0
	if cap > 0.0:
		var queued := 0
		for item: Variant in fifo:
			queued += ((item as Array)[1] as PackedByteArray).size()
		if queued + pkt.size() > int(float(conf.get("queue_kb", 64)) * 1024.0):
			st["queue_drops"] = int(st["queue_drops"]) + 1
			return
	fifo.append([key, pkt, now])


## The bandwidth cap: a token bucket lets queued packets onto the wire, then the line's delay applies.
func _release(lane: Dictionary, dirn: int, now: int) -> void:
	var conf: Dictionary = lane["conf"]
	var fifo: Array = (lane["fifo"] as Array)[dirn]
	var cap := float(conf.get("kbytes_per_s", 0)) * 1024.0
	var buckets: Array = lane["bucket"]
	var ats: Array = lane["at"]
	if cap > 0.0:
		var last := int(ats[dirn])
		buckets[dirn] = minf(cap * 0.25, float(buckets[dirn]) + (now - last) / 1000.0 * cap) if last > 0 else cap * 0.25
		ats[dirn] = now
	var st: Dictionary = lane["stats"]
	while not fifo.is_empty():
		var item: Array = fifo[0]
		var size := (item[1] as PackedByteArray).size()
		if cap > 0.0:
			if float(buckets[dirn]) < size:
				break
			buckets[dirn] = float(buckets[dirn]) - size
		fifo.pop_front()
		st["max_queue_ms"] = maxi(int(st["max_queue_ms"]), now - int(item[2]))
		var half := float(conf.get("rtt_ms", 0)) / 2.0
		var jitter := float(conf.get("jitter_ms", 0))
		var at := now + maxi(0, int(half + rng.randf_range(-jitter, jitter)))
		((lane["q"] as Array)[dirn] as Array).append([at, item[0], item[1]])


func _deliver(lane: Dictionary, dirn: int, now: int) -> void:
	var q: Array = (lane["q"] as Array)[dirn]
	if q.is_empty():
		return
	var st: Dictionary = lane["stats"]
	var ups: Dictionary = lane["ups"]
	var keep: Array = []
	for item: Variant in q:
		var it: Array = item
		if int(it[0]) > now:
			keep.append(it)
			continue
		var key := String(it[1])
		if not ups.has(key):
			continue
		var pkt: PackedByteArray = it[2]
		var link: Dictionary = ups[key]
		if dirn == UP:
			(link["sock"] as PacketPeerUDP).put_packet(pkt)
			st["up_bytes"] = int(st["up_bytes"]) + pkt.size()
			st["up_packets"] = int(st["up_packets"]) + 1
		else:
			var listen: PacketPeerUDP = lane["listen"]
			listen.set_dest_address(String(link["ip"]), int(link["port"]))
			listen.put_packet(pkt)
			st["down_bytes"] = int(st["down_bytes"]) + pkt.size()
			st["down_packets"] = int(st["down_packets"]) + 1
	(lane["q"] as Array)[dirn] = keep


func _report(prefix: String) -> void:
	var out := {"t_s": (Time.get_ticks_msec() - _started) / 1000.0}
	for who: String in lanes:
		out[who] = lanes[who]["stats"]
	print("STRESS PROXY %s%s" % [prefix, JSON.stringify(out)])
