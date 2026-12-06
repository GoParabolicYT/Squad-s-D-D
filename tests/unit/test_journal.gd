extends VaultTestCase
## Phase 2.3: the write-ahead journal: one hash-chained JSON line per event, segmented files, commands
## confirmed whole, and damage pinpointed to the exact line.


func ev(seq: int, text: String = "x") -> Dictionary:
	return {"id": "evt_%d" % seq, "seq": seq, "type": "test.note.added", "actor": "dm", "role": "dm", "at_ms": 1000 + seq, "tx": "cmd_%d" % seq, "payload": {"text": text, "n": seq, "f": 0.1 * seq}}


func batch(from: int, count: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in range(count):
		out.append(ev(from + i))
	return out


func test_lines_are_chained_and_verified() -> void:
	var j := Journal.new(tmp + "journal/", "main", 100)
	assert_ok(j.open_append(0, HashChain.GENESIS))
	for i in range(1, 11):
		assert_ok(j.append(batch(i, 1)))
	j.close()
	var seen: Array[int] = []
	var sc := j.scan(0, HashChain.GENESIS, func(e: Dictionary, schema: int) -> void:
		seen.append(int(e["seq"]))
		assert_eq(schema, Journal.SCHEMA))
	assert_eq(sc["damage"], {})
	assert_eq(int(sc["last_seq"]), 10)
	assert_eq(seen, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10] as Array[int])
	var lines := FileAccess.get_file_as_string(tmp + "journal/00000001.jsonl").split("\n", false)
	assert_eq(lines.size(), 11, "a header line and one line per event")
	var header: Dictionary = JsonUtil.parse(lines[0]).value
	assert_eq(header["kind"], "lantern.journal")
	assert_eq(header["schema_version"], 1)
	var first: Dictionary = JsonUtil.parse(lines[1]).value
	var second: Dictionary = JsonUtil.parse(lines[2]).value
	assert_eq(first["prev"], HashChain.GENESIS)
	assert_eq(second["prev"], first["hash"], "each line names the hash of the one before it")
	assert_true(HashChain.is_hash(String(second["hash"])))
	assert_eq(String(sc["last_hash"]), String((JsonUtil.parse(lines[10]).value as Dictionary)["hash"]))


func test_text_and_fractions_survive_the_round_trip() -> void:
	var j := Journal.new(tmp + "journal/")
	var e := ev(1, "Ünïcödé: the café's 🐉 \"quoted\" \\ back\nslash")
	e["payload"]["deep"] = {"z": [1, 2.5, {"y": null, "x": true}], "a": -0.000123}
	assert_ok(j.append([e] as Array[Dictionary]))
	j.close()
	var got: Array[Dictionary] = []
	var sc := j.scan(0, HashChain.GENESIS, func(d: Dictionary, _s: int) -> void: got.append(d))
	assert_eq(sc["damage"], {})
	assert_eq(got.size(), 1)
	assert_eq(JsonUtil.stringify(got[0]), JsonUtil.stringify(JsonUtil.round_trip(e)))


func test_segments_roll_over_between_commands() -> void:
	var j := Journal.new(tmp + "journal/", "main", 5)
	for i in range(0, 12):
		assert_ok(j.append(batch(i * 2 + 1, 2)))  # 2-event commands
	j.close()
	var segs := j.segments()
	assert_true(segs.size() >= 3, "several segment files")
	assert_eq(int(segs[0]["first"]), 1)
	for s in segs:
		var text := FileAccess.get_file_as_string(String(s["path"]))
		assert_true(text.begins_with("{\"branch\""), "every segment starts with its header")
	var count := [0]
	var sc := j.scan(0, HashChain.GENESIS, func(_e: Dictionary, _s: int) -> void: count[0] += 1)
	assert_eq(sc["damage"], {})
	assert_eq(count[0], 24)
	# Reading from the middle skips straight to the right file.
	var tail := j.read_events(17)
	assert_eq((tail["events"] as Array).size(), 7)
	assert_eq(int(((tail["events"] as Array)[0] as Dictionary)["seq"]), 18)


func test_reopening_continues_the_chain() -> void:
	var j := Journal.new(tmp + "journal/", "main", 100)
	assert_ok(j.append(batch(1, 3)))
	var h := j.last_hash
	j.close()
	var j2 := Journal.new(tmp + "journal/", "main", 100)
	assert_ok(j2.open_append(3, h))
	assert_ok(j2.append(batch(4, 2)))
	j2.close()
	var sc := j2.scan(0, HashChain.GENESIS)
	assert_eq(sc["damage"], {})
	assert_eq(int(sc["last_seq"]), 5)
	assert_eq(j2.segments().size(), 1, "appended to the same file")


func test_out_of_order_and_unsaveable_events_are_refused_whole() -> void:
	var j := Journal.new(tmp + "journal/")
	assert_ok(j.append(batch(1, 2)))
	var wrong := batch(5, 1)
	assert_err(j.append(wrong), &"out_of_order")
	var bad := batch(3, 2)
	bad[1]["payload"]["n"] = INF
	assert_err(j.append(bad), &"unsaveable")
	j.close()
	var sc := j.scan(0, HashChain.GENESIS)
	assert_eq(int(sc["last_seq"]), 2, "nothing from a refused command was written")
	assert_eq(sc["damage"], {})


