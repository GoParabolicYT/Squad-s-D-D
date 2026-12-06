extends TestCase
## Phase 10 release: the DM campaign pack (.lanterndm). Every pack here is synthetic, built by the test with
## made-up files; the real campaign data is never read.

var tmp := ""
var dest := ""


func before_each() -> void:
	tmp = "user://test_tmp/%s/" % Ids.make("dmp_").to_lower()
	dest = tmp + "dm/campaign"
	DirAccess.make_dir_recursive_absolute(tmp + "dm")


func after_each() -> void:
	FileTree.remove(tmp)


func test_a_synthetic_pack_loads_into_the_campaign_folder() -> void:
	var pack := _pack("ok.lanterndm", {"campaign/story_outline.json": "{\"schema\": 1}", "campaign/areas/a.json": "[1, 2]",
		"campaign/world_reference/map.png": "PNG bytes"})
	var checked := DmPack.inspect(pack)
	assert_ok(checked)
	assert_eq(int((checked.value as Dictionary)["count"]), 3)
	var r := DmPack.install(pack, dest)
	assert_ok(r)
	var v: Dictionary = r.value
	assert_eq(int(v["files"]), 3)
	assert_eq(int(v["bytes"]), "{\"schema\": 1}".length() + "[1, 2]".length() + "PNG bytes".length())
	assert_false(bool(v["replaced"]))
	assert_eq(FileAccess.get_file_as_string(dest + "/story_outline.json"), "{\"schema\": 1}")
	assert_eq(FileAccess.get_file_as_string(dest + "/areas/a.json"), "[1, 2]")
	assert_true(FileAccess.file_exists(dest + "/world_reference/map.png"))
	assert_false(FileAccess.file_exists(dest + "/" + DmPack.MANIFEST), "the manifest isn't unpacked")
	assert_false(DirAccess.dir_exists_absolute(dest + DmPack.INCOMING_SUFFIX), "no staging folder left")
	var text := DmPack.describe(v)
	assert_has(text, "3 files")
	for secret: String in ["story_outline", "areas", "map.png", "world_reference"]:
		assert_false(text.contains(secret), "the result names no file: " + text)
	assert_eq(DmPackImport.result_text(r), text)


