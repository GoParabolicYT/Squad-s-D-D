extends VaultTestCase
## Phase 2.2: whole-file writes, and proof of how renaming over a file behaves on this OS (Windows: the
## old file is removed, then the new one moved in), so every crash point is recovered.


func test_rename_replaces_an_existing_file() -> void:
	# The fact everything else rests on: on this OS, renaming onto an existing file replaces it.
	_write(tmp + "target.json", "old")
	_write(tmp + "target.json.tmp", "new")
	assert_eq(DirAccess.rename_absolute(tmp + "target.json.tmp", tmp + "target.json"), OK)
	assert_eq(FileAccess.get_file_as_string(tmp + "target.json"), "new")
	assert_false(FileAccess.file_exists(tmp + "target.json.tmp"))


func test_write_replaces_whole_and_leaves_no_temp_file() -> void:
	var path := tmp + "a/b/file.bin"
	var first := PackedByteArray([1, 2, 3])
	assert_ok(AtomicWriter.write_bytes(path, first), "makes the folders too")
	var second := PackedByteArray()
	second.resize(100_000)
	second.fill(7)
	assert_ok(AtomicWriter.write_bytes(path, second))
	assert_eq(FileAccess.get_file_as_bytes(path), second)
	assert_false(FileAccess.file_exists(path + ".tmp"))
	assert_ok(AtomicWriter.write_json(tmp + "x.json", {"schema_version": 1, "b": 2, "a": 1}))
	assert_true(FileAccess.get_file_as_string(tmp + "x.json").begins_with("{\n\t\"a\": 1"), "sorted, readable JSON")


func test_crash_while_writing_the_temp_file_keeps_the_old_version() -> void:
	_write(tmp + "c.json", "{\"schema_version\": 1, \"v\": \"old\"}")
	_write(tmp + "c.json.tmp", "{\"schema_version\": 1, \"v\": \"ne")  # cut off mid-write
	var r := AtomicWriter.read_json(tmp + "c.json")
	assert_ok(r)
	assert_eq((r.value as Dictionary)["v"], "old")
	assert_false(FileAccess.file_exists(tmp + "c.json.tmp"), "the unfinished write is discarded")


func test_crash_after_the_temp_file_was_finished_keeps_the_new_version() -> void:
	_write(tmp + "c.json", "{\"schema_version\": 1, \"v\": \"old\"}")
	_write(tmp + "c.json.tmp", "{\"schema_version\": 1, \"v\": \"new\"}")
	assert_eq(AtomicWriter.recover(tmp + "c.json", AtomicWriter.is_json_object), "promoted")
	assert_eq(JsonUtil.parse(FileAccess.get_file_as_string(tmp + "c.json")).value["v"], "new")


func test_crash_between_remove_and_rename_keeps_the_new_version() -> void:
	# Windows' rename is "remove the old file, then move": a crash between the two leaves only the temp file.
	_write(tmp + "c.json.tmp", "{\"schema_version\": 1, \"v\": \"new\"}")
	var r := AtomicWriter.read_json(tmp + "c.json")
	assert_ok(r)
	assert_eq((r.value as Dictionary)["v"], "new")
	assert_true(FileAccess.file_exists(tmp + "c.json"))


func test_replacing_a_file_another_reader_has_open_never_mixes_versions() -> void:
	_write(tmp + "busy.json", "{\"schema_version\": 1, \"v\": \"old\"}")
	var reader := FileAccess.open(tmp + "busy.json", FileAccess.READ)
	var r := AtomicWriter.write_json(tmp + "busy.json", {"schema_version": 1, "v": "new"})
	reader.close()
	var now := JsonUtil.parse(FileAccess.get_file_as_string(tmp + "busy.json"))
	assert_ok(now, "the file is always a complete version")
	var v := String((now.value as Dictionary)["v"])
	assert_true(v == "new" if r.ok else v == "old", "a failed replace leaves the old version (got %s, ok=%s)" % [v, r.ok])
	if not r.ok:
		assert_has(r.message, "previous version is still there")


func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()
