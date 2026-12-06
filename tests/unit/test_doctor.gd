extends TestCase
## The Connection Doctor (MASTER_PLAN 3.12): each check, the fix it names, and the summary. A fake probe
## stands in for this PC, the router and the DM's PC, so nothing on the real network is touched.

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
const DM_IDS := ["network", "local_port", "firewall", "router", "mapping", "outside", "ipv6"]
const PLAYER_IDS := ["code", "network", "reach_v4", "reach_v6"]

var doc: NetDoctor
var probe: FakeProbe


func before_each() -> void:
	doc = NetDoctor.new()
	probe = FakeProbe.new()


func by_id(results: Array[Dictionary]) -> Dictionary:
	var out := {}
	for r in results:
		out[r["id"]] = r
	return out


func dm_run(context: Dictionary = {}) -> Array[Dictionary]:
	return doc.run(NetDoctor.DM, probe, {"port": test_port}.merged(context, true))


func code_for(address: String) -> String:
	var made := InviteCode.create(address, test_port, PackedByteArray([1, 2, 3, 4]))
	return (made.value as InviteCode).text()


# ------------------------------------------------------------------------------------------------ DM side

func test_dm_side_all_pass() -> void:
	probe.addrs.append("2001:db8:1::20")
	var results := dm_run()
	var ids: Array = results.map(func(r: Dictionary) -> String: return String(r["id"]))
	assert_eq(ids, DM_IDS)
	for r in results:
		assert_eq(r["status"], NetDoctor.PASS, "%s: %s" % [r["id"], r["found"]])
		assert_false(String(r["found"]).is_empty(), String(r["id"]))
	var s := doc.summary(NetDoctor.DM, results)
	assert_eq(s["status"], NetDoctor.PASS)
	assert_eq(s["headline"], "Everything checks out.")
	assert_eq(s["first_failed"], "")
	assert_has(String(by_id(results)["outside"]["found"]), "203.0.113.7")
	assert_has(String(by_id(results)["network"]["found"]), "192.168.1.20")
	assert_has(String(by_id(results)["ipv6"]["found"]), "2001:db8:1::20")


func test_while_hosting_the_live_door_report_is_used() -> void:
	var report := {"router_found": true, "mapped": true, "gateway": "192.168.1.1", "external_address": "203.0.113.7"}
	var results := by_id(dm_run({"hosting": true, "door_report": report}))
	assert_eq(probe.router_calls, 0, "the router isn't asked again")
	assert_eq(probe.mapping_calls, 0, "no second forward while hosting")
	assert_eq(results["local_port"]["outcome"], "hosting")
	assert_eq(results["mapping"]["outcome"], "hosting")
	assert_eq(results["outside"]["status"], NetDoctor.PASS)


func test_no_network_fails_first_and_says_how_to_fix() -> void:
	probe.addrs = PackedStringArray(["127.0.0.1", "::1"])
	var results := dm_run()
	var s := doc.summary(NetDoctor.DM, results)
	assert_eq(s["status"], NetDoctor.FAIL)
	assert_eq(s["first_failed"], "network")
	assert_has(String(s["text"]), "Connect to Wi-Fi")


func test_a_busy_port_names_the_fix() -> void:
	probe.listen_ok = false
	var r: Dictionary = by_id(dm_run())["local_port"]
	assert_eq(r["status"], NetDoctor.FAIL)
	assert_has(String(r["found"]), str(test_port))
	assert_has(String(r["fix"]), "different port")


func test_a_missing_firewall_rule_is_a_warning() -> void:
	probe.rule = NetDoctor.RULE_MISSING
	var results := dm_run()
	var r: Dictionary = by_id(results)["firewall"]
	assert_eq(r["status"], NetDoctor.WARN)
	assert_has(String(r["fix"]), "Allow")
	var s := doc.summary(NetDoctor.DM, results)
	assert_eq(s["status"], NetDoctor.WARN)
	assert_eq(s["headline"], "It should work. One thing to look at.")
	assert_has(String(s["text"]), "The firewall lets Lantern in")
	assert_eq(probe.rule_asked, "Lantern", "the rule name comes from net_doctor.json")


func test_an_unknown_firewall_is_not_a_failure() -> void:
	probe.rule = NetDoctor.RULE_UNKNOWN
	var results := dm_run()
	assert_eq(by_id(results)["firewall"]["status"], NetDoctor.UNKNOWN)
	assert_eq(doc.summary(NetDoctor.DM, results)["status"], NetDoctor.PASS)


