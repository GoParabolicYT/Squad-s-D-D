extends VaultTestCase
## Phase 2.6 and 2.13: crash recovery and the torture tests. "Killing the app at any random moment and
## reopening it loses zero confirmed actions."
##
## The kill torture runs 250 kills in the everyday suite (each one really writes and renames files, which
## costs about 60 ms on Windows); pass `--torture` after `--` for the plan's full 1,000.

var kills: int = 1000 if OS.get_cmdline_user_args().has("--torture") else 250


func test_a_clean_close_reopens_without_recovery() -> void:
	var dir := new_campaign()
	var s := session_for(dir)
	var opened := s.open()
	assert_ok(opened)
	assert_true(FileAccess.file_exists(dir + "LOCK"), "LOCK while open")
	var store := attached_store(s, opened.value)
	for i in range(5):
		assert_ok(add(store, 2))
	assert_ok(s.close(store.state))
	assert_false(FileAccess.file_exists(dir + "LOCK"), "no LOCK after a clean close")
	var again := session_for(dir).open()
	assert_ok(again)
	var t: Dictionary = again.value
	assert_eq(t["last_seq"], 5)
	assert_eq(counter(t["state"]), 10)
	assert_false(bool((t["report"] as Dictionary)["crashed"]))
	assert_eq(String((t["report"] as Dictionary)["message"]), "")


func test_a_crash_is_recovered_with_nothing_lost() -> void:
	var dir := new_campaign()
	var s := session_for(dir)
	var store := attached_store(s, s.open().value)
	assert_ok(note(store, "three at once", 3))
	for i in range(30):
		assert_ok(add(store, step_amount(i, counter(store.state))))
	var expected := counter(store.state)
	s.abandon()  # the process dies: no close, LOCK left behind
	var again := session_for(dir)
	var r := again.open()
	assert_ok(r)
	var t: Dictionary = r.value
	assert_eq(t["last_seq"], 33)
	assert_eq(counter(t["state"]), expected)
	assert_eq((t["state"]["notes"] as Array).size(), 3)
	assert_eq(String((t["report"] as Dictionary)["message"]), "Recovered your session: 0 actions lost.")
	var history: Array = t["history"]
	assert_eq(int((history.back() as Dictionary)["seq"]), 33, "recent history comes back for undo")
	# And the table carries on: undo works across the restart, new actions continue the chain.
	var store2 := attached_store(again, t)
	assert_ok(store2.dispatch(Command.create(StateStore.UNDO), CommandContext.new("dm", CommandContext.DM, 1)))
	assert_ok(add(store2, 1))
	assert_ok(again.close(store2.state))
	var third := session_for(dir).open()
	assert_eq(counter((third.value as Dictionary)["state"]), counter(store2.state))


func test_kill_mid_write_torture() -> void:
	# `kills` times: open (recovering), play a few commands, die at a random moment of a write, damage the
	# tail the way that moment would. Every reopen must have exactly the confirmed actions.
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261205
	var dir := new_campaign()
	var values := {0: 0}  # action number -> counter value after it
	var confirmed := 0
	var notes := 0
	var modes := {}
	for round_no in range(kills):
		var s := session_for(dir, 25, 30)
		var r := s.open()
		if not r.ok:
			fail("round %d: open failed: %s" % [round_no, r.message])
			return
		var t: Dictionary = r.value
		if int(t["last_seq"]) != confirmed or counter(t["state"]) != int(values[confirmed]):
			fail("round %d: expected #%d (counter %d), got #%d (counter %d); %s" % [round_no, confirmed, int(values[confirmed]), int(t["last_seq"]), counter(t["state"]), (t["report"] as Dictionary)["message"]])
			return
		if (t["state"].get("notes", []) as Array).size() != notes:
			fail("round %d: notes %d != %d" % [round_no, (t["state"].get("notes", []) as Array).size(), notes])
			return
		if round_no > 0 and String((t["report"] as Dictionary)["message"]) != "Recovered your session: 0 actions lost.":
			fail("round %d: message was %s" % [round_no, (t["report"] as Dictionary)["message"]])
			return
		var store := attached_store(s, t)
		for c in range(rng.randi_range(0, 4)):
			var done: Result
			if rng.randf() < 0.25:
				done = note(store, "round %d ✓" % round_no, rng.randi_range(1, 3))
				if done.ok:
					notes += (done.value as Array).size()
			else:
				done = add(store, step_amount(round_no * 7 + c, counter(store.state)))
			if not done.ok:
				fail("round %d: %s" % [round_no, done.message])
				return
			for i in range(confirmed + 1, store.last_seq + 1):
				values[i] = counter(store.state)
			confirmed = store.last_seq
		s.abandon()
		var mode := rng.randi_range(0, 6)
		modes[mode] = int(modes.get(mode, 0)) + 1
		_kill_damage(dir, s, mode, rng)
	assert_eq(modes.size(), 7, "every kind of interruption was tried")
	assert_true(confirmed > kills, "the campaign grew to %d actions" % confirmed)


