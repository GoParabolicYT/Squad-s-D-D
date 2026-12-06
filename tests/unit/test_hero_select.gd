extends TestCase
## The lobby's character select (ui/widgets/hero_select.gd, hero_card.gd, cast_chip.gd) wired to a real
## TableLobby with no network: what each card says, players taking and asking for heroes, and the DM
## casting by menu, by drag and drop, and with the who-picks switch.

var lobby: TableLobby
var sel: HeroSelect
## Whose screen the select is showing: requests go to the lobby as this person.
var viewer := TableLobby.DM_CLIENT
var last: Result


func before_each() -> void:
	lobby = TableLobby.new()
	lobby.setup = TableSetup.preset(TableSetup.PRESET_ONE_SHOT)
	lobby.setup["seats"] = TableSetup.validate_seats([
		{"id": "s1", "character": "Avander", "player": "Sam", "color": "#b86bff"},
		{"id": "s2", "character": "Brisky", "player": "", "color": "#73eb6b"},
	]).value
	lobby.hero_cards = LobbyHeroes.cards_from_seats(lobby.setup["seats"])  # heroes live in core/character now
	lobby.add_dm("Dee")
	lobby.admit("c_sam00000001", "Sam", "", "")   # takes s1 by name
	lobby.admit("c_kim00000001", "Kim", "", "")
	sel = HeroSelect.new()
	sel.size = Vector2(1200, 900)
	sel.op_requested.connect(_on_op)
	tree.root.add_child(sel)
	viewer = TableLobby.DM_CLIENT
	_display()


func after_each() -> void:
	sel.queue_free()
	sel = null
	lobby = null
	await wait_frames(2)


func _on_op(op: String, args: Dictionary) -> void:
	last = lobby.handle(viewer, op, args)
	_display()


func _display(who: String = "") -> void:
	if not who.is_empty():
		viewer = who
	sel.show_view(lobby.view_for(viewer), TableLobby.is_dm_role(lobby.person(viewer).get("role", "")))


func actor(client: String) -> String:
	return String(lobby.person(client)["actor"])


func test_the_dm_sees_a_card_per_hero_and_who_plays_them() -> void:
	assert_not_null(sel.card("s1"))
	assert_eq(sel.card("s1").name, "Hero_s1", "the old node names still work")
	assert_eq(sel.card("s1").holder_text, "Played by Sam")
	assert_eq(sel.card("s2").holder_text, "Not cast yet")
	assert_true(sel.card("s1").castable, "the DM can cast every card")
	assert_false(sel.card("s1").disabled)


func test_a_player_takes_a_free_hero_and_cant_take_a_taken_one() -> void:
	_display("c_kim00000001")
	assert_true(sel.card("s1").disabled, "Sam plays Avander: locked for Kim")
	assert_eq(sel.card("s2").holder_text, "Free")
	sel.card("s2").pressed.emit()
	assert_ok(last)
	assert_eq(lobby.person("c_kim00000001")["seat"], "s2")
	assert_eq(sel.card("s2").state, HeroCard.State.YOURS)
	assert_eq(sel.card("s2").holder_text, "You")


func test_where_the_dm_casts_a_click_asks_for_the_hero() -> void:
	lobby.setup["seats/claim"] = false
	_display("c_kim00000001")
	assert_eq(sel.card("s2").holder_text, "Free · ask the DM")
	sel.card("s2").pressed.emit()
	assert_eq(lobby.person("c_kim00000001")["seat"], "", "asked for, not taken")
	assert_eq(lobby.person("c_kim00000001")["wants"], "s2")
	_display(TableLobby.DM_CLIENT)
	assert_true(sel.card("s2").marks.has("wants"), "the DM sees the request on the card")
	assert_has(sel.card("s2").tooltip_text, "Kim would like to play")


func test_dropping_a_player_on_a_taken_hero_swaps_the_two() -> void:
	lobby.handle("c_kim00000001", "claim_seat", {"seat": "s2"})
	_display()
	var drop := {HeroCard.DRAG_KEY: true, "actor": actor("c_kim00000001"), "from": "s2"}
	assert_true(sel.card("s1")._can_drop_data(Vector2.ZERO, drop))
	assert_false(sel.card("s2")._can_drop_data(Vector2.ZERO, drop), "not back onto the card it came from")
	sel.card("s1")._drop_data(Vector2.ZERO, drop)
	assert_ok(last)
	assert_eq(lobby.person("c_kim00000001")["seat"], "s1")
	assert_eq(lobby.person("c_sam00000001")["seat"], "s2", "Sam takes Kim's old hero")
	assert_eq(sel.card("s1").holder_text, "Played by Kim")


