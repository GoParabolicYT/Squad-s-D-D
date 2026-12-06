class_name NetDoctor
extends RefCounted
## The Connection Doctor (MASTER_PLAN 3.12): step-by-step checks that say what works, what doesn't, and
## the fix for each, in plain words. Both sides have one:
## - the DM: on a network? port free? firewall rule? router answers? port forwarded? outside address
##   usable (not carrier-grade NAT, not behind a second router)? a public IPv6 address as a second way in?
## - a player: does the code check out? on a network? does the DM's PC answer over IPv4? over IPv6?
##
## Every check goes through a `Probe`, so tests use a fake one. The real probe (RealProbe) only talks to
## this PC, its router and (player side) the DM's PC, and some checks block for seconds: run it on a
## WorkerThreadPool task, one run_step() at a time, and show each result as it arrives.
##
##   var doc := NetDoctor.new()
##   var results := doc.run(NetDoctor.DM, NetDoctor.RealProbe.new(), {"port": 24850, "hosting": true, "door_report": report})
##   var verdict := doc.summary(NetDoctor.DM, results)      # {"status", "headline", "text", "first_failed"}
##
## Steps, titles and every sentence live in res://core/net/data/net_doctor.json.

const DATA_PATH := "res://core/net/data/net_doctor.json"
const DM := &"dm"
const PLAYER := &"player"

const PASS := "pass"
const WARN := "warn"
const FAIL := "fail"
const SKIP := "skip"
const UNKNOWN := "unknown"

## Firewall answers from Probe.firewall_rule().
const RULE_PRESENT := &"present"
const RULE_MISSING := &"missing"
const RULE_UNKNOWN := &"unknown"

var data: Dictionary
## Router texts, for the port-forwarding guide attached to router failures.
var door: RouterDoor


func _init(text_data: Dictionary = {}, door_text: Dictionary = {}) -> void:
	data = text_data if not text_data.is_empty() else load_data()
	door = RouterDoor.new(RouterDoor.Backend.new(), door_text)  # texts only: this one never reaches a router


static func load_data() -> Dictionary:
	var r := JsonUtil.read_file(DATA_PATH)
	if not r.ok or not (r.value is Dictionary):
		push_error("NetDoctor: couldn't read %s: %s" % [DATA_PATH, r.message])
		return {}
	return r.value


# ------------------------------------------------------------------------------------------------ asset budget

## How fast the DM's PC may stream models and maps to `players` friends, given its measured upload in bytes
## per second (0 or less: not measured, so the safe defaults). Table messages must never wait behind a model:
## the total stays at a share of the upload, each friend at most twice their even share of it.
## {"chunk_bytes", "peer_bytes_per_s", "total_bytes_per_s", "burst_bytes"}, as core/net/assets/data/assets.json.
func asset_budget(upload_bytes_per_s: float, players: int) -> Dictionary:
	var cfg: Dictionary = (data.get("tunables", {}) as Dictionary).get("asset_budget", {})
	var safe := {}
	var raw: Dictionary = cfg.get("safe", {})
	for k: Variant in raw:
		safe[str(k)] = int(raw[k])  # JSON numbers arrive as floats: byte counts are whole
	if upload_bytes_per_s <= 0.0:
		return safe
	var total := clampf(upload_bytes_per_s * float(cfg.get("share", 0.6)), float(cfg.get("floor_total_bytes_per_s", 65536)), float(cfg.get("ceiling_total_bytes_per_s", 4194304)))
	var peer := total * float(cfg.get("peer_factor", 2.0)) / float(maxi(1, players))
	safe["total_bytes_per_s"] = int(total)
	safe["peer_bytes_per_s"] = int(minf(peer, total))
	return safe


# ------------------------------------------------------------------------------------------------ running

