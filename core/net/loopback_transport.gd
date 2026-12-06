class_name LoopbackTransport
extends Transport
## Two ends in the same process: the DM's own table, test players and automated tests. Messages are still
## encoded to JSON text and delivered on poll(), exactly like the real network, just without the wire.
##
##   var host_end := LoopbackTransport.new()
##   var client_end := LoopbackTransport.new()
##   LoopbackTransport.link(host_end, client_end)   # the host sees the client as peer 2, 3...; the client sees the host as peer 1
##
## The ends never hold each other: each keeps its own inbox (an Array, shared by reference) and the
## inboxes of the ends it's linked to. No reference cycles, and no `as LoopbackTransport` check inside
## this script: in Godot 4.7 a script that type-checks against its own class leaks at exit
## (docs/adr/0006-no-self-type-checks.md).

const _CONNECTED := 0
const _MESSAGE := 1
const _DISCONNECTED := 2

var _inbox: Array[Array] = []                 # [what, peer, text], delivered on poll()
var _outboxes: Dictionary[int, Array] = {}    # my peer id -> that end's inbox
var _their_id: Dictionary[int, int] = {}      # my peer id -> the id that end uses for me
var _next_peer := 2


static func link(host_end: LoopbackTransport, client_end: LoopbackTransport) -> void:
	var client_id := host_end._next_peer
	host_end._next_peer += 1
	host_end._outboxes[client_id] = client_end._inbox
	host_end._their_id[client_id] = HOST_PEER
	client_end._outboxes[HOST_PEER] = host_end._inbox
	client_end._their_id[HOST_PEER] = client_id
	host_end._inbox.append([_CONNECTED, client_id, ""])
	client_end._inbox.append([_CONNECTED, HOST_PEER, ""])


func send(peer: int, text: String) -> bool:
	if not _outboxes.has(peer):
		return false
	_outboxes[peer].append([_MESSAGE, _their_id[peer], text])
	messages_sent += 1
	bytes_sent += text.to_utf8_buffer().size()
	return true


func peers() -> PackedInt32Array:
	return PackedInt32Array(_outboxes.keys())


func poll() -> void:
	if _inbox.is_empty():
		return
	# Copy and clear in place (the other ends hold this same Array). Replies sent while we deliver
	# land in the emptied inbox and wait for the next poll.
	var batch := _inbox.duplicate()
	_inbox.clear()
	for item: Array in batch:
		var peer: int = item[1]
		match int(item[0]):
			_CONNECTED:
				peer_connected.emit(peer)
			_MESSAGE:
				var text: String = item[2]
				messages_received += 1
				bytes_received += text.to_utf8_buffer().size()
				message_received.emit(peer, text)
			_DISCONNECTED:
				if _outboxes.has(peer):  # the other end hung up: forget it
					_outboxes.erase(peer)
					_their_id.erase(peer)
				peer_disconnected.emit(peer)


func disconnect_peer(peer: int) -> void:
	if not _outboxes.has(peer):
		return
	_outboxes[peer].append([_DISCONNECTED, _their_id[peer], ""])
	_outboxes.erase(peer)
	_their_id.erase(peer)
	_inbox.append([_DISCONNECTED, peer, ""])


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		# Freed without hanging up (a closed window, a dropped test): the other ends still hear about it.
		for peer in _outboxes:
			_outboxes[peer].append([_DISCONNECTED, _their_id[peer], ""])