func test_no_router_skips_what_depends_on_it_and_guides() -> void:
	probe.router = {"code": RouterDoor.NO_ROUTER, "gateway": ""}
	var results := by_id(dm_run())
	assert_eq(results["router"]["status"], NetDoctor.FAIL)
	assert_has(String(results["router"]["fix"]), "UPnP")
	assert_has(String(results["router"]["guide"]), "Forward a port by hand")
	assert_eq(results["mapping"]["status"], NetDoctor.SKIP)
	assert_eq(results["outside"]["status"], NetDoctor.SKIP)
	assert_eq(probe.mapping_calls, 0)


func test_a_refused_forward_names_the_reason_and_the_guide() -> void:
	probe.mapping = {"code": RouterDoor.NOT_AUTHORIZED, "external": ""}
	var r: Dictionary = by_id(dm_run())["mapping"]
	assert_eq(r["status"], NetDoctor.FAIL)
	assert_has(String(r["found"]), "turned the request down")
	assert_has(String(r["fix"]), "192.168.1.20")
	assert_has(String(r["guide"]), "UDP")
	assert_has(String(r["guide"]), "http://192.168.1.1")


func test_a_conflicting_forward_suggests_another_port() -> void:
	probe.mapping = {"code": RouterDoor.CONFLICT, "external": ""}
	var r: Dictionary = by_id(dm_run())["mapping"]
	assert_eq(r["outcome"], "conflict")
	assert_has(String(r["fix"]), "different port")


func test_carrier_grade_nat_fails_with_the_honest_options() -> void:
	probe.mapping = {"code": RouterDoor.OK, "external": "100.72.1.9"}
	var results := dm_run()
	var r: Dictionary = by_id(results)["outside"]
	assert_eq(r["status"], NetDoctor.FAIL)
	assert_has(String(r["found"]), "carrier-grade NAT")
	assert_has(String(r["fix"]), "No router setting")
	assert_eq(by_id(results)["ipv6"]["outcome"], "none_needed", "without IPv6 there's no way in")
	var s := doc.summary(NetDoctor.DM, results)
	assert_eq(s["first_failed"], "outside")
	assert_eq(s["headline"], "Step 6 of 7 didn't pass: “Friends can reach your outside address”")


func test_carrier_grade_nat_with_ipv6_still_offers_a_way_in() -> void:
	probe.mapping = {"code": RouterDoor.OK, "external": "100.72.1.9"}
	probe.addrs.append("2001:db8:1::20")
	assert_eq(by_id(dm_run())["ipv6"]["status"], NetDoctor.PASS)


func test_a_second_router_is_detected() -> void:
	probe.mapping = {"code": RouterDoor.OK, "external": "192.168.0.50"}
	var r: Dictionary = by_id(dm_run())["outside"]
	assert_eq(r["outcome"], "double_nat")
	assert_has(String(r["fix"]), "bridge mode")
	assert_false(String(r["guide"]).is_empty())


func test_a_typed_address_that_differs_is_a_warning() -> void:
	var r: Dictionary = by_id(dm_run({"typed_address": "198.51.100.9"}))["outside"]
	assert_eq(r["status"], NetDoctor.WARN)
	assert_has(String(r["found"]), "198.51.100.9")


func test_the_summary_names_the_first_failed_step() -> void:
	probe.router = {"code": RouterDoor.NO_ROUTER, "gateway": ""}
	probe.rule = NetDoctor.RULE_MISSING
	var s := doc.summary(NetDoctor.DM, dm_run())
	assert_eq(s["status"], NetDoctor.FAIL, "a failure outranks a warning")
	assert_eq(s["headline"], "Step 4 of 7 didn't pass: “Your router answers”")
	assert_has(String(s["text"]), "No router answered")
	assert_eq((s["counts"] as Dictionary)[NetDoctor.WARN], 1)


func test_step_titles_fill_in_the_port() -> void:
	var titles := doc.steps(NetDoctor.DM, {"port": 25000})
	assert_eq(titles.size(), 7)
	assert_eq(titles[1]["title"], "Lantern can use port 25000")
	assert_eq(titles[4]["n"], 5)


# ------------------------------------------------------------------------------------------------ player side

func test_player_side_all_pass() -> void:
	probe.addrs.append("2001:db8:1::20")
	probe.answers = {"203.0.113.7": {"code": "ok", "ms": 38}, "2001:db8::7": {"code": "ok", "ms": 41}}
	var results := doc.run(NetDoctor.PLAYER, probe, {"code_text": code_for("203.0.113.7"), "v6_address": "2001:db8::7"})
	var ids: Array = results.map(func(r: Dictionary) -> String: return String(r["id"]))
	assert_eq(ids, PLAYER_IDS)
	for r in results:
		assert_eq(r["status"], NetDoctor.PASS, "%s: %s" % [r["id"], r["found"]])
	assert_has(String(results[0]["found"]), "203.0.113.7")
	assert_has(String(results[2]["found"]), "38 ms")
	assert_eq(probe.reached, ["203.0.113.7", "2001:db8::7"])
	assert_eq(doc.summary(NetDoctor.PLAYER, results)["text"], "You can join the DM's game.")


