extends VaultTestCase
## Phase 2.10: .lantern bundles round-trip, and import refuses hostile files before unpacking anything.

var expected_counter := 0


func played_campaign() -> String:
	var dir := new_campaign("The Sunken Road")
	var s := session_for(dir, 10, 10)
	var store := attached_store(s, s.open().value)
	for i in range(25):
		assert_ok(add(store, step_amount(i, counter(store.state))))
	assert_ok(note(store, "Ünïcödé note", 2))
	expected_counter = counter(store.state)
	assert_ok(s.close(store.state))
	return dir


func test_export_then_import_gives_the_same_campaign() -> void:
	var dir := played_campaign()
	assert_ok(Bundle.pack(dir, tmp + "out/road.lantern", 9_000))
	assert_true(FileAccess.file_exists(tmp + "out/road.lantern"))
	assert_false(FileAccess.file_exists(tmp + "out/road.lantern.tmp"))
	var lib := library()
	var r := lib.import_bundle(tmp + "out/road.lantern", 10_000)
	assert_ok(r)
	var id := String(r.value)
	assert_ne(id, dir.trim_suffix("/").get_file(), "an import is always a new campaign")
	var listed := lib.describe(id)
	assert_eq(listed["name"], "The Sunken Road (imported)", "a name clash gets a suffix")
	var opened := session_for(lib.folder(id)).open()
	assert_ok(opened)
	var t: Dictionary = opened.value
	assert_eq(t["last_seq"], 27)
	assert_eq(counter(t["state"]), expected_counter)
	assert_false(FileAccess.file_exists(lib.folder(id) + "lantern_bundle.json"), "the bundle's own list isn't left behind")
	assert_eq(DirAccess.get_directories_at(lib.dir).size(), 2, "no staging folders left")


func test_paths_that_climb_out_are_refused() -> void:
	for evil: String in ["../evil.json", "journal/../../evil.json", "/abs.json", "C:/Windows/evil.json", "\\\\server\\share\\x", "journal\\..\\x",
			"assets/CON.txt", "assets/nul", "secrets.txt", "assets/a:stream", "assets/./x", "assets//x", "assets/trailing. ", "~/x", "assets/\u0001x"]:
		assert_err(Bundle.safe_name(evil), &"unsafe_path", evil)
	for fine: String in ["campaign.json", "journal/00000001.jsonl", "branches/br_01/journal/00000001.jsonl", "assets/Café map.png", "packs/my-pack/spells.json"]:
		assert_ok(Bundle.safe_name(fine), fine)
	_zip(tmp + "evil.lantern", {"campaign.json": _manifest(), "../evil.json": "{}".to_utf8_buffer()})
	var r := library().import_bundle(tmp + "evil.lantern", 1)
	assert_err(r, &"unsafe_path")
	assert_has(r.message, "outside a campaign folder")
	assert_false(FileAccess.file_exists(tmp + "evil.json"))
	assert_false(FileAccess.file_exists(tmp + "campaigns/evil.json"))
	assert_eq(_leftovers(), 0, "nothing unpacked")


func test_absolute_paths_are_refused() -> void:
	_zip(tmp + "abs.lantern", {"campaign.json": _manifest(), "C:/Users/Public/evil.txt": "x".to_utf8_buffer()})
	assert_err(library().import_bundle(tmp + "abs.lantern", 1), &"unsafe_path")
	_zip(tmp + "abs2.lantern", {"campaign.json": _manifest(), "/tmp/evil.txt": "x".to_utf8_buffer()})
	assert_err(library().import_bundle(tmp + "abs2.lantern", 1), &"unsafe_path")


func test_symbolic_links_are_refused() -> void:
	_zip(tmp + "link.lantern", {"campaign.json": _manifest(), "assets/map.png": "../../../../etc/passwd".to_utf8_buffer()})
	_patch_entry(tmp + "link.lantern", "assets/map.png", func(bytes: PackedByteArray, at: int) -> PackedByteArray:
		bytes.encode_u16(at + 4, 0x0314)  # made on Unix
		bytes.encode_u32(at + 38, 0xA1FF0000)  # mode: symbolic link
		return bytes)
	var r := library().import_bundle(tmp + "link.lantern", 1)
	assert_err(r, &"unsafe_link")
	assert_has(r.message, "symbolic link")
	assert_eq(_leftovers(), 0)


