class_name EnetTransport
extends Transport
## Real connections between PCs: ENet over UDP, encrypted with DTLS (docs/adr/0007-self-hosted-no-third-party.md).
##
##   DM:     var t := EnetTransport.new(); t.listen(24850, HostKey.server_options())
##   Friend: var t := EnetTransport.new(); t.connect_to("203.0.113.7", 24850)
##
## Peer ids follow the Transport rules: the host is always 1, and the host numbers its guests 2, 3... in
## the order they connect. Signals fire from poll() only.
##
## The wire under the JSON envelope (ENet + DTLS + zstd, 2 channels) must never change between versions:
## it's what lets a newer and an older Lantern still tell each other "you need version X".

## Client only: the connection never got going. `reason` is &"timeout", &"refused" or &"error".
signal connection_failed(reason: StringName)

const CHANNELS := 2
const CHANNEL_MAIN := 0
const MAX_GUESTS := 16
const CONNECT_TIMEOUT_MS := 25000
## How long a silent peer is kept (ENet's minimum and maximum, ms). Generous on purpose: loading a table can
## block a PC's main thread for 10 s or more, and nobody may drop because the DM's PC was busy loading. A
## peer that has really gone is noticed within PEER_TIMEOUT_MIN_MS..MAX_MS.
const PEER_TIMEOUT_MIN_MS := 20000
const PEER_TIMEOUT_MAX_MS := 30000  # net: a line that comes back after a cut is dropped and rejoined within 30 s, not 45
## The name inside the DM's self-made certificate. Friends connect by address, so it's only a label.
const TLS_NAME := "lantern-host"
const _MAX_EVENTS_PER_POLL := 512
## close() keeps the line open this long at most, so goodbyes (and a final "kicked" notice) really leave.
const CLOSE_WAIT_MS := 250

var connect_timeout_ms := CONNECT_TIMEOUT_MS
var is_host := false
var remote_address := ""
var remote_port := 0

var _conn: ENetConnection = null
var _peers: Dictionary[int, ENetPacketPeer] = {}
var _ids: Dictionary[ENetPacketPeer, int] = {}
var _next_peer := 2
var _connecting: ENetPacketPeer = null
var _connect_started := 0
var _local_hangups: Array[int] = []  # peers this end disconnected, announced on the next poll


func is_open() -> bool:
	return _conn != null


func is_connecting() -> bool:
	return _connecting != null


## DM side: start accepting connections on `port` (all network interfaces, IPv4 and IPv6).
func listen(port: int, tls: TLSOptions = null, max_guests: int = MAX_GUESTS) -> Result:
	close()
	var conn := ENetConnection.new()
	var err := conn.create_host_bound("*", port, max_guests, CHANNELS)
	if err != OK:
		return Result.fail(&"port_in_use", "Couldn't open port %d on this PC (%s). Another program, or another copy of Lantern, may be using it. Close it, or pick a different port under Connection." % [port, error_string(err)])
	if tls != null:
		err = conn.dtls_server_setup(tls)
		if err != OK:
			conn.destroy()
			return Result.fail(&"tls", "Couldn't turn on encryption (%s)." % error_string(err))
	conn.compress(ENetConnection.COMPRESS_ZSTD)
	_conn = conn
	is_host = true
	remote_port = port
	return Result.success(conn.get_local_port())


## Friend side: start connecting to the DM. The outcome arrives through poll(): peer_connected(HOST_PEER)
## or connection_failed.
func connect_to(address: String, port: int, tls: TLSOptions = null) -> Result:
	close()
	var conn := ENetConnection.new()
	var err := conn.create_host(1, CHANNELS)
	if err != OK:
		return Result.fail(&"no_socket", "Couldn't open a network connection on this PC (%s)." % error_string(err))
	if tls == null:
		tls = TLSOptions.client_unsafe()
	err = conn.dtls_client_setup(TLS_NAME, tls)
	if err != OK:
		conn.destroy()
		return Result.fail(&"tls", "Couldn't turn on encryption (%s)." % error_string(err))
	conn.compress(ENetConnection.COMPRESS_ZSTD)
	var peer := conn.connect_to_host(address, port, CHANNELS)
	if peer == null:
		conn.destroy()
		return Result.fail(&"bad_address", "Couldn't start connecting to %s." % address)
	_conn = conn
	is_host = false
	remote_address = address
	remote_port = port
	_connecting = peer
	_connect_started = Time.get_ticks_msec()
	return Result.success()


func send(peer: int, text: String) -> bool:
	return send_on(peer, text, CHANNEL_MAIN)


func send_on(peer: int, text: String, channel: int) -> bool:
	var p: ENetPacketPeer = _peers.get(peer)
	if p == null:
		return false
	var bytes := text.to_utf8_buffer()
	if p.send(clampi(channel, 0, CHANNELS - 1), bytes, ENetPacketPeer.FLAG_RELIABLE) != OK:
		return false
	messages_sent += 1
	bytes_sent += bytes.size()
	return true


func peers() -> PackedInt32Array:
	return PackedInt32Array(_peers.keys())


