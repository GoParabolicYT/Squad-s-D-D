class_name RouterDoor
extends RefCounted
## Opens the door for friends: asks the DM's own router to forward Lantern's UDP port to this PC over UPnP,
## reads the router's outside address, and explains in plain words when that doesn't work (ADR 0007,
## MASTER_PLAN 3.2). It talks only to the router in the DM's house; nothing leaves the home network.
##
## The whole API hosting needs (the same shape as PortOpener, so NetService can swap one for the other):
##
##   var door := RouterDoor.new()      # the real router, through Godot's UPNP (RouterDoor.new(fake) in tests)
##   door.start(24850)                 # asks the router on a background thread (discovery takes up to ~2 s)
##   door.is_done()                    # poll once a frame
##   var r := door.finish()            # the report, see open(): ok -> r.value; not ok -> r.message + r.details
##   door.close()                      # when hosting ends: removes the forward (main thread, after finish())
##
##   open(port) is the blocking version of start/finish. external_address(), classify(address) and
##   guide(port, lan_ip, router) are there for the Connection Doctor and the lobby's help text.
##   Report keys: ok, verdict (open | no_router | refused | cgnat | double_nat | mismatch | no_address),
##   headline, message, guide, external_address, address_kind, lan_ip, ipv6, port, mapped, lease_seconds.
##
## The router itself sits behind `Backend`, so tests use a fake router and never touch a real one. The
## address checks are pure functions: classify("100.64.3.9") == &"cgnat".
##
## Every sentence a person reads, and the tunables (lease, timeout, mapping name), live in
## res://core/net/data/router_door.json.

const DATA_PATH := "res://core/net/data/router_door.json"
const MIN_PORT := 1024
const MAX_PORT := 65535

## What a backend answers, as plain codes (texts in router_door.json "codes").
const OK := &"ok"
const NO_ROUTER := &"no_router"
const NO_UPNP := &"no_upnp"
const NOT_AUTHORIZED := &"not_authorized"
const CONFLICT := &"conflict"
const ONLY_PERMANENT := &"only_permanent"
const REFUSED := &"refused"
const NOT_FOUND := &"not_found"
const ERROR := &"error"

## What open() concluded (texts in router_door.json "verdicts").
const VERDICT_OPEN := &"open"
const VERDICT_NO_ROUTER := &"no_router"
const VERDICT_REFUSED := &"refused"
const VERDICT_CGNAT := &"cgnat"
const VERDICT_DOUBLE_NAT := &"double_nat"
const VERDICT_MISMATCH := &"mismatch"
const VERDICT_NO_ADDRESS := &"no_address"

## Address kinds from classify().
const KIND_PUBLIC := &"public"
const KIND_PRIVATE := &"private"
const KIND_CGNAT := &"cgnat"
const KIND_LOOPBACK := &"loopback"
const KIND_LINK_LOCAL := &"link_local"
const KIND_UNSPECIFIED := &"unspecified"
const KIND_OTHER := &"other"
const KIND_INVALID := &"invalid"

var backend: Backend
var data: Dictionary
## The last discover() answer (&"" until discover() runs).
var router_code: StringName = &""
## The router's address on the home network ("192.168.1.1"), when discovery found it.
var gateway := ""
## The port this door forwarded and must remove on close(), or 0.
var mapped_port := 0
## The lease the router accepted for that forward (0 = until removed).
var mapped_lease := 0

var _thread: Thread = null
var _result: Result = null


func _init(router: Backend = null, text_data: Dictionary = {}) -> void:
	backend = router if router != null else UpnpBackend.new()
	data = text_data if not text_data.is_empty() else load_data()


static func load_data() -> Dictionary:
	var r := JsonUtil.read_file(DATA_PATH)
	if not r.ok or not (r.value is Dictionary):
		push_error("RouterDoor: couldn't read %s: %s" % [DATA_PATH, r.message])
		return {}
	return r.value


# ------------------------------------------------------------------------------------------------ the router

## Looks for the router on the home network. Blocking for up to the discover timeout.
## Result.value = {"gateway": "192.168.1.1"}; fails with &"no_router" or &"no_upnp".
func discover() -> Result:
	if not backend.available():
		router_code = NO_UPNP
		return Result.fail(NO_UPNP, code_text(NO_UPNP))
	router_code = backend.discover(int(tunable("discover_timeout_ms", 2000)), int(tunable("discover_ttl", 2)))
	if router_code != OK:
		gateway = ""
		return Result.fail(router_code, code_text(router_code))
	gateway = backend.gateway_address()
	return Result.success({"gateway": gateway})


