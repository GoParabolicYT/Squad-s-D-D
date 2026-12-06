extends VaultTestCase
## Phase 2.5 and 2.9: checkpoints, previewing any point, and restoring as a branch that never deletes
## history.

var values: Array[int] = [0]


func before_each() -> void:
	super()
	values = [0]


func played(dir: String, count: int, every: int = 10) -> CampaignSession:
	var s := session_for(dir, every, 15)
	var store := attached_store(s, s.open().value)
	for i in range(count):
		assert_ok(add(store, step_amount(i, counter(store.state))))
		values.append(counter(store.state))
	assert_ok(s.close(store.state))
	return s


func test_any_point_can_be_previewed_exactly() -> void:
	var dir := new_campaign()
	var s := played(dir, 47)
	for seq: int in [0, 1, 9, 10, 11, 23, 30, 46, 47]:
		var r := s.timeline.state_at(CampaignLayout.MAIN, seq)
		assert_ok(r, "#%d" % seq)
		assert_eq(counter((r.value as Dictionary)["state"]), values[seq], "the table at #%d" % seq)
	assert_err(s.timeline.state_at(CampaignLayout.MAIN, 48), &"not_in_timeline")
	var evs := s.timeline.events(CampaignLayout.MAIN, 5, 12)
	assert_eq(evs.size(), 7)
	assert_eq(int(evs[0]["seq"]), 6)


func test_restoring_makes_a_branch_and_keeps_everything() -> void:
	var dir := new_campaign()
	var s := played(dir, 30)
	var tl := s.timeline
	var r := tl.restore_as_branch(CampaignLayout.MAIN, 12, "Before the vault door", 7_000)
	assert_ok(r)
	var branch := String(r.value)
	assert_true(Ids.is_valid(branch, "br_"))
	# Opening now lands on the restored point, on the new timeline.
	var s2 := session_for(dir, 10, 15)
	var opened := s2.open()
	assert_ok(opened)
	var t: Dictionary = opened.value
	assert_eq(s2.branch, branch)
	assert_eq(t["last_seq"], 12)
	assert_eq(counter(t["state"]), values[12])
	var store := attached_store(s2, t)
	assert_ok(add(store, 5))
	assert_ok(add(store, -2))
	assert_eq(store.last_seq, 14, "the new timeline numbers on from the restored point")
	assert_ok(s2.close(store.state))
	# The old timeline is untouched and still reachable.
	assert_eq(counter((tl.state_at(CampaignLayout.MAIN, 30).value as Dictionary)["state"]), values[30])
	assert_eq(counter((tl.state_at(branch, 14).value as Dictionary)["state"]), values[12] + 3)
	assert_eq(counter((tl.state_at(branch, 5).value as Dictionary)["state"]), values[5], "before the split, a branch shares its parent's history")
	var lineage := tl.events(branch, 10, 14)
	assert_eq(lineage.size(), 4)
	assert_eq(int(lineage[1]["seq"]), 12)
	assert_eq(int((lineage[2]["payload"] as Dictionary)["by"]), 5)
	assert_ok(tl.switch_to(CampaignLayout.MAIN))
	var back := session_for(dir, 10, 15).open()
	assert_eq((back.value as Dictionary)["last_seq"], 30, "switching back finds the old timeline whole")
	assert_eq(tl.branches().size(), 2)


func test_a_branch_rebuilds_from_its_parent_if_its_snapshots_are_lost() -> void:
	var dir := new_campaign()
	var s := played(dir, 25)
	var branch := String(s.timeline.restore_as_branch(CampaignLayout.MAIN, 20, "Try again", 1).value)
	FileTree.remove(dir + "branches/%s/snapshots/" % branch)
	var r := session_for(dir).open()
	assert_ok(r)
	assert_eq((r.value as Dictionary)["last_seq"], 20)
	assert_eq(counter((r.value as Dictionary)["state"]), values[20])


func test_a_branch_of_a_branch() -> void:
	var dir := new_campaign()
	var s := played(dir, 20)
	var b1 := String(s.timeline.restore_as_branch(CampaignLayout.MAIN, 15, "First try", 1).value)
	var s1 := session_for(dir, 10, 15)
	var store := attached_store(s1, s1.open().value)
	for i in range(6):
		assert_ok(add(store, 1))
	assert_ok(s1.close(store.state))
	var b2 := String(s.timeline.restore_as_branch(b1, 18, "Second try", 2).value)
	var r := session_for(dir).open()
	assert_eq((r.value as Dictionary)["last_seq"], 18)
	assert_eq(counter((r.value as Dictionary)["state"]), values[15] + 3)
	assert_eq(s.timeline.lineage(b2).size(), 3)


func test_checkpoints_are_named_bookmarks() -> void:
	var dir := new_campaign()
	var s := session_for(dir, 100, 15)
	var store := attached_store(s, s.open().value)
	for i in range(8):
		assert_ok(add(store, 1))
	var c := s.add_checkpoint("  Before   the boss  ", store.state)
	assert_ok(c)
	assert_eq((c.value as Dictionary)["name"], "Before the boss")
	assert_eq((c.value as Dictionary)["seq"], 8)
	assert_true(s.snapshots.seqs().has(8), "a checkpoint keeps a snapshot for quick previews")
	for i in range(4):
		assert_ok(add(store, 1))
	assert_ok(s.close(store.state))
	var tl := s.timeline
	var id := String((c.value as Dictionary)["id"])
	assert_ok(tl.rename_checkpoint(id, "Before the dragon"))
	assert_eq(tl.checkpoints()[0]["name"], "Before the dragon")
	assert_ok(tl.add_checkpoint(CampaignLayout.MAIN, 3, "An earlier moment", 1))
	var items := tl.summary(CampaignLayout.MAIN, 12)
	var kinds: Array[String] = []
	for item in items:
		kinds.append(String(item["type"]))
	assert_eq(kinds, ["session", "checkpoint", "checkpoint"] as Array[String])
	assert_eq(int(items[0]["to"]), 12)
	assert_ok(tl.remove_checkpoint(id))
	assert_eq(tl.checkpoints().size(), 1)
	assert_eq(counter((tl.state_at(CampaignLayout.MAIN, 8).value as Dictionary)["state"]), 8, "removing a bookmark keeps the history")