## A pack made by tools/release/make_dm_pack.py itself from a made-up tree (story outline, a monster model
## stored uncompressed, an interior, and a world/reference image), so the importer is proven against the
## tool's real zip format, not only against Godot's own ZIPPacker.
const TOOL_PACK := "UEsDBBQAAAAIAOIJhl2S/gK+FwAAABUAAAAbAAAAY2FtcGFpZ24vaW50ZXJpb3JzL2lubi5qc29uq1Yqys/PLVayUohWSlTSUVBKUoqtBQBQSwMEFAAAAAAA" \
	+ "4gmGXWDbJ/0YAAAAGAAAABcAAABjYW1wYWlnbi9tb25zdGVycy9tLmdsYmdsVEYCAAAAZmFrZSBtb2RlbCBieXRlc1BLAwQUAAAACADiCYZdZISDihsAAAAZ" \
	+ "AAAAGwAAAGNhbXBhaWduL3N0b3J5X291dGxpbmUuanNvbqtWKk7OSM1NVLJSMNRRUEpJrCxWslKIjq0FAFBLAwQUAAAAAADiCYZdRxga2wcAAAAHAAAAIAAA" \
	+ "AGNhbXBhaWduL3dvcmxkX3JlZmVyZW5jZS9tYXAucG5nUE5HREFUQVBLAwQUAAAACADiCYZdkcM19oIBAADCAgAAFAAAAGxhbnRlcm5fZG1fcGFjay5qc29u" \
	+ "hdFNbtwwDAXgvU8heJ3MUJSoH5+juyIYUBI1cTKWB7aDIA1y98KDbpK2yPIB5MMH8r1T/fPYSj+o/sJtk6UdynS6cn7u7zrV13mZeOsHpfeUF+FNbsMI6O41" \
	+ "3oP7AXrQNADdFvL80vZ5u4f0tsnaD8r7W9d4uaWfnVLvnVKqv/L2uJdlnq48nttx3AXjvKzHsbXD0zq3vVSpfh1/ST8o1H/iIyO5fdVB9lUXtrWCDh69eOcD" \
	+ "sPWlgBgG9BGpBF1MBUrBVp1F+1C8DkWS7julPu7+L5rmtm6yrMfpcL6kLxr7l8ZRjFk7zYTaGfCWQDsbNOhKlcAXBglEnMQ7LSySvKXgqxQQkfydZt3m5e00" \
	+ "v2yXscm/7kNfRajBUMSaM3P0GANKNT5lgzF5YyCH5AgqY82x1FRZChr24glpv9J3otd5uZTTIlUWaVmOE18P13b+zNrf/1lVLDlHAYO1LkINzlgOCclYYULU" \
	+ "5ABMyC6DI8gxagueYuLiwLDgTdWph+6j+w1QSwECFAAUAAAACADiCYZdkv4CvhcAAAAVAAAAGwAAAAAAAAAAAAAApAEAAAAAY2FtcGFpZ24vaW50ZXJpb3Jz" \
	+ "L2lubi5qc29uUEsBAhQAFAAAAAAA4gmGXWDbJ/0YAAAAGAAAABcAAAAAAAAAAAAAAKQBUAAAAGNhbXBhaWduL21vbnN0ZXJzL20uZ2xiUEsBAhQAFAAAAAgA" \
	+ "4gmGXWSEg4obAAAAGQAAABsAAAAAAAAAAAAAAKQBnQAAAGNhbXBhaWduL3N0b3J5X291dGxpbmUuanNvblBLAQIUABQAAAAAAOIJhl1HGBrbBwAAAAcAAAAg" \
	+ "AAAAAAAAAAAAAACkAfEAAABjYW1wYWlnbi93b3JsZF9yZWZlcmVuY2UvbWFwLnBuZ1BLAQIUABQAAAAIAOIJhl2RwzX2ggEAAMICAAAUAAAAAAAAAAAAAACk" \
	+ "ATYBAABsYW50ZXJuX2RtX3BhY2suanNvblBLBQYAAAAABQAFAGcBAADqAgAAAAA="


func test_a_pack_made_by_the_pack_tool_loads() -> void:
	var path := tmp + "tool.lanterndm"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(Marshalls.base64_to_raw(TOOL_PACK))
	f.close()
	var r := DmPack.install(path, dest)
	assert_ok(r)
	assert_eq(int((r.value as Dictionary).get("files", 0)), 4)
	assert_eq(FileAccess.get_file_as_string(dest + "/story_outline.json"), "{\"schema\": 1, \"days\": []}")
	assert_eq(FileAccess.get_file_as_string(dest + "/interiors/inn.json"), "{\"rooms\": [\"a\", \"b\"]}")
	assert_eq(FileAccess.get_file_as_bytes(dest + "/monsters/m.glb").size(), 24, "a stored (uncompressed) model unpacks byte for byte")
	assert_eq(FileAccess.get_file_as_string(dest + "/world_reference/map.png"), "PNGDATA")


func test_the_resolver_finds_a_loaded_pack_first() -> void:
	var pack := _pack("ok.lanterndm", {"campaign/iknoxia_secrets.json": "{\"places\": []}"})
	assert_ok(DmPack.install(pack, dest))
	var dev := tmp + "dev/campaign/"
	DirAccess.make_dir_recursive_absolute(dev)
	var f := FileAccess.open(dev + "iknoxia_secrets.json", FileAccess.WRITE)
	f.store_string("{}")
	f.close()
	assert_eq(CampaignFiles.resolve("iknoxia_secrets.json", dest, dev), dest + "/iknoxia_secrets.json")