## Forwards UDP `port` to this PC and checks the outside address. `typed_address` is an outside address
## the DM entered by hand, if any, to spot a mismatch.
## Result.value (or Result.details on failure) is the report: {"ok", "verdict", "code", "headline", "message",
## "router_found", "mapped", "port", "protocol", "lease_seconds", "external_address", "address_kind",
## "gateway", "lan_ip", "ipv6", "guide"}. It fails (with that report) whenever friends couldn't get in.
func open(port: int, typed_address: String = "") -> Result:
	if port < MIN_PORT or port > MAX_PORT:
		return Result.fail(&"bad_port", message_text("bad_port"))
	var report := _new_report(port)
	if router_code != OK:
		var found := discover()
		if not found.ok:
			report["code"] = String(found.code)
			return _finish(report, VERDICT_NO_ROUTER, {"reason": found.message})
	report["router_found"] = true
	report["gateway"] = gateway
	var protocol := String(tunable("protocol", "UDP"))
	var lease := int(tunable("lease_seconds", 14400))
	var code := backend.add_mapping(port, protocol, String(tunable("mapping_description", "Lantern")), lease)
	if code == ONLY_PERMANENT:
		lease = 0  # some routers only take forwards that last until removed; close() removes it
		code = backend.add_mapping(port, protocol, String(tunable("mapping_description", "Lantern")), lease)
	report["code"] = String(code)
	if code != OK:
		return _finish(report, VERDICT_REFUSED, {"reason": code_text(code, port)})
	mapped_port = port
	mapped_lease = lease
	report["mapped"] = true
	report["lease_seconds"] = lease
	var outside := backend.external_address().strip_edges()
	report["external_address"] = outside
	report["address_kind"] = String(classify(outside)) if not outside.is_empty() else ""
	return _finish(report, diagnose_outside(outside, typed_address), {"typed": typed_address.strip_edges()})


# ------------------------------------------------------------------------------------------------ in the background

## Starts open(port) on a background thread. Poll is_done(), then call finish().
func start(port: int, typed_address: String = "") -> void:
	finish()
	_result = null
	_thread = Thread.new()
	_thread.start(_work.bind(port, typed_address))


func is_running() -> bool:
	return _thread != null and _thread.is_alive()


func is_done() -> bool:
	return _result != null and not is_running()


## Waits for the background work (if any) and returns open()'s Result; null if start() was never called.
## Safe to call more than once.
func finish() -> Result:
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null
	return _result


func _work(port: int, typed_address: String) -> void:
	_result = open(port, typed_address)


## Removes the forward open() made. Safe to call when nothing was forwarded. Waits for start() first.
func close() -> Result:
	finish()
	if mapped_port == 0:
		return Result.success(message_text("nothing_to_close"))
	var port := mapped_port
	var lease := mapped_lease
	mapped_port = 0
	mapped_lease = 0
	var code := backend.delete_mapping(port, String(tunable("protocol", "UDP")))
	if code == OK or code == NOT_FOUND:
		return Result.success(message_text("closed", {"port": port}))
	var fields := {"port": port, "reason": code_text(code, port).trim_suffix("."), "hours": maxi(1, int(lease / 3600.0))}
	return Result.fail(code, message_text("close_failed" if lease > 0 else "close_failed_permanent", fields))


## The router's outside address as the router reports it ("" when unknown). Discovers first if needed.
func external_address() -> String:
	if router_code != OK and not discover().ok:
		return ""
	return backend.external_address().strip_edges()


# ------------------------------------------------------------------------------------------------ verdicts

## What an outside address means for friends trying to connect:
## open (public, matches what the DM typed), cgnat, double_nat, mismatch or no_address.
static func diagnose_outside(router_external: String, typed: String = "") -> StringName:
	var outside := router_external.strip_edges()
	if outside.is_empty():
		return VERDICT_NO_ADDRESS
	match classify(outside):
		KIND_CGNAT:
			return VERDICT_CGNAT
		KIND_PRIVATE, KIND_LINK_LOCAL, KIND_LOOPBACK:
			return VERDICT_DOUBLE_NAT
		KIND_PUBLIC:
			var other := typed.strip_edges()
			if not other.is_empty() and classify(other) != KIND_INVALID and is_ipv6(other) == is_ipv6(outside) and normalize(other) != normalize(outside):
				return VERDICT_MISMATCH
			return VERDICT_OPEN
	return VERDICT_NO_ADDRESS


