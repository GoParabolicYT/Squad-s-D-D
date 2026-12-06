extends VaultTestCase
## Phase 2.8: every past save format keeps loading. tests/fixtures/saves/<name>/ holds a campaign saved by
## that version of Lantern, and <name>.expected.json what it must load as. Never edit a fixture: when the
## format changes, add a migration step (core/save/save_migrations.gd) and a new fixture beside the old.
##
## To make a fixture for the current format: run the tests with `-- --make-fixture` in a mirror, then copy
## tests/fixtures/saves/ back.

const FIXTURES := "res://tests/fixtures/saves/"
const V1 := "v1_basic"


func fixture_copy(fixture_name: String) -> String:
	var dir := tmp + "campaigns/" + fixture_name + "/"
	assert_ok(FileTree.copy(FIXTURES + fixture_name, dir), "copy the fixture")
	return dir


func expected(fixture_name: String) -> Dictionary:
	var r := JsonUtil.parse_object(FileAccess.get_file_as_string(FIXTURES + fixture_name + ".expected.json"))
	assert_ok(r, "the fixture's expectations")
	return r.value if r.ok else {}


func test_the_v1_fixture_still_loads() -> void:
	var want := expected(V1)
	var dir := fixture_copy(V1)
	var s := CampaignSession.new(dir, Modules.registry())
	var r := s.open()
	assert_ok(r)
	var t: Dictionary = r.value
	assert_eq(t["last_seq"], want["current_seq"])
	assert_eq(CounterModule.value(t["state"]), want["current_counter"])
	assert_eq(String((t["report"] as Dictionary)["message"]), "", "a clean save opens without recovery")
	assert_eq(s.timeline.branch_info(s.branch)["name"], want["branch_name"])
	assert_eq(s.timeline.checkpoints()[0]["name"], want["checkpoint"])
	var main := s.timeline.state_at(CampaignLayout.MAIN, int(want["main_seq"]))
	assert_ok(main)
	assert_eq(CounterModule.value((main.value as Dictionary)["state"]), want["main_counter"])
	assert_eq(s.timeline.sessions().size(), int(want["sessions"]) + 1, "its sessions, plus this one")
	s.abandon()


func test_a_migration_chain_upgrades_an_old_save() -> void:
	var want := expected(V1)
	var dir := fixture_copy(V1)
	var migs := SaveMigrations.new()
	migs.current = 3
	migs.add_step("manifest", 1, func(m: Dictionary) -> Dictionary:
		m["name"] = String(m["name"]) + " (v2)"
		return m)
	migs.add_step("event", 1, func(e: Dictionary) -> Dictionary:  # v2 renamed the event and its field
		if String(e["type"]) == "demo.counter.changed":
			e["type"] = "test.counter.moved"
			e["payload"] = {"steps": int((e["payload"] as Dictionary).get("by", 0))}
		return e)
	migs.add_step("event", 2, func(e: Dictionary) -> Result:  # v3 renamed the field again
		if String(e["type"]) == "test.counter.moved":
			e["payload"] = {"delta": int((e["payload"] as Dictionary)["steps"])}
		return Result.success(e))
	migs.add_step("state", 2, func(state: Dictionary) -> Dictionary:
		state["upgraded"] = true
		return state)
	var reg := Modules.registry()
	reg.event(&"test.counter.moved", func(state: Dictionary, e: GameEvent) -> PackedStringArray:
		var demo: Dictionary = state.get_or_add("demo", {})
		demo["counter"] = int(demo.get("counter", 0)) + int(e.payload["delta"])
		return PackedStringArray(["demo/counter"]))
	var s := CampaignSession.new(dir, reg, migs)
	var r := s.open()
	assert_ok(r)
	var t: Dictionary = r.value
	assert_eq(t["last_seq"], want["current_seq"])
	assert_eq(CounterModule.value(t["state"]), want["current_counter"], "events upgraded through v2 and v3 replay to the same table")
	assert_true(bool((t["state"] as Dictionary).get("upgraded", false)), "the snapshot's state was upgraded")
	assert_eq(s.manifest["schema_version"], 3)
	var on_disk := JsonUtil.parse(FileAccess.get_file_as_string(dir + "campaign.json")).value as Dictionary
	assert_eq(on_disk["schema_version"], 3, "small files are rewritten in the new format")
	assert_has(String(on_disk["name"]), "(v2)")
	var kept := DirAccess.get_directories_at(dir + "backups/")
	assert_eq(kept.size(), 1, "the originals were copied first")
	var original := JsonUtil.parse(FileAccess.get_file_as_string(dir + "backups/" + kept[0] + "/campaign.json")).value as Dictionary
	assert_eq(original["schema_version"], 1)
	# New actions go into a new journal file in the new format.
	var store := attached_store(s, t)
	assert_ok(add(store, 1))
	var newest: Dictionary = s.journal.segments().back()
	assert_eq(int(newest["first"]), int(want["current_seq"]) + 1)
	assert_has(FileAccess.get_file_as_string(String(newest["path"])), "\"schema_version\":3")
	s.abandon()