func test_loading_a_newer_pack_keeps_the_old_one_as_a_backup() -> void:
	assert_ok(DmPack.install(_pack("one.lanterndm", {"campaign/a.json": "old", "campaign/gone.json": "x"}), dest))
	var r := DmPack.install(_pack("two.lanterndm", {"campaign/a.json": "new"}), dest)
	assert_ok(r)
	assert_true(bool((r.value as Dictionary)["replaced"]))
	assert_eq(FileAccess.get_file_as_string(dest + "/a.json"), "new")
	assert_false(FileAccess.file_exists(dest + "/gone.json"), "the new pack replaces the folder, not merges into it")
	assert_eq(FileAccess.get_file_as_string(dest + DmPack.PREVIOUS_SUFFIX + "/a.json"), "old")
	assert_has(DmPack.describe(r.value as Dictionary), "kept as a backup")
	assert_ok(DmPack.install(_pack("three.lanterndm", {"campaign/a.json": "newest"}), dest))
	assert_eq(FileAccess.get_file_as_string(dest + DmPack.PREVIOUS_SUFFIX + "/a.json"), "new", "only one backup is kept")


func test_malicious_packs_are_refused_before_anything_is_written() -> void:
	assert_ok(DmPack.install(_pack("good.lanterndm", {"campaign/a.json": "keep me"}), dest))
	var cases := {
		"climb": [{"campaign/../../evil.json": "x"}, &"unsafe_path"],
		"climb_top": [{"../evil.json": "x"}, &"unsafe_path"],
		"absolute": [{"/tmp/evil.json": "x"}, &"unsafe_path"],
		"drive": [{"C:/Users/Public/evil.json": "x"}, &"unsafe_path"],
		"backslash": [{"campaign\\..\\..\\evil.json": "x"}, &"unsafe_path"],
		"device": [{"campaign/CON.json": "x"}, &"unsafe_path"],
		"outside": [{"campaign/a.json": "x", "other/evil.json": "x"}, &"unexpected_files"],
		"empty": [{}, &"empty"],
		"duplicate": [{"campaign/A.json": "x", "campaign/a.json": "y"}, &"duplicate"],
	}
	for id: String in cases:
		var spec: Array = cases[id]
		var r := DmPack.install(_pack(id + ".lanterndm", spec[0] as Dictionary), dest)
		assert_err(r, spec[1] as StringName, id)
		_assert_untouched(id)
		assert_false(r.message.contains("evil"), "%s: the message names no file" % id)
	assert_false(FileAccess.file_exists(tmp + "evil.json"))
	assert_false(FileAccess.file_exists("user://evil.json"))


func test_a_symbolic_link_is_refused() -> void:
	var pack := _pack("link.lanterndm", {"campaign/map.png": "../../../../etc/passwd"})
	_patch_entry(pack, "campaign/map.png", func(bytes: PackedByteArray, at: int) -> PackedByteArray:
		bytes.encode_u16(at + 4, 0x0314)  # made on Unix
		bytes.encode_u32(at + 38, 0xA1FF0000)  # mode: symbolic link
		return bytes)
	assert_err(DmPack.install(pack, dest), &"unsafe_link")
	assert_false(DirAccess.dir_exists_absolute(dest))


func test_packs_that_arent_lantern_dm_packs_are_refused() -> void:
	var f := FileAccess.open(tmp + "notes.lanterndm", FileAccess.WRITE)
	f.store_string("not a zip at all")
	f.close()
	assert_err(DmPack.install(tmp + "notes.lanterndm", dest), &"not_a_pack")
	assert_err(DmPack.install(_pack("nomanifest.lanterndm", {"campaign/a.json": "x"}, false), dest), &"not_a_pack")
	assert_err(DmPack.install(_pack("wrongkind.lanterndm", {"campaign/a.json": "x"}, true, {"kind": "lantern.bundle"}), dest), &"not_a_pack")
	assert_err(DmPack.install(_pack("future.lanterndm", {"campaign/a.json": "x"}, true, {"format": DmPack.FORMAT + 1}), dest), &"unsupported")
	assert_err(DmPack.install(tmp + "missing.lanterndm", dest), &"unreadable")
	assert_err(DmPack.install(_pack("ok.lanterndm", {"campaign/a.json": "x"}), tmp + "dm/settings"), &"bad_destination")
	assert_false(DirAccess.dir_exists_absolute(dest))


