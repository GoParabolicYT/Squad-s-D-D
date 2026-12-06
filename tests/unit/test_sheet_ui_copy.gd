extends TestCase
## Phase 13 and 14 on the sheets: the hero's copy on this PC (keep, differences, restore for the DM and for
## the player, the keeper after every change, the award toast), the sheet's actions in the action tree, and
## a tooltip on every control of the sheet and the party screen.

var s: CharacterSession
var link: SheetLink
var wren := ""
var dorn := ""
var _motion: Variant = false


func before_each() -> void:
	_motion = Settings.get_value("access/reduce_motion")
	Settings.set_value("access/reduce_motion", true)
	s = CharacterSession.new("dm", CommandContext.DM)
	link = SheetLink.new()
	link.use_session(s)
	link.roller = func(req: Dictionary) -> Dictionary: return {"total": 10, "dice": [10], "kept": [10], "formula": String(req.get("formula", ""))}
	wren = Ids.make("chr_")
	dorn = Ids.make("chr_")
	assert_ok(s.send(CharacterModule.CREATE, {"record": _sample("wren_ashdown"), "new_id": wren, "owner": "ana"}))
	assert_ok(s.send(CharacterModule.CREATE, {"record": _sample("dorn_ironmantle"), "new_id": dorn, "owner": "ben"}))


func after_each() -> void:
	for cid: String in [wren, dorn]:
		_remove_dir(HeroLinks.library().dir + HeroCopy.library_id(cid))
	if link != null:
		link.roller = Callable()
		link.pilot = Callable()
	link = null
	s = null
	Settings.set_value("access/reduce_motion", _motion)


static func _sample(name: String) -> Dictionary:
	var f := FileAccess.open("res://ui/screens/sheet/data/samples/" + name + ".json", FileAccess.READ)
	var data: Variant = JSON.parse_string(f.get_as_text()) if f != null else null
	return ((data as Dictionary).get("record", {}) as Dictionary).duplicate(true) if data is Dictionary else {}


static func _remove_dir(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for sub: String in DirAccess.get_directories_at(path):
		_remove_dir(path + "/" + sub)
	for f: String in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path + "/" + f)
	DirAccess.remove_absolute(path)


func _player(who: String) -> SheetLink:
	var l := SheetLink.new()
	l.use_session(s)
	l.actor = who
	l.role = CommandContext.PLAYER
	l.sender = func(type: StringName, payload: Dictionary) -> Result: return s.send_as(who, CommandContext.PLAYER, type, payload)
	return l


func test_keep_and_read_back_a_copy() -> void:
	var r := HeroCopy.keep(s.record(wren), 1234)
	assert_ok(r, "kept")
	var latest := HeroCopy.latest(wren)
	assert_false(latest.is_empty(), "the copy reads back")
	assert_eq(int(latest["updated"]), 1234)
	var rec: Dictionary = latest["record"]
	assert_eq(String((rec["sheet"] as Dictionary).get("name", "")), "Wren Ashdown")
	assert_true((rec["meta"] as Dictionary).has("notes"), "the player's notes travel with it")
	assert_false((rec["meta"] as Dictionary).has("audit"), "not the audit trail")
	assert_ok(HeroCopy.keep(s.record(wren), 2000))
	assert_eq(int(HeroCopy.latest(wren)["version"]), 2, "every keep is a new version")
	assert_true(HeroCopy.library_id("hero_table_7").begins_with("chr_") and Ids.is_valid(HeroCopy.library_id("hero_table_7"), "chr_"), "any id gets a valid library id")
	assert_eq(HeroCopy.library_id("hero_table_7"), HeroCopy.library_id("hero_table_7"), "and the same one every time")


