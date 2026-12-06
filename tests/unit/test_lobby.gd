extends TestCase
## The lobby's rules (core/lobby/table_lobby.gd), with no network: the door, seats, roles, the phase,
## the X-card, and what each person's view may contain.

var lobby: TableLobby
var notices: Array[Dictionary] = []
var removed: Array[String] = []
var secret_hex := ""


func before_each() -> void:
	lobby = TableLobby.new()
	lobby.secret = PackedByteArray([1, 2, 3, 4])
	secret_hex = lobby.secret.hex_encode()
	lobby.setup = TableSetup.preset(TableSetup.PRESET_OUR_CAMPAIGN)
	lobby.setup["seats"] = TableSetup.validate_seats([{"id": "s1", "character": "Avander", "player": "Sam"}, {"id": "s2", "character": "Brisky", "player": "Lee"}]).value
	lobby.setup["table/dm_notes"] = "SECRET-DM-NOTE"
	notices.clear()
	removed.clear()
	lobby.notice.connect(func(to: String, text: String, kind: StringName) -> void: notices.append({"to": to, "text": text, "kind": kind}))
	lobby.removed.connect(func(id: String, _m: String) -> void: removed.append(id))
	lobby.add_dm("Dee")


## The lambdas connected above capture this test (a RefCounted), so test -> lobby -> lambda -> test is a
## cycle: drop the lobby to break it, or both leak at exit.
func after_each() -> void:
	lobby = null


func admit(id: String, display_name: String, secret: String = "") -> Result:
	return lobby.admit(id, display_name, secret if not secret.is_empty() else secret_hex, "")


func actor_of(id: String) -> String:
	return String(lobby.person(id)["actor"])


func test_the_right_code_gets_in_and_a_stale_one_is_explained() -> void:
	assert_ok(admit("c_sam00000001", "Sam"))
	var r := admit("c_eve00000001", "Eve", "deadbeef")
	assert_err(r, &"bad_code")
	assert_has(r.message, "new code")


func test_a_reserved_seat_is_taken_by_matching_name() -> void:
	admit("c_sam00000001", "sam")
	assert_eq(lobby.person("c_sam00000001")["seat"], "s1", "names match regardless of capitals")


func test_a_seat_cannot_be_taken_twice() -> void:
	admit("c_sam00000001", "Sam")
	admit("c_kim00000001", "Kim")
	var r := lobby.handle("c_kim00000001", "claim_seat", {"seat": "s1"})
	assert_err(r, &"taken")
	assert_has(r.message, "Avander")
	assert_ok(lobby.handle("c_kim00000001", "claim_seat", {"seat": "s2"}))


func test_returning_with_a_resume_token_works_after_a_new_code() -> void:
	admit("c_sam00000001", "Sam")
	var resume := String(lobby.person("c_sam00000001")["resume"])
	lobby.disconnected("c_sam00000001")
	assert_eq(lobby.person("c_sam00000001")["status"], TableLobby.AWAY, "the seat is kept")
	lobby.secret = PackedByteArray([9, 9, 9, 9])  # New code
	assert_err(lobby.admit("c_sam00000001", "Sam", secret_hex, ""), &"bad_code", "the old code alone isn't enough")
	assert_ok(lobby.admit("c_sam00000001", "Sam", "", resume), "the resume token is")
	assert_eq(lobby.person("c_sam00000001")["seat"], "s1", "and the seat is still theirs")


func test_the_door_holds_newcomers_until_the_dm_lets_them_in() -> void:
	lobby.setup["table/approve_joins"] = true
	var r := admit("c_sam00000001", "Sam")
	assert_eq(r.value["status"], TableLobby.WAITING)
	assert_err(lobby.handle("c_sam00000001", "ready", {"ready": true}), &"waiting")
	var dm_view := lobby.view_for(TableLobby.DM_CLIENT)
	assert_eq((dm_view["waiting"] as Array).size(), 1)
	var let_in := [""]
	lobby.admitted.connect(func(id: String) -> void: let_in[0] = id)
	assert_ok(lobby.handle(TableLobby.DM_CLIENT, "let_in", {"who": actor_of("c_sam00000001")}))
	assert_eq(let_in[0], "c_sam00000001")
	assert_eq(lobby.person("c_sam00000001")["status"], TableLobby.HERE)