func test_a_damaged_file_or_a_wrong_list_is_refused() -> void:
	assert_ok(DmPack.install(_pack("good.lanterndm", {"campaign/a.json": "keep me"}), dest))
	var tampered := _pack("tampered.lanterndm", {"campaign/a.json": "x", "campaign/b.json": "y"}, true, {}, {"campaign/b.json": "0".repeat(64)})
	var r := DmPack.install(tampered, dest)
	assert_err(r, &"damaged")
	assert_has(r.message, "1 of its 2 files")
	_assert_untouched("tampered")
	var extra := _pack("extra.lanterndm", {"campaign/a.json": "x"}, true, {}, {}, ["campaign/ghost.json"])
	assert_err(DmPack.install(extra, dest), &"damaged")
	_assert_untouched("extra")


func test_size_limits_are_checked_before_unpacking() -> void:
	var pack := _pack("big.lanterndm", {"campaign/a.json": "x".repeat(2000), "campaign/b.json": "y".repeat(2000)})
	assert_err(DmPack.install(pack, dest, {"max_entry_bytes": 1000}), &"too_large")
	assert_err(DmPack.install(pack, dest, {"max_total_bytes": 3000}), &"too_large")
	assert_err(DmPack.install(pack, dest, {"max_archive_bytes": 100}), &"too_large")
	assert_err(DmPack.install(pack, dest, {"max_entries": 1}), &"too_many_files")
	assert_err(DmPack.install(_pack("deep.lanterndm", {"campaign/a/b/c/d.json": "x"}), dest, {"max_depth": 3}), &"unsafe_path")
	assert_false(DirAccess.dir_exists_absolute(dest), "nothing unpacked")


func test_the_campaigns_screen_offers_the_dm_pack_to_the_dm() -> void:
	var screen := CampaignsScreen.new()
	var b := screen.find_child("DmPack", true, false) as Button
	assert_not_null(b)
	if b != null:
		assert_eq(b.text, "Load DM campaign pack…")
	assert_true(DmPackImport.allowed(tree), "offline (not joined as a player): shown")
	assert_true(DmPackImport.allowed(null))
	screen.free()
	assert_eq(DmPackImport.result_text(Result.fail(&"x", "Plain words.")), "Plain words.")


# ------------------------------------------------------------------------------------------------ helpers

func _assert_untouched(id: String) -> void:
	assert_eq(FileAccess.get_file_as_string(dest + "/a.json"), "keep me", id + ": the DM's existing data is untouched")
	assert_false(DirAccess.dir_exists_absolute(dest + DmPack.INCOMING_SUFFIX), id + ": no staging folder left")


## A pack like make_dm_pack.py writes: `files` ({name: text}) plus a manifest with each file's size and
## SHA-256. `manifest_over` changes manifest keys, `wrong_sums` replaces checksums, `ghosts` adds listed
## files that aren't in the zip.
func _pack(file_name: String, files: Dictionary, with_manifest: bool = true, manifest_over: Dictionary = {},
		wrong_sums: Dictionary = {}, ghosts: Array = []) -> String:
	var path := tmp + file_name
	var zp := ZIPPacker.new()
	assert_eq(zp.open(path), OK)
	var listing: Array = []
	var total := 0
	for entry_name: String in files:
		var bytes := String(files[entry_name]).to_utf8_buffer()
		zp.start_file(entry_name)
		zp.write_file(bytes)
		zp.close_file()
		listing.append({"path": entry_name, "size": bytes.size(), "sha256": String(wrong_sums.get(entry_name, HashChain.sha256_bytes(bytes)))})
		total += bytes.size()
	for g: Variant in ghosts:
		listing.append({"path": String(g), "size": 1, "sha256": "0".repeat(64)})
	if with_manifest:
		var manifest := {"kind": DmPack.KIND, "format": DmPack.FORMAT, "created": "2026-12-06T01:00:00", "count": listing.size(), "bytes": total, "files": listing}
		manifest.merge(manifest_over, true)
		zp.start_file(DmPack.MANIFEST)
		zp.write_file(JSON.stringify(manifest).to_utf8_buffer())
		zp.close_file()
	zp.close()
	return path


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
