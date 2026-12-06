extends TestCase
## The coach (ui/help/coach.gd) and its ribbon (ui/widgets/coach_ribbon.gd): the right next step for the
## moment, and never nagging (rate limits, dismiss, mute, off switch). Also the help layer as a whole:
## F1 opens and Esc closes the Help bar, F2 the action tree, and Show me rings a control.

var _made: Array[Node] = []


func after_each() -> void:
	for n in _made:
		if is_instance_valid(n):
			n.queue_free()
	_made.clear()
	await wait_frames(2)


func _add(n: Node) -> Node:
	tree.root.add_child(n)
	_made.append(n)
	return n


func test_a_player_whose_turn_it_is_gets_nudged_after_a_while() -> void:
	var c := {"role": "player", "screen": "table", "online": true, "fight": true, "my_turn": true, "turn_name": "Sample Fighter", "turn_id": "c1", "dock_open": true}
	assert_true(Coach.next_hint(c.merged({"idle": 3.0})).is_empty() or not String(Coach.next_hint(c.merged({"idle": 3.0})).get("id", "")).begins_with("my_turn"), "not at once")
	var h := Coach.next_hint(c.merged({"idle": 25.0}))
	assert_true(String(h.get("id", "")).begins_with("my_turn"), str(h))
	assert_true(String(h["text"]).contains("your turn"))
	assert_eq(String(h["action"]), "My turn/Plan my turn")


func test_a_waiting_player_hears_whose_turn_it_is() -> void:
	var h := Coach.next_hint({"role": "player", "screen": "table", "online": true, "fight": true, "my_turn": false, "turn_name": "Goblin 2", "turn_id": "g2", "dock_open": true})
	assert_true(String(h.get("text", "")).contains("Waiting for Goblin 2"), str(h))


func test_a_player_outside_the_fight_is_told_to_join() -> void:
	var h := Coach.next_hint({"role": "player", "screen": "table", "online": true, "fight": true, "dock_open": false})
	assert_eq(String(h.get("id", "")), "join_fight")


func test_the_dm_at_an_empty_table_is_told_to_load_a_map() -> void:
	var h := Coach.next_hint({"role": "dm", "screen": "table", "maps": 0})
	assert_eq(String(h.get("id", "")), "no_map")
	assert_true(String(h["text"]).contains("map"))


func test_requests_and_a_wipe_come_first_for_the_dm() -> void:
	assert_eq(String(Coach.next_hint({"role": "dm", "screen": "table", "requests": 1, "maps": 0}).get("id", "")), "dm_requests")
	var h := Coach.next_hint({"role": "dm", "screen": "table", "fight": true, "party_down": true, "maps": 1})
	assert_eq(String(h.get("id", "")), "party_down")
	assert_true(String(h["text"]).contains("Undo") and String(h["text"]).contains("Time Machine"))


func test_nothing_to_say_says_nothing() -> void:
	assert_true(Coach.next_hint({"role": "player", "screen": "settings", "idle": 500.0}).is_empty())
	assert_true(Coach.next_hint({"role": "dm", "screen": "table", "maps": 2, "idle": 5.0}).is_empty())


func test_the_ribbon_never_nags() -> void:
	var r := CoachRibbon.new()
	_add(r)
	var a := {"id": "a", "text": "Hint A", "action": "", "topic": "", "urgent": false, "seconds": 12.0}
	var b := {"id": "b", "text": "Hint B", "action": "", "topic": "", "urgent": false, "seconds": 12.0}
	assert_true(r.offer(a, 100.0), "the first hint shows")
	assert_true(r.visible)
	assert_false(r.offer(b, 110.0), "a second hint waits for the gap")
	assert_true(r.offer(b, 100.0 + CoachRibbon.GAP + 1.0), "after the gap it may show")
	r.dismiss()
	assert_false(r.visible)
	assert_false(r.offer(b, 1000.0), "a dismissed hint stays away this session")
	assert_false(r.offer(a, 100.0 + CoachRibbon.GAP * 2.0 + 2.0), "the same hint again only after REPEAT")
	assert_true(r.offer(a, 100.0 + CoachRibbon.REPEAT + 1.0))
	r.mute_current()
	assert_true(r.prefs.muted.has("a"))
	assert_false(r.offer(a, 5000.0), "muted for good")
	r.prefs.hints_on = false
	assert_false(r.offer({"id": "c", "text": "C"}, 9000.0), "the off switch")


