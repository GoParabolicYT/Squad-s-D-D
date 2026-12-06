extends TestCase
## Phase 10 release: the leak check on exported packs (PckIndex, ReleaseCheck) and where campaign files are
## read from (CampaignFiles). Every pack here is a tiny synthetic one built with PCKPacker; no real
## campaign data is ever touched.

const WALK := "showcase/mixamo_local/locomotion_pack_walking.fbx"

var tmp := ""


func before_each() -> void:
	tmp = "user://test_tmp/%s/" % Ids.make("rel_").to_lower()
	DirAccess.make_dir_recursive_absolute(tmp)


func after_each() -> void:
	FileTree.remove(tmp)


# ------------------------------------------------------------------------------------------------ leak check

func test_the_leak_check_catches_a_campaign_file_in_a_pack() -> void:
	var pck := _pack("leaky.pck", {"campaign/x.json": "{\"secret\": true}", "core/data/ok.json": "{}", "project.binary": "x"})
	var r := ReleaseCheck.check_pack(pck)
	assert_ok(r)
	var v: Dictionary = r.value
	assert_false(bool(v["ok"]), "a pack with campaign/x.json fails")
	assert_eq(int(v["files"]), 3, "every file is listed")
	assert_eq(int((v["counts"] as Dictionary).get("campaign", 0)), 1)
	for line in ReleaseCheck.report(v):
		assert_false(line.contains("x.json"), "a private path is never printed: " + line)
	assert_has(" ".join(ReleaseCheck.report(v)), "campaign")


func test_a_clean_pack_passes_and_lists_every_file() -> void:
	var md5 := ("res://" + WALK).md5_text()
	var imported := ".godot/imported/locomotion_pack_walking.fbx-%s.scn" % md5
	var pck := _pack("clean.pck", {
		"project.binary": "x",
		"core/release/data.json": "{}",
		"core/campaign/campaign_library.gdc": "code",  # core/campaign is the Vault's code, not the DM's folder
		WALK + ".import": "[remap]\n\nimporter=\"scene\"\npath=\"res://%s\"\n" % imported,
		imported: "scene bytes",
	})
	var listed := PckIndex.read(pck)
	assert_ok(listed)
	var paths := PckIndex.paths(listed.value as Dictionary)
	assert_eq(paths.size(), 5)
	assert_has(paths, WALK + ".import")
	assert_eq(String((listed.value as Dictionary)["engine"]), AppInfo.ENGINE_PIN)
	var r := ReleaseCheck.check_pack(pck, PackedStringArray([WALK]))
	assert_ok(r)
	assert_true(bool((r.value as Dictionary)["ok"]), "clean pack: %s" % [ReleaseCheck.report(r.value as Dictionary)])


func test_every_forbidden_kind_of_path_is_caught() -> void:
	var bad := {
		"campaign/areas/a.json": "campaign", "world/reference/map.png.import": "world_reference",
		"tests/unit/test_x.gd": "tests", "tools/dev/x.gd": "tools", "docs/data/project.json": "docs",
		"res://campaign/y.json": "campaign", "Campaign/Z.JSON": "campaign", ".github/workflows/ci.yml": "github",
		"showcase/mixamo_local/locomotion_pack_walking.fbx": "source_art", "assets/x/model.blend": "source_art",
		"assets/x/model.FBX": "source_art", "showcase/mixamo_local/notes.txt": "source_art",
		"README.md": "dev_file", "tools.py": "dev_file",
	}
	for path: String in bad:
		assert_eq(ReleaseCheck.rule_for(path), bad[path], path)
	for fine: String in ["core/campaign/campaign_library.gdc", "ui/screens/dm/dm_tools.gdc", "world/data/sites.json",
			"world/terrain/iknoxia_height.bin", WALK + ".import", "showcase/party_showcase.tscn.remap", "content/srd51/spells.json",
			".godot/imported/locomotion_pack_walking.fbx-0123456789abcdef0123456789abcdef.scn", "project.binary"]:
		assert_eq(ReleaseCheck.rule_for(fine), "", fine)