func test_a_save_from_a_newer_lantern_is_refused_untouched() -> void:
	var dir := fixture_copy(V1)
	var m := JsonUtil.parse(FileAccess.get_file_as_string(dir + "campaign.json")).value as Dictionary
	m["schema_version"] = 99
	assert_ok(AtomicWriter.write_json(dir + "campaign.json", m))
	var before := FileTree.files(dir)
	var bytes := FileAccess.get_file_as_bytes(dir + "campaign.json")
	var r := CampaignSession.new(dir, Modules.registry()).open()
	assert_err(r, &"too_new")
	assert_has(r.message, "newer version of Lantern")
	assert_has(r.message, "Nothing was changed")
	assert_eq(FileAccess.get_file_as_bytes(dir + "campaign.json"), bytes)
	assert_eq(FileTree.files(dir), before, "no LOCK, nothing written")


func test_a_failing_step_changes_nothing() -> void:
	var dir := fixture_copy(V1)
	var migs := SaveMigrations.new()
	migs.current = 2
	migs.add_step("manifest", 1, func(_m: Dictionary) -> Result: return Result.fail(&"nope", "the ruleset isn't known."))
	var bytes := FileAccess.get_file_as_bytes(dir + "campaign.json")
	var r := CampaignSession.new(dir, Modules.registry(), migs).open()
	assert_err(r, &"upgrade_failed")
	assert_has(r.message, "ruleset isn't known")
	assert_eq(FileAccess.get_file_as_bytes(dir + "campaign.json"), bytes)


func test_steps_run_in_order_and_skip_kinds_without_changes() -> void:
	var migs := SaveMigrations.new()
	migs.current = 4
	var trail: Array[int] = []
	migs.add_step("manifest", 1, func(m: Dictionary) -> Dictionary:
		trail.append(1)
		return m)
	migs.add_step("manifest", 3, func(m: Dictionary) -> Dictionary:
		trail.append(3)
		return m)
	var r := migs.upgrade("manifest", {"schema_version": 1})
	assert_ok(r)
	assert_eq(trail, [1, 3] as Array[int])
	assert_eq((r.value as Dictionary)["schema_version"], 4)
	assert_err(migs.upgrade("manifest", {"schema_version": 0}), &"unknown_version")


## Run with `-- --make-fixture`: writes tests/fixtures/saves/v1_basic/ (in the project folder it runs in).
func test_make_v1_fixture() -> void:
	if not OS.get_cmdline_user_args().has("--make-fixture"):
		return
	var out := ProjectSettings.globalize_path(FIXTURES + V1) + "/"
	FileTree.remove(out)
	var lib := CampaignLibrary.new(tmp + "campaigns/")
	var id := String(lib.create("Fixture campaign", "2014", Modules.initial_state(), 1_764_950_000_000).value)
	var dir := lib.folder(id)
	var clock := func() -> int: return 1_764_950_100_000
	var s := CampaignSession.new(dir, Modules.registry())
	s.snapshot_every = 5
	s.per_segment = 8
	s.clock = clock
	var store := attached_store(s, s.open().value)
	var main_values: Array[int] = [0]
	for i in range(18):
		assert_ok(add(store, step_amount(i, counter(store.state))))
		main_values.append(counter(store.state))
		if i == 9:
			assert_ok(s.add_checkpoint("Before the bridge", store.state))
	assert_ok(s.close(store.state))
	release_stores()
	assert_ok(s.timeline.restore_as_branch(CampaignLayout.MAIN, 7, "Second try", 1_764_950_200_000))
	var s2 := CampaignSession.new(dir, Modules.registry())
	s2.snapshot_every = 5
	s2.per_segment = 8
	s2.clock = clock
	var store2 := attached_store(s2, s2.open().value)
	for i in range(4):
		assert_ok(add(store2, 2))
	assert_ok(s2.close(store2.state))
	assert_ok(FileTree.copy(dir, out, func(rel: String) -> bool: return rel.begins_with("backups/")))
	DirAccess.make_dir_recursive_absolute(out + "backups")
	var want := {"current_seq": store2.last_seq, "current_counter": counter(store2.state), "main_seq": 18, "main_counter": main_values[18],
		"branch_name": "Second try", "checkpoint": "Before the bridge", "sessions": 2}
	assert_ok(AtomicWriter.write_json(ProjectSettings.globalize_path(FIXTURES + V1 + ".expected.json"), want))
	print("    wrote the v1 fixture: %s" % JSON.stringify(want))
