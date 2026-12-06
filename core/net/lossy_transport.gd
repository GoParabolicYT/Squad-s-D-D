class_name LossyTransport
extends Transport
## A bad network on purpose, for the test bench (MASTER_PLAN 3.14): wraps any transport (loopback, direct,
## mux) and delays, loses, reorders or repeats what this end receives. Wrap both ends of a link to slow
## both directions.
##
##   var end := LossyTransport.new(LoopbackTransport.new())   # then LoopbackTransport.link(host, end.inner)
##   end.use_preset("bench")                                  # 200 ms, ±40 ms, 5 % loss (netbench.json)
##
## Two modes:
## - reliable (the default) behaves like ENet's reliable channel, which Lantern uses: a lost packet is sent
##   again one round trip later, and nothing overtakes it, so loss shows up as delay, never as a gap;
## - unreliable really drops, reorders and repeats messages, to prove the sessions recover (resync).
## Connects and disconnects travel in the same queue, so they stay in order with the messages around them.
##
## Deterministic: give it a seed and a clock (tests advance a fake clock instead of sleeping).

const DATA_PATH := "res://core/net/data/netbench.json"

var inner: Transport
var latency_ms := 0
var jitter_ms := 0
var loss := 0.0
var reorder := 0.0
var duplicate := 0.0
var reliable := true
var retransmit_extra_ms := 30
var clock: Callable = func() -> int: return Time.get_ticks_msec()
var rng := RandomNumberGenerator.new()

## What happened so far: delivered, lost (unreliable), resent (reliable), duplicated, delay totals.
var counters: Dictionary[String, int] = {"delivered": 0, "lost": 0, "resent": 0, "duplicated": 0, "delay_total_ms": 0, "delay_max_ms": 0}

var _queue: Array[Array] = []                 # [deliver_at, order, what, peer, text]
var _order := 0
var _last_at: Dictionary[int, int] = {}       # peer -> latest delivery time (reliable: nothing overtakes)

const _CONNECTED := 0
const _MESSAGE := 1
const _DISCONNECTED := 2


func _init(t: Transport, seed_value: int = 0) -> void:
	inner = t
	rng.seed = seed_value if seed_value != 0 else int(Time.get_ticks_usec())
	inner.peer_connected.connect(_on_inner_connected)
	inner.peer_disconnected.connect(_on_inner_disconnected)
	inner.message_received.connect(_on_inner_message)


static func presets() -> Dictionary:
	var r := JsonUtil.read_file(DATA_PATH)
	return (r.value as Dictionary).get("presets", {}) if r.ok and r.value is Dictionary else {}


## Takes the conditions of a named preset from netbench.json. False if there's no such preset.
func use_preset(preset_name: String) -> bool:
	var all := presets()
	if not all.has(preset_name):
		return false
	configure(all[preset_name] as Dictionary)
	return true


func configure(conditions: Dictionary) -> void:
	latency_ms = int(conditions.get("latency_ms", latency_ms))
	jitter_ms = int(conditions.get("jitter_ms", jitter_ms))
	loss = clampf(float(conditions.get("loss", loss)), 0.0, 0.95)
	reorder = clampf(float(conditions.get("reorder", reorder)), 0.0, 1.0)
	duplicate = clampf(float(conditions.get("duplicate", duplicate)), 0.0, 1.0)
	reliable = bool(conditions.get("reliable", reliable))


## Messages still on their way to this end.
func in_flight() -> int:
	return _queue.size()


func average_delay_ms() -> float:
	return float(counters["delay_total_ms"]) / maxf(1.0, float(counters["delivered"]))


# ------------------------------------------------------------------------------------------------ Transport

func send_on(peer: int, text: String, channel: int) -> bool:
	if not inner.send_on(peer, text, channel):
		return false
	messages_sent += 1
	bytes_sent += text.length()
	return true


func send(peer: int, text: String) -> bool:
	if not inner.send(peer, text):
		return false
	messages_sent += 1
	bytes_sent += text.length()
	return true


func peers() -> PackedInt32Array:
	return inner.peers()


func poll() -> void:
	inner.poll()
	if _queue.is_empty():
		return
	var now := int(clock.call())
	_queue.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) < int(b[0]) or (int(a[0]) == int(b[0]) and int(a[1]) < int(b[1])))
	var due := 0
	while due < _queue.size() and int(_queue[due][0]) <= now:
		due += 1
	if due == 0:
		return
	var batch := _queue.slice(0, due)
	_queue = _queue.slice(due)
	for item: Array in batch:
		var peer: int = item[3]
		match int(item[2]):
			_CONNECTED:
				peer_connected.emit(peer)
			_DISCONNECTED:
				_last_at.erase(peer)
				peer_disconnected.emit(peer)
			_MESSAGE:
				var text: String = item[4]
				messages_received += 1
				bytes_received += text.length()
				message_received.emit(peer, text)


func disconnect_peer(peer: int) -> void:
	inner.disconnect_peer(peer)


func ping(peer: int) -> int:
	var base := inner.ping(peer)
	return -1 if base < 0 else base + 2 * latency_ms


func address_of(peer: int) -> String:
	return inner.address_of(peer)


func close() -> void:
	inner.close()


func stats() -> Dictionary:
	var s := inner.stats()
	s["simulated"] = {"latency_ms": latency_ms, "jitter_ms": jitter_ms, "loss": loss, "reorder": reorder, "reliable": reliable}
	s["in_flight"] = _queue.size()
	s.merge(counters)
	return s


# ------------------------------------------------------------------------------------------------ the bad network

func _on_inner_connected(peer: int) -> void:
	_enqueue(_CONNECTED, peer, "", true)


func _on_inner_disconnected(peer: int) -> void:
	_enqueue(_DISCONNECTED, peer, "", true)


func _on_inner_message(peer: int, text: String) -> void:
	_enqueue(_MESSAGE, peer, text, false)


func _enqueue(what: int, peer: int, text: String, control: bool) -> void:
	var now := int(clock.call())
	var delay := latency_ms + (rng.randi_range(-jitter_ms, jitter_ms) if jitter_ms > 0 else 0)
	delay = maxi(0, delay)
	if not control and loss > 0.0:
		if reliable:
			# Each lost attempt costs a resend after a round trip (ENet's retransmit timer, roughly).
			var attempts := 0
			while rng.randf() < loss and attempts < 20:
				attempts += 1
				delay += 2 * latency_ms + retransmit_extra_ms
			counters["resent"] += attempts
		elif rng.randf() < loss:
			counters["lost"] += 1
			return
	var at := now + delay
	if reliable or control:
		at = maxi(at, int(_last_at.get(peer, 0)))  # nothing overtakes in a reliable, ordered channel
		_last_at[peer] = at
	elif reorder > 0.0 and rng.randf() < reorder:
		at = maxi(now, at - rng.randi_range(0, 2 * jitter_ms + latency_ms))  # jumps ahead of earlier ones
	_push(at, what, peer, text)
	if not reliable and not control and duplicate > 0.0 and rng.randf() < duplicate:
		counters["duplicated"] += 1
		_push(at + rng.randi_range(1, maxi(1, jitter_ms)), what, peer, text)
	if what == _MESSAGE:
		counters["delivered"] += 1
		counters["delay_total_ms"] += at - now
		counters["delay_max_ms"] = maxi(counters["delay_max_ms"], at - now)


func _push(at: int, what: int, peer: int, text: String) -> void:
	_order += 1
	_queue.append([at, _order, what, peer, text])