func test_a_full_table_offers_spectating_or_says_it_is_full() -> void:
	lobby.setup["table/max_players"] = 1
	admit("c_sam00000001", "Sam")
	assert_err(admit("c_kim00000001", "Kim"), &"full")
	lobby.setup["table/spectators"] = true
	assert_ok(admit("c_kim00000001", "Kim"))
	assert_eq(lobby.person("c_kim00000001")["role"], TableLobby.ROLE_SPECTATOR)


func test_players_cannot_run_the_table_but_a_co_dm_can() -> void:
	admit("c_sam00000001", "Sam")
	admit("c_kim00000001", "Kim")
	assert_err(lobby.handle("c_sam00000001", "kick", {"who": actor_of("c_kim00000001")}), &"dm_only")
	assert_err(lobby.handle("c_sam00000001", "start", {}), &"dm_only")
	assert_ok(lobby.handle(TableLobby.DM_CLIENT, "set_role", {"who": actor_of("c_sam00000001"), "role": "co_dm"}))
	assert_ok(lobby.handle("c_sam00000001", "start", {}))
	assert_eq(lobby.phase, TableLobby.PHASE_PLAYING)
	assert_err(lobby.handle("c_sam00000001", "set_role", {"who": actor_of("c_kim00000001"), "role": "co_dm"}), &"dm_only", "only the DM makes co-DMs")
	assert_err(lobby.handle("c_sam00000001", "kick", {"who": HostSession.DM_ACTOR}), &"not_allowed")


func test_a_ban_keeps_them_out_for_the_session() -> void:
	admit("c_sam00000001", "Sam")
	assert_ok(lobby.handle(TableLobby.DM_CLIENT, "ban", {"who": actor_of("c_sam00000001")}))
	assert_eq(removed, ["c_sam00000001"] as Array[String])
	assert_err(admit("c_sam00000001", "Sam"), &"banned")


func test_the_x_card_never_says_who() -> void:
	admit("c_sam00000001", "Sam")
	notices.clear()
	assert_ok(lobby.handle("c_sam00000001", "x_card", {}))
	assert_eq(lobby.x_card_count(), 1)
	for n in notices:
		assert_false(String(n["text"]).contains("Sam"), "no name in: %s" % n["text"])
	var told_dm := notices.filter(func(n: Dictionary) -> bool: return n["to"] == "dm" and String(n["text"]).contains("X-card"))
	assert_eq(told_dm.size(), 1)


func test_a_players_view_holds_nothing_private() -> void:
	lobby.code_text = "SECRET-CODE"
	lobby.reach = {"headline": "SECRET-REACH"}
	lobby.setup["table/approve_joins"] = true
	admit("c_sam00000001", "Sam")
	lobby.handle(TableLobby.DM_CLIENT, "let_in", {"who": actor_of("c_sam00000001")})
	admit("c_waiting0001", "Wanda")  # still at the door
	var text := JSON.stringify(lobby.view_for("c_sam00000001"))
	for secret: String in ["SECRET-DM-NOTE", "SECRET-CODE", "SECRET-REACH", "c_sam00000001", "c_waiting0001", "Wanda", String(lobby.person("c_sam00000001")["resume"]), "fudging"]:
		assert_false(text.contains(secret), "a player's view doesn't contain %s" % secret)
	var dm_text := JSON.stringify(lobby.view_for(TableLobby.DM_CLIENT))
	assert_has(dm_text, "SECRET-DM-NOTE")
	assert_has(dm_text, "Wanda")


func test_live_setup_changes_are_checked() -> void:
	assert_err(lobby.handle(TableLobby.DM_CLIENT, "set_setup", {"key": "table/max_players", "value": 40}), &"out_of_range")
	assert_ok(lobby.handle(TableLobby.DM_CLIENT, "set_setup", {"key": "rules/ruleset", "value": "2024"}))
	assert_eq(lobby.setup["rules/ruleset"], "2024")


func test_ready_counts_only_players_who_are_here() -> void:
	admit("c_sam00000001", "Sam")
	admit("c_kim00000001", "Kim")
	lobby.handle("c_sam00000001", "ready", {"ready": true})
	assert_eq(lobby.ready_count(), Vector2i(1, 2))
	lobby.disconnected("c_kim00000001")
	assert_eq(lobby.ready_count(), Vector2i(1, 1))


