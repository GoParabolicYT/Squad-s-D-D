class_name Transport
extends RefCounted
## Moves text messages between the host and the people at the table. Sessions only see this interface,
## so the same host and client code runs over LoopbackTransport (same process, Phase 1) and over the
## internet (Phase 3). Signals fire from poll(), never from send(), so delivery order is predictable.

signal peer_connected(peer: int)
signal peer_disconnected(peer: int)
signal message_received(peer: int, text: String)

const HOST_PEER := 1  # as with ENet, the host is always peer 1

var messages_sent := 0
var messages_received := 0
var bytes_sent := 0
var bytes_received := 0


## Queues `text` for `peer`. Returns false if that peer isn't connected.
func send(_peer: int, _text: String) -> bool:
	return false


## send() on a channel: 1 is for bulk data (table assets), which on ENet never holds up the table's own
## messages on channel 0. Transports without channels just send it.
func send_on(peer: int, text: String, _channel: int) -> bool:
	return send(peer, text)


func peers() -> PackedInt32Array:
	return PackedInt32Array()


## Delivers what has arrived since the last poll. Call once per frame.
func poll() -> void:
	pass


func disconnect_peer(_peer: int) -> void:
	pass


## Round-trip time to `peer` in ms: 0 in the same process, -1 when unknown.
func ping(peer: int) -> int:
	return 0 if peers().has(peer) else -1


## Where `peer` connects from ("" in the same process).
func address_of(_peer: int) -> String:
	return ""


func close() -> void:
	for p in peers():
		disconnect_peer(p)


func stats() -> Dictionary:
	return {"peers": peers().size(), "messages_sent": messages_sent, "messages_received": messages_received, "bytes_sent": bytes_sent, "bytes_received": bytes_received}
