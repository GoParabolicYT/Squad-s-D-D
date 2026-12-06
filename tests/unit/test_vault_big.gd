extends VaultTestCase
## Phase 2.13: a long campaign still opens fast. 50,000 actions with snapshots every 1,000 must open in
## under 2 s (pass `--big=200000` after `--` to try the plan's 200,000).

const OPEN_BUDGET_MS := 2000

var events: int = 50_000


func before_each() -> void:
	super()
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--big=") and arg.substr(6).is_valid_int():
			events = arg.substr(6).to_int()


func test_a_big_journal_opens_in_under_two_seconds() -> void:
	var dir := new_campaign("A long campaign")
	var per_segment := 2000
	var every := 1000
	var journal := Journal.new(dir + "journal/", "main", per_segment)
	var snaps := SnapshotStore.new(dir + "snapshots/")
	var state := Modules.initial_state()
	var value := 0
	var started := Time.get_ticks_msec()
	var seq := 0
	while seq < events:
		var batch: Array[Dictionary] = []
		for i in range(100):
			seq += 1
			var by := step_amount(seq, value)
			value += by
			batch.append({"id": "evt_%d" % seq, "seq": seq, "type": String(CounterModule.CHANGED), "actor": "dm", "role": "dm", "at_ms": seq, "tx": "cmd_%d" % seq, "payload": {"by": by}})
		assert_ok(journal.append(batch))
		if seq % every == 0:
			state["demo"]["counter"] = value
			assert_ok(snaps.write(seq, journal.last_hash, state, "main", seq))
	journal.close()
	var built_ms := Time.get_ticks_msec() - started
	var s := session_for(dir, every, per_segment)
	s.history_for_undo = 200
	var t0 := Time.get_ticks_msec()
	var r := s.open()
	var open_ms := Time.get_ticks_msec() - t0
	assert_ok(r)
	var t: Dictionary = r.value
	assert_eq(t["last_seq"], events)
	assert_eq(counter(t["state"]), value)
	var history: Array = t["history"]
	assert_true(history.size() >= 150 and history.size() <= 200, "recent history for undo (%d)" % history.size())
	assert_eq(int((history.back() as Dictionary)["seq"]), events)
	assert_true(open_ms < OPEN_BUDGET_MS, "opened %d actions in %d ms (budget %d)" % [events, open_ms, OPEN_BUDGET_MS])
	# The Time Machine can show any old point quickly too: the nearest snapshot plus under 1,000 actions.
	var t1 := Time.get_ticks_msec()
	var old := s.timeline.state_at(CampaignLayout.MAIN, events / 2 + 499)
	var preview_ms := Time.get_ticks_msec() - t1
	assert_ok(old)
	assert_true(preview_ms < OPEN_BUDGET_MS, "previewed an old point in %d ms" % preview_ms)
	s.abandon()
	print("    big journal: %d actions written in %d ms; opened in %d ms; old point previewed in %d ms" % [events, built_ms, open_ms, preview_ms])