## What a kill at a random moment leaves behind.
func _kill_damage(dir: String, s: CampaignSession, mode: int, rng: RandomNumberGenerator) -> void:
	var segs := s.journal.segments()
	var newest := String(segs.back()["path"]) if not segs.is_empty() else ""
	var next_seq := s.journal.last_seq + 1
	var ev := {"id": Ids.make("evt_"), "seq": next_seq, "type": String(CounterModule.CHANGED), "actor": "dm", "role": "dm", "at_ms": 1, "tx": Ids.make("cmd_"), "payload": {"by": 1}}
	var line := (String(Journal.make_line(next_seq, s.journal.last_hash, ev, true)["text"]) + "\n").to_utf8_buffer()
	match mode:
		0:  # died mid-line: a prefix of the next line
			_append(newest, line.slice(0, rng.randi_range(1, line.size() - 1)))
		1:  # the disk got garbage at the end (may hold newlines)
			var junk := PackedByteArray()
			for i in range(rng.randi_range(1, 300)):
				junk.append(rng.randi_range(0, 255))
			_append(newest, junk)
		2:  # died between the lines of one command: complete lines without the end mark
			var l1 := Journal.make_line(next_seq, s.journal.last_hash, ev, false)
			var ev2 := ev.duplicate(true)
			ev2["seq"] = next_seq + 1
			var l2 := Journal.make_line(next_seq + 1, String(l1["hash"]), ev2, false)
			var bytes := (String(l1["text"]) + "\n" + String(l2["text"]) + "\n").to_utf8_buffer()
			_append(newest, bytes.slice(0, rng.randi_range(line.size(), bytes.size())))
		3:  # died while writing a snapshot
			var snap := s.snapshots.path_for(next_seq) + ".tmp"
			var f := FileAccess.open(snap, FileAccess.WRITE)
			f.store_buffer("{\"kind\":\"lantern.snapshot\",\"seq\":".to_utf8_buffer())
			f.close()
		4:  # died while rewriting a small file
			var f := FileAccess.open(dir + ["campaign.json", "sessions.json", "checkpoints.json"][rng.randi_range(0, 2)] + ".tmp", FileAccess.WRITE)
			f.store_string("{\"kind\": \"lan")
			f.close()
		5:  # died while starting a new journal file
			var f := FileAccess.open(s.journal.dir + Journal.segment_name(next_seq), FileAccess.WRITE)
			f.store_string("{\"branch\":\"main\",\"first_")
			f.close()
		6:  # died between writes: nothing to clean up but the LOCK
			pass