func test_player_unreachable_over_ipv4_but_reachable_over_ipv6() -> void:
	probe.addrs.append("2001:db8:1::20")
	probe.answers = {"2001:db8::7": {"code": "ok", "ms": 52}}  # IPv4 times out
	var results := by_id(doc.run(NetDoctor.PLAYER, probe, {"code_text": code_for("203.0.113.7"), "v6_address": "2001:db8::7"}))
	var v4: Dictionary = results["reach_v4"]
	assert_eq(v4["status"], NetDoctor.WARN, "one way in is enough to play")
	assert_has(String(v4["found"]), "No answer from 203.0.113.7")
	assert_has(String(v4["fix"]), "IPv6")
	assert_eq(results["reach_v6"]["status"], NetDoctor.PASS)
	var s := doc.summary(NetDoctor.PLAYER, doc.run(NetDoctor.PLAYER, probe, {"code_text": code_for("203.0.113.7"), "v6_address": "2001:db8::7"}))
	assert_eq(s["status"], NetDoctor.WARN)
	assert_has(String(s["text"]), "The DM's PC answers over IPv4")


func test_player_unreachable_names_the_step_and_the_fix() -> void:
	var results := doc.run(NetDoctor.PLAYER, probe, {"code_text": code_for("203.0.113.7")})
	var r: Dictionary = by_id(results)["reach_v4"]
	assert_eq(r["status"], NetDoctor.FAIL)
	assert_has(String(r["found"]), "within 4 s")
	assert_has(String(r["fix"]), "Connection Doctor on their PC")
	assert_eq(by_id(results)["reach_v6"]["outcome"], "no_address")
	var s := doc.summary(NetDoctor.PLAYER, results)
	assert_eq(s["headline"], "Step 3 of 4 didn't pass: “The DM's PC answers over IPv4”")


func test_a_refused_connection_is_explained() -> void:
	probe.answers = {"203.0.113.7": {"code": "refused", "ms": 12}}
	var r: Dictionary = by_id(doc.run(NetDoctor.PLAYER, probe, {"code_text": code_for("203.0.113.7")}))["reach_v4"]
	assert_eq(r["outcome"], "refused")
	assert_has(String(r["fix"]), "New code")


func test_a_bad_code_stops_everything_else() -> void:
	var results := doc.run(NetDoctor.PLAYER, probe, {"code_text": "ABCD-EFGH"})
	assert_eq(results[0]["status"], NetDoctor.FAIL)
	assert_has(String(results[0]["found"]), "too short")
	for i in range(1, results.size()):
		assert_eq(results[i]["status"], NetDoctor.SKIP, String(results[i]["id"]))
	assert_eq(probe.reached.size(), 0, "nothing is contacted without a valid code")
	assert_eq(doc.summary(NetDoctor.PLAYER, results)["first_failed"], "code")


func test_the_whole_invite_message_works_as_the_code() -> void:
	var made := InviteCode.create("203.0.113.7", test_port, PackedByteArray([1, 2, 3, 4]))
	probe.answers = {"203.0.113.7": {"code": "ok", "ms": 20}}
	var results := doc.run(NetDoctor.PLAYER, probe, {"code_text": (made.value as InviteCode).invite_message()})
	assert_eq(results[0]["status"], NetDoctor.PASS)


func test_an_ipv6_code_needs_ipv6_on_this_pc() -> void:
	probe.answers = {"203.0.113.7": {"code": "ok", "ms": 20}}
	var results := by_id(doc.run(NetDoctor.PLAYER, probe, {"code_text": code_for("2001:db8::7"), "v4_address": "203.0.113.7"}))
	assert_eq(results["reach_v6"]["outcome"], "no_local_v6")
	assert_eq(results["reach_v6"]["status"], NetDoctor.WARN, "IPv4 works, so it's only a warning")
	assert_eq(results["reach_v4"]["status"], NetDoctor.PASS)


func test_the_report_lists_every_step_with_fixes() -> void:
	probe.router = {"code": RouterDoor.NO_ROUTER, "gateway": ""}
	var results := dm_run()
	var text := doc.report_text(NetDoctor.DM, results)
	assert_has(text, "Lantern Connection Doctor: Hosting from this PC")
	assert_has(text, "4. [Failed] Your router answers")
	assert_has(text, "How to fix:")
	assert_has(text, "7. [")


