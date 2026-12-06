extends TestCase
## Rolls from the sheet that change the hero. At a table a player's roll is rolled on the DM's PC and comes
## back later (Net.sheet_rolled -> SheetLink.answer); the sheet must record it then, not drop it: death
## saves, hit-die Spend, short-rest hit dice and the level-up hit points (also under "roll only" HP).
## The roller here answers {"pending": true} like a player's PC at a table; the test plays the DM's PC.

var s: CharacterSession
var link: SheetLink
var asked: Array[Dictionary] = []
var tamsin := ""
var dorn := ""
var _motion: Variant = false


func before_each() -> void:
	_motion = Settings.get_value("access/reduce_motion")
	Settings.set_value("access/reduce_motion", true)
	s = CharacterSession.new("dm", CommandContext.DM)
	link = SheetLink.new()
	link.use_session(s)
	asked = []
	_pending(link)
	tamsin = Ids.make("chr_")
	dorn = Ids.make("chr_")
	assert_ok(s.send(CharacterModule.CREATE, {"record": _sample("tamsin_reed"), "new_id": tamsin, "owner": "cal"}))
	assert_ok(s.send(CharacterModule.CREATE, {"record": _sample("dorn_ironmantle"), "new_id": dorn, "owner": "ben"}))


func after_each() -> void:
	if link != null:
		link.roller = Callable()
	link = null
	s = null
	asked = []
	Settings.set_value("access/reduce_motion", _motion)


static func _sample(name: String) -> Dictionary:
	var f := FileAccess.open("res://ui/screens/sheet/data/samples/" + name + ".json", FileAccess.READ)
	var data: Variant = JSON.parse_string(f.get_as_text()) if f != null else null
	return ((data as Dictionary).get("record", {}) as Dictionary).duplicate(true) if data is Dictionary else {}


## Every roll on `l` waits for the DM's PC, like a player's roll at a table.
func _pending(l: SheetLink) -> void:
	l.roller = func(req: Dictionary) -> Dictionary:
		asked.append(req)
		return {"pending": true, "label": String(req.get("label", "")), "formula": String(req.get("formula", ""))}


func _player(who: String) -> SheetLink:
	var l := SheetLink.new()
	l.use_session(s)
	l.actor = who
	l.role = CommandContext.PLAYER
	l.sender = func(type: StringName, payload: Dictionary) -> Result: return s.send_as(who, CommandContext.PLAYER, type, payload)
	_pending(l)
	return l


static func _die(n: int) -> Dictionary:
	return {"total": n, "dice": [n], "kept": [n]}


func _hp(cid: String) -> int:
	return int(CharacterData.read(s.record(cid), "sheet/hp/current", 0))


func _con(cid: String) -> int:
	var d := RulesAdapter.derive(s.record(cid)["sheet"])
	return int(((d.get("abilities", {}) as Dictionary).get("con", {}) as Dictionary).get("mod", 0))


func _sheet(l: SheetLink, cid: String) -> CharacterSheetScreen:
	var scr := CharacterSheetScreen.new()
	scr.params = {"id": cid, "link": l, "tab": "combat"}
	tree.root.add_child(scr)
	scr.on_enter()
	return scr


func _close(scr: CharacterSheetScreen) -> void:
	scr.on_exit()
	scr.queue_free()
	await wait_frames(2)


func test_roll_then_answers_at_once_or_when_the_dm_answers() -> void:
	var got: Array[int] = []
	var r := link.roll_then({"label": "test", "formula": "1d20"}, func(res: Dictionary) -> void: got.append(int(res["total"])))
	assert_true(bool(r.get("pending", false)), "a player's roll at a table waits")
	assert_eq(got.size(), 0, "nothing yet")
	assert_eq(link.waiting(), 1)
	assert_false(link.answer({"label": "test", "formula": "1d20"}, _die(3)), "an equal-looking request from another sheet is not ours")
	link._on_table_rolled(asked[0], _die(14))  # what Net.sheet_rolled calls
	assert_true(got.size() == 1 and got[0] == 14, "the answer reaches the caller: %s" % [got])
	assert_eq(link.waiting(), 0)
	link.roller = func(_req: Dictionary) -> Dictionary: return _die(9)  # a local roll, or the DM's own
	link.roll_then({"label": "now", "formula": "1d20"}, func(res: Dictionary) -> void: got.append(int(res["total"])))
	assert_true(got.size() == 2 and got[1] == 9, "answered at once")


