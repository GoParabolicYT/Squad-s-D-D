extends VaultTestCase
## Every file the Vault writes matches its documented schema (core/save/schemas/), so the formats other
## helpers and future versions rely on can't drift from what's on disk.

var vault: VaultService


func before_each() -> void:
	super()
	vault = VaultService.new()
	vault.configure(tmp + "campaigns/", tmp + "characters/", tmp + "vault.json")


func after_each() -> void:
	vault.close_campaign()
	vault.free()
	super()


func fits(data: Variant, schema: String, what: String) -> void:
	assert_eq(JsonSchema.check_file(data, schema), PackedStringArray(), what)


func json(path: String) -> Variant:
	return JsonUtil.parse(FileAccess.get_file_as_string(path)).value


func test_every_file_matches_its_schema() -> void:
	var id := String(vault.create_campaign("Schema check").value)
	var store := StateStore.new(vault.registry, Modules.initial_state())
	assert_ok(store.load_snapshot(vault.open_campaign(id).value))
	assert_ok(vault.attach(store))
	for i in range(12):
		assert_ok(add(store, 1))
	assert_ok(store.dispatch(Command.create(StateStore.UNDO), CommandContext.new("dm", CommandContext.DM, 1)))
	var dir := vault.library.folder(id)
	fits(json(dir + "LOCK"), "lock", "LOCK")
	assert_ok(vault.add_checkpoint(id, CampaignLayout.MAIN, store.last_seq, "Before the vault door"))
	assert_ok(vault.restore(id, CampaignLayout.MAIN, 5, "Second try"))
	assert_ok(add(store, 2))
	assert_ok(vault.set_backup_policy(30, 10))
	assert_ok(vault.close_campaign())
	fits(json(dir + "campaign.json"), "campaign_manifest", "campaign.json")
	fits(json(dir + "genesis.json"), "genesis", "genesis.json")
	fits(json(dir + "branches.json"), "branches", "branches.json")
	fits(json(dir + "checkpoints.json"), "checkpoints", "checkpoints.json")
	fits(json(dir + "sessions.json"), "sessions", "sessions.json")
	fits(json(tmp + "vault.json"), "backup_policy", "vault.json")
	var lines := 0
	var headers := 0
	var snaps := 0
	for rel in FileTree.files(dir):
		if rel.ends_with(".jsonl"):
			var text := FileAccess.get_file_as_string(dir + rel).split("\n", false)
			fits(JsonUtil.parse(text[0]).value, "journal_segment_header", rel + " header")
			headers += 1
			for i in range(1, text.size()):
				fits(JsonUtil.parse(text[i]).value, "journal_line", "%s line %d" % [rel, i + 1])
				lines += 1
		elif rel.ends_with(".json.zst"):
			var decoded := SnapshotStore.decode(FileAccess.get_file_as_bytes(dir + rel))
			assert_ok(decoded, rel)
			var header: Dictionary = (decoded.value as Dictionary)["header"]
			var bytes := FileAccess.get_file_as_bytes(dir + rel)
			fits(JsonUtil.parse(bytes.slice(0, bytes.find(10)).get_string_from_utf8()).value, "snapshot_header", rel)
			assert_eq(header["kind"], "lantern.snapshot")
			snaps += 1
	assert_true(lines >= 14 and headers >= 2 and snaps >= 3, "checked %d lines, %d headers, %d snapshots" % [lines, headers, snaps])
	var backup := String(vault.backups(id)[0]["path"])
	var zr := ZIPReader.new()
	assert_eq(zr.open(backup), OK)
	fits(JsonUtil.parse(zr.read_file("lantern_bundle.json").get_string_from_utf8()).value, "bundle_manifest", "lantern_bundle.json")
	zr.close()
	var who: Dictionary = vault.characters.save("", "Ayla", {"level": 3}, 5).value
	fits(json(tmp + "characters/%s/character.json" % String(who["id"])), "character", "character.json")
	fits(json(VaultDefaults.PATH), "vault_defaults", "vault_defaults.json")


func test_the_checker_catches_mistakes() -> void:
	var m := CampaignManifest.make(Ids.make("cmp_"), "Fine", "2014", 1)
	fits(m, "campaign_manifest", "a good manifest")
	m["ruleset"] = "1999"
	m.erase("name")
	var problems := JsonSchema.check_file(m, "campaign_manifest")
	assert_eq(problems.size(), 2)
	assert_has(problems[0] + problems[1], "missing \"name\"")
	assert_has(problems[0] + problems[1], "\"1999\" isn't one of")


func test_defaults_are_loaded_from_the_json_file() -> void:
	assert_eq(VaultDefaults.number("backups", "keep"), 30)
	assert_eq(VaultDefaults.number("snapshots", "every_events"), 1000)
	assert_eq(VaultDefaults.number("bundle_limits", "max_depth"), 12)
	var merged := VaultDefaults.merge(VaultDefaults.BUILT_IN, {"backups": {"keep": 0, "every_minutes": "often"}, "snapshots": {"every_events": 500}})
	assert_eq((merged["backups"] as Dictionary)["keep"], 30, "nonsense falls back to the built-in value")
	assert_eq((merged["backups"] as Dictionary)["every_minutes"], 60)
	assert_eq((merged["snapshots"] as Dictionary)["every_events"], 500)