## The port-forwarding guide as numbered lines, for when the router refuses or can't be found.
func guide_steps(port: int, lan_ip: String = "", router_address: String = "") -> PackedStringArray:
	var g: Dictionary = data.get("guide", {})
	var fields := _guide_fields(port, lan_ip, router_address)
	var out := PackedStringArray()
	var n := 1
	for step: Variant in g.get("steps", []):
		out.append("%d. %s" % [n, String(step).format(fields)])
		n += 1
	return out


## The whole guide as text: a title, one line of why, then the steps.
func guide(port: int, lan_ip: String = "", router_address: String = "") -> String:
	var g: Dictionary = data.get("guide", {})
	var fields := _guide_fields(port, lan_ip, router_address)
	var lines := PackedStringArray([String(g.get("title", "")), String(g.get("intro", "")).format(fields)])
	lines.append_array(guide_steps(port, lan_ip, router_address))
	return "\n".join(lines)


# ------------------------------------------------------------------------------------------------ addresses

## public, private, cgnat, loopback, link_local, unspecified, other or invalid. IPv4 and IPv6 (an
## IPv4-mapped IPv6 address counts as its IPv4 address). Zones (%eth0) and brackets are ignored.
static func classify(address: String) -> StringName:
	var a := address.strip_edges().trim_prefix("[").trim_suffix("]").get_slice("%", 0)
	if a.is_empty() or not a.is_valid_ip_address():
		return KIND_INVALID
	if not a.contains(":"):
		var parts := a.split(".")
		return _classify_v4(int(parts[0]), int(parts[1]))
	var g := _v6_groups(a)
	if g.size() != 8:
		return KIND_INVALID
	if g[0] == 0 and g[1] == 0 and g[2] == 0 and g[3] == 0 and g[4] == 0 and g[5] == 0xFFFF:
		return _classify_v4(g[6] >> 8, g[6] & 0xFF)
	var all_zero := true
	for i in range(7):
		if g[i] != 0:
			all_zero = false
	if all_zero:
		return KIND_LOOPBACK if g[7] == 1 else (KIND_UNSPECIFIED if g[7] == 0 else KIND_OTHER)
	if g[0] & 0xFFC0 == 0xFE80:
		return KIND_LINK_LOCAL
	if g[0] & 0xFE00 == 0xFC00:
		return KIND_PRIVATE  # unique local (fc00::/7): the IPv6 version of a home network address
	if g[0] & 0xE000 == 0x2000:
		return KIND_PUBLIC  # global unicast, 2000::/3
	return KIND_OTHER


static func is_ipv6(address: String) -> bool:
	return address.strip_edges().trim_prefix("[").contains(":")


## The same address written the same way (lowercase, IPv6 zeros and zone dropped), for comparisons.
static func normalize(address: String) -> String:
	var a := address.strip_edges().trim_prefix("[").trim_suffix("]").get_slice("%", 0).to_lower()
	if not a.contains(":"):
		return a
	var g := _v6_groups(a)
	if g.size() != 8:
		return a
	var parts := PackedStringArray()
	for v in g:
		parts.append("%x" % v)
	return ":".join(parts)