func test_a_death_save_rolled_on_the_dms_table_is_recorded() -> void:
	var cal := _player("cal")
	var scr := _sheet(cal, tamsin)
	await wait_frames(2)
	assert_eq(int(CharacterData.read(s.record(tamsin), "sheet/death_saves/successes", 0)), 1)
	scr.view._roll_death_save()
	assert_eq(asked.size(), 1, "the roll went to the table")
	assert_eq(int(CharacterData.read(s.record(tamsin), "sheet/death_saves/successes", 0)), 1, "nothing recorded before the result")
	assert_true(cal.answer(asked[0], _die(15)))
	assert_eq(int(CharacterData.read(s.record(tamsin), "sheet/death_saves/successes", 0)), 2, "the 15 counts as a success")
	cal.answer(asked[0], _die(15))  # a repeat of the same answer changes nothing
	assert_eq(int(CharacterData.read(s.record(tamsin), "sheet/death_saves/successes", 0)), 2)
	await _close(scr)
	cal.roller = Callable()
	cal.sender = Callable()


func test_spending_a_hit_die_heals_when_the_dm_answers() -> void:
	assert_ok(s.send(CharacterModule.HP_DAMAGE, {"id": dorn, "amount": 20}))
	var ben := _player("ben")
	var scr := _sheet(ben, dorn)
	await wait_frames(2)
	var before := _hp(dorn)
	scr.view._spend_hit_die(10, _con(dorn))
	assert_eq(_hp(dorn), before, "no healing before the result")
	assert_true(ben.answer(asked[0], _die(6)))
	assert_eq(_hp(dorn), before + 6 + _con(dorn), "the d10 rolled 6, plus Constitution")
	await _close(scr)
	ben.roller = Callable()
	ben.sender = Callable()


func test_short_rest_hit_dice_wait_for_the_dm_then_count() -> void:
	assert_ok(s.send(CharacterModule.HP_DAMAGE, {"id": dorn, "amount": 20}))
	var ben := _player("ben")
	var dlg := RestDialog.new()
	dlg.setup(ben, dorn, "short_rest")
	dlg.open(tree.root)
	await wait_frames(1)
	var before := _hp(dorn)
	dlg._roll(10)
	assert_eq(dlg._rolls.size(), 0, "not counted yet")
	assert_true(dlg._ok.disabled, "Finish waits for the dice")
	assert_true(ben.answer(asked[0], _die(5)))
	assert_eq(dlg._rolls.size(), 1, "the 5 counts")
	assert_false(dlg._ok.disabled)
	dlg._confirm()
	assert_eq(_hp(dorn), before + maxi(0, 5 + _con(dorn)), "healed by the roll when the rest finished")
	await wait_frames(2)
	if is_instance_valid(dlg):
		dlg.queue_free()
	ben.roller = Callable()
	ben.sender = Callable()


func test_roll_only_hp_a_player_levels_up_with_the_dms_roll() -> void:
	assert_ok(s.send(SheetCore.POLICY, {"changes": {"level_up_hp": "roll"}}))
	var ben := _player("ben")
	var dlg := LevelUpDialog.new()
	dlg.setup(ben, dorn)
	dlg.open(tree.root)
	await wait_frames(1)
	var hp: Dictionary = dlg._plan["hp"]
	var die := int(hp["die"])
	assert_true(dlg._avg_b.disabled, "no average at this table")
	assert_true(dlg._ok.disabled, "Level up waits for the roll")
	var lvl := CharacterData.total_level(s.record(dorn)["sheet"])
	dlg._roll_hp(die, int(hp["con"]))
	assert_eq(asked.size(), 1, "the roll went to the table")
	assert_true(dlg._ok.disabled, "still waiting")
	dlg._roll_hp(die, int(hp["con"]))
	assert_eq(asked.size(), 1, "one roll only")
	assert_true(ben.answer(asked[0], _die(7)))
	assert_eq(int(dlg._choices.get("hp_roll", 0)), 7)
	assert_eq(String(dlg._choices.get("hp_mode", "")), "roll")
	assert_false(dlg._ok.disabled, "now the level can be taken")
	assert_true(dlg._hp_note.visible and dlg._hp_note.text.contains("7"), dlg._hp_note.text)
	dlg._confirm()
	assert_eq(CharacterData.total_level(s.record(dorn)["sheet"]), lvl + 1, "levelled up with the rolled hit points")
	await wait_frames(2)
	if is_instance_valid(dlg):
		dlg.queue_free()
	ben.roller = Callable()
	ben.sender = Callable()