## Round-trip time to `peer` in milliseconds (ENet's smoothed estimate), or -1.
func ping(peer: int) -> int:
	var p: ENetPacketPeer = _peers.get(peer)
	return int(p.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME)) if p != null else -1


## Share of packets lost to `peer`, 0.0 to 1.0.
func packet_loss(peer: int) -> float:
	var p: ENetPacketPeer = _peers.get(peer)
	return p.get_statistic(ENetPacketPeer.PEER_PACKET_LOSS) / float(ENetPacketPeer.PACKET_LOSS_SCALE) if p != null else 0.0


func address_of(peer: int) -> String:
	var p: ENetPacketPeer = _peers.get(peer)
	return p.get_remote_address() if p != null else ""


func local_port() -> int:
	return _conn.get_local_port() if _conn != null else 0


func poll() -> void:
	for peer in _local_hangups:
		peer_disconnected.emit(peer)
	_local_hangups.clear()
	if _conn == null:
		return
	if _connecting != null and Time.get_ticks_msec() - _connect_started > connect_timeout_ms:
		_fail(&"timeout")
		return
	for i in _MAX_EVENTS_PER_POLL:
		if _conn == null:
			return
		var ev: Array = _conn.service(0)
		var kind: int = ev[0]
		if kind == ENetConnection.EVENT_NONE:
			return
		var p: ENetPacketPeer = ev[1]
		match kind:
			ENetConnection.EVENT_CONNECT:
				_on_connect(p)
			ENetConnection.EVENT_RECEIVE:
				_on_receive(p)
			ENetConnection.EVENT_DISCONNECT:
				_on_disconnect(p)
			ENetConnection.EVENT_ERROR:
				if not is_host:
					if _peers.has(HOST_PEER):
						_host_lost()  # an encrypted link reports the host closing as an error
					else:
						_fail(&"error")
					return


func disconnect_peer(peer: int) -> void:
	var p: ENetPacketPeer = _peers.get(peer)
	if p == null:
		return
	p.peer_disconnect_later()  # after what's already queued for them (a "kicked" notice, say)
	_forget(p)
	_local_hangups.append(peer)


## Hangs up on everyone, makes sure they hear it, and releases the port.
func close() -> void:
	if _conn == null:
		return
	var open: Array[ENetPacketPeer] = []
	for peer: int in _peers.keys():
		var p := _peers[peer]
		p.peer_disconnect_later()  # after anything still queued for them
		open.append(p)
		_local_hangups.append(peer)
	if _connecting != null:
		_connecting.reset()
	# ENet only sends the goodbye while being serviced: do that briefly, until everyone has acknowledged.
	var until := Time.get_ticks_msec() + CLOSE_WAIT_MS
	while not open.is_empty() and Time.get_ticks_msec() < until:
		var ev: Array = _conn.service(5)
		if int(ev[0]) == ENetConnection.EVENT_DISCONNECT:
			open.erase(ev[1])
	# Anyone still waiting on acknowledgements (a slow or frozen link) gets the goodbye right now instead.
	for p in open:
		p.peer_disconnect()
	_conn.flush()
	_conn.destroy()
	_conn = null
	_connecting = null
	_peers.clear()
	_ids.clear()


func stats() -> Dictionary:
	var s := super()
	s["transport"] = "direct"
	s["port"] = local_port()
	if not is_host and _peers.has(HOST_PEER):
		s["ping_ms"] = ping(HOST_PEER)
	return s


func _on_connect(p: ENetPacketPeer) -> void:
	var id := HOST_PEER
	if is_host:
		id = _next_peer
		_next_peer += 1
	else:
		_connecting = null
	p.set_timeout(32, PEER_TIMEOUT_MIN_MS, PEER_TIMEOUT_MAX_MS)  # survives a long frame on either PC
	_peers[id] = p
	_ids[p] = id
	peer_connected.emit(id)


func _on_receive(p: ENetPacketPeer) -> void:
	var bytes := p.get_packet()
	if not _ids.has(p):
		return
	# No size check here: a big join welcome must reach a player whole, and anything too big is refused by
	# Envelope.decode with a reason someone sees (D2-SYS-74: a 1 MiB check here dropped big tables silently).
	# ENet itself never reassembles more than 32 MiB.
	messages_received += 1
	bytes_received += bytes.size()
	message_received.emit(_ids[p], bytes.get_string_from_utf8())


func _on_disconnect(p: ENetPacketPeer) -> void:
	if p == _connecting:
		_fail(&"refused")
		return
	if not _ids.has(p):
		return
	var id := _ids[p]
	_forget(p)
	peer_disconnected.emit(id)


func _host_lost() -> void:
	_peers.clear()
	_ids.clear()
	_conn.destroy()
	_conn = null
	peer_disconnected.emit(HOST_PEER)


func _forget(p: ENetPacketPeer) -> void:
	if _ids.has(p):
		_peers.erase(_ids[p])
		_ids.erase(p)


func _fail(reason: StringName) -> void:
	if _connecting != null:
		_connecting.reset()
	_connecting = null
	if _conn != null:
		_conn.destroy()
		_conn = null
	_peers.clear()
	_ids.clear()
	connection_failed.emit(reason)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _conn != null:
		_conn.flush()
		_conn.destroy()
