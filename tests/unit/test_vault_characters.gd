extends VaultTestCase
## Phase 2.11: players keep their own character copies; on joining, the host's copy wins and every
## difference is shown side by side.


func sheet(level: int, hp: int) -> Dictionary:
	return {"class": "Fighter", "level": level, "hp": {"max": hp, "current": hp}, "items": ["sword", "rope"]}


func test_saves_are_versioned_and_old_versions_kept() -> void:
	var lib := CharacterLibrary.new(tmp + "characters/")
	var first := lib.save("", "Ayla", sheet(3, 28), 1)
	assert_ok(first)
	var id := String((first.value as Dictionary)["id"])
	assert_true(Ids.is_valid(id, "chr_"))
	assert_eq((first.value as Dictionary)["version"], 1)
	var second := lib.save(id, "Ayla", sheet(4, 36), 2)
	assert_eq((second.value as Dictionary)["version"], 2)
	assert_true(FileAccess.file_exists(tmp + "characters/%s/history/v1.json" % id), "the old version is kept")
	var loaded := lib.load_character(id)
	assert_ok(loaded)
	assert_eq(((loaded.value as Dictionary)["data"] as Dictionary)["level"], 4)
	assert_eq(lib.list().size(), 1)


func test_matching_copies_reconcile_quietly() -> void:
	var local := {"name": "Ayla", "version": 3, "data": sheet(3, 28)}
	var host := {"name": "Ayla", "version": 3, "data": sheet(3, 28)}
	var r := CharacterLibrary.reconcile(local, host)
	assert_true(bool(r["same"]))
	assert_eq((r["mismatches"] as Array).size(), 0)
	assert_eq(CharacterLibrary.fingerprint(sheet(3, 28)), CharacterLibrary.fingerprint(sheet(3, 28)))


func test_the_host_wins_and_differences_are_listed() -> void:
	var local := {"name": "Ayla", "version": 5, "data": sheet(4, 36)}
	var host := {"name": "Ayla", "version": 4, "data": sheet(3, 28)}
	var r := CharacterLibrary.reconcile(local, host)
	assert_false(bool(r["same"]))
	assert_eq(r["use"], "host", "the table's copy is used in session")
	assert_true(bool(r["local_newer"]))
	assert_has(String(r["message"]), "Your copy of Ayla is newer (version 5; the table has 4)")
	var paths: Array[String] = []
	for m: Dictionary in r["mismatches"]:
		paths.append(String(m["path"]))
	assert_eq(paths, ["hp/current", "hp/max", "level"] as Array[String])
	var level: Dictionary = (r["mismatches"] as Array)[2]
	assert_eq(level["local"], 4)
	assert_eq(level["host"], 3)


func test_taking_the_hosts_copy_keeps_your_old_one() -> void:
	var lib := CharacterLibrary.new(tmp + "characters/")
	var mine: Dictionary = lib.save("", "Brom", sheet(5, 40), 1).value
	var id := String(mine["id"])
	var host := {"id": id, "name": "Brom", "version": 9, "data": sheet(5, 33)}
	assert_ok(lib.adopt_host_copy(host, 2))
	var now: Dictionary = lib.load_character(id).value
	assert_eq(((now["data"] as Dictionary)["hp"] as Dictionary)["max"], 33)
	var old := JsonUtil.parse(FileAccess.get_file_as_string(tmp + "characters/%s/history/v1.json" % id)).value as Dictionary
	assert_eq(((old["data"] as Dictionary)["hp"] as Dictionary)["max"], 40, "nothing lost")