func test_an_unfinished_last_line_is_an_unconfirmed_write() -> void:
	var j := Journal.new(tmp + "journal/")
	assert_ok(j.append(batch(1, 3)))
	j.close()
	var path := tmp + "journal/00000001.jsonl"
	var good := FileAccess.get_file_as_bytes(path)
	var next := (String(Journal.make_line(4, j.last_hash, ev(4), true)["text"]) + "\n").to_utf8_buffer()
	var torn := good.duplicate()
	torn.append_array(next.slice(0, 40))
	_write(path, torn)
	var sc := j.scan(0, HashChain.GENESIS)
	var d: Dictionary = sc["damage"]
	assert_eq(int(sc["last_seq"]), 3)
	assert_true(bool(d["tail_only"]), "a crash mid-write")
	assert_eq(int(d["lost"]), 0)
	assert_eq(int(d["seq"]), 4)
	assert_eq(int(d["cut_offset"]), good.size())
	assert_ok(j.quarantine_from(String(d["cut_path"]), int(d["cut_offset"]), "t1"))
	assert_eq(FileAccess.get_file_as_bytes(path), good, "cut back to the last complete line")
	assert_true(FileAccess.file_exists(tmp + "journal/damaged/00000001.jsonl.t1.tail"), "the unfinished bytes are kept aside")
	assert_eq(j.scan(0, HashChain.GENESIS)["damage"], {})


func test_half_a_command_is_never_replayed() -> void:
	var j := Journal.new(tmp + "journal/")
	assert_ok(j.append(batch(1, 1)))
	var h := j.last_hash
	j.close()
	# Simulate a crash after the first two of a three-event command reached the disk.
	var path := tmp + "journal/00000001.jsonl"
	var bytes := FileAccess.get_file_as_bytes(path)
	var l2 := Journal.make_line(2, h, ev(2), false)
	var l3 := Journal.make_line(3, String(l2["hash"]), ev(3), false)
	bytes.append_array((String(l2["text"]) + "\n" + String(l3["text"]) + "\n").to_utf8_buffer())
	_write(path, bytes)
	var seen: Array[int] = []
	var sc := j.scan(0, HashChain.GENESIS, func(e: Dictionary, _s: int) -> void: seen.append(int(e["seq"])))
	assert_eq(seen, [1] as Array[int], "only complete commands are delivered")
	assert_true(bool((sc["damage"] as Dictionary)["tail_only"]))
	assert_eq(int((sc["damage"] as Dictionary)["seq"]), 2, "the cut is at the start of the unfinished command")


func test_a_changed_byte_is_pinned_to_its_line() -> void:
	var j := Journal.new(tmp + "journal/")
	for i in range(1, 21):
		assert_ok(j.append(batch(i, 1)))
	j.close()
	var path := tmp + "journal/00000001.jsonl"
	var lines := FileAccess.get_file_as_string(path).split("\n", false)
	lines[8] = lines[8].replace("\"text\":\"x\"", "\"text\":\"y\"")  # line 9 of the file = action #8
	_write(path, ("\n".join(lines) + "\n").to_utf8_buffer())
	var sc := j.scan(0, HashChain.GENESIS)
	var d: Dictionary = sc["damage"]
	assert_eq(int(sc["last_seq"]), 7)
	assert_eq(int(d["line"]), 9)
	assert_eq(int(d["seq"]), 8)
	assert_has(String(d["reason"]), "checksum")
	assert_false(bool(d["tail_only"]), "intact actions follow it: this is damage, not a crash")
	assert_eq(int(d["lost"]), 13, "the damaged action and the 12 after it")


func test_damage_before_the_starting_point_is_ignored() -> void:
	var j := Journal.new(tmp + "journal/")
	for i in range(1, 21):
		assert_ok(j.append(batch(i, 1)))
	j.close()
	var path := tmp + "journal/00000001.jsonl"
	var start_hash := String((j.read_events(0, 10)["last_hash"]))
	var bytes := FileAccess.get_file_as_bytes(path)
	# Lose a newline early in the file (two lines run together): reading from #10 must still find its place.
	var nl := bytes.find(10, bytes.find(10, bytes.find(10) + 1) + 1)
	bytes.remove_at(nl)
	_write(path, bytes)
	var sc := j.scan(10, start_hash)
	assert_eq(sc["damage"], {})
	assert_eq(int(sc["last_seq"]), 20)


func test_quick_seq_reads_the_number_at_the_end_of_a_line() -> void:
	var line := String(Journal.make_line(1234, HashChain.GENESIS, ev(1234), true)["text"]).to_utf8_buffer()
	assert_eq(Journal.quick_seq(line, 0, line.size()), 1234)
	assert_eq(Journal.quick_seq("garbage".to_utf8_buffer(), 0, 7), -1)


func _write(path: String, bytes: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()
