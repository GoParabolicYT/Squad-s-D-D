extends TestCase
## Fix it (phase 14): every case reads right, the Help bar's ids find their cases, each side sees only its
## own, an action someone registers shows a button and runs, and the Connection Doctor shows the cases it
## was opened for. Nothing here touches the network or the firewall.

const HELP_IDS: Array[String] = ["cant_join", "lobby_stuck", "lag", "out_of_sync", "wrong_version", "firewall", "cant_host", "lost_connection"]


func after_each() -> void:
	FixIt.unregister("test_action")


func test_every_case_says_what_is_wrong_and_what_to_do() -> void:
	var fix := FixIt.new()
	var cases: Dictionary = fix.data.get("cases", {})
	assert_true(cases.size() >= 15, "the known problems are all there")
	var steps := {}
	var doctor := NetDoctor.new()
	for side: StringName in [NetDoctor.DM, NetDoctor.PLAYER]:
		for s in doctor.steps(side):
			steps[s["id"]] = true
	for id: Variant in cases:
		var c := fix.case(str(id))
		assert_false(str(c.get("title", "")).is_empty(), "%s has a title" % id)
		assert_false(str(c.get("says", "")).is_empty(), "%s says what's wrong" % id)
		assert_true(str(c.get("side", "")) in ["dm", "player", "both"], "%s names its side" % id)
		var has_button := not str(c.get("button", "")).is_empty() and not str(c.get("action", "")).is_empty()
		assert_true(has_button or not str(c.get("only_you", "")).is_empty(), "%s offers a fix or the one step only you can do" % id)
		for step: Variant in c.get("steps", []):
			assert_true(steps.has(step), "%s points at a real doctor check (%s)" % [id, step])


func test_the_help_bar_ids_all_find_cases_for_someone() -> void:
	var fix := FixIt.new()
	for ask in HELP_IDS:
		var n := fix.cases_for(ask, NetDoctor.DM).size() + fix.cases_for(ask, NetDoctor.PLAYER).size()
		assert_true(n > 0, "%s finds at least one case" % ask)
	for ask: Variant in fix.data.get("asks", {}):
		for id: Variant in (fix.data["asks"] as Dictionary)[ask]:
			assert_false(fix.case(str(id)).is_empty(), "%s -> %s is a real case" % [ask, id])


func test_each_side_sees_only_its_own_cases() -> void:
	var fix := FixIt.new()
	var player_ids := fix.cases_for("cant_host", NetDoctor.PLAYER).map(func(c: Dictionary) -> String: return str(c["id"]))
	assert_false(player_ids.has("port_in_use"), "a player isn't asked to change the DM's port")
	var dm_ids := fix.cases_for("cant_host", NetDoctor.DM).map(func(c: Dictionary) -> String: return str(c["id"]))
	assert_true(dm_ids.has("firewall") and dm_ids.has("port_in_use"))
	assert_eq(fix.cases_for("firewall", NetDoctor.DM).size(), 1, "a case id works as an ask too")


func test_a_failed_doctor_check_points_at_its_case() -> void:
	var fix := FixIt.new()
	var ids := fix.cases_for_step("firewall", NetDoctor.DM).map(func(c: Dictionary) -> String: return str(c["id"]))
	assert_eq(ids, ["firewall"])
	ids = fix.cases_for_step("reach_v4", NetDoctor.PLAYER).map(func(c: Dictionary) -> String: return str(c["id"]))
	assert_eq(ids, ["cant_reach"])


func test_a_registered_action_shows_a_button_and_runs() -> void:
	var fix := FixIt.new({"asks": {}, "cases": {"t": {"side": "both", "title": "T", "says": "s", "button": "Do it", "action": "test_action", "only_you": "", "steps": []}}})
	assert_false(fix.can_run("test_action"), "nobody provides it yet")
	assert_err(fix.run("test_action"), &"not_here")
	var calls := [0]
	FixIt.register("test_action", func() -> Result:
		calls[0] += 1
		return Result.success("did it"))
	assert_true(fix.can_run("test_action"))
	var r := fix.run("test_action")
	assert_ok(r)
	assert_eq(r.value, "did it")
	assert_eq(calls[0], 1)
	FixIt.register("test_action", func() -> Result: return Result.success(""), func() -> bool: return false)
	assert_false(fix.can_run("test_action"), "its own readiness check decides")


func test_resync_needs_a_table() -> void:
	if Net.is_joined():
		return  # another test left this PC at a table
	var fix := FixIt.new()
	assert_false(fix.can_run("resync"))
	assert_err(fix.run("resync"), &"not_joined")


func test_the_doctor_opens_on_the_cases_it_was_asked_for() -> void:
	var screen := DoctorScreen.new()
	screen.params = {"side": "dm", "fix": "cant_host", "autorun": false}
	tree.root.add_child(screen)
	screen.on_enter()
	await wait_frames(1)
	assert_true(screen.fix_box.visible)
	var cards := screen.fix_box.find_children("Case_*", "", true, false)
	assert_true(cards.size() >= 4, "port, firewall, router and network cases for the DM")
	assert_not_null(screen.fix_box.find_child("Case_firewall", true, false))
	screen.show_fix("")
	assert_false(screen.fix_box.visible, "no ask, no Fix it panel")
	screen.queue_free()
	await wait_frames(1)


func test_the_asset_budget_follows_the_measured_upload() -> void:
	var doc := NetDoctor.new()
	var safe := doc.asset_budget(0.0, 6)
	assert_eq(safe, {"chunk_bytes": 16384, "peer_bytes_per_s": 196608, "total_bytes_per_s": 393216, "burst_bytes": 65536}, "not measured: the safe defaults")
	var home := doc.asset_budget(1_250_000.0, 6)  # a 10 Mbit/s upload
	assert_eq(home["total_bytes_per_s"], 750000, "60 % of the upload")
	assert_eq(home["peer_bytes_per_s"], 250000, "each friend at most twice their even share")
	assert_eq(doc.asset_budget(1_250_000.0, 1)["peer_bytes_per_s"], 750000, "one friend: never above the total")
	assert_eq(doc.asset_budget(10_000.0, 6)["total_bytes_per_s"], 65536, "a very slow line still gets the floor")
