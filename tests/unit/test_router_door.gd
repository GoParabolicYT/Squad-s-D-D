extends TestCase
## RouterDoor (MASTER_PLAN 3.2): opening the DM's door over UPnP and explaining what went wrong. Every test
## uses a fake router: nothing here ever asks a real router for anything.

## An OS-checked free UDP port, picked per run so two test runs at the same time never fight over one fixed port
## (QA-025). Falls back to the old number only if fifty tries all fail.
static func free_udp_port() -> int:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	for i in 50:
		var candidate := rng.randi_range(30000, 59999)
		var peer := PacketPeerUDP.new()
		var err := peer.bind(candidate)
		peer.close()
		if err == OK:
			return candidate
	return 24850


var test_port: int = free_udp_port()

var fake: FakeRouter
var door: RouterDoor


func before_each() -> void:
	fake = FakeRouter.new()
	door = RouterDoor.new(fake)


# ------------------------------------------------------------------------------------------------ addresses

func test_ipv4_addresses_are_classified() -> void:
	var cases := {
		"203.0.113.7": RouterDoor.KIND_PUBLIC, "198.51.100.20": RouterDoor.KIND_PUBLIC, "172.32.0.1": RouterDoor.KIND_PUBLIC,
		"10.0.0.5": RouterDoor.KIND_PRIVATE, "172.16.0.1": RouterDoor.KIND_PRIVATE, "172.31.255.255": RouterDoor.KIND_PRIVATE, "192.168.1.1": RouterDoor.KIND_PRIVATE,
		"100.64.0.1": RouterDoor.KIND_CGNAT, "100.127.255.254": RouterDoor.KIND_CGNAT, "100.128.0.1": RouterDoor.KIND_PUBLIC, "100.63.255.255": RouterDoor.KIND_PUBLIC,
		"127.0.0.1": RouterDoor.KIND_LOOPBACK, "169.254.10.20": RouterDoor.KIND_LINK_LOCAL, "0.0.0.0": RouterDoor.KIND_UNSPECIFIED,
		"224.0.0.251": RouterDoor.KIND_OTHER, "not an address": RouterDoor.KIND_INVALID, "999.1.1.1": RouterDoor.KIND_INVALID, "": RouterDoor.KIND_INVALID,
	}
	for address: String in cases:
		assert_eq(RouterDoor.classify(address), cases[address], address)


func test_ipv6_addresses_are_classified() -> void:
	var cases := {
		"2001:db8::7": RouterDoor.KIND_PUBLIC, "[2001:db8:1::20]": RouterDoor.KIND_PUBLIC, "::1": RouterDoor.KIND_LOOPBACK,
		"::": RouterDoor.KIND_UNSPECIFIED, "fe80::1%12": RouterDoor.KIND_LINK_LOCAL, "fd12:3456::1": RouterDoor.KIND_PRIVATE,
		"ff02::1": RouterDoor.KIND_OTHER, "::ffff:100.64.0.9": RouterDoor.KIND_CGNAT, "::ffff:203.0.113.7": RouterDoor.KIND_PUBLIC,
		"2001:db8::1::2": RouterDoor.KIND_INVALID,
	}
	for address: String in cases:
		assert_eq(RouterDoor.classify(address), cases[address], address)


func test_global_ipv6_and_home_address_are_found_in_the_local_list() -> void:
	var locals := PackedStringArray(["127.0.0.1", "10.0.0.8", "192.168.1.20", "::1", "fe80::abcd%12", "fd00::5", "2001:db8:1::20"])
	assert_eq(RouterDoor.global_ipv6(locals), PackedStringArray(["2001:db8:1::20"]))
	assert_eq(RouterDoor.lan_ipv4(locals), "192.168.1.20", "a 192.168 address is the usual home network")
	assert_true(RouterDoor.has_network(locals))
	assert_false(RouterDoor.has_network(PackedStringArray(["127.0.0.1", "::1", "fe80::1%3", "169.254.3.3"])), "loopback and link-local don't count")
	assert_eq(RouterDoor.global_ipv6(PackedStringArray(["127.0.0.1", "fd00::5"])), PackedStringArray())


func test_the_same_ipv6_address_written_two_ways_is_the_same() -> void:
	assert_eq(RouterDoor.normalize("2001:DB8:0:0::7"), RouterDoor.normalize("2001:db8::7"))
	assert_eq(RouterDoor.diagnose_outside("2001:db8::7", "2001:0db8::0007"), RouterDoor.VERDICT_OPEN)


# ------------------------------------------------------------------------------------------------ opening the door