func test_names_are_cleaned_and_kept_unique() -> void:
	admit("c_sam00000001", "  Sam\u0007  ")
	admit("c_sam00000002", "sam")
	assert_eq(lobby.person("c_sam00000001")["name"], "Sam")
	assert_eq(lobby.person("c_sam00000002")["name"], "sam (2)")


func test_two_people_never_share_a_public_id() -> void:
	admit("c_sam_000000001", "Sam")
	admit("c_kim_000000001", "Kim")  # same ending as Sam's id
	assert_ne(actor_of("c_sam_000000001"), actor_of("c_kim_000000001"))
	assert_false(actor_of("c_sam_000000001").contains("000000001"), "and the public id doesn't reveal the private one")


func test_the_dm_casts_heroes_taking_or_swapping() -> void:
	admit("c_sam00000001", "Sam")   # gets s1 (Avander) by name
	admit("c_kim00000001", "Kim")
	lobby.handle("c_kim00000001", "claim_seat", {"seat": "s2"})
	var sam := actor_of("c_sam00000001")
	var kim := actor_of("c_kim00000001")
	assert_ok(lobby.handle(TableLobby.DM_CLIENT, "assign_seat", {"who": kim, "seat": "s1", "swap": true}))
	assert_eq(lobby.person("c_kim00000001")["seat"], "s1")
	assert_eq(lobby.person("c_sam00000001")["seat"], "s2", "with swap, Sam takes Kim's old hero")
	assert_ok(lobby.handle(TableLobby.DM_CLIENT, "assign_seat", {"who": sam, "seat": "s1"}))
	assert_eq(lobby.person("c_kim00000001")["seat"], "", "without swap, Kim is unseated")
	assert_err(lobby.handle("c_sam00000001", "assign_seat", {"who": kim, "seat": "s2"}), &"dm_only")


func test_dealing_and_clearing_seats() -> void:
	admit("c_ann00000001", "Ann")
	admit("c_bob00000001", "Bob")
	assert_ok(lobby.handle(TableLobby.DM_CLIENT, "deal_seats", {}))
	assert_ne(String(lobby.person("c_ann00000001")["seat"]), "")
	assert_ne(lobby.person("c_ann00000001")["seat"], lobby.person("c_bob00000001")["seat"])
	assert_ok(lobby.handle(TableLobby.DM_CLIENT, "clear_seats", {}))
	assert_eq(lobby.person("c_bob00000001")["seat"], "")


func test_requests_go_to_the_dm_when_the_dm_casts() -> void:
	lobby.setup["seats/claim"] = false
	admit("c_kim00000001", "Kim")
	notices.clear()
	assert_ok(lobby.handle("c_kim00000001", "request_seat", {"seat": "s2"}))
	assert_eq(lobby.person("c_kim00000001")["seat"], "", "not taken: asked for")
	assert_eq(lobby.person("c_kim00000001")["wants"], "s2")
	assert_eq(notices[0]["to"], "dm")
	lobby.handle(TableLobby.DM_CLIENT, "assign_seat", {"who": actor_of("c_kim00000001"), "seat": "s2"})
	assert_eq(lobby.person("c_kim00000001")["wants"], "", "granted")


func test_stand_ins_cover_absent_heroes() -> void:
	admit("c_kim00000001", "Kim")
	assert_ok(lobby.handle(TableLobby.DM_CLIENT, "set_stand_in", {"seat": "s1", "who": actor_of("c_kim00000001")}))
	var seats: Array = lobby.view_for("c_kim00000001")["seats"]
	assert_eq(seats[0]["stand_in"], actor_of("c_kim00000001"))
	assert_ok(lobby.handle(TableLobby.DM_CLIENT, "set_stand_in", {"seat": "s1", "who": "dm"}))
	assert_err(lobby.handle(TableLobby.DM_CLIENT, "set_stand_in", {"seat": "s1", "who": "p_nobody"}), &"no_one")
	assert_ok(lobby.handle(TableLobby.DM_CLIENT, "set_stand_in", {"seat": "s1", "who": ""}))
	assert_eq(lobby.view_for(TableLobby.DM_CLIENT)["seats"][0]["stand_in"], "")


