extends TestCase
## The party and character sheet screens: edits on the sheet send the right core/character commands, a
## player can't edit someone else's hero, the screens follow the state live (with a pulse on what changed),
## "Reduce motion" turns the animations off, and building and freeing every screen leaves no orphan nodes.
## (XP maths and the award dialog: test_sheet_ui_xp.gd.)

const SAMPLES := "res://ui/screens/sheet/data/samples/"

var s: CharacterSession
var link: SheetLink
var wren := ""
var dorn := ""
var sent: Array[Dictionary] = []
var _motion: Variant = false


func before_each() -> void:
	_motion = Settings.get_value("access/reduce_motion")
	Settings.set_value("access/reduce_motion", false)
	s = CharacterSession.new("dm", CommandContext.DM)
	s.clock = func() -> int: return 1000
	link = SheetLink.new()
	link.use_session(s)
	sent = []
	link.sender = func(type: StringName, payload: Dictionary) -> Result:
		sent.append({"type": String(type), "payload": payload})
		return s.send(type, payload)
	link.roller = func(req: Dictionary) -> Dictionary: return {"total": 11, "dice": [11], "kept": [11], "formula": String(req.get("formula", ""))}
	wren = Ids.make("chr_")
	dorn = Ids.make("chr_")
	assert_ok(s.send(CharacterModule.CREATE, {"record": sample("wren_ashdown"), "new_id": wren, "owner": "ana"}), "Wren")
	assert_ok(s.send(CharacterModule.CREATE, {"record": sample("dorn_ironmantle"), "new_id": dorn, "owner": "ben"}), "Dorn")


## The lambdas capture this test and the test holds the link: drop both or they leak at exit.
func after_each() -> void:
	if link != null:
		link.sender = Callable()
		link.roller = Callable()
		link.pilot = Callable()
	link = null
	s = null
	Settings.set_value("access/reduce_motion", _motion)


static func sample(name: String) -> Dictionary:
	var f := FileAccess.open(SAMPLES + name + ".json", FileAccess.READ)
	var data: Variant = JSON.parse_string(f.get_as_text()) if f != null else null
	return ((data as Dictionary).get("record", {}) as Dictionary).duplicate(true) if data is Dictionary else {}


func _player_link(who: String) -> SheetLink:
	var l := SheetLink.new()
	l.use_session(s)
	l.actor = who
	l.role = CommandContext.PLAYER
	l.sender = func(type: StringName, payload: Dictionary) -> Result:
		sent.append({"type": String(type), "payload": payload, "as": who})
		return s.send_as(who, CommandContext.PLAYER, type, payload)
	return l


func _sheet(l: SheetLink, cid: String, tab: String = "overview") -> CharacterSheetScreen:
	var scr := CharacterSheetScreen.new()
	scr.params = {"id": cid, "link": l, "tab": tab}
	tree.root.add_child(scr)
	scr.on_enter()
	return scr


func _party(l: SheetLink) -> CharactersScreen:
	var scr := CharactersScreen.new()
	scr.params = {"link": l}
	tree.root.add_child(scr)
	scr.on_enter()
	return scr


func _last(type: StringName) -> Dictionary:
	for i in range(sent.size() - 1, -1, -1):
		if String(sent[i]["type"]) == String(type):
			return sent[i]
	return {}


func _close(scr: Screen) -> void:
	scr.on_exit()
	scr.queue_free()
	await wait_frames(2)


func test_samples_load_as_level_three_heroes() -> void:
	var rec := s.record(wren)
	assert_eq(CharacterData.total_level(rec["sheet"]), 3, "Wren is level 3")
	assert_eq(int(CharacterData.read(rec, "sheet/xp", 0)), 2350)
	var d := CharacterRules.compute(rec["sheet"], RulesAdapter.library())
	assert_eq(String((d["skill_proficiency"] as Dictionary).get("persuasion", "")), "expertise", "expertise in Persuasion")
	assert_true(bool(SheetCore.xp_track(int(CharacterData.read(s.record(dorn), "sheet/xp", 0)), 3)["ready"]), "Dorn has the XP for level 4")


func test_hp_buttons_send_damage_heal_and_temp() -> void:
	var scr := _sheet(link, wren)
	await wait_frames(2)
	var v := scr.view
	for pair: Array in [["HpDmg", CharacterModule.HP_DAMAGE], ["HpHeal", CharacterModule.HP_HEAL], ["HpTemp", CharacterModule.HP_TEMP]]:
		v._hp_amount.text = "4"
		var b := v.find_child(String(pair[0]), true, false) as Button
		assert_not_null(b, "the %s button" % pair[0])
		if b != null:
			b.pressed.emit()
		var c := _last(pair[1])
		assert_false(c.is_empty(), "%s sent" % pair[1])
		if not c.is_empty():
			assert_eq(String((c["payload"] as Dictionary).get("id", "")), wren)
			assert_eq(int((c["payload"] as Dictionary).get("amount", 0)), 4)
	await _close(scr)