func test_open_and_close_round_trip() -> void:
	var r := door.open(test_port)
	assert_ok(r)
	var report: Dictionary = r.value
	assert_eq(report["verdict"], "open")
	assert_true(report["ok"])
	assert_true(report["router_found"])
	assert_true(report["mapped"])
	assert_eq(report["external_address"], "203.0.113.7")
	assert_eq(report["address_kind"], "public")
	assert_eq(report["gateway"], "192.168.1.1")
	assert_eq(report["lan_ip"], "192.168.1.20")
	assert_has(report["message"], "203.0.113.7")
	assert_eq(fake.mappings.size(), 1)
	var mapping: Dictionary = fake.mappings[test_port]
	assert_eq(mapping["protocol"], "UDP")
	assert_eq(mapping["description"], "Lantern")
	assert_eq(mapping["lease"], 14400, "leased, so a crash can't leave it open forever")
	assert_eq(door.mapped_port, test_port)

	var closed := door.close()
	assert_ok(closed)
	assert_has(String(closed.value), "no longer forwards")
	assert_eq(fake.mappings.size(), 0)
	assert_eq(door.mapped_port, 0)
	assert_ok(door.close(), "closing twice is harmless")
	assert_eq(fake.discover_calls, 1)


func test_the_background_api_matches_port_opener() -> void:
	assert_null(door.finish(), "nothing started yet")
	assert_false(door.is_done())
	door.start(test_port)
	var until := Time.get_ticks_msec() + 3000
	while not door.is_done() and Time.get_ticks_msec() < until:
		OS.delay_msec(1)
	assert_true(door.is_done())
	var r := door.finish()
	assert_ok(r)
	assert_eq((r.value as Dictionary)["verdict"], "open")
	assert_eq(door.finish(), r, "finish() is safe to call again")
	assert_ok(door.close())
	assert_eq(fake.mappings.size(), 0, "close() removes the forward")


func test_carrier_grade_nat_is_detected() -> void:
	fake.outside = "100.72.1.9"
	var r := door.open(test_port)
	assert_err(r, RouterDoor.VERDICT_CGNAT)
	assert_has(r.message, "carrier-grade NAT")
	assert_has(r.message, "100.72.1.9")
	assert_has(r.message, "IPv6", "the options are named")
	assert_eq(r.details["address_kind"], "cgnat")
	assert_eq(r.details["guide"], "", "no router setting helps, so no forwarding guide")
	assert_eq(fake.mappings.size(), 1, "the forward was made; close() still removes it")
	assert_ok(door.close())
	assert_eq(fake.mappings.size(), 0)


func test_a_router_behind_another_router_is_detected() -> void:
	fake.outside = "192.168.0.50"
	var r := door.open(test_port)
	assert_err(r, RouterDoor.VERDICT_DOUBLE_NAT)
	assert_has(r.message, "bridge mode")
	assert_has(String(r.details["guide"]), "UDP")


func test_an_address_typed_by_the_dm_that_differs_is_flagged() -> void:
	var r := door.open(test_port, "198.51.100.9")
	assert_err(r, RouterDoor.VERDICT_MISMATCH)
	assert_has(r.message, "198.51.100.9")
	assert_has(r.message, "203.0.113.7")
	door.close()
	door = RouterDoor.new(fake)
	assert_ok(door.open(test_port, "203.0.113.7"), "the same address is fine")
	assert_ok(RouterDoor.new(fake).open(test_port + 1, "2001:db8::7"), "an IPv6 address isn't compared with the IPv4 one")


func test_a_router_that_refuses_gets_the_port_forwarding_guide() -> void:
	fake.answer = &"not_authorized"
	var r := door.open(test_port)
	assert_err(r, RouterDoor.VERDICT_REFUSED)
	assert_has(r.message, "turned the request down")
	assert_eq(r.details["code"], "not_authorized")
	assert_false(r.details["mapped"])
	var guide: String = r.details["guide"]
	assert_has(guide, "Forward a port by hand")
	assert_has(guide, "UDP")
	assert_has(guide, str(test_port))
	assert_has(guide, "192.168.1.20", "names this PC's address")
	assert_has(guide, "http://192.168.1.1", "points at the router's own page")
	assert_eq(fake.mappings.size(), 0)
	assert_ok(door.close(), "nothing to remove")


func test_a_port_another_device_uses_is_explained() -> void:
	fake.answer = &"conflict"
	var r := door.open(test_port)
	assert_err(r, RouterDoor.VERDICT_REFUSED)
	assert_has(r.message, "Another device")