func test_oversized_files_are_refused_before_unpacking() -> void:
	var big := PackedByteArray()
	big.resize(5000)
	_zip(tmp + "big.lantern", {"campaign.json": _manifest(), "assets/huge.bin": big})
	var r := library().import_bundle(tmp + "big.lantern", 1, {"max_entry_bytes": 4096})
	assert_err(r, &"too_large")
	assert_has(r.message, "larger than Lantern accepts")
	assert_err(library().import_bundle(tmp + "big.lantern", 1, {"max_total_bytes": 4000}), &"too_large")
	assert_err(library().import_bundle(tmp + "big.lantern", 1, {"max_archive_bytes": 100}), &"too_large")
	# A zip bomb: the table of contents claims 3 GB. Refused from the table alone.
	_zip(tmp + "bomb.lantern", {"campaign.json": _manifest(), "assets/bomb.bin": "tiny".to_utf8_buffer()})
	_patch_entry(tmp + "bomb.lantern", "assets/bomb.bin", func(bytes: PackedByteArray, at: int) -> PackedByteArray:
		bytes.encode_u32(at + 24, 0xC0000000)
		return bytes)
	assert_err(library().import_bundle(tmp + "bomb.lantern", 1), &"too_large")
	assert_eq(_leftovers(), 0)


func test_damaged_and_foreign_files_are_refused_plainly() -> void:
	var f := FileAccess.open(tmp + "notes.lantern", FileAccess.WRITE)
	f.store_string("These are my session notes, not a zip.")
	f.close()
	var r := library().import_bundle(tmp + "notes.lantern", 1)
	assert_err(r, &"not_a_bundle")
	assert_has(r.message, "isn't a Lantern campaign")
	_zip(tmp + "empty.lantern", {"assets/x.png": "x".to_utf8_buffer()})
	assert_err(library().import_bundle(tmp + "empty.lantern", 1), &"not_a_campaign")
	# A file whose checksum in the bundle's list doesn't match its contents.
	var listing := {"kind": "lantern.bundle", "schema_version": 1, "files": [{"path": "assets/x.png", "size": 1, "sha256": HashChain.sha256_text("y")}]}
	_zip(tmp + "tampered.lantern", {"campaign.json": _manifest(), "assets/x.png": "x".to_utf8_buffer(), "lantern_bundle.json": JSON.stringify(listing).to_utf8_buffer()})
	r = library().import_bundle(tmp + "tampered.lantern", 1)
	assert_err(r, &"damaged")
	assert_has(r.message, "checksum")
	assert_eq(_leftovers(), 0)


func test_a_newer_campaign_is_refused_without_changes() -> void:
	var m := JsonUtil.parse(_manifest().get_string_from_utf8()).value as Dictionary
	m["schema_version"] = 99
	_zip(tmp + "future.lantern", {"campaign.json": JSON.stringify(m).to_utf8_buffer()})
	var r := library().import_bundle(tmp + "future.lantern", 1)
	assert_err(r, &"too_new")
	assert_has(r.message, "newer version of Lantern")
	assert_eq(_leftovers(), 0)


func _manifest() -> PackedByteArray:
	return JsonUtil.stringify(CampaignManifest.make(Ids.make("cmp_"), "Imported", "2014", 1)).to_utf8_buffer()


func _zip(path: String, files: Dictionary) -> void:
	var zp := ZIPPacker.new()
	assert_eq(zp.open(path), OK)
	for entry_name: String in files:
		zp.start_file(entry_name)
		zp.write_file(files[entry_name] as PackedByteArray)
		zp.close_file()
	zp.close()


## Changes the central-directory entry of `entry_name`: fn(bytes, entry_offset) -> PackedByteArray.
func _patch_entry(path: String, entry_name: String, fn: Callable) -> void:
	var bytes := FileAccess.get_file_as_bytes(path)
	var needle := entry_name.to_utf8_buffer()
	var found := -1
	for i in range(bytes.size() - needle.size(), 45, -1):
		if bytes.decode_u32(i - 46) == ZipInspector.CENTRAL and bytes.slice(i, i + needle.size()) == needle:
			found = i - 46
			break
	assert_true(found >= 0, "found the entry")
	bytes = fn.call(bytes, found)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()


## Folders left in the campaigns folder (staging included).
func _leftovers() -> int:
	if not DirAccess.dir_exists_absolute(tmp + "campaigns/"):
		return 0
	return DirAccess.get_directories_at(tmp + "campaigns/").size()