func test_inline_edits_use_dm_edit_for_the_dm_and_edit_for_the_owner() -> void:
	var scr := _sheet(link, wren)
	await wait_frames(2)
	scr.view._name.committed.emit("Wren the Bold")
	var c := _last(CharacterModule.DM_EDIT)
	assert_false(c.is_empty(), "the DM's edit is a DM edit (overrides allowed, marked in the audit)")
	assert_eq(String(CharacterData.read(s.record(wren), "sheet/name", "")), "Wren the Bold")
	await _close(scr)
	var ana := _player_link("ana")
	var scr2 := _sheet(ana, wren)
	await wait_frames(2)
	assert_true(scr2.view.editable, "Ana edits her own hero")
	scr2.view._name.committed.emit("Wren Ashdown")
	var c2 := _last(CharacterModule.EDIT)
	assert_false(c2.is_empty(), "a player's edit is character.edit")
	assert_eq(String(CharacterData.read(s.record(wren), "sheet/name", "")), "Wren Ashdown")
	ana.sender = Callable()
	await _close(scr2)


func test_exhaustion_override_and_proficiency_commands() -> void:
	var scr := _sheet(link, wren)
	await wait_frames(2)
	var v := scr.view
	v._set_exhaustion(2)
	var e := _last(SheetCore.EXHAUSTION)
	assert_false(e.is_empty(), "exhaustion goes through character.exhaustion.set")
	assert_eq(int((e.get("payload", {}) as Dictionary).get("level", -1)), 2)
	assert_eq(SheetCore.exhaustion(s.record(wren)), 2)
	SheetCore.set_override(link, wren, "ac", 17, "magic cloak")
	var o := _last(SheetCore.OVERRIDE)
	assert_false(o.is_empty(), "an override is character.override.set")
	await wait_frames(2)
	assert_eq(v.bd("ac").total(), 17, "the sheet shows the override")
	assert_true(v.bd("ac").explain().contains("magic cloak"), "and says why")
	v._cycle_proficiency("history", "none")
	await wait_frames(1)
	var p := _last(CharacterModule.DM_EDIT)
	assert_true(((p["payload"] as Dictionary).get("changes", {}) as Dictionary).has("sheet/proficiencies/skills"), "a skill proficiency edit")
	await _close(scr)


func test_a_player_cannot_edit_another_players_hero() -> void:
	var ana := _player_link("ana")
	var scr := _sheet(ana, dorn)
	await wait_frames(2)
	var v := scr.view
	assert_false(v.editable, "Dorn is Ben's")
	assert_false(v._name.editable, "the name is read-only")
	var dmg := v.find_child("HpDmg", true, false) as Button
	assert_true(dmg != null and dmg.disabled, "no quick damage on someone else's hero")
	var n := 0
	for sv: Node in v.find_children("*", "SheetValue", true, false):
		if (sv as SheetValue).editable:
			n += 1
	assert_eq(n, 0, "no editable value anywhere on the sheet")
	var r := ana.send(CharacterModule.HP_DAMAGE, {"id": dorn, "amount": 3})
	assert_false(r.ok, "and core refuses the command")
	ana.sender = Callable()
	await _close(scr)


func test_live_update_on_the_sheet_and_the_party_cards() -> void:
	var scr := _sheet(link, wren)
	var party := _party(link)
	await wait_frames(3)
	var card: SheetPartyCard = party._cards.get(wren) as SheetPartyCard
	assert_not_null(card, "Wren's card")
	assert_ok(s.send(CharacterModule.HP_DAMAGE, {"id": wren, "amount": 5}), "damage from elsewhere (the table)")
	await wait_frames(2)
	assert_eq(scr.view._hp_cur.text, "12", "the sheet's header follows")
	assert_true(scr.view.last_pulsed.has("hp"), "and the changed value pulses")
	assert_true(scr.view._hp_bar.animating(), "the HP bar eases down")
	if card != null:
		assert_true(card._hp_text.text.begins_with("12"), "the party card follows: " + card._hp_text.text)
	assert_ok(s.send(SheetCore.XP_AWARD, {"characters": [wren], "amount": 400, "reason": "test"}))
	await wait_frames(2)
	assert_eq(int(scr.view._xp.track.get("xp", 0)), 2750)
	assert_true(scr.view._xp.animating(), "the XP bar fills")
	assert_true(scr.view._ribbon.visible, "and Level up! shows")
	if card != null:
		assert_true(card.ready_to_level, "the card is ready to level")
	await _close(party)
	await _close(scr)