## This PC's public IPv6 addresses (2000::/3) from a list like IP.get_local_addresses(). Friends with
## IPv6 can reach these directly, with no router change and no carrier-grade NAT in the way.
static func global_ipv6(addresses: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	for a in addresses:
		if is_ipv6(a) and classify(a) == KIND_PUBLIC and not out.has(a.get_slice("%", 0)):
			out.append(a.get_slice("%", 0))
	return out


## This PC's address on the home network (the one a port forward points to), or "".
static func lan_ipv4(addresses: PackedStringArray) -> String:
	var best := ""
	var best_rank := 99
	for a in addresses:
		if is_ipv6(a) or classify(a) != KIND_PRIVATE:
			continue
		var rank := 0 if a.begins_with("192.168.") else (1 if a.begins_with("10.") else 2)
		if rank < best_rank:
			best = a
			best_rank = rank
	return best


## True when the list holds any address other than loopback and link-local: the PC is on a network.
static func has_network(addresses: PackedStringArray) -> bool:
	for a in addresses:
		var kind := classify(a)
		if kind in [KIND_PUBLIC, KIND_PRIVATE, KIND_CGNAT]:
			return true
	return false


# ------------------------------------------------------------------------------------------------ text

func tunable(key: String, fallback: Variant) -> Variant:
	var t: Dictionary = data.get("tunables", {})
	return t.get(key, fallback)


## The plain-English text for a backend code ("The router refused to forward port 24850.").
func code_text(code: StringName, port: int = 0) -> String:
	var codes: Dictionary = data.get("codes", {})
	return String(codes.get(String(code), codes.get("error", ""))).format({"port": port})


func message_text(key: String, fields: Dictionary = {}) -> String:
	var messages: Dictionary = data.get("messages", {})
	return String(messages.get(key, "")).format(fields)


## "a shared provider address (carrier-grade NAT)", for showing what kind an address is.
func kind_text(kind: StringName) -> String:
	var kinds: Dictionary = data.get("address_kinds", {})
	return String(kinds.get(String(kind), ""))


func verdict_text(verdict: StringName, fields: Dictionary) -> Dictionary:
	var verdicts: Dictionary = data.get("verdicts", {})
	var v: Dictionary = verdicts.get(String(verdict), {})
	return {"headline": String(v.get("headline", "")).format(fields), "message": String(v.get("message", "")).format(fields)}


# ------------------------------------------------------------------------------------------------ internals

func _new_report(port: int) -> Dictionary:
	var locals := backend.local_addresses()
	return {
		"ok": false, "verdict": "", "code": "", "headline": "", "message": "", "guide": "",
		"router_found": false, "mapped": false, "port": port, "protocol": String(tunable("protocol", "UDP")),
		"lease_seconds": 0, "external_address": "", "address_kind": "", "gateway": "",
		"lan_ip": lan_ipv4(locals), "ipv6": global_ipv6(locals),
	}


func _finish(report: Dictionary, verdict: StringName, extra: Dictionary) -> Result:
	var fields := {"port": report["port"], "external": report["external_address"], "gateway": report["gateway"], "lan_ip": report["lan_ip"]}
	fields.merge(extra, true)
	var text := verdict_text(verdict, fields)
	report["verdict"] = String(verdict)
	report["headline"] = text["headline"]
	report["message"] = text["message"]
	var v6: PackedStringArray = report["ipv6"]
	if verdict != VERDICT_OPEN and not v6.is_empty():
		report["message"] = "%s %s" % [report["message"], message_text("ipv6_hint", {"v6": v6[0]})]
	if verdict in [VERDICT_NO_ROUTER, VERDICT_REFUSED, VERDICT_DOUBLE_NAT]:
		report["guide"] = guide(int(report["port"]), String(report["lan_ip"]), String(report["gateway"]))
	report["ok"] = verdict == VERDICT_OPEN
	if verdict == VERDICT_OPEN:
		return Result.success(report)
	return Result.fail(verdict, String(report["message"]), report)


func _guide_fields(port: int, lan_ip: String, router_address: String) -> Dictionary:
	var g: Dictionary = data.get("guide", {})
	var page := ("http://%s" % router_address) if not router_address.is_empty() else String(g.get("router_page_unknown", ""))
	var ip := lan_ip if not lan_ip.is_empty() else String(g.get("lan_ip_unknown", ""))
	return {"port": port, "lan_ip": ip, "router_page": page}


static func _classify_v4(b0: int, b1: int) -> StringName:
	if b0 == 0:
		return KIND_UNSPECIFIED
	if b0 == 127:
		return KIND_LOOPBACK
	if b0 == 10 or (b0 == 172 and b1 >= 16 and b1 <= 31) or (b0 == 192 and b1 == 168):
		return KIND_PRIVATE
	if b0 == 100 and b1 >= 64 and b1 <= 127:
		return KIND_CGNAT  # 100.64.0.0/10, shared by an internet provider across many homes
	if b0 == 169 and b1 == 254:
		return KIND_LINK_LOCAL
	if b0 >= 224:
		return KIND_OTHER  # multicast and reserved
	return KIND_PUBLIC


## The eight 16-bit groups of an IPv6 address (an IPv4 tail such as ::ffff:1.2.3.4 included), or [] if
## it doesn't parse.
static func _v6_groups(address: String) -> PackedInt32Array:
	var a := address.get_slice("%", 0).to_lower()
	if a.contains("."):
		var cut := a.rfind(":")
		var quad := a.substr(cut + 1).split(".")
		if quad.size() != 4:
			return PackedInt32Array()
		a = a.substr(0, cut + 1) + "%x:%x" % [(int(quad[0]) << 8) | int(quad[1]), (int(quad[2]) << 8) | int(quad[3])]
	var halves := a.split("::")
	if halves.size() > 2:
		return PackedInt32Array()
	var head := halves[0].split(":", false)
	var tail := halves[1].split(":", false) if halves.size() == 2 else PackedStringArray()
	var missing := 8 - head.size() - tail.size()
	if missing < 0 or (halves.size() == 1 and missing != 0):
		return PackedInt32Array()
	var out := PackedInt32Array()
	for h in head:
		out.append(h.hex_to_int())
	for i in range(missing):
		out.append(0)
	for t in tail:
		out.append(t.hex_to_int())
	return out


# ------------------------------------------------------------------------------------------------ backends

## The router, as RouterDoor needs it. Override every method; the base answers "no router".
## Methods may block (discovery takes up to its timeout), so callers run them off the main thread.
class Backend:
	extends RefCounted

	## False when this build has no way to talk to a router.
	func available() -> bool:
		return true

	## Finds the router: &"ok", &"no_router", or another RouterDoor code.
	func discover(_timeout_ms: int, _ttl: int) -> StringName:
		return &"no_router"

	## The router's address on the home network ("192.168.1.1"), or "".
	func gateway_address() -> String:
		return ""

	## The router's outside address, as the router reports it, or "".
	func external_address() -> String:
		return ""

	## Forwards outside `port` to the same port on this PC. A RouterDoor code (&"ok" when done).
	func add_mapping(_port: int, _protocol: String, _description: String, _lease_seconds: int) -> StringName:
		return &"no_router"

	func delete_mapping(_port: int, _protocol: String) -> StringName:
		return &"no_router"

	## This PC's own addresses (IP.get_local_addresses()).
	func local_addresses() -> PackedStringArray:
		return IP.get_local_addresses()


## The real router, through Godot's built-in UPNP (miniupnpc). Talks only to devices on the home network.
class UpnpBackend:
	extends Backend

	var _upnp: UPNP = null

	func available() -> bool:
		return ClassDB.class_exists(&"UPNP")

	func discover(timeout_ms: int, ttl: int) -> StringName:
		_upnp = UPNP.new()
		var err := _upnp.discover(timeout_ms, ttl, "InternetGatewayDevice")
		if err != UPNP.UPNP_RESULT_SUCCESS:
			_upnp = null
			return _code_of(err)
		var device := _upnp.get_gateway()
		if device == null or not device.is_valid_gateway():
			_upnp = null
			return &"no_router"
		return &"ok"

	func gateway_address() -> String:
		if _upnp == null or _upnp.get_gateway() == null:
			return ""
		# "http://192.168.1.1:5000/rootDesc.xml" -> "192.168.1.1"
		var url := _upnp.get_gateway().description_url
		var host := url.get_slice("://", 1).get_slice("/", 0)
		if host.begins_with("["):
			return host.get_slice("]", 0).trim_prefix("[")
		return host.get_slice(":", 0)

	func external_address() -> String:
		return _upnp.query_external_address() if _upnp != null else ""

	func add_mapping(port: int, protocol: String, description: String, lease_seconds: int) -> StringName:
		if _upnp == null:
			return &"no_router"
		return _code_of(_upnp.add_port_mapping(port, port, description, protocol, lease_seconds))

	func delete_mapping(port: int, protocol: String) -> StringName:
		if _upnp == null:
			return &"no_router"
		return _code_of(_upnp.delete_port_mapping(port, protocol))

	static func _code_of(err: int) -> StringName:
		if err == UPNP.UPNP_RESULT_SUCCESS:
			return &"ok"
		if err in [UPNP.UPNP_RESULT_NO_GATEWAY, UPNP.UPNP_RESULT_NO_DEVICES, UPNP.UPNP_RESULT_INVALID_GATEWAY]:
			return &"no_router"
		if err == UPNP.UPNP_RESULT_NOT_AUTHORIZED:
			return &"not_authorized"
		if err in [UPNP.UPNP_RESULT_CONFLICT_WITH_OTHER_MAPPING, UPNP.UPNP_RESULT_CONFLICT_WITH_OTHER_MECHANISM]:
			return &"conflict"
		if err == UPNP.UPNP_RESULT_ONLY_PERMANENT_LEASE_SUPPORTED:
			return &"only_permanent"
		if err in [UPNP.UPNP_RESULT_PORT_MAPPING_NOT_FOUND, UPNP.UPNP_RESULT_NO_SUCH_ENTRY_IN_ARRAY]:
			return &"not_found"
		if err == UPNP.UPNP_RESULT_ACTION_FAILED:
			return &"refused"
		return &"error"


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _thread != null:
		_thread.wait_to_finish()  # never leave a thread running on a freed door
