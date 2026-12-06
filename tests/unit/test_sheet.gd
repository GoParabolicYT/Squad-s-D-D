extends TestCase
## The character screens (Phase 5.2-5.4): every sheet tab builds for a filled sample, a click on a stat rolls
## through the dice hook, the DM's in-place edits go through character.dm.edit (undoable), a player sees a
## lock with the DM's reason, the HUD, the "my stats" panel, the party list and every builder step build.

var s: CharacterSession
var link: SheetLink
var id := ""
var rolled: Array[Dictionary] = []


func before_each() -> void:
	s = CharacterSession.new("dm", CommandContext.DM)
	s.clock = func() -> int: return 1000
	link = SheetLink.new()
	link.use_session(s)
	rolled = []
	link.roller = func(req: Dictionary) -> Dictionary:
		rolled.append(req)
		return {"total": 12, "dice": [12], "kept": [12], "formula": String(req.get("formula", ""))}
	var r := CharacterIO.load_sample("sera_vale")
	assert_ok(r, "the sample loads")
	id = Ids.make("chr_")
	assert_ok(s.send(CharacterModule.CREATE, {"record": r.value, "new_id": id, "owner": "ana"}), "create the sample")


## The roller lambda captures this test, and the test holds the link: drop both or they leak at exit.
func after_each() -> void:
	if link != null:
		link.roller = Callable()
		link.pilot = Callable()
	link = null
	s = null


func _player_link(who: String) -> SheetLink:
	var l := SheetLink.new()
	l.use_session(s)
	l.actor = who
	l.role = CommandContext.PLAYER
	l.sender = func(type: StringName, payload: Dictionary) -> Result: return s.send_as(who, CommandContext.PLAYER, type, payload)
	return l


static func _texts(root: Node) -> String:
	var out := PackedStringArray()
	for n: Node in root.find_children("*", "", true, false):
		if n is Label:
			out.append((n as Label).text)
		elif n is Button:
			out.append((n as Button).text)
		elif n is LineEdit:
			out.append((n as LineEdit).text)
		elif n is TabBar:
			for i in range((n as TabBar).tab_count):
				out.append((n as TabBar).get_tab_title(i))
	return "\n".join(out)


func _screen(l: SheetLink) -> CharacterSheetScreen:
	var scr := CharacterSheetScreen.new()
	scr.params = {"id": id, "link": l}
	tree.root.add_child(scr)
	scr.on_enter()
	return scr


func test_every_tab_builds_for_the_sample() -> void:
	var scr := _screen(link)
	await wait_frames(2)
	var all := ""
	for t: Variant in SheetKit.layout().get("tabs", []):
		scr.view.show_tab(String((t as Dictionary)["id"]))
		await wait_frames(1)
		all += _texts(scr)
	assert_true(all.contains("Sera Vale"), "the name")
	assert_true(all.contains("Longsword"), "the weapon on Actions/Inventory")
	assert_true(all.contains("Bless"), "a prepared spell")
	assert_true(all.contains("Divine Sense") or all.contains("Lay on Hands"), "class features")
	assert_true(all.contains("History"), "the audit trail heading on Notes")
	scr.queue_free()
	await wait_frames(2)


func test_clicking_a_stat_rolls_through_the_hook() -> void:
	var scr := _screen(link)
	await wait_frames(2)
	var hit: StatButton = null
	for n: Node in scr.find_children("*", "StatButton", true, false):
		var sb := n as StatButton
		if String(sb.request.get("stat", "")) == "skill.perception":
			hit = sb
	assert_not_null(hit, "Perception is a button")
	if hit != null:
		hit.pressed.emit()
		assert_eq(rolled.size(), 1, "one roll through the hook")
		assert_eq(String(rolled[0].get("kind", "")), "check")
		assert_eq(String(rolled[0].get("character", "")), id)
	scr.queue_free()
	await wait_frames(2)


func test_dm_edits_in_place_and_undo() -> void:
	var scr := _screen(link)
	await wait_frames(2)
	assert_true(scr.view.dm_mode, "the DM's sheet opens in DM mode")
	scr.view._edit({"sheet/abilities/str": 18, "sheet/hp/current": 5}, "caught up")
	await wait_frames(1)
	var rec := s.record(id)
	assert_eq(int(CharacterData.read(rec, "sheet/abilities/str", 0)), 18)
	assert_eq(int(CharacterData.read(rec, "sheet/hp/current", 0)), 5)
	var audit: Array = CharacterData.read(rec, "meta/audit", [])
	var last: Dictionary = audit[audit.size() - 1]
	assert_eq(String(last.get("role", "")), String(CommandContext.DM))
	assert_true(String(last.get("what", "")).contains("caught up"), "the reason is in the audit")
	link.undo()
	await wait_frames(1)
	assert_eq(int(CharacterData.read(s.record(id), "sheet/abilities/str", 0)), 15, "undo puts it back")
	scr.queue_free()
	await wait_frames(2)