func test_players_cant_drop_or_drag() -> void:
	_display("c_kim00000001")
	var drop := {HeroCard.DRAG_KEY: true, "actor": actor("c_kim00000001"), "from": ""}
	assert_false(sel.card("s2")._can_drop_data(Vector2.ZERO, drop))
	assert_null(sel.card("s1")._get_drag_data(Vector2.ZERO))


func test_the_cast_menu_gives_a_hero_and_sets_tonights_stand_in() -> void:
	sel._open_cast_menu("s2")
	var kim := -1
	for i in range(sel._menu.item_count):
		if sel._menu.get_item_text(i).begins_with("Kim"):
			kim = i
	assert_true(kim > 0, "Kim is in the menu")
	sel._run_menu(kim, false)
	sel._menu.hide()
	assert_eq(lobby.person("c_kim00000001")["seat"], "s2")
	# Kim steps out: the DM plays Brisky tonight.
	lobby.handle("c_kim00000001", "step_away", {"away": true})
	_display()
	sel._open_cast_menu("s2")
	sel._run_menu(1, true)   # "Me, the DM"
	sel._menu.hide()
	assert_ok(last)
	assert_eq(lobby.view_for(TableLobby.DM_CLIENT)["seats"][1]["stand_in"], "dm")
	assert_eq(sel.card("s2").state, HeroCard.State.AWAY)
	assert_eq(sel.card("s2").holder_text, "Kim · away · the DM plays them")


func test_an_uncast_hero_with_a_stand_in_says_so() -> void:
	lobby.handle(TableLobby.DM_CLIENT, "set_stand_in", {"seat": "s2", "who": "dm"})
	_display()
	assert_eq(sel.card("s2").state, HeroCard.State.STAND_IN)
	assert_eq(sel.card("s2").holder_text, "The DM plays them tonight")


func test_the_who_picks_switch_changes_the_table() -> void:
	sel._picks.button_for(false).pressed.emit()
	assert_ok(last)
	assert_false(bool(lobby.setup["seats/claim"]))
	assert_eq(sel._picks.value, false)


func test_the_tray_lists_people_without_a_hero_first() -> void:
	assert_eq(sel._tray.get_child_count(), 2, "Sam and Kim, not the DM")
	var first := sel._tray.get_child(0) as CastChip
	assert_eq(first.actor, actor("c_kim00000001"), "Kim has no hero yet")
	assert_has(sel._tray_note.text, "1 without a hero")


func test_cards_share_the_width_up_to_a_limit() -> void:
	sel._fit()
	var c: HeroCard = sel.card("s1")
	assert_eq(c.custom_minimum_size.x, HeroSelect.MAX_CARD, "two heroes in 1200 px: as large as a card gets")
	assert_eq(c.custom_minimum_size.y, HeroCard.height_for(HeroSelect.MAX_CARD))
	assert_true(c.custom_minimum_size.y > c.custom_minimum_size.x, "portrait cards, taller than wide")


## The lobby must fit the 1280 x 720 room (SettingsSchema.MIN_ROOM): the select gives width back when the
## window shrinks after being large, and the DM's casting tools sit under the title, not beside it.
func test_the_select_gives_width_back_when_the_window_shrinks() -> void:
	sel.size = Vector2(1800, 1000)
	sel._fit()
	await wait_frames(3)
	sel.size = Vector2(600, 1000)
	sel._fit()
	await wait_frames(3)
	assert_true(sel.get_combined_minimum_size().x <= 600.0, "nothing holds it wide: needs %s" % sel.get_combined_minimum_size())
	assert_true(sel.size.x <= 600.5, "it shrank back: %s" % sel.size)
	assert_eq(sel._tools.get_parent(), sel._header, "the casting tools are in the header…")
	assert_eq(sel._tools.get_index(), sel._header.get_child_count() - 1, "…on their own line under the title")
	var frame := sel.find_child("StageFrame", true, false) as Control
	assert_not_null(frame)
	if frame != null:
		assert_almost(frame.size.x / maxf(frame.size.y, 1.0), sel.stage.aspect, 0.05, "the stage keeps its 16:9: %s" % frame.size)
		assert_true(frame.size.x <= sel.size.x, "inside the column")
