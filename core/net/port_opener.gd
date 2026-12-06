class_name PortOpener
extends RefCounted
## Asks the router in the DM's home to forward the hosting port to this PC (UPnP), and reads the
## router's outside address. It talks only to that router, never to anything on the internet (ADR 0007).
##
## Discovery can take a few seconds, so it runs on a background thread; poll is_done() each frame, then
## call finish(). Call close() when hosting stops, so the router forgets the forward.
##
## result: {"ok": bool, "external": String, "reason": StringName, "detail": String}
##   reason: &"" (worked), &"no_router" (no UPnP answer), &"refused" (the router said no), &"no_address".

var port := 0
var result: Dictionary = {}

var _thread: Thread = null
var _upnp: UPNP = null
var _mapped := false


func start(at_port: int) -> void:
	port = at_port
	result = {}
	_thread = Thread.new()
	_thread.start(_work)


func is_running() -> bool:
	return _thread != null


func is_done() -> bool:
	return _thread != null and not _thread.is_alive()


## Joins the thread and returns the result. Safe to call more than once.
func finish() -> Dictionary:
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null
	return result


## Removes the forward again (on the main thread, after finish()).
func close() -> void:
	finish()
	if _upnp != null and _mapped:
		_upnp.delete_port_mapping(port, "UDP")
	_mapped = false
	_upnp = null


func _work() -> void:
	var u := UPNP.new()
	var err := u.discover(2000, 2, "InternetGatewayDevice")
	if err != UPNP.UPNP_RESULT_SUCCESS or u.get_gateway() == null or not u.get_gateway().is_valid_gateway():
		result = {"ok": false, "external": "", "reason": &"no_router", "detail": "Your router didn't answer Lantern's request (UPnP is off, or the router doesn't support it)."}
		return
	var external := u.query_external_address()
	var add := u.add_port_mapping(port, port, "Lantern", "UDP", 0)
	if add != UPNP.UPNP_RESULT_SUCCESS:
		result = {"ok": false, "external": external, "reason": &"refused", "detail": "Your router answered but wouldn't open port %d (code %d)." % [port, add]}
		_upnp = u
		return
	_upnp = u
	_mapped = true
	if external.is_empty():
		result = {"ok": false, "external": "", "reason": &"no_address", "detail": "The port is open, but your router didn't say what its internet address is."}
		return
	result = {"ok": true, "external": external, "reason": &"", "detail": ""}
