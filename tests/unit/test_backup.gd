extends VaultTestCase
## Phase 2.7: rolling backups (hourly while something changed, at session end, keep 30) and the mirror.

var vault: VaultService


func before_each() -> void:
	super()
	vault = VaultService.new()
	vault.configure(tmp + "campaigns/", tmp + "characters/", tmp + "vault.json")
	vault.clock = func() -> int: return 1_764_950_000_000


func after_each() -> void:
	vault.close_campaign()
	vault.free()
	super()


func play(id: String, count: int) -> StateStore:
	var t: Dictionary = vault.open_campaign(id).value
	var store := StateStore.new(vault.registry, Modules.initial_state())
	assert_ok(store.load_snapshot(t))
	assert_ok(vault.attach(store))
	for i in range(count):
		assert_ok(add(store, 1))
	return store


func test_a_session_end_backup_after_play() -> void:
	var id := String(vault.create_campaign("Backed up").value)
	play(id, 3)
	assert_ok(vault.close_campaign())
	var list := vault.backups(id)
	assert_eq(list.size(), 1)
	assert_eq(list[0]["reason"], "session_end")
	assert_true(String(list[0]["file"]).begins_with("2025-12-05_"), "named by time: %s" % list[0]["file"])
	# Opening and closing without playing doesn't push out older backups.
	vault.open_campaign(id)
	vault.close_campaign()
	assert_eq(vault.backups(id).size(), 1)


func test_a_backup_restores_as_a_new_campaign() -> void:
	var id := String(vault.create_campaign("Original").value)
	var store := play(id, 4)
	var expected := counter(store.state)
	assert_ok(vault.close_campaign())
	var r := vault.restore_backup(String(vault.backups(id)[0]["path"]))
	assert_ok(r)
	assert_ne(String(r.value), id)
	var t: Dictionary = vault.open_campaign(String(r.value)).value
	assert_eq(counter(t["state"]), expected)
	assert_eq(vault.list_campaigns().size(), 2, "the original is untouched")


func test_hourly_backups_only_when_something_changed() -> void:
	var id := String(vault.create_campaign("Hourly").value)
	play(id, 1)
	vault._process(0.0)
	assert_eq(vault.backups(id).size(), 0, "not before the hour is up")
	vault._next_backup_msec = 0
	vault._process(0.0)
	assert_eq(vault.backups(id).size(), 1)
	assert_eq(vault.backups(id)[0]["reason"], "hourly")
	vault._next_backup_msec = 0
	vault._process(0.0)
	assert_eq(vault.backups(id).size(), 1, "nothing changed since: no new backup")


func test_only_the_newest_are_kept() -> void:
	var id := String(vault.create_campaign("Kept").value)
	assert_ok(vault.set_backup_policy(60, 3))
	var t := 1_764_950_000_000
	for i in range(5):
		t += 60_000
		var when := t
		vault.clock = func() -> int: return when
		assert_ok(vault.backup_now("manual", id))
	var list := vault.backups(id)
	assert_eq(list.size(), 3)
	assert_true(String(list[0]["file"]) > String(list[2]["file"]), "newest first")
	assert_true(String(list[2]["file"]).contains("_155620_"), "the two oldest went: %s" % list[2]["file"])


func test_the_mirror_folder_gets_a_copy() -> void:
	var id := String(vault.create_campaign("Mirrored").value)
	DirAccess.make_dir_recursive_absolute(tmp + "OneDrive")
	assert_ok(vault.set_mirror_folder(tmp + "OneDrive"))
	var r := vault.backup_now("manual", id)
	assert_ok(r)
	var copy := tmp + "OneDrive/Lantern/%s/%s" % [id, String(r.value).get_file()]
	assert_true(FileAccess.file_exists(copy), "copied to the mirror")
	assert_eq(FileAccess.get_file_as_bytes(copy), FileAccess.get_file_as_bytes(String(r.value)))
	var saved := JsonUtil.parse(FileAccess.get_file_as_string(tmp + "vault.json")).value as Dictionary
	assert_eq(saved["mirror_dir"], tmp + "OneDrive", "the setting is kept")
	# A mirror that went away (drive unplugged): the backup still happens, and the DM is told plainly.
	FileTree.remove(tmp + "OneDrive")
	var problems: Array[String] = []
	vault.problem.connect(func(m: String) -> void: problems.append(m))
	assert_ok(vault.backup_now("manual", id))
	assert_eq(problems.size(), 1)
	assert_has(problems[0], "mirror folder")
	assert_err(vault.set_mirror_folder(tmp + "nowhere"), &"missing")
