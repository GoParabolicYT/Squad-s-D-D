extends VaultTestCase
## The Vault autoload: the campaign library, and the write-ahead hook into the host's StateStore.

var vault: VaultService


func before_each() -> void:
	super()
	vault = VaultService.new()
	vault.configure(tmp + "campaigns/", tmp + "characters/", tmp + "vault.json")


func after_each() -> void:
	vault.close_campaign()
	vault.free()
	super()


func host_store(id: String) -> StateStore:
	var r := vault.open_campaign(id)
	assert_ok(r)
	var store := StateStore.new(vault.registry, Modules.initial_state())
	assert_ok(store.load_snapshot(r.value))
	assert_ok(vault.attach(store))
	return store


func test_events_are_on_disk_before_anyone_sees_them() -> void:
	var id := String(vault.create_campaign("Write-ahead").value)
	var store := host_store(id)
	# HostSession broadcasts from events_applied. At that moment the journal must already hold the events.
	var on_disk_when_broadcast: Array[int] = []
	store.events_applied.connect(func(applied: Array[GameEvent]) -> void:
		var sc := Journal.new(vault.session.layout.journal_dir(CampaignLayout.MAIN)).scan(0, HashChain.GENESIS)
		on_disk_when_broadcast.append(int(sc["last_seq"]) - applied.back().seq))
	assert_ok(add(store, 4))
	assert_ok(add(store, 5))
	assert_eq(on_disk_when_broadcast, [0, 0] as Array[int], "every broadcast event was already journaled")
	for c: Dictionary in store.events_applied.get_connections():
		store.events_applied.disconnect(c["callable"] as Callable)


func test_if_saving_fails_nothing_is_applied_or_sent() -> void:
	var id := String(vault.create_campaign("Refused").value)
	var store := host_store(id)
	var sent := [0]
	store.events_applied.connect(func(_a: Array[GameEvent]) -> void: sent[0] += 1)
	vault.session.journal._broken = "The disk is full."
	var r := add(store, 3)
	assert_err(r, &"not_saved")
	assert_has(r.message, "couldn't be saved first")
	assert_eq(counter(store.state), 0, "the state didn't change")
	assert_eq(sent[0], 0, "nothing was broadcast")
	for c: Dictionary in store.events_applied.get_connections():
		store.events_applied.disconnect(c["callable"] as Callable)


func test_attach_refuses_a_store_that_wasnt_loaded() -> void:
	var id := String(vault.create_campaign("Mismatch").value)
	var store := host_store(id)
	assert_ok(add(store, 1))
	vault.close_campaign()
	assert_ok(vault.open_campaign(id))
	var fresh := StateStore.new(vault.registry, Modules.initial_state())
	assert_err(vault.attach(fresh), &"out_of_step")


func test_detaching_before_closing_keeps_the_latest_table() -> void:
	# NetService.stop() detaches the host's store; the campaign may be closed afterwards.
	var id := String(vault.create_campaign("Detach first").value)
	var store := host_store(id)
	for i in range(7):
		assert_ok(add(store, 2))
	vault.detach()
	assert_eq(vault.current_seq(), 7)
	assert_eq(counter(vault.current_state()), 14)
	assert_ok(vault.close_campaign())
	var again := vault.open_campaign(id)
	assert_ok(again)
	assert_eq(counter((again.value as Dictionary)["state"] as Dictionary), 14)
	assert_eq(int((again.value as Dictionary)["last_seq"]), 7)
	# and a state from another point is never saved under the journal's action number
	var refused := vault.session.snapshot_now({"demo": {"counter": -1}}, 3)
	assert_err(refused, &"out_of_step")


func test_the_campaign_library() -> void:
	var a := vault.create_campaign("  The Lost Mine  ")
	assert_ok(a)
	var id := String(a.value)
	var store := host_store(id)
	assert_ok(add(store, 7))
	assert_ok(vault.close_campaign())
	var list := vault.list_campaigns()
	assert_eq(list.size(), 1)
	var row: Dictionary = list[0]
	assert_eq(row["name"], "The Lost Mine")
	assert_eq(row["ruleset"], "2014")
	assert_true(int(row["last_played"]) > 0)
	assert_true(int(row["size"]) > 0)
	assert_eq(row["backups"], 1, "the session-end backup")
	assert_eq(row["problem"], "")
	var dup := vault.duplicate_campaign(id)
	assert_ok(dup)
	assert_eq(vault.library.describe(String(dup.value))["name"], "The Lost Mine (copy)")
	assert_eq(counter((vault.open_campaign(String(dup.value)).value as Dictionary)["state"]), 7)
	vault.close_campaign()
	var gone := vault.delete_campaign(id)
	assert_ok(gone)
	assert_eq(vault.list_campaigns().size(), 1)
	assert_ok(vault.undelete_campaign(String(gone.value)), "Undo")
	assert_eq(vault.list_campaigns().size(), 2)
	assert_ok(vault.export_campaign(id, tmp + "exports/mine"))
	assert_true(FileAccess.file_exists(tmp + "exports/mine.lantern"))
	assert_ok(vault.import_campaign(tmp + "exports/mine.lantern"))
	assert_eq(vault.list_campaigns().size(), 3)


func test_an_open_campaign_cant_be_deleted() -> void:
	var id := String(vault.create_campaign("Busy").value)
	assert_ok(vault.open_campaign(id))
	assert_err(vault.delete_campaign(id), &"open")


func test_restoring_while_open_moves_the_table() -> void:
	var id := String(vault.create_campaign("Rewind").value)
	var store := host_store(id)
	for i in range(10):
		assert_ok(add(store, 1))
	var replaced: Array[int] = []
	vault.table_replaced.connect(func(t: Dictionary) -> void: replaced.append(int(t["last_seq"])))
	var r := vault.restore(id, CampaignLayout.MAIN, 4, "Before the fall")
	assert_ok(r)
	assert_eq(replaced, [4] as Array[int])
	assert_eq(store.last_seq, 4, "the attached store was reloaded")
	assert_eq(counter(store.state), 4)
	assert_ok(add(store, 10))
	assert_eq(vault.session.last_seq(), 5, "and it still saves, on the new timeline")
	assert_eq(vault.position(id)["branch"], String(r.value))
	assert_ok(vault.switch_branch(id, CampaignLayout.MAIN))
	assert_eq(store.last_seq, 10, "switching back brings the old timeline back whole")
	var cp := vault.add_checkpoint(id, CampaignLayout.MAIN, 10, "Now")
	assert_ok(cp)
	assert_ok(vault.rename_checkpoint(id, String((cp.value as Dictionary)["id"]), "Right now"))
	assert_eq(vault.timeline(id).checkpoints()[0]["name"], "Right now")
	assert_eq(vault.describe_event(vault.timeline(id).events(CampaignLayout.MAIN, 0, 1)[0]), "Added 1 to the counter")


func test_recovery_message_after_a_crash() -> void:
	var id := String(vault.create_campaign("Crashy").value)
	var store := host_store(id)
	assert_ok(add(store, 2))
	vault.session.abandon()  # the app dies
	vault.session = null
	vault.detach()
	var reports: Array[String] = []
	vault.campaign_opened.connect(func(_id: String, report: Dictionary) -> void: reports.append(String(report["message"])))
	assert_ok(vault.open_campaign(id))
	assert_eq(reports, ["Recovered your session: 0 actions lost."] as Array[String])