func test_a_router_that_only_takes_permanent_forwards_still_works() -> void:
	fake.only_permanent = true
	var r := door.open(test_port)
	assert_ok(r)
	assert_eq(door.mapped_lease, 0)
	assert_eq((fake.mappings[test_port] as Dictionary)["lease"], 0)
	assert_ok(door.close())


func test_no_router_explains_and_guides() -> void:
	fake.found = false
	var r := door.open(test_port)
	assert_err(r, RouterDoor.VERDICT_NO_ROUTER)
	assert_false(r.details["router_found"])
	assert_has(r.message, "UPnP")
	assert_has(String(r.details["guide"]), "192.168.0.1", "without a gateway, the usual router pages are named")
	assert_eq(door.external_address(), "")
	assert_ok(door.close())


func test_a_build_without_upnp_says_so() -> void:
	fake.upnp_available = false
	var r := door.discover()
	assert_err(r, RouterDoor.NO_UPNP)
	assert_has(r.message, "UPnP")


func test_a_bad_port_is_refused_before_asking_the_router() -> void:
	assert_err(door.open(80), &"bad_port")
	assert_err(door.open(70000), &"bad_port")
	assert_eq(fake.discover_calls, 0)


func test_ipv6_is_offered_when_ipv4_is_blocked() -> void:
	fake.outside = "100.72.1.9"
	fake.locals.append("2001:db8:1::20")
	var r := door.open(test_port)
	assert_has(r.message, "2001:db8:1::20")
	assert_eq(r.details["ipv6"], PackedStringArray(["2001:db8:1::20"]))


func test_close_failure_says_when_the_forward_ends_by_itself() -> void:
	assert_ok(door.open(test_port))
	fake.delete_answer = &"not_authorized"
	var r := door.close()
	assert_err(r, &"not_authorized")
	assert_has(r.message, "4 hours")


func test_guide_steps_are_numbered() -> void:
	var steps := door.guide_steps(test_port, "192.168.1.20", "192.168.1.1")
	assert_true(steps.size() >= 4)
	for i in range(steps.size()):
		assert_true(steps[i].begins_with("%d. " % (i + 1)), steps[i])
	assert_has(steps[0], "http://192.168.1.1")


func test_every_code_and_verdict_has_words() -> void:
	for code: StringName in [RouterDoor.OK, RouterDoor.NO_ROUTER, RouterDoor.NO_UPNP, RouterDoor.NOT_AUTHORIZED, RouterDoor.CONFLICT, RouterDoor.ONLY_PERMANENT, RouterDoor.REFUSED, RouterDoor.NOT_FOUND, RouterDoor.ERROR]:
		assert_false(door.code_text(code, test_port).is_empty(), String(code))
	for verdict: StringName in [RouterDoor.VERDICT_OPEN, RouterDoor.VERDICT_NO_ROUTER, RouterDoor.VERDICT_REFUSED, RouterDoor.VERDICT_CGNAT, RouterDoor.VERDICT_DOUBLE_NAT, RouterDoor.VERDICT_MISMATCH, RouterDoor.VERDICT_NO_ADDRESS]:
		var t := door.verdict_text(verdict, {})
		assert_false(String(t["headline"]).is_empty(), String(verdict))
		assert_false(String(t["message"]).is_empty(), String(verdict))
	assert_false(door.kind_text(RouterDoor.KIND_CGNAT).is_empty())


## A pretend router that records what Lantern asked of it.
class FakeRouter:
	extends RouterDoor.Backend

	var found := true
	var upnp_available := true
	var gateway := "192.168.1.1"
	var outside := "203.0.113.7"
	var answer: StringName = &"ok"
	var delete_answer: StringName = &""
	var only_permanent := false
	var mappings: Dictionary = {}
	var locals := PackedStringArray(["127.0.0.1", "192.168.1.20", "::1", "fe80::1%3"])
	var discover_calls := 0

	func available() -> bool:
		return upnp_available

	func discover(_timeout_ms: int, _ttl: int) -> StringName:
		discover_calls += 1
		return &"ok" if found else &"no_router"

	func gateway_address() -> String:
		return gateway

	func external_address() -> String:
		return outside

	func add_mapping(port: int, protocol: String, description: String, lease_seconds: int) -> StringName:
		if answer != &"ok":
			return answer
		if only_permanent and lease_seconds != 0:
			return &"only_permanent"
		mappings[port] = {"protocol": protocol, "description": description, "lease": lease_seconds}
		return &"ok"

	func delete_mapping(port: int, _protocol: String) -> StringName:
		if delete_answer != &"":
			return delete_answer
		if not mappings.has(port):
			return &"not_found"
		mappings.erase(port)
		return &"ok"

	func local_addresses() -> PackedStringArray:
		return locals