func test_dm_restores_from_the_copy_in_one_undoable_step() -> void:
	assert_ok(HeroCopy.keep(s.record(wren), 1000))
	assert_ok(s.send(CharacterModule.HP_DAMAGE, {"id": wren, "amount": 6}))
	assert_ok(s.send(CharacterModule.DM_EDIT, {"id": wren, "changes": {"sheet/details/age": "99"}, "reason": "test"}))
	var diffs := HeroCopy.differences(HeroCopy.latest(wren)["record"] as Dictionary, s.record(wren))
	assert_true(diffs.size() >= 2, "HP and age differ: %s" % [diffs])
	var r := HeroCopy.restore(link, wren)
	assert_ok(r, "restored")
	assert_eq(int(CharacterData.read(s.record(wren), "sheet/hp/current", 0)), 17, "HP back")
	assert_eq(String(CharacterData.read(s.record(wren), "sheet/details/age", "")), "24", "details back")
	link.undo()
	assert_eq(int(CharacterData.read(s.record(wren), "sheet/hp/current", 0)), 11, "one Undo takes the restore back")


func test_player_restore_leaves_the_dms_values_alone() -> void:
	assert_ok(HeroCopy.keep(s.record(wren), 1000))
	assert_ok(s.send(CharacterModule.HP_DAMAGE, {"id": wren, "amount": 6}))
	assert_ok(s.send(SheetCore.XP_AWARD, {"characters": [wren], "amount": 300, "reason": "after the copy"}))
	var changes := HeroCopy.restore_changes(HeroCopy.latest(wren)["record"] as Dictionary, s.record(wren), false)
	assert_false(changes.has("sheet/xp"), "a player's copy never sets XP")
	assert_false(changes.has("sheet/xp_log"), "or the award history")
	assert_true(changes.has("sheet/hp"), "but HP comes back")
	var ana := _player("ana")
	var r := HeroCopy.restore(ana, wren)
	assert_ok(r, "the player's restore went through")
	assert_eq(int(CharacterData.read(s.record(wren), "sheet/hp/current", 0)), 17)
	assert_eq(int(CharacterData.read(s.record(wren), "sheet/xp", 0)), 2650, "the DM's award stays")
	ana.sender = Callable()


func test_restore_without_a_copy_says_so() -> void:
	var r := HeroCopy.restore(link, dorn)
	assert_false(r.ok)
	assert_eq(r.code, &"no_copy")


func test_keeper_keeps_a_copy_after_every_change_and_toasts_awards() -> void:
	var keeper := HeroCopyKeeper.new(s.store, "ana")
	var kept: Array[String] = []
	var awards: Array[int] = []
	keeper.kept.connect(func(cid: String, _v: int) -> void: kept.append(cid))
	keeper.awarded.connect(func(_cid: String, amount: int, _why: String) -> void: awards.append(amount))
	keeper.announce_awards = false
	tree.root.add_child(keeper)
	await tree.create_timer(HeroCopyKeeper.DELAY + 0.4).timeout
	assert_true(kept.has(wren), "a first copy when the seat is taken")
	assert_false(kept.has(dorn), "only Ana's own heroes")
	var v1 := int(HeroCopy.latest(wren)["version"])
	assert_ok(s.send(CharacterModule.HP_DAMAGE, {"id": wren, "amount": 2}))
	assert_ok(s.send(SheetCore.XP_AWARD, {"characters": [wren], "amount": 150, "reason": "test"}))
	assert_true(awards.size() == 1 and awards[0] == 150, "the award is announced: %s" % [awards])
	await tree.create_timer(HeroCopyKeeper.DELAY + 0.4).timeout
	var latest := HeroCopy.latest(wren)
	assert_eq(int(latest["version"]), v1 + 1, "one new copy for the burst of changes")
	assert_eq(int((latest["record"]["sheet"] as Dictionary).get("xp", 0)), 2500, "with the new XP")
	keeper.queue_free()
	await wait_frames(2)