func test_who_may_act_for_a_hero() -> void:
	admit("c_sam00000001", "Sam")  # Avander (s1)
	admit("c_kim00000001", "Kim")
	var sam := actor_of("c_sam00000001")
	var kim := actor_of("c_kim00000001")
	assert_true(lobby.can_control(sam, "s1"))
	assert_true(lobby.can_control(HostSession.DM_ACTOR, "s1"), "the DM can always take over")
	assert_false(lobby.can_control(kim, "s1"), "another player can't")
	lobby.handle(TableLobby.DM_CLIENT, "set_stand_in", {"seat": "s1", "who": kim})
	assert_true(lobby.can_control(kim, "s1"), "unless the DM makes them the stand-in")
	assert_eq(Array(lobby.heroes_controlled_by(kim)), ["s1"])


func test_when_a_player_drops_mid_session_the_dm_takes_their_hero() -> void:
	lobby.setup["seats/absent"] = "dm_pilots"
	admit("c_sam00000001", "Sam")
	lobby.handle(TableLobby.DM_CLIENT, "start", {})
	notices.clear()
	lobby.disconnected("c_sam00000001")
	assert_eq(lobby.effective_stand_in("s1"), "dm")
	assert_eq(lobby.view_for(TableLobby.DM_CLIENT)["seats"][0]["controller"], "dm")
	var told := notices.filter(func(n: Dictionary) -> bool: return n["to"] == "dm" and String(n["text"]).contains("You're playing"))
	assert_eq(told.size(), 1, "the DM is told they're playing the hero now")
	var back := lobby.admit("c_sam00000001", "Sam", "", String(lobby.person("c_sam00000001")["resume"]))
	assert_ok(back, "they drop back in")
	assert_eq(lobby.person("c_sam00000001")["seat"], "s1")
	assert_eq(lobby.effective_stand_in("s1"), "", "and take their hero back")
	lobby.setup["seats/absent"] = "background"
	lobby.disconnected("c_sam00000001")
	assert_eq(lobby.effective_stand_in("s1"), "", "with 'stays in the background', nobody plays them")


func test_newcomers_can_join_a_running_session() -> void:
	lobby.handle(TableLobby.DM_CLIENT, "start", {})
	assert_eq(admit("c_new00000001", "Nia").value["status"], TableLobby.HERE, "late join on: straight in")
	lobby.setup["table/late_join"] = false
	assert_eq(admit("c_new00000002", "Ola").value["status"], TableLobby.WAITING, "late join off: the DM lets them in")


func test_the_dm_removes_a_character_from_the_table_cleanly() -> void:
	admit("c_sam00000001", "Sam")  # seated as Avander (s1)
	var removed_seats: Array[String] = []
	lobby.seat_removed.connect(func(id: String) -> void: removed_seats.append(id))
	assert_err(lobby.handle("c_sam00000001", "remove_seat", {"seat": "s1"}), &"dm_only")
	notices.clear()
	assert_ok(lobby.handle(TableLobby.DM_CLIENT, "remove_seat", {"seat": "s1"}))
	assert_eq(removed_seats, ["s1"] as Array[String])
	assert_eq(lobby.person("c_sam00000001")["seat"], "", "Sam stands up")
	assert_false(JSON.stringify(lobby.setup["seats"]).contains("\"s1\""), "the seat is gone")
	assert_eq(notices.filter(func(n: Dictionary) -> bool: return n["to"] == "c_sam00000001").size(), 1, "and Sam is told")


func test_a_saved_table_keeps_its_join_secret_across_restarts() -> void:
	var setup := TableSetup.preset(TableSetup.PRESET_STANDARD_2014)
	setup["table/campaign_name"] = "Secret keeping test"
	var saved := TableProfiles.save(setup)
	assert_ok(saved)
	var id := String(saved.value)
	assert_eq(TableProfiles.secret_of(id), "", "a new table has no secret yet")
	assert_true(TableProfiles.keep_secret(id, "0a0b0c0d"))
	assert_eq(TableProfiles.secret_of(id), "0a0b0c0d", "kept beside the setup")
	assert_ok(TableProfiles.save(setup, id))
	assert_eq(TableProfiles.secret_of(id), "0a0b0c0d", "saving the setup again doesn't forget it")
	TableProfiles.delete(id)