# ------------------------------------------------------------------------------------------------ the screen

func test_the_screen_runs_the_checks_on_a_worker_and_fills_every_row() -> void:
	probe.addrs.append("2001:db8:1::20")
	probe.rule = NetDoctor.RULE_MISSING
	var screen := DoctorScreen.new()
	screen.params = {"side": "dm", "probe": probe, "context": {"port": test_port}}
	tree.root.add_child(screen)
	screen.on_enter()
	assert_true(screen.is_running(), "the checks start at once, off the main thread")
	assert_true(screen.run_button.disabled)
	var frames := 0
	while screen.is_running() and frames < 600:
		await wait_frames(1)
		frames += 1
	await wait_frames(2)
	assert_false(screen.is_running())
	assert_false(screen.run_button.disabled)
	assert_eq(screen.rows.get_child_count(), 7)
	assert_eq(screen.results[2]["status"], NetDoctor.WARN)
	assert_eq(screen.headline.text, "It should work. One thing to look at.")
	assert_not_null(screen.find_child("Step_firewall", true, false))
	screen.copy_report()  # no clipboard in a headless run: says so instead of failing
	screen.on_exit()
	screen.queue_free()
	await wait_frames(1)


func test_the_screen_shows_given_results_without_running() -> void:
	probe.router = {"code": RouterDoor.NO_ROUTER, "gateway": ""}
	var finished := dm_run()
	var screen := DoctorScreen.new()
	screen.params = {"side": "dm", "results": finished, "context": {"port": test_port}}
	tree.root.add_child(screen)
	screen.on_enter()
	await wait_frames(1)
	assert_false(screen.is_running())
	assert_eq(probe.router_calls, 1, "only the run above asked the router")
	assert_eq(screen.headline.text, "Step 4 of 7 didn't pass: “Your router answers”")
	var guide_buttons := screen.find_children("*", "Button", true, false).filter(func(n: Node) -> bool: return (n as Button).text == DoctorScreen.GUIDE_SHOW)
	assert_eq(guide_buttons.size(), 1, "the router failure offers the port-forwarding guide")
	screen.queue_free()
	await wait_frames(1)


func test_a_failed_join_offers_the_doctor_with_the_code() -> void:
	var j := JoinScreen.new()
	tree.root.add_child(j)
	assert_false(j.doctor_button.visible, "nothing to diagnose yet")
	var typed := code_for("203.0.113.7")
	j.set_code_text(typed)
	j._on_join_state(&"failed", "The DM's PC didn't answer.")
	assert_true(j.doctor_button.visible, "a failed join offers the Connection Doctor")
	var asked: Array = []
	var catch := func(screen: StringName, params: Dictionary) -> void: asked.append([screen, params])
	Bus.screen_requested.connect(catch)
	j.doctor_button.pressed.emit()
	Bus.screen_requested.disconnect(catch)
	assert_eq(asked.size(), 1)
	assert_eq(asked[0][0], &"doctor")
	assert_eq(asked[0][1], {"side": "player", "context": {"code_text": typed}}, "player side, with the code that failed")
	j._set_connecting(true)
	assert_false(j.doctor_button.visible, "trying again hides it")
	j._set_connecting(false)
	j.queue_free()
	await wait_frames(1)


## A pretend world: this PC, its router and the DM's PC, with answers the test chooses.
class FakeProbe:
	extends NetDoctor.Probe

	var addrs := PackedStringArray(["127.0.0.1", "192.168.1.20", "::1", "fe80::1%3"])
	var listen_ok := true
	var rule: StringName = NetDoctor.RULE_PRESENT
	var rule_asked := ""
	var router: Dictionary = {"code": RouterDoor.OK, "gateway": "192.168.1.1"}
	var mapping: Dictionary = {"code": RouterDoor.OK, "external": "203.0.113.7"}
	var answers: Dictionary = {}
	var reached: Array = []
	var router_calls := 0
	var mapping_calls := 0

	func local_addresses() -> PackedStringArray:
		return addrs

	func can_listen(_port: int) -> bool:
		return listen_ok

	func firewall_rule(rule_name: String) -> StringName:
		rule_asked = rule_name
		return rule

	func discover_router() -> Dictionary:
		router_calls += 1
		return router

	func try_mapping(_port: int) -> Dictionary:
		mapping_calls += 1
		return mapping

	func external_address() -> String:
		return String(mapping.get("external", ""))

	func reach(address: String, _port: int, timeout_ms: int) -> Dictionary:
		reached.append(address)
		return answers.get(address, {"code": "timeout", "ms": timeout_ms})
