extends TestCase
## The live table's dice (D2-SYS-31) and roll log (D2-SYS-32): what each seat hears about rolls (DiceTableFeed,
## fed by the real TurnDesk's per-viewer views), that nothing hidden leaks to a player, the tray overlay's
## choices (whose dice, the DM's glow, the DM's screen for hidden rolls) and the roll log's cards.


func _desk() -> TurnDesk:
	var desk := TurnDesk.new()
	desk.clock = func() -> int: return 1_700_000_000_000
	return desk


func _req(label: String, dice: String = "1d20", bonus: int = 0) -> Dictionary:
	var r := RollRequest.new(&"check", label, dice)
	if bonus != 0:
		r.add_modifier("bonus", bonus)
	return r.to_dict()


func _feed(viewer: String, dm: bool, desk: TurnDesk) -> DiceTableFeed:
	var f := DiceTableFeed.new()
	f.viewer = viewer
	f.is_dm = dm
	f.names = {"dm": "DM", "p1": "Aria", "p2": "Bram"}
	f.take_view(desk.view_for(viewer, dm))  # primes (nothing at the table yet)
	return f


func test_everyone_sees_an_open_sheet_roll_once() -> void:
	var desk := _desk()
	var dm := _feed("dm", true, desk)
	var p2 := _feed("p2", false, desk)
	assert_ok(desk.free_roll("p1", "Aria", _req("Stealth", "1d20", 3)))
	var a := dm.take_view(desk.view_for("dm", true))
	var b := p2.take_view(desk.view_for("p2", false))
	assert_eq(a.size(), 1)
	assert_eq(b.size(), 1, "another player sees Aria's open roll")
	var e: Dictionary = b[0]
	assert_eq(e["roller_id"], "p1")
	assert_eq(e["name"], "Aria")
	assert_true(bool(e["visible"]))
	assert_eq((e["faces"] as Array).size(), 1)
	assert_eq(int((e["faces"] as Array)[0]["sides"]), 20)
	assert_eq(int(e["total"]), int((e["faces"] as Array)[0]["value"]) + 3)
	assert_false((e["receipt"] as Dictionary).is_empty(), "the fairness receipt comes along")
	assert_eq(p2.take_view(desk.view_for("p2", false)).size(), 0, "the same roll is never shown twice")


func test_hidden_and_secret_rolls_never_reach_other_players() -> void:
	var desk := _desk()
	var dm := _feed("dm", true, desk)
	var p1 := _feed("p1", false, desk)
	var p2 := _feed("p2", false, desk)
	assert_ok(desk.free_roll("dm", "DM", _req("Goblin stealth", "1d20", 6), "", true))
	assert_ok(desk.free_roll("p1", "Aria", _req("Insight"), "", true))
	var call := desk.call_for_rolls([{"actor": "p1", "name": "Aria"}, {"actor": "p2", "name": "Bram"}], {"label": "Perception", "secret": true, "dc": 15})
	assert_ok(call)
	var seen_dm := dm.take_view(desk.view_for("dm", true))
	var seen_p1 := p1.take_view(desk.view_for("p1", false))
	var seen_p2 := p2.take_view(desk.view_for("p2", false))
	assert_eq(seen_dm.size(), 4, "the DM sees the hidden rolls and both secret Perception rolls")
	for e: Dictionary in seen_dm:
		assert_true(bool(e["visible"]))
	var secret := seen_dm.filter(func(e: Dictionary) -> bool: return e["source"] == "call")
	assert_eq(secret.size(), 2)
	assert_true(bool(secret[0]["secret"]), "secret calls are marked so the DM's log says so")
	var p1_open := seen_p1.filter(func(e: Dictionary) -> bool: return bool(e["visible"]))
	assert_eq(p1_open.size(), 1, "Aria sees the numbers of her own hidden Insight roll only")
	assert_eq(p1_open[0]["label"], "Insight")
	# Others' hidden rolls reach a player only as "someone rolled behind the screen": no label, no numbers.
	assert_eq(seen_p2.size(), 2, "Bram hears that the DM and Aria rolled in secret, and nothing more")
	for e: Dictionary in seen_p2 + seen_p1.filter(func(x: Dictionary) -> bool: return not bool(x["visible"])):
		assert_false(bool(e["visible"]))
		assert_eq(int(e["total"]), 0)
		assert_eq((e["faces"] as Array).size(), 0)
		assert_eq((e["result"] as Dictionary).size(), 0)
		assert_eq(str(e["breakdown"]), "")
		assert_false(str(e["label"]) in ["Goblin stealth", "Insight", "Perception"], "not even what was rolled")
	var text := JSON.stringify(seen_p2)
	assert_false(text.contains("Perception"), "secret calls never reach a player")


