extends VaultTestCase
## Phase 2.4: zstd snapshots with checked headers; a damaged one is skipped for the one before it.


func state(n: int) -> Dictionary:
	return {"format": 1, "demo": {"counter": n}, "text": "Ünïcödé ✓", "list": range(50), "f": 0.5}


func test_round_trip_through_zstd() -> void:
	var store := SnapshotStore.new(tmp + "snapshots/")
	assert_ok(store.write(42, "ab".repeat(32), state(7), "main", 1234))
	var r := store.read(42)
	assert_ok(r)
	var snap: Dictionary = r.value
	assert_eq(snap["seq"], 42)
	assert_eq(snap["hash"], "ab".repeat(32))
	assert_eq(JsonUtil.stringify(snap["state"]), JsonUtil.stringify(JsonUtil.round_trip(state(7))))
	var header: Dictionary = snap["header"]
	assert_eq(header["kind"], "lantern.snapshot")
	assert_eq(header["schema_version"], 1)
	assert_eq(header["codec"], "zstd")
	var bytes := FileAccess.get_file_as_bytes(store.path_for(42))
	assert_true(bytes.size() < JsonUtil.stringify(state(7)).length() + 600, "compressed")
	assert_true(FileAccess.get_file_as_string(store.path_for(42)).begins_with("{"), "the header is readable JSON")


func test_a_damaged_snapshot_falls_back_to_the_one_before() -> void:
	var store := SnapshotStore.new(tmp + "snapshots/")
	for s: int in [0, 100, 200]:
		assert_ok(store.write(s, HashChain.GENESIS, state(s), "main", 1))
	_flip(store.path_for(200), -5)  # in the packed state
	var r := store.newest_valid()
	assert_ok(r)
	assert_eq((r.value as Dictionary)["seq"], 100)
	var skipped: Array = (r.value as Dictionary)["skipped"]
	assert_eq(skipped.size(), 1)
	assert_eq((skipped[0] as Dictionary)["seq"], 200)
	_flip(store.path_for(100), 30)  # in the header
	r = store.newest_valid()
	assert_eq((r.value as Dictionary)["seq"], 0)
	assert_has(String(((r.value as Dictionary)["skipped"] as Array)[1]["reason"]), "header")
	assert_eq((store.newest_valid(50).value as Dictionary)["seq"], 0, "an upper limit")
	assert_err(store.newest_valid(-1, 300), &"no_snapshot")


func test_every_single_byte_change_is_caught() -> void:
	var store := SnapshotStore.new(tmp + "snapshots/")
	assert_ok(store.write(5, HashChain.GENESIS, state(5), "main", 1))
	var good := FileAccess.get_file_as_bytes(store.path_for(5))
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	for i in range(200):
		var bad := good.duplicate()
		var at := rng.randi_range(0, bad.size() - 1)
		bad[at] = (bad[at] + rng.randi_range(1, 255)) % 256
		assert_false(SnapshotStore.decode(bad).ok, "byte %d changed" % at)
	assert_false(SnapshotStore.decode(good.slice(0, good.size() - 3)).ok, "truncated")
	assert_false(SnapshotStore.decode(PackedByteArray()).ok, "empty")


func test_an_interrupted_snapshot_write_is_finished_or_discarded() -> void:
	var store := SnapshotStore.new(tmp + "snapshots/")
	assert_ok(store.write(10, HashChain.GENESIS, state(10), "main", 1))
	var complete := FileAccess.get_file_as_bytes(store.path_for(10))
	# Crash after the old file was removed but before the new one was renamed into place.
	DirAccess.rename_absolute(store.path_for(10), store.path_for(10) + ".tmp")
	store.recover_interrupted()
	assert_eq(FileAccess.get_file_as_bytes(store.path_for(10)), complete, "the complete temp file is promoted")
	# Crash while writing the temp file: it's discarded and the snapshot is untouched.
	var f := FileAccess.open(store.path_for(10) + ".tmp", FileAccess.WRITE)
	f.store_buffer(complete.slice(0, 100))
	f.close()
	assert_ok(store.read(10))
	assert_false(FileAccess.file_exists(store.path_for(10) + ".tmp"))


func test_prune_keeps_recent_pinned_and_the_first() -> void:
	var store := SnapshotStore.new(tmp + "snapshots/")
	for s in range(0, 1100, 100):
		assert_ok(store.write(s, HashChain.GENESIS, state(s), "main", 1))
	store.prune(3, {300: true})
	assert_eq(store.seqs(), [0, 300, 800, 900, 1000] as Array[int])


func _flip(path: String, at: int) -> void:
	var bytes := FileAccess.get_file_as_bytes(path)
	var i := at if at >= 0 else bytes.size() + at
	bytes[i] = bytes[i] ^ 0x5A
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()