func test_a_damaged_newest_snapshot_falls_back_and_rechecks_the_chain() -> void:
	var dir := new_campaign()
	var s := session_for(dir, 20)
	var store := attached_store(s, s.open().value)
	for i in range(65):
		assert_ok(add(store, step_amount(i, counter(store.state))))
	var expected := counter(store.state)
	assert_ok(s.close(store.state))
	var snaps := SnapshotStore.new(dir + "snapshots/")
	var newest: int = snaps.seqs().back()
	assert_eq(newest, 65)
	var bytes := FileAccess.get_file_as_bytes(snaps.path_for(newest))
	bytes[bytes.size() - 10] ^= 0xFF
	var f := FileAccess.open(snaps.path_for(newest), FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()
	var r := session_for(dir, 20).open()
	assert_ok(r)
	var t: Dictionary = r.value
	assert_eq(t["last_seq"], 65)
	assert_eq(counter(t["state"]), expected, "rebuilt from the snapshot before it plus the journal")
	var report: Dictionary = t["report"]
	assert_eq(report["lost"], 0)
	assert_has(String(report["message"]), "snapshot after action #65 was damaged")
	assert_has(String(report["message"]), "nothing lost")


func test_journal_damage_is_pinpointed_and_kept_aside() -> void:
	var dir := new_campaign()
	var s := session_for(dir, 1000, 1000)  # no snapshots after #0, so the damage is in the replay
	var store := attached_store(s, s.open().value)
	var values := [0]
	for i in range(40):
		assert_ok(add(store, step_amount(i, counter(store.state))))
		values.append(counter(store.state))
	assert_ok(s.close(store.state))
	SnapshotStore.new(dir + "snapshots/").prune(0, {})  # only #0 is left: everything is replayed
	var path := dir + "journal/00000001.jsonl"
	var lines := FileAccess.get_file_as_string(path).split("\n", false)
	lines[26] = lines[26].replace("\"by\":", "\"bY\":")  # line 27 = action #26
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n")
	f.close()
	var again := session_for(dir, 1000, 1000)
	var r := again.open()
	assert_ok(r)
	var t: Dictionary = r.value
	assert_eq(t["last_seq"], 25)
	assert_eq(counter(t["state"]), int(values[25]), "the state just before the damage, exactly")
	var report: Dictionary = t["report"]
	assert_eq(report["lost"], 15)
	var d: Dictionary = (report["damage"] as Array)[0]
	assert_eq(d["line"], 27)
	assert_eq(d["seq"], 26)
	assert_has(String(report["message"]), "Action #26 (line 27 of journal/00000001.jsonl)")
	assert_true(DirAccess.get_files_at(dir + "journal/damaged/").size() > 0, "the damaged part is kept")
	# The campaign carries on from #25 with a valid chain.
	var store2 := attached_store(again, t)
	assert_ok(add(store2, 1))
	assert_ok(again.close(store2.state))
	var third := session_for(dir, 1000, 1000).open()
	assert_eq((third.value as Dictionary)["last_seq"], 26)
	assert_eq(((third.value as Dictionary)["report"] as Dictionary)["damage"], [])


func test_random_corrupted_bytes_torture() -> void:
	# Whatever random bytes change, opening never crashes, never loads a wrong state (the state always equals
	# the true state at the action it reports), and anything short of the full history is reported.
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	for round_no in range(30):
		var dir := new_campaign()
		var s := session_for(dir, 40, 50)
		var store := attached_store(s, s.open().value)
		var values := [0]
		for i in range(rng.randi_range(60, 220)):
			assert_ok(add(store, step_amount(i + round_no, counter(store.state))))
			values.append(counter(store.state))
		var confirmed := store.last_seq
		if rng.randf() < 0.5:
			s.close(store.state)
		else:
			s.abandon()
		var files := FileTree.files(dir, func(rel: String) -> bool: return rel.begins_with("backups/"))
		for hit in range(rng.randi_range(1, 3)):
			var victim := dir + files[rng.randi_range(0, files.size() - 1)]
			var bytes := FileAccess.get_file_as_bytes(victim)
			if bytes.is_empty():
				continue
			for k in range(rng.randi_range(1, 4)):
				var at := rng.randi_range(0, bytes.size() - 1)
				bytes[at] = (bytes[at] + rng.randi_range(1, 255)) % 256
			var f := FileAccess.open(victim, FileAccess.WRITE)
			f.store_buffer(bytes)
			f.close()
		var again := session_for(dir, 40, 50)
		var r := again.open()
		if not r.ok:
			# Refusing is safe (nothing is changed): a lost starting point, or a version number so damaged it
			# reads as "from a newer Lantern".
			assert_true(r.code in [&"no_start", &"broken_chain", &"too_new"], "round %d: refused for %s: %s" % [round_no, r.code, r.message])
			continue
		var t: Dictionary = r.value
		var last := int(t["last_seq"])
		var report: Dictionary = t["report"]
		assert_true(last <= confirmed, "round %d: never more than was saved" % round_no)
		assert_eq(counter(t["state"]), int(values[last]), "round %d: the state at #%d is exactly right" % [round_no, last])
		if last < confirmed:
			assert_true(int(report["lost"]) > 0 or int(report["discarded"]) > 0, "round %d: a shortfall is reported (%d of %d)" % [round_no, last, confirmed])
		var store2 := attached_store(again, t)
		assert_ok(add(store2, 1), "round %d: the campaign carries on" % round_no)
		assert_ok(again.close(store2.state))
		var third := session_for(dir, 40, 50).open()
		assert_ok(third)
		assert_eq((third.value as Dictionary)["last_seq"], last + 1, "round %d: reopens cleanly" % round_no)


func _append(path: String, bytes: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.READ_WRITE)
	f.seek_end()
	f.store_buffer(bytes)
	f.close()