## The steps for a side, in order: [{"id", "n", "title"}]. `facts` fills placeholders such as {port}.
func steps(side: StringName, facts: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var n := 1
	for s: Variant in _step_defs(side):
		var def: Dictionary = s
		out.append({"id": String(def.get("id", "")), "n": n, "title": String(def.get("title", "")).format(_fields(facts))})
		n += 1
	return out


## Runs every step for `side` and settles the results (see settle()).
## `context`: "port" (int), and for the DM "hosting" (bool), "door_report" (RouterDoor.open()'s report
## while hosting), "typed_address"; for a player "code_text" (the code or the DM's whole invite message)
## and optionally "v4_address" / "v6_address" (a second address for the DM).
func run(side: StringName, probe: Probe, context: Dictionary = {}) -> Array[Dictionary]:
	var facts := context.duplicate(true)
	var results: Array[Dictionary] = []
	for i in range(_step_defs(side).size()):
		results.append(run_step(side, i, probe, facts))
	settle(side, results)
	return results


## Runs one step (0-based `index`). `facts` carries the context in and what earlier steps learned (the
## gateway, the outside address...) to later ones, so pass the same Dictionary to every step of a run.
## Result: {"id", "n", "title", "status", "outcome", "found", "fix", "guide"}.
func run_step(side: StringName, index: int, probe: Probe, facts: Dictionary) -> Dictionary:
	var defs := _step_defs(side)
	if index < 0 or index >= defs.size():
		return {}
	var def: Dictionary = defs[index]
	var id := String(def.get("id", ""))
	var outcome := ""
	match id:
		"network":
			outcome = _check_network(probe, facts)
		"local_port":
			outcome = _check_local_port(probe, facts)
		"firewall":
			outcome = _check_firewall(probe, facts)
		"router":
			outcome = _check_router(probe, facts)
		"mapping":
			outcome = _check_mapping(probe, facts)
		"outside":
			outcome = _check_outside(probe, facts)
		"ipv6":
			outcome = _check_ipv6(probe, facts)
		"code":
			outcome = _check_code(facts)
		"reach_v4":
			outcome = _check_reach(probe, facts, false)
		"reach_v6":
			outcome = _check_reach(probe, facts, true)
		_:
			outcome = "unknown"
	var result := _result(def, index + 1, outcome, facts)
	facts["status_" + id] = result["status"]
	return result


## Adjusts results that depend on each other: when the DM's PC answers over one of IPv4/IPv6, the other
## failing is only a warning (the player can still join).
func settle(side: StringName, results: Array[Dictionary]) -> void:
	if side != PLAYER:
		return
	var reach := results.filter(func(r: Dictionary) -> bool: return String(r["id"]).begins_with("reach_"))
	var any_pass := reach.any(func(r: Dictionary) -> bool: return r["status"] == PASS)
	if not any_pass:
		return
	for r: Dictionary in reach:
		if r["status"] == FAIL:
			var other := _outcome_def(PLAYER, String(r["id"]), "other_works")
			r["status"] = WARN
			r["fix"] = String(other.get("fix", r["fix"]))
			r["guide"] = ""


# ------------------------------------------------------------------------------------------------ verdict

## The headline for a finished run: {"status": "pass"|"warn"|"fail", "headline", "text", "first_failed"
## (a step id or ""), "counts": {status: n}}. A failure names the first failed step and its fix.
func summary(side: StringName, results: Array[Dictionary]) -> Dictionary:
	var counts := {PASS: 0, WARN: 0, FAIL: 0, SKIP: 0, UNKNOWN: 0}
	var first_fail: Dictionary = {}
	var first_warn: Dictionary = {}
	for r in results:
		var status := String(r.get("status", UNKNOWN))
		counts[status] = int(counts.get(status, 0)) + 1
		if status == FAIL and first_fail.is_empty():
			first_fail = r
		if status == WARN and first_warn.is_empty():
			first_warn = r
	var s: Dictionary = data.get("summary", {})
	var side_text: Dictionary = (data.get("sides", {}) as Dictionary).get(String(side), {})
	if not first_fail.is_empty():
		var f := {"n": first_fail["n"], "total": results.size(), "title": first_fail["title"], "found": first_fail["found"], "fix": first_fail["fix"]}
		return {"status": FAIL, "first_failed": first_fail["id"], "counts": counts,
			"headline": String(s.get("fail_headline", "")).format(f), "text": String(s.get("fail_text", "")).format(f).strip_edges()}
	if not first_warn.is_empty():
		var count := int(counts[WARN])
		var w := {"count": count, "title": first_warn["title"], "fix": first_warn["fix"]}
		return {"status": WARN, "first_failed": "", "counts": counts,
			"headline": String(s.get("warn_one" if count == 1 else "warn_many", "")).format(w), "text": String(s.get("warn_text", "")).format(w)}
	return {"status": PASS, "first_failed": "", "counts": counts,
		"headline": String(side_text.get("pass_headline", "")), "text": String(side_text.get("pass_text", ""))}


## The whole run as plain text, for "Copy report" (to paste to the DM or a friend who knows networks).
func report_text(side: StringName, results: Array[Dictionary]) -> String:
	var s: Dictionary = data.get("summary", {})
	var verdict := summary(side, results)
	var lines := PackedStringArray([String(s.get("report_title", "")).format({"side": side_title(side)})])
	lines.append("%s %s" % [verdict["headline"], verdict["text"]])
	lines.append("")
	for r in results:
		lines.append("%d. [%s] %s: %s" % [int(r["n"]), status_label(String(r["status"])), r["title"], r["found"]])
		if not String(r["fix"]).is_empty() and String(r["status"]) in [FAIL, WARN, UNKNOWN]:
			lines.append("   " + String(s.get("report_fix", "{fix}")).format({"fix": r["fix"]}))
	return "\n".join(lines)


func side_title(side: StringName) -> String:
	return String(((data.get("sides", {}) as Dictionary).get(String(side), {}) as Dictionary).get("title", ""))


func side_intro(side: StringName) -> String:
	return String(((data.get("sides", {}) as Dictionary).get(String(side), {}) as Dictionary).get("intro", ""))


## "Passed", "Failed"... for a status (also "running" and "waiting" for the UI).
func status_label(status: String) -> String:
	return String((data.get("status_labels", {}) as Dictionary).get(status, status.capitalize()))


func tunable(key: String, fallback: Variant) -> Variant:
	return (data.get("tunables", {}) as Dictionary).get(key, fallback)


# ------------------------------------------------------------------------------------------------ the checks
# Each returns an outcome key from net_doctor.json and records what it learned in `facts`.

func _check_network(probe: Probe, facts: Dictionary) -> String:
	if facts.has("code_error"):
		return "no_code"
	var addrs := probe.local_addresses()
	facts["local_addresses"] = addrs
	if not RouterDoor.has_network(addrs):
		facts["no_network"] = true
		return "none"
	var lan := RouterDoor.lan_ipv4(addrs)
	if lan.is_empty():
		for a in addrs:
			if RouterDoor.classify(a) in [RouterDoor.KIND_PUBLIC, RouterDoor.KIND_CGNAT]:
				lan = a.get_slice("%", 0)
				break
	facts["lan_ip"] = lan
	return "pass"


func _check_local_port(probe: Probe, facts: Dictionary) -> String:
	if bool(facts.get("hosting", false)):
		return "hosting"
	return "pass" if probe.can_listen(_port_of(facts)) else "in_use"


func _check_firewall(probe: Probe, facts: Dictionary) -> String:
	facts["rule"] = String(tunable("firewall_rule_name", "Lantern"))
	match probe.firewall_rule(String(facts["rule"])):
		RULE_PRESENT:
			return "present"
		RULE_MISSING:
			return "missing"
	return "unknown"


func _check_router(probe: Probe, facts: Dictionary) -> String:
	var report: Dictionary = facts.get("door_report", {})
	if bool(report.get("router_found", false)):
		facts["gateway"] = String(report.get("gateway", ""))
		facts["router_ok"] = true
		return "pass"
	var found := probe.discover_router()
	var code := StringName(String(found.get("code", RouterDoor.NO_ROUTER)))
	if code == RouterDoor.OK:
		facts["gateway"] = String(found.get("gateway", ""))
		facts["router_ok"] = true
		return "pass"
	return "no_upnp" if code == RouterDoor.NO_UPNP else "no_router"


func _check_mapping(probe: Probe, facts: Dictionary) -> String:
	if not bool(facts.get("router_ok", false)):
		return "skipped"
	var report: Dictionary = facts.get("door_report", {})
	if bool(report.get("mapped", false)):
		facts["external"] = String(report.get("external_address", ""))
		facts["mapping_ok"] = true
		return "hosting"
	var tried := probe.try_mapping(_port_of(facts))
	var code := StringName(String(tried.get("code", RouterDoor.ERROR)))
	facts["external"] = String(tried.get("external", ""))
	if code == RouterDoor.OK:
		facts["mapping_ok"] = true
		return "pass"
	if code == RouterDoor.CONFLICT:
		return "conflict"
	facts["reason"] = door.code_text(code, _port_of(facts))
	return "refused"


func _check_outside(probe: Probe, facts: Dictionary) -> String:
	if not bool(facts.get("router_ok", false)):
		return "skipped"
	var outside := String(facts.get("external", ""))
	if outside.is_empty():
		outside = probe.external_address()
		facts["external"] = outside
	facts["typed"] = String(facts.get("typed_address", ""))
	var verdict := RouterDoor.diagnose_outside(outside, String(facts["typed"]))
	facts["outside_verdict"] = String(verdict)
	return String(verdict)


func _check_ipv6(probe: Probe, facts: Dictionary) -> String:
	var addrs: PackedStringArray = facts.get("local_addresses", probe.local_addresses())
	var v6 := RouterDoor.global_ipv6(addrs)
	if not v6.is_empty():
		facts["v6"] = v6[0]
		return "pass"
	var blocked := String(facts.get("outside_verdict", "")) in [String(RouterDoor.VERDICT_CGNAT), String(RouterDoor.VERDICT_DOUBLE_NAT)]
	return "none_needed" if blocked else "none_ok"


func _check_code(facts: Dictionary) -> String:
	var r := InviteCode.read(String(facts.get("code_text", "")))
	if not r.ok:
		facts["code_error"] = true
		facts["error"] = r.message
		return "bad"
	var code: InviteCode = r.value
	facts["address"] = code.host
	facts["port"] = code.port
	if code.is_ipv6():
		facts["v6_target"] = code.host
		if String(facts.get("v4_address", "")) != "":
			facts["v4_target"] = String(facts["v4_address"])
	else:
		facts["v4_target"] = code.host
		if String(facts.get("v6_address", "")) != "":
			facts["v6_target"] = String(facts["v6_address"])
	return "pass"


func _check_reach(probe: Probe, facts: Dictionary, v6: bool) -> String:
	if facts.has("code_error"):
		return "no_code"
	if bool(facts.get("no_network", false)):
		return "no_network"
	var target := String(facts.get("v6_target" if v6 else "v4_target", ""))
	facts["address"] = target
	if target.is_empty():
		return "no_address"
	if v6:
		var addrs: PackedStringArray = facts.get("local_addresses", probe.local_addresses())
		if RouterDoor.global_ipv6(addrs).is_empty():
			return "no_local_v6"
	var timeout := int(facts.get("timeout_ms", tunable("reach_timeout_ms", 4000)))
	facts["seconds"] = maxi(1, roundi(timeout / 1000.0))
	var answer := probe.reach(target, _port_of(facts), timeout)
	facts["ms"] = int(answer.get("ms", 0))
	var code := String(answer.get("code", "error"))
	if code == "ok":
		return "pass"
	return code if code in ["timeout", "refused", "bad_address"] else "error"


# ------------------------------------------------------------------------------------------------ internals

func _step_defs(side: StringName) -> Array:
	return ((data.get("steps", {}) as Dictionary).get(String(side), []) as Array)


func _outcome_def(side: StringName, id: String, outcome: String) -> Dictionary:
	for s: Variant in _step_defs(side):
		var def: Dictionary = s
		if String(def.get("id", "")) == id:
			return (def.get("outcomes", {}) as Dictionary).get(outcome, {})
	return {}


func _result(def: Dictionary, n: int, outcome: String, facts: Dictionary) -> Dictionary:
	var outcomes: Dictionary = def.get("outcomes", {})
	var o: Dictionary = outcomes.get(outcome, {})
	var fields := _fields(facts)
	var result := {
		"id": String(def.get("id", "")), "n": n, "title": String(def.get("title", "")).format(fields), "outcome": outcome,
		"status": String(o.get("status", UNKNOWN)), "found": String(o.get("found", "")).format(fields).strip_edges(),
		"fix": String(o.get("fix", "")).format(fields), "guide": "",
	}
	if bool(o.get("guide", false)):
		result["guide"] = door.guide(_port_of(facts), String(facts.get("lan_ip", "")), String(facts.get("gateway", "")))
	return result


func _fields(facts: Dictionary) -> Dictionary:
	var f := {}
	for key: Variant in facts:
		var v: Variant = facts[key]
		if v is String or v is int or v is float or v is StringName:
			f[key] = v
	f["port"] = _port_of(facts)
	if String(f.get("gateway", "")).is_empty():
		f["gateway"] = String(tunable("unknown_gateway", ""))
	return f


func _port_of(facts: Dictionary) -> int:
	return int(facts.get("port", InviteCode.DEFAULT_PORT))


# ------------------------------------------------------------------------------------------------ probes

## What the doctor asks of the world. The base answers "don't know" to everything; RealProbe asks this PC,
## its router and the DM's PC, and tests extend this with a fake. Methods may block: call them off the
## main thread.
class Probe:
	extends RefCounted

	## This PC's addresses, as IP.get_local_addresses() gives them.
	func local_addresses() -> PackedStringArray:
		return PackedStringArray()

	## Could Lantern open UDP `port` on this PC right now?
	func can_listen(_port: int) -> bool:
		return false

	## &"present", &"missing" or &"unknown".
	func firewall_rule(_rule_name: String) -> StringName:
		return &"unknown"

	## {"code": a RouterDoor code (&"ok" when found), "gateway": "192.168.1.1"}
	func discover_router() -> Dictionary:
		return {"code": &"no_router", "gateway": ""}

	## Asks the router to forward `port` and takes it back straight away.
	## {"code": a RouterDoor code, "external": the router's outside address or ""}
	func try_mapping(_port: int) -> Dictionary:
		return {"code": &"no_router", "external": ""}

	## The router's outside address, or "".
	func external_address() -> String:
		return ""

	## Tries to connect to Lantern at `address`:`port`. {"code": "ok" | "timeout" | "refused" | "error" |
	## "bad_address", "ms": time to answer}
	func reach(_address: String, _port: int, _timeout_ms: int) -> Dictionary:
		return {"code": "error", "ms": 0}


## The real checks. Talks only to this PC, its own router (UPnP) and, for reach(), the DM's PC.
## try_mapping() really asks the router for a forward (and removes it at once), exactly as Host does, so
## it only runs when someone presses "Run checks" in the doctor; tests never use this class.
class RealProbe:
	extends Probe

	var _door: RouterDoor = null

	func local_addresses() -> PackedStringArray:
		return IP.get_local_addresses()

	func can_listen(port: int) -> bool:
		var probe := ENetConnection.new()
		var err := probe.create_host_bound("*", port, 1, 1)
		if err == OK:
			probe.destroy()
		return err == OK

	func firewall_rule(rule_name: String) -> StringName:
		if OS.get_name() != "Windows":
			return &"unknown"
		var output: Array = []
		var code := OS.execute("netsh", PackedStringArray(["advfirewall", "firewall", "show", "rule", "name=" + rule_name]), output, true)
		if code == 0:
			return &"present"
		if code == 1:
			return &"missing"  # netsh answers 1 when no rule has that name
		return &"unknown"

	func discover_router() -> Dictionary:
		_door = RouterDoor.new()
		var r := _door.discover()
		return {"code": _door.router_code, "gateway": _door.gateway if r.ok else ""}

	func try_mapping(port: int) -> Dictionary:
		if _door == null:
			discover_router()
		var r := _door.open(port)
		var report: Dictionary = r.value if r.ok else r.details
		_door.close()
		var code := String(report.get("code", ""))
		return {"code": StringName(code if not code.is_empty() else "error"), "external": String(report.get("external_address", ""))}

	func external_address() -> String:
		return _door.external_address() if _door != null else ""

	func reach(address: String, port: int, timeout_ms: int) -> Dictionary:
		var t := EnetTransport.new()
		t.connect_timeout_ms = timeout_ms
		var outcome: Array[String] = [""]
		t.peer_connected.connect(func(_peer: int) -> void: outcome[0] = "ok")
		t.connection_failed.connect(func(reason: StringName) -> void: outcome[0] = String(reason))
		var started := Time.get_ticks_msec()
		var opened := t.connect_to(address, port)
		if not opened.ok:
			return {"code": "bad_address", "ms": 0}
		while outcome[0].is_empty() and Time.get_ticks_msec() - started < timeout_ms + 500:
			t.poll()
			OS.delay_msec(10)
		var ms := Time.get_ticks_msec() - started
		t.close()
		return {"code": outcome[0] if not outcome[0].is_empty() else "timeout", "ms": ms}