func test_player_sees_the_lock_and_its_reason() -> void:
	assert_ok(s.send(CharacterModule.LOCK, {"id": id, "group": "inventory", "locked": true, "reason": "Shopping happens in town."}))
	var ana := _player_link("ana")
	var scr := _screen(ana)
	await wait_frames(2)
	assert_false(scr.view.dm_mode, "a player's sheet isn't in DM mode")
	scr.view.show_tab("inventory")
	await wait_frames(1)
	var badges := 0
	var tip := ""
	for n: Node in scr.find_children("*", "PanelContainer", true, false):
		var p := n as PanelContainer
		if p.tooltip_text.contains("Shopping happens in town."):
			badges += 1
			tip = p.tooltip_text
	assert_true(badges > 0, "a lock badge with the DM's reason")
	assert_true(tip.contains("locked"), "in plain English: " + tip)
	var r := ana.send(CharacterModule.ITEM_ADD, {"id": id, "item": "dagger"})
	assert_false(r.ok, "and the command is refused")
	scr.queue_free()
	await wait_frames(2)


func test_hud_and_my_stats_panel() -> void:
	var hud := CharacterHud.new()
	hud.setup(link, id)
	tree.root.add_child(hud)
	await wait_frames(2)
	var txt := _texts(hud)
	assert_true(txt.contains("Sera Vale"))
	assert_true(txt.contains("Damage") and txt.contains("Heal"), "quick HP buttons")
	var before := int(CharacterData.read(s.record(id), "sheet/hp/current", 0))
	for n: Node in hud.find_children("*", "Button", true, false):
		if (n as Button).text == "Damage":
			(n as Button).pressed.emit()
			break
	await wait_frames(2)
	assert_true(int(CharacterData.read(s.record(id), "sheet/hp/current", 0)) < before, "damage from the HUD")
	hud.queue_free()
	var panel := MyStatsPanel.new()
	panel.setup(link, id)
	tree.root.add_child(panel)
	await wait_frames(2)
	assert_true(_texts(panel).contains("MY STATS"))
	panel.queue_free()
	await wait_frames(2)


func test_party_list_shows_every_character_to_the_dm() -> void:
	var second := Ids.make("chr_")
	var r := CharacterIO.load_starter("brisky")
	assert_ok(r)
	assert_ok(s.send(CharacterModule.CREATE, {"record": r.value, "new_id": second, "owner": "ben"}))
	var scr := CharactersScreen.new()
	scr.params = {"link": link}
	tree.root.add_child(scr)
	scr.on_enter()
	await wait_frames(2)
	var txt := _texts(scr)
	assert_true(txt.contains("Sera Vale") and txt.contains("Brisky"), "both characters")
	assert_true(txt.contains("Open sheet"))
	scr.on_exit()
	scr.queue_free()
	await wait_frames(2)


func test_every_builder_step_builds() -> void:
	var b := BuilderScreen.new()
	b.params = {"link": link, "mode": "guided"}
	tree.root.add_child(b)
	b.on_enter()
	await wait_frames(1)
	b._pick_species("dwarf")
	b._pick_class("fighter")
	for i in range(b._steps.size()):
		b._go(i)
		await wait_frames(1)
	assert_true(_texts(b).contains("Create character"), "the last step creates")
	b.queue_free()
	await wait_frames(2)


func test_builder_finishes_a_starter() -> void:
	var sid := Ids.make("chr_")
	var r := CharacterIO.load_starter("brisky")
	assert_ok(s.send(CharacterModule.CREATE, {"record": r.value, "new_id": sid, "owner": "dm"}))
	var b := BuilderScreen.new()
	b.params = {"link": link, "id": sid, "mode": "quick"}
	tree.root.add_child(b)
	b.on_enter()
	await wait_frames(1)
	assert_eq(String(b.draft.get("class", "")), "rogue", "the starter's class is kept")
	CharacterBuilder.quick_fill(b.draft)
	var rec := CharacterBuilder.to_record(b.draft)
	assert_ok(link.send(CharacterModule.FINISH, {"id": sid, "record": rec}))
	var after := s.record(sid)
	assert_eq(String(CharacterData.read(after, "sheet/name", "")), "Brisky")
	assert_true(int(CharacterData.read(after, "sheet/hp/current", 0)) > 0, "full HP after finishing")
	b.queue_free()
	await wait_frames(2)


func test_the_sheet_says_when_the_dm_pilots_a_hero() -> void:
	link.pilot = func(_rec: Dictionary) -> String: return "dm"
	var scr := _screen(link)
	await wait_frames(2)
	assert_true(_texts(scr).contains("Piloted by the DM"))
	scr.queue_free()
	var hud := CharacterHud.new()
	hud.setup(link, id)
	tree.root.add_child(hud)
	await wait_frames(2)
	assert_true(_texts(hud).contains("Piloted by the DM"), "the HUD says so too")
	hud.queue_free()
	await wait_frames(2)