func test_sheet_actions_are_in_the_action_tree() -> void:
	await wait_frames(1)
	var orphans := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var scr := CharacterSheetScreen.new()
	scr.params = {"id": wren, "link": _player("ana")}
	tree.root.add_child(scr)
	scr.on_enter()
	await wait_frames(2)
	var c := Actions.catalog()
	for path: String in ["My hero/Keep a copy of my hero", "My hero/Restore my hero", "My hero/My XP and awards", "Party/Award XP to this hero", "Party/Level up this hero"]:
		assert_true(c.has(path), path)
	(c.find("My hero/Keep a copy of my hero")["call"] as Callable).call()
	assert_false(HeroCopy.latest(wren).is_empty(), "the action keeps a copy")
	(c.find("My hero/My XP and awards")["call"] as Callable).call()
	assert_eq(scr.view.current_tab, "xp")
	scr.view.link.sender = Callable()
	scr.on_exit()
	scr.queue_free()
	await wait_frames(2)
	var party := CharactersScreen.new()
	party.params = {"link": link}
	tree.root.add_child(party)
	party.on_enter()
	await wait_frames(2)
	for path2: String in ["Party/Short rest (selected or everyone)", "Party/Long rest (selected or everyone)", "Party/Grant a milestone level"]:
		assert_true(c.has(path2), path2)
	party.on_exit()
	party.queue_free()
	await wait_frames(2)
	# A player's XP tab once left its empty actions row behind (an orphan HBoxContainer at exit).
	assert_eq(int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)), orphans, "no orphan nodes left behind")


func test_latest_award_shows_on_the_sheet() -> void:
	assert_ok(s.send(SheetCore.XP_AWARD, {"characters": [wren], "amount": 450, "reason": "Cleared the crypt"}))
	var scr := CharacterSheetScreen.new()
	scr.params = {"id": wren, "link": link}
	tree.root.add_child(scr)
	scr.on_enter()
	await wait_frames(2)
	assert_true(scr.view._award_line.visible)
	assert_true(scr.view._award_line.text.contains("+450 XP") and scr.view._award_line.text.contains("Cleared the crypt"), scr.view._award_line.text)
	assert_true(scr.view._xp.tooltip_text.contains("Latest award"), "and in the bar's tooltip")
	scr.on_exit()
	scr.queue_free()
	await wait_frames(2)


## Every control a person can use on the sheet (every tab) and the party screen explains itself.
func test_every_control_has_a_tooltip() -> void:
	var missing: Array[String] = []
	var scr := CharacterSheetScreen.new()
	scr.params = {"id": wren, "link": link}
	tree.root.add_child(scr)
	scr.on_enter()
	await wait_frames(2)
	for t: Variant in SheetKit.layout().get("tabs", []):
		scr.view.show_tab(String((t as Dictionary)["id"]))
		await wait_frames(1)
		_audit(scr.view, String((t as Dictionary)["id"]), missing)
	scr.on_exit()
	scr.queue_free()
	await wait_frames(2)
	var party := CharactersScreen.new()
	party.params = {"link": link}
	tree.root.add_child(party)
	party.on_enter()
	await wait_frames(2)
	_audit(party._grid.get_parent(), "party", missing)
	_audit(party._award.get_parent(), "toolbar", missing)
	party.on_exit()
	party.queue_free()
	await wait_frames(2)
	assert_eq(missing.size(), 0, "controls without a tooltip: %s" % ", ".join(missing.slice(0, 40)))


static func _audit(root: Node, where: String, out: Array[String]) -> void:
	for n: Node in root.find_children("*", "Control", true, false):
		var c := n as Control
		if not c.is_visible_in_tree():
			continue
		if not (c is BaseButton or c is LineEdit or c is TextEdit or c is Range):
			continue
		if c is ScrollBar:
			continue
		if not c.tooltip_text.strip_edges().is_empty():
			continue
		var p := c.get_parent() as Control
		if p != null and (p is SheetValue or p is StatButton) and not p.tooltip_text.is_empty():
			continue
		var label := ""
		if c is Button:
			label = (c as Button).text
		elif c is LineEdit:
			label = (c as LineEdit).placeholder_text
		out.append("%s:%s'%s'" % [where, c.get_class(), label.left(24)])