func test_a_known_hidden_roll_carries_no_numbers() -> void:
	# The shape TurnDesk can give players for others' hidden rolls (optional hook): who, and nothing else.
	var p2 := DiceTableFeed.new()
	p2.viewer = "p2"
	p2.take_view({})
	var out := p2.take_view({"rolls": [{"id": "fr9", "actor": "dm", "name": "DM", "hidden": true}]})
	assert_eq(out.size(), 1)
	assert_false(bool(out[0]["visible"]))
	assert_eq((out[0]["faces"] as Array).size(), 0)
	assert_eq(int(out[0]["total"]), 0)
	# And if a full result ever slipped through for a hidden roll, the feed still withholds it.
	var leak := p2.take_view({"rolls": [{"id": "fr10", "actor": "p1", "name": "Aria", "hidden": true, "label": "Insight", "result": {"total": 17, "groups": [{"dice": [{"sides": 20, "value": 17}]}]}}]})
	assert_false(bool(leak[0]["visible"]))
	assert_eq(int(leak[0]["total"]), 0, "no total")
	assert_eq((leak[0]["result"] as Dictionary).size(), 0, "no result")


func test_calls_turns_and_advantage_reach_the_roller_and_the_dm() -> void:
	var desk := _desk()
	var dm := _feed("dm", true, desk)
	var p1 := _feed("p1", false, desk)
	var call: Result = desk.call_for_rolls([{"actor": "p1", "name": "Aria"}], {"label": "Dex save", "dc": 13, "advantage": ["Danger Sense"]})
	assert_ok(desk.answer_call(String(call.value), "p1"))
	var mine := p1.take_view(desk.view_for("p1", false))
	assert_eq(mine.size(), 1)
	var faces: Array = mine[0]["faces"]
	assert_eq(faces.size(), 2, "advantage throws two d20s")
	var kept := faces.filter(func(f: Dictionary) -> bool: return bool(f["kept"]))
	assert_eq(kept.size(), 1, "one of them is dropped (shown dimmed)")
	assert_eq(dm.take_view(desk.view_for("dm", true)).size(), 1)


func test_late_joiners_prime_and_the_log_gets_history() -> void:
	var desk := _desk()
	assert_ok(desk.free_roll("p1", "Aria", _req("Athletics")))
	assert_ok(desk.free_roll("p2", "Bram", _req("Arcana")))
	var tray_feed := DiceTableFeed.new()
	tray_feed.viewer = "p2"
	assert_eq(tray_feed.take_view(desk.view_for("p2", false)).size(), 0, "the tray doesn't throw old rolls at a late joiner")
	var log_feed := DiceTableFeed.new()
	log_feed.viewer = "p2"
	log_feed.publish_history = true
	assert_eq(log_feed.take_view(desk.view_for("p2", false)).size(), 2, "the roll log shows what happened before")


func test_the_dm_pc_sees_battle_rolls_once() -> void:
	var host := DiceHost.new()
	var feed := DiceTableFeed.new()
	feed.viewer = "dm"
	feed.is_dm = true
	feed.take_view({})
	feed.bind(null, host)
	var got: Array[Dictionary] = []
	feed.rolled.connect(func(e: Dictionary) -> void: got.append(e))
	var atk := RollRequest.new(&"attack", "Goblin 1: Scimitar", "1d20")
	atk.add_modifier("to hit", 4)
	var r: Result = host.roll_now(atk)
	assert_ok(r)
	assert_eq(got.size(), 1, "a roll for nobody in particular (the battle) shows on the DM's PC at once")
	assert_eq(got[0]["roller_id"], "dm")
	var sheet := RollRequest.new(&"check", "Stealth", "1d20")
	sheet.actor = "p1"
	assert_ok(host.roll_now(sheet))
	assert_eq(got.size(), 1, "a roll for someone waits for the turn view (names, secrecy)")
	var res: RollResult = r.value
	feed.take_view({"rolls": [{"id": "fr1", "actor": "dm", "name": "DM", "label": "x", "hidden": false, "result": res.to_dict()}]})
	assert_eq(got.size(), 1, "seen again in the turn view: matched by its receipt, not shown twice")
	feed.unbind()


func test_chat_rolls_become_dice() -> void:
	assert_eq(DiceTableFeed.chat_faces("1d20 (14) + 5"), [{"sides": 20, "value": 14, "kept": true}] as Array[Dictionary])
	assert_eq(DiceTableFeed.chat_faces("2d6 (3, 4) - 1d4 (2)").size(), 3)
	var feed := DiceTableFeed.new()
	feed.viewer = "p2"
	feed.names = {"p1": "Aria"}
	var ev := {"type": "chat.message.posted", "payload": {"message": {"id": "m1", "from": "p1", "kind": "roll", "roll": {"expr": "2d6+1", "total": 8, "detail": "2d6 (3, 4) + 1"}}}}
	var out := feed.take_events([ev, {"type": "chat.message.posted", "payload": {"message": {"id": "m2", "from": "p1", "kind": "say", "text": "hi"}}}])
	assert_eq(out.size(), 1)
	assert_eq(out[0]["name"], "Aria")
	assert_eq(int(out[0]["total"]), 8)
	assert_eq(feed.take_events([ev]).size(), 0, "an undo that puts the message back doesn't roll again")


