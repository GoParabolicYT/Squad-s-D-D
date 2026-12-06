extends TestCase
## XP on the sheets: the bar's maths at the 2014 thresholds (0 / 300 / 900 / 2,700 / 6,500 ... level 20),
## "ready to level" by XP and by milestone, the award history, and the DM's award dialog and party toolbar
## (one character.xp.award per award, with the amount, reason and split).

var s: CharacterSession
var link: SheetLink
var wren := ""
var dorn := ""
var sent: Array[Dictionary] = []


func before_each() -> void:
	s = CharacterSession.new("dm", CommandContext.DM)
	s.clock = func() -> int: return 5000
	link = SheetLink.new()
	link.use_session(s)
	sent = []
	link.sender = func(type: StringName, payload: Dictionary) -> Result:
		sent.append({"type": String(type), "payload": payload})
		return s.send(type, payload)
	wren = Ids.make("chr_")
	dorn = Ids.make("chr_")
	assert_ok(s.send(CharacterModule.CREATE, {"record": _sample("wren_ashdown"), "new_id": wren, "owner": "ana"}))
	assert_ok(s.send(CharacterModule.CREATE, {"record": _sample("dorn_ironmantle"), "new_id": dorn, "owner": "ben"}))


func after_each() -> void:
	if link != null:
		link.sender = Callable()
	link = null
	s = null


static func _sample(name: String) -> Dictionary:
	var f := FileAccess.open("res://ui/screens/sheet/data/samples/" + name + ".json", FileAccess.READ)
	var data: Variant = JSON.parse_string(f.get_as_text()) if f != null else null
	return ((data as Dictionary).get("record", {}) as Dictionary).duplicate(true) if data is Dictionary else {}


func _last(type: StringName) -> Dictionary:
	for i in range(sent.size() - 1, -1, -1):
		if String(sent[i]["type"]) == String(type):
			return sent[i]
	return {}


func test_thresholds_at_level_one() -> void:
	var t := SheetCore.xp_track(0, 1)
	assert_eq(int(t["floor"]), 0)
	assert_eq(int(t["next"]), 300)
	assert_eq(int(t["to_next"]), 300)
	assert_almost(float(t["ratio"]), 0.0)
	assert_false(bool(t["ready"]))
	t = SheetCore.xp_track(299, 1)
	assert_false(bool(t["ready"]), "299 is not enough")
	assert_almost(float(t["ratio"]), 299.0 / 300.0, 0.0001)
	t = SheetCore.xp_track(300, 1)
	assert_true(bool(t["ready"]), "300 reaches level 2")
	assert_eq(int(t["reaches"]), 2)
	assert_almost(float(t["ratio"]), 1.0)


func test_thresholds_through_the_table() -> void:
	# [xp, level, floor, next, ready]
	for row: Array in [[900, 2, 300, 900, true], [899, 2, 300, 900, false], [2350, 3, 900, 2700, false], [2700, 3, 900, 2700, true],
			[6500, 4, 2700, 6500, true], [6500, 5, 6500, 14000, false], [14000, 5, 6500, 14000, true], [354999, 19, 305000, 355000, false]]:
		var t := SheetCore.xp_track(int(row[0]), int(row[1]))
		assert_eq(int(t["floor"]), int(row[2]), "floor at %s" % [row])
		assert_eq(int(t["next"]), int(row[3]), "next at %s" % [row])
		assert_eq(bool(t["ready"]), bool(row[4]), "ready at %s" % [row])
	var mid := SheetCore.xp_track(2350, 3)
	assert_eq(int(mid["into"]), 1450, "2,350 is 1,450 into level 3")
	assert_eq(int(mid["span"]), 1800)
	assert_eq(int(mid["to_next"]), 350)
	assert_almost(float(mid["ratio"]), 1450.0 / 1800.0, 0.0001)


func test_level_twenty_is_the_top() -> void:
	var t := SheetCore.xp_track(355000, 20)
	assert_true(bool(t["max"]))
	assert_false(bool(t["ready"]), "nothing past 20")
	assert_eq(int(t["to_next"]), 0)
	assert_almost(float(t["ratio"]), 1.0)
	var t2 := SheetCore.xp_track(400000, 19)
	assert_true(bool(t2["ready"]), "19 with 400,000 XP may reach 20")
	assert_eq(int(t2["reaches"]), 20)


func test_several_levels_at_once() -> void:
	var t := SheetCore.xp_track(7000, 2)
	assert_true(bool(t["ready"]))
	assert_eq(int(t["reaches"]), 5, "7,000 XP is level 5's worth: the sheet says so")


func test_milestone_mode_ready_only_with_a_grant() -> void:
	assert_ok(SheetCore.set_levelling(link, "milestone"))
	var rec := s.record(dorn)
	assert_eq(SheetCore.levelling(link), "milestone")
	assert_false(bool(SheetCore.progress(link, rec)["ready"]), "XP doesn't level under milestones")
	var ids: Array[String] = [dorn]
	assert_ok(SheetCore.grant_level(link, ids))
	assert_eq(String(_last(SheetCore.LEVEL_GRANT)["type"]), String(SheetCore.LEVEL_GRANT))
	assert_true(bool(SheetCore.progress(link, s.record(dorn))["ready"]), "the DM's grant makes Dorn ready")
	assert_false(bool(SheetCore.progress(link, s.record(wren))["ready"]), "only Dorn")
	var bar := XpBar.new()
	tree.root.add_child(bar)
	bar.set_track(SheetCore.progress(link, s.record(dorn)))
	assert_true(bar.tooltip_text.to_lower().contains("milestone"), "the bar reads Milestone")
	bar.queue_free()
	await wait_frames(1)