func test_reduced_motion_turns_the_animations_off() -> void:
	Settings.set_value("access/reduce_motion", true)
	var host := Control.new()
	tree.root.add_child(host)
	var l := Label.new()
	host.add_child(l)
	assert_null(SheetFx.pulse(l), "no pulse")
	var items: Array[Control] = [l]
	assert_null(SheetFx.reveal(items), "no reveal")
	assert_eq(l.modulate.a, 1.0, "items shown at once")
	assert_null(SheetFx.count(l, 0, 10), "no counting")
	assert_eq(l.text, "10", "the end value at once")
	assert_null(SheetFx.breathe(l), "no breathing")
	var xp := XpBar.new()
	host.add_child(xp)
	xp.set_track(SheetCore.xp_track(1000, 3))
	xp.set_track(SheetCore.xp_track(2500, 3))
	assert_false(xp.animating(), "the XP bar jumps")
	assert_almost(xp.shown, float(SheetCore.xp_track(2500, 3)["ratio"]), 0.001)
	var hp := SheetHpBar.new()
	host.add_child(hp)
	hp.set_hp(20, 21)
	hp.set_hp(5, 21)
	assert_false(hp.animating(), "the HP bar jumps")
	var scr := _sheet(link, wren)
	await wait_frames(2)
	assert_ok(s.send(CharacterModule.HP_DAMAGE, {"id": wren, "amount": 2}))
	await wait_frames(2)
	assert_false(scr.view._hp_bar.animating(), "the sheet's bar too")
	assert_eq(scr.view._hp_cur.self_modulate, Color.WHITE, "no pulse on the sheet")
	await _close(scr)
	host.queue_free()
	await wait_frames(1)


func test_high_contrast_flattens_the_backdrop() -> void:
	var hc: Variant = Settings.get_value("access/high_contrast")
	Settings.set_value("access/high_contrast", true)
	var bd := SheetBackdrop.new()
	tree.root.add_child(bd)
	await wait_frames(1)
	assert_true(SheetStyle.high_contrast())
	assert_null(bd.material, "no shader under high contrast")
	Settings.set_value("access/high_contrast", hc)
	await wait_frames(1)
	assert_not_null(bd.material, "the shader is back")
	bd.queue_free()
	await wait_frames(1)


func test_side_panel_embeds_the_sheet() -> void:
	var panel := SheetPanel.new()
	panel.setup(link, wren)
	panel.size = Vector2(SheetPanel.PREFERRED_WIDTH, 700)
	tree.root.add_child(panel)
	await wait_frames(2)
	assert_not_null(panel.view, "a SheetView inside")
	assert_true(panel.view.compact, "in compact mode")
	assert_true(panel.custom_minimum_size.x >= 380.0 and panel.custom_minimum_size.y >= 480.0)
	panel.show_tab("spells")
	await wait_frames(1)
	assert_eq(panel.view.current_tab, "spells")
	panel.set_character(dorn)
	await wait_frames(2)
	assert_eq(panel.view.id, dorn)
	var got: Array[String] = []
	panel.open_full_requested.connect(func(c: String) -> void: got.append(c))
	panel._on_open_full()
	assert_true(got.size() == 1 and got[0] == dorn, "Open full sheet asks the host")
	var closed := [0]
	panel.closed.connect(func() -> void: closed[0] += 1)
	panel.close()
	assert_eq(int(closed[0]), 1)
	assert_false(panel.visible)
	panel.queue_free()
	await wait_frames(2)


func test_no_orphans_after_building_every_screen() -> void:
	await wait_frames(2)
	var before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var scr := _sheet(link, wren)
	await wait_frames(2)
	for t: Variant in SheetKit.layout().get("tabs", []):
		scr.view.show_tab(String((t as Dictionary)["id"]))
		await wait_frames(1)
	scr.view.size = Vector2(1900, 900)
	await wait_frames(2)
	scr.view.size = Vector2(600, 900)
	await wait_frames(2)
	await _close(scr)
	var party := _party(link)
	await wait_frames(2)
	var dlg := party.open_award()
	await wait_frames(1)
	dlg.close()
	await _close(party)
	var panel := SheetPanel.new()
	panel.setup(link, wren)
	tree.root.add_child(panel)
	await wait_frames(2)
	panel.queue_free()
	await wait_frames(3)
	var after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	assert_eq(after, before, "no orphan nodes left behind")