func test_roll_log_leaks_nothing_and_filters_by_player() -> void:
	var desk := _desk()
	assert_ok(desk.free_roll("dm", "DM", _req("Ambush", "1d20", 5), "", true))
	assert_ok(desk.free_roll("p1", "Aria", _req("Stealth", "1d20", 7)))
	assert_ok(desk.free_roll("p2", "Bram", _req("Arcana", "1d20", 2)))
	assert_ok(desk.call_for_rolls([{"actor": "p1", "name": "Aria"}], {"label": "Secret sense", "secret": true}))
	var rl := DiceRollLog.new()
	var feed := DiceTableFeed.new()
	feed.viewer = "p2"
	feed.publish_history = true
	feed.rolled.connect(rl.add)
	feed.take_view(desk.view_for("p2", false))
	feed.take_view({"rolls": [{"id": "fr99", "actor": "dm", "name": "DM", "hidden": true, "label": "Secret ambush", "result": {"total": 23, "breakdown": "LEAKED-BREAKDOWN", "receipt": {"seed": "LEAKEDSEED"}}}]})
	assert_eq(rl.entries.size(), 4, "Bram's log: Aria's and his own open rolls, and two DM rolls known only as hidden")
	var text := JSON.stringify(rl.entries)
	assert_false(text.contains("Ambush"), "the DM's hidden roll isn't named")
	assert_false(text.contains("Secret sense"), "secret calls never reach a player")
	assert_false(text.contains("LEAKED") or text.contains("Secret ambush"), "a hidden roll's label, breakdown and receipt are dropped")
	var hidden := rl.entries.filter(func(e: Dictionary) -> bool: return not bool(e["visible"]))
	assert_eq(hidden.size(), 2)
	assert_false((hidden[0] as Dictionary).has("total"), "and its total")
	assert_eq(DiceRollLog.headline(hidden[0]), "DM rolled behind the screen")
	assert_eq(rl.filtered("p1").size(), 1)
	assert_eq(rl.filtered().size(), 4)
	assert_eq(rl.people().size(), 3)
	var open: Dictionary = rl.filtered("p1")[0]
	assert_eq(DiceRollLog.receipt_check(open)["state"], "verified", "an open roll's receipt checks out")
	assert_true(DiceRollLog.headline(open).begins_with("Aria · Stealth: "))
	var view := DiceRollLogView.new()
	tree.root.add_child(view)
	for e: Dictionary in rl.entries:
		view.roll_log.add(e)
	view.refresh()
	assert_eq(view.card_texts().size(), 4)
	view.select_person("p2")
	assert_eq(view.card_texts().size(), 1)
	assert_true(view.card_texts()[0].begins_with("Bram · Arcana"))
	view.queue_free()
	await tree.process_frame


func test_overlay_throws_each_roll_with_the_right_dice() -> void:
	var host := Control.new()
	host.size = Vector2(560, 300)
	tree.root.add_child(host)
	var overlay := DiceTrayOverlay.new()
	host.add_child(overlay)
	overlay.feed.viewer = "p1"
	overlay.feed.names = {"dm": "DM", "p1": "Aria", "p2": "Bram"}
	overlay.feed.take_view({})
	overlay.open_tray()
	assert_true(overlay.is_open())
	overlay.stage.tray.fast_dice = true
	var desk := _desk()
	assert_ok(desk.free_roll("p2", "Bram", _req("Arcana", "1d20", 2)))
	assert_ok(desk.free_roll("dm", "DM", _req("Lightning", "2d6")))
	overlay.feed.take_view(desk.view_for("p1", false))
	var tray := overlay.stage.tray
	assert_eq(tray.dice_of("p2").size(), 1)
	assert_eq(tray.dice_of("dm").size(), 2)
	for v: DieVisual in tray.dice_of("dm"):
		assert_true(v.glows, "the DM's dice keep their lit-fire numbers")
		assert_eq(String(v.dice_set.get("model", "")), DicePackLibrary.DM_DEFAULT_SET)
	for v: DieVisual in tray.dice_of("p2"):
		assert_false(v.glows, "player dice never glow")
	var bram: Dictionary = overlay.shown[0]
	assert_eq(int(tray.dice_of("p2")[0].top_entry()["value"]), int((bram["faces"] as Array)[0]["value"]), "Bram's die shows the host's number")
	overlay.feed.take_view({"rolls": [{"id": "fr50", "actor": "dm", "name": "DM", "hidden": true}]})
	assert_eq(tray.dice_of("dm").size(), 0, "a roll this player may not see: a DM screen, no dice")
	overlay.close_tray()
	assert_false(overlay.is_open())
	assert_eq(tray.dice.size(), 0, "closing clears the tray")
	assert_eq(overlay.viewport.render_target_update_mode, SubViewport.UPDATE_DISABLED, "and stops rendering it")
	host.queue_free()
	await tree.process_frame


func test_overlay_switched_off_shows_nothing() -> void:
	var overlay := DiceTrayOverlay.new()
	overlay.enabled = false  # (not in the tree yet, so the player's saved choice isn't touched)
	tree.root.add_child(overlay)
	overlay.show_roll("p2", "Bram", {"total": 12, "groups": [{"dice": [{"sides": 20, "value": 12}]}]})
	assert_false(overlay.is_open())
	assert_null(overlay.stage, "nothing 3D is even built")
	overlay.queue_free()
	await tree.process_frame