func test_award_history_newest_first() -> void:
	var log := SheetCore.xp_log(s.record(wren))
	assert_eq(log.size(), 6)
	assert_eq(int(log[0]["amount"]), 500, "the latest award first")
	assert_eq(String(log[0]["reason"]), "Escorted the envoy home safely")
	var ids: Array[String] = [wren]
	assert_ok(SheetCore.award_xp(link, ids, 75, "Clever idea", "each"))
	log = SheetCore.xp_log(s.record(wren))
	assert_eq(int(log[0]["amount"]), 75)
	assert_eq(String(log[0]["reason"]), "Clever idea")
	assert_eq(int(log[0]["at"]), 5000, "when")
	assert_false(String(log[0]["by"]).is_empty(), "who")


func test_award_dialog_sends_one_award() -> void:
	var dlg := XpAwardDialog.new()
	var pre: Array[String] = [wren, dorn]
	dlg.setup(link, pre)
	dlg.open()
	await wait_frames(1)
	dlg.amount.text = "=400+51"
	dlg.reason.text = "Cleared the crypt"
	dlg.split_even.button_pressed = true
	dlg._preview()
	assert_eq(dlg.value(), 451)
	assert_eq(dlg.chosen().size(), 2)
	assert_true(dlg.award_button.text.contains("225 each"), dlg.award_button.text)
	dlg.confirm()
	var c := _last(SheetCore.XP_AWARD)
	assert_false(c.is_empty(), "character.xp.award")
	var p: Dictionary = c.get("payload", {})
	assert_eq(int(p.get("amount", 0)), 451)
	assert_eq(String(p.get("reason", "")), "Cleared the crypt")
	assert_eq(String(p.get("split", "")), "even")
	assert_eq((p.get("characters", []) as Array).size(), 2)
	assert_eq(int(CharacterData.read(s.record(wren), "sheet/xp", 0)), 2350 + 225)
	assert_eq(int(CharacterData.read(s.record(dorn), "sheet/xp", 0)), 2750 + 225)
	link.undo()
	assert_eq(int(CharacterData.read(s.record(wren), "sheet/xp", 0)), 2350, "one Undo takes the whole award back")
	assert_eq(int(CharacterData.read(s.record(dorn), "sheet/xp", 0)), 2750)
	await wait_frames(2)


func test_award_dialog_preview_says_who_levels() -> void:
	var dlg := XpAwardDialog.new()
	var pre: Array[String] = [wren]
	dlg.setup(link, pre)
	dlg.open()
	await wait_frames(1)
	dlg.amount.text = "350"
	dlg._preview()
	var row: Label = dlg._rows[wren]
	assert_true(row.text.contains("Level 4"), "2,350 + 350 reaches level 4: " + row.text)
	var other: Label = dlg._rows[dorn]
	assert_false(other.text.contains("→"), "Dorn isn't ticked")
	dlg.close()
	await wait_frames(2)


func test_party_toolbar_awards_the_selection() -> void:
	var scr := CharactersScreen.new()
	scr.params = {"link": link}
	tree.root.add_child(scr)
	scr.on_enter()
	await wait_frames(2)
	var card: SheetPartyCard = scr._cards.get(dorn) as SheetPartyCard
	assert_not_null(card)
	if card != null:
		assert_true(card.ready_to_level, "Dorn's card has the Level up ribbon")
		card.select.button_pressed = true
	var dlg := scr.open_award()
	await wait_frames(1)
	assert_eq(dlg.chosen().size(), 1, "only the selected hero is ticked")
	dlg.amount.text = "100"
	dlg.confirm()
	assert_eq(int(CharacterData.read(s.record(dorn), "sheet/xp", 0)), 2850)
	assert_eq(int(CharacterData.read(s.record(wren), "sheet/xp", 0)), 2350, "Wren wasn't selected")
	scr.on_exit()
	scr.queue_free()
	await wait_frames(2)


func test_a_player_has_no_award_tools() -> void:
	var ana := SheetLink.new()
	ana.use_session(s)
	ana.actor = "ana"
	ana.role = CommandContext.PLAYER
	ana.sender = func(type: StringName, payload: Dictionary) -> Result: return s.send_as("ana", CommandContext.PLAYER, type, payload)
	var scr := CharactersScreen.new()
	scr.params = {"link": ana}
	tree.root.add_child(scr)
	scr.on_enter()
	await wait_frames(2)
	assert_null(scr._award, "no Award XP button for a player")
	var ids: Array[String] = [wren]
	assert_false(SheetCore.award_xp(ana, ids, 1000, "", "each").ok, "and core refuses a player's award")
	ana.sender = Callable()
	scr.on_exit()
	scr.queue_free()
	await wait_frames(2)