func test_raw_clips_fail_but_imported_clips_pass() -> void:
	var md5 := ("res://" + WALK).md5_text()
	var imported := ".godot/imported/locomotion_pack_walking.fbx-%s.scn" % md5
	var remap := "[remap]\npath=\"res://%s\"\n" % imported
	var raw := ReleaseCheck.check_pack(_pack("raw.pck", {WALK: "FBX", WALK + ".import": remap, imported: "s"}), PackedStringArray([WALK]))
	assert_false(bool((raw.value as Dictionary)["ok"]), "a raw .fbx fails")
	assert_eq(int(((raw.value as Dictionary)["counts"] as Dictionary).get("source_art", 0)), 1)
	var missing := ReleaseCheck.check_pack(_pack("missing.pck", {"project.binary": "x"}), PackedStringArray([WALK]))
	assert_false(bool((missing.value as Dictionary)["ok"]), "a required clip that didn't ship fails")
	assert_eq((missing.value as Dictionary)["missing_required"], [WALK])
	var no_target := ReleaseCheck.check_pack(_pack("broken.pck", {WALK + ".import": remap}))
	assert_false(bool((no_target.value as Dictionary)["ok"]), "an .import whose imported file is missing fails")


func test_required_library_assets_must_ship() -> void:
	var tex := "assets/hq/polyhaven/wood/wood_diff_8k.jpg"
	var imported := ".godot/imported/wood_diff_8k.jpg-%s.bptc.ctex" % ("res://" + tex).md5_text()
	var required := PackedStringArray(["assets/hq/manifest.json", tex])
	var ok := ReleaseCheck.check_pack(_pack("hq.pck", {"assets/hq/manifest.json": "{}",
		tex + ".import": "[remap]\npath.bptc=\"res://%s\"\n" % imported, imported: "texture"}), required)
	assert_true(bool((ok.value as Dictionary)["ok"]), "8K library textures and the manifest ship: %s" % [ReleaseCheck.report(ok.value as Dictionary)])
	var gone := ReleaseCheck.check_pack(_pack("nohq.pck", {"project.binary": "x"}), required)
	assert_eq((gone.value as Dictionary)["missing_required"], ["assets/hq/manifest.json", tex])


func test_imported_files_without_a_source_fail_without_naming_them() -> void:
	var orphan := ".godot/imported/hidden_place.png-%s.ctex" % "res://campaign/hidden_place.png".md5_text()
	var r := ReleaseCheck.check_pack(_pack("orphan.pck", {orphan: "tex", "project.binary": "x"}))
	var v: Dictionary = r.value
	assert_false(bool(v["ok"]))
	assert_eq(int((v["counts"] as Dictionary).get("orphan_import", 0)), 1)
	for line in ReleaseCheck.report(v):
		assert_false(line.contains("hidden_place"), "an orphan's name is never printed")


func test_damaged_or_foreign_files_are_refused_not_guessed() -> void:
	var f := FileAccess.open(tmp + "not.pck", FileAccess.WRITE)
	f.store_string("this is not a pack")
	f.close()
	assert_err(PckIndex.read(tmp + "not.pck"), &"not_a_pack")
	assert_err(PckIndex.read(tmp + "missing.pck"), &"unreadable")
	var good := FileAccess.get_file_as_bytes(_pack("ok.pck", {"a.json": "{}"}))
	var unknown := good.duplicate()
	unknown.encode_u32(4, 99)
	_write(tmp + "unknown.pck", unknown)
	assert_err(PckIndex.read(tmp + "unknown.pck"), &"unknown_format")
	var encrypted := good.duplicate()
	encrypted.encode_u32(20, encrypted.decode_u32(20) | PckIndex.DIR_ENCRYPTED)
	_write(tmp + "enc.pck", encrypted)
	assert_err(PckIndex.read(tmp + "enc.pck"), &"encrypted")
	_write(tmp + "short.pck", good.slice(0, good.size() - 10))
	assert_err(PckIndex.read(tmp + "short.pck"), &"damaged")


