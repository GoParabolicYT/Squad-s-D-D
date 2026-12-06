class_name MuxTransport
extends Transport
## Several transports seen by the host as one: the DM's own seat and test players (loopback) plus friends
## on other PCs (direct). Each child numbers its peers 2, 3...; the mux gives every peer one id of its own,
## so HostSession never needs to know how someone is connected.

var _children: Array[Transport] = []
var _route: Dictionary[int, Vector2i] = {}      # my id -> (child index, the child's peer id)
var _mine: Dictionary[Vector2i, int] = {}       # the reverse
var _next_peer := 2


## Adds a child transport and returns its index.
func add(t: Transport) -> int:
	var index := _children.size()
	_children.append(t)
	t.peer_connected.connect(_on_connected.bind(index))
	t.peer_disconnected.connect(_on_disconnected.bind(index))
	t.message_received.connect(_on_message.bind(index))
	return index


func child(index: int) -> Transport:
	return _children[index] if index >= 0 and index < _children.size() else null


## Which child `peer` came through, or -1.
func child_index_of(peer: int) -> int:
	return _route[peer].x if _route.has(peer) else -1


func send_on(peer: int, text: String, channel: int) -> bool:
	if not _route.has(peer):
		return false
	var r := _route[peer]
	if not _children[r.x].send_on(r.y, text, channel):
		return false
	messages_sent += 1
	bytes_sent += text.length()
	return true


func send(peer: int, text: String) -> bool:
	if not _route.has(peer):
		return false
	var r := _route[peer]
	if not _children[r.x].send(r.y, text):
		return false
	messages_sent += 1
	bytes_sent += text.length()
	return true


func peers() -> PackedInt32Array:
	return PackedInt32Array(_route.keys())


func poll() -> void:
	for t in _children:
		t.poll()


func ping(peer: int) -> int:
	if not _route.has(peer):
		return -1
	var r := _route[peer]
	return _children[r.x].ping(r.y)


func address_of(peer: int) -> String:
	if not _route.has(peer):
		return ""
	var r := _route[peer]
	return _children[r.x].address_of(r.y)


func disconnect_peer(peer: int) -> void:
	if _route.has(peer):
		var r := _route[peer]
		_children[r.x].disconnect_peer(r.y)


func close() -> void:
	for t in _children:
		t.close()


func _on_connected(child_peer: int, index: int) -> void:
	var key := Vector2i(index, child_peer)
	if _mine.has(key):
		return
	var id := _next_peer
	_next_peer += 1
	_route[id] = key
	_mine[key] = id
	peer_connected.emit(id)


func _on_disconnected(child_peer: int, index: int) -> void:
	var key := Vector2i(index, child_peer)
	if not _mine.has(key):
		return
	var id := _mine[key]
	_mine.erase(key)
	_route.erase(id)
	peer_disconnected.emit(id)


func _on_message(child_peer: int, text: String, index: int) -> void:
	var key := Vector2i(index, child_peer)
	if not _mine.has(key):
		return
	messages_received += 1
	bytes_received += text.length()
	message_received.emit(_mine[key], text)