func test_party_down_reads_the_fight() -> void:
	var st := {"combat": {"active": true, "order": ["h"], "turn": 0, "round": 1,
		"combatants": {"h": {"id": "h", "kind": "pc", "name": "Hero", "hp": {"cur": 0, "max": 10, "temp": 0}}}}}
	assert_true(Coach.party_down(st))
	st["combat"]["combatants"]["h"]["hp"]["cur"] = 4
	assert_false(Coach.party_down(st))
	assert_false(Coach.party_down({}))


func _key(code: Key) -> InputEventKey:
	var k := InputEventKey.new()
	k.keycode = code
	k.physical_keycode = code
	k.pressed = true
	return k


func test_f1_opens_help_and_esc_closes_it() -> void:
	var layer := HelpLayer.new("")
	_add(layer)
	await wait_frames(1)
	layer._input(_key(KEY_F1))
	assert_not_null(layer.bar, "F1 builds the Help bar")
	if layer.bar == null:
		return
	assert_true(layer.bar.visible)
	assert_true(layer.index.topics.size() >= 300)
	layer.bar.search.text = "whisper"
	layer.bar._refresh_results()
	assert_true(String(layer.bar.shown.get("id", "")).contains("whisper"), "the best guide shows: %s" % String(layer.bar.shown.get("id", "")))
	layer._input(_key(KEY_ESCAPE))
	assert_false(layer.bar.visible)
	layer._input(_key(KEY_F2))
	assert_true(layer.drawer.visible, "F2 opens the action tree")
	assert_true(layer.tree.list.get_child_count() > 3)
	layer._input(_key(KEY_ESCAPE))
	assert_false(layer.drawer.visible)


func test_show_me_rings_a_control() -> void:
	var layer := HelpLayer.new("")
	_add(layer)
	await wait_frames(1)
	layer.root.visible = true
	assert_true(layer.ring("HelpButton", "Help"), "it finds the control by name")
	await wait_frames(2)
	assert_not_null(layer.root.find_child("Spotlight", true, false), "the ring is drawn")
	assert_false(layer.ring("NoSuchControl", "nowhere"))


func test_the_tour_walks_and_remembers() -> void:
	var layer := HelpLayer.new("")
	_add(layer)
	await wait_frames(1)
	layer.start_tour(HelpTour.PLAYER)
	assert_true(layer.tour_card.visible)
	for i in HelpTour.steps(HelpTour.PLAYER).size():
		layer._show_step(layer._tour_step + 1)
	assert_false(layer.tour_card.visible, "Done closes it")
	assert_true(layer.prefs.tour_done(HelpTour.PLAYER), "and it isn't offered again")


## ui_table's 1080p tour: the DM's tour card stayed over Host, the lobby, Settings and the pause menu. It
## belongs to the screen it started on: elsewhere, or under any dialog, it waits hidden and comes back there.
func test_the_tour_hides_off_its_screen_and_under_dialogs() -> void:
	var layer := HelpLayer.new("")
	var here: Array[StringName] = [&"table"]
	layer.screen_now = func() -> StringName: return here[0]
	_add(layer)
	await wait_frames(1)
	layer.start_tour(HelpTour.DM)
	await wait_frames(2)
	assert_true(layer.tour_card.visible, "on the table the tour shows")
	here[0] = &"host"
	await wait_frames(2)
	assert_false(layer.tour_card.visible, "another screen: no tour card")
	assert_false(layer.prefs.tour_done(HelpTour.DM), "only paused, not finished")
	here[0] = &"table"
	await wait_frames(2)
	assert_true(layer.tour_card.visible, "back on the table it picks up where it was")
	var dialog := _add(Node.new())
	dialog.add_to_group(Modal.OPEN_GROUP)
	await wait_frames(2)
	assert_false(layer.tour_card.visible, "never on top of a dialog")
	dialog.remove_from_group(Modal.OPEN_GROUP)
	await wait_frames(2)
	assert_true(layer.tour_card.visible)
	var sb := layer.tour_card.get_theme_stylebox(&"panel") as StyleBoxFlat
	assert_true(sb != null and is_equal_approx(sb.bg_color.a, 1.0), "an opaque card: nothing bleeds through")
	layer.end_tour()
	here[0] = &"host"
	await wait_frames(2)
	here[0] = &"table"
	await wait_frames(2)
	assert_false(layer.tour_card.visible, "a finished tour stays finished")