func test_an_embedded_pack_is_found_at_the_end_of_an_executable() -> void:
	var pck := FileAccess.get_file_as_bytes(_pack("e.pck", {"campaign/x.json": "{}"}))
	var exe := "MZ fake executable".to_utf8_buffer()
	exe.resize(64)
	var whole := exe.duplicate()
	whole.append_array(pck)
	var tail := PackedByteArray()
	tail.resize(12)
	tail.encode_u64(0, pck.size())
	tail.encode_u32(8, PckIndex.MAGIC)
	whole.append_array(tail)
	_write(tmp + "game.exe", whole)
	var r := ReleaseCheck.check_pack(tmp + "game.exe")
	assert_ok(r)
	assert_eq(int(((r.value as Dictionary)["counts"] as Dictionary).get("campaign", 0)), 1)


# ------------------------------------------------------------------------------------------------ campaign files

func test_campaign_files_prefer_the_user_folder_then_the_dev_folder() -> void:
	var user := tmp + "user/campaign/"
	var dev := tmp + "dev/campaign/"
	DirAccess.make_dir_recursive_absolute(user)
	DirAccess.make_dir_recursive_absolute(dev + "areas")
	_write(dev + "secrets.json", "{}".to_utf8_buffer())
	_write(dev + "areas/a.json", "{}".to_utf8_buffer())
	assert_eq(CampaignFiles.resolve("secrets.json", user, dev), dev + "secrets.json", "only the dev copy: dev")
	_write(user + "secrets.json", "{}".to_utf8_buffer())
	assert_eq(CampaignFiles.resolve("secrets.json", user, dev), user + "secrets.json", "both: the user folder wins")
	assert_eq(CampaignFiles.resolve("areas/a.json", user, dev), dev + "areas/a.json")
	assert_eq(CampaignFiles.resolve("nothing.json", user, dev), user + "nothing.json", "neither: where a DM pack would put it")
	assert_eq(CampaignFiles.resolve("campaign/secrets.json", user, dev), user + "secrets.json", "a leading campaign/ is fine")
	assert_eq(CampaignFiles.resolve("res://campaign/secrets.json", user.trim_suffix("/"), dev), user + "secrets.json")


func test_campaign_files_use_the_profile_folder_first() -> void:
	assert_eq(CampaignFiles.user_dir(), AppPaths.root() + "campaign/")
	assert_eq(CampaignFiles.dev_dir(), "res://campaign/")
	var rel := "zz_release_test_%s.json" % Ids.make("f_").to_lower()
	assert_eq(CampaignFiles.find(rel), "", "missing: find gives nothing")
	assert_eq(CampaignFiles.path(rel), AppPaths.root() + "campaign/" + rel, "missing: path gives the DM-pack location")
	assert_false(CampaignFiles.exists(rel))
	var had_dir := DirAccess.dir_exists_absolute(CampaignFiles.user_dir())
	DirAccess.make_dir_recursive_absolute(CampaignFiles.user_dir())
	_write(CampaignFiles.user_dir() + rel, "{}".to_utf8_buffer())
	assert_eq(CampaignFiles.find(rel), CampaignFiles.user_dir() + rel)
	assert_true(CampaignFiles.exists(rel))
	DirAccess.remove_absolute(CampaignFiles.user_dir() + rel)
	if not had_dir:
		DirAccess.remove_absolute(CampaignFiles.user_dir().trim_suffix("/"))


func test_campaign_paths_cannot_climb_out() -> void:
	for evil: String in ["../settings.json", "areas/../../x.json", "/abs.json", "C:/Windows/x", "user://x.json", "", "areas/", "a//b.json", "./x.json"]:
		assert_eq(CampaignFiles.clean_rel(evil), "", evil)
		assert_eq(CampaignFiles.path(evil), "", evil)
	assert_eq(CampaignFiles.clean_rel("areas\\a.json"), "areas/a.json")


# ------------------------------------------------------------------------------------------------ helpers

## A pack holding `files` ({path: text}) made by Godot's own PCKPacker, so it has the real format.
func _pack(file_name: String, files: Dictionary) -> String:
	var path := tmp + file_name
	var p := PCKPacker.new()
	assert_eq(p.pck_start(path), OK)
	var i := 0
	for res_path: String in files:
		var src := tmp + "src_%d.bin" % i
		i += 1
		_write(src, String(files[res_path]).to_utf8_buffer())
		assert_eq(p.add_file("res://" + res_path.trim_prefix("res://"), src), OK, res_path)
	assert_eq(p.flush(false), OK)
	return path


func _write(path: String, bytes: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()
