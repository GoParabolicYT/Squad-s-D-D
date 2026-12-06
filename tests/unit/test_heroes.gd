extends TestCase
## Hero sheets (core/heroes/hero_sheet.gd) and how the lobby hands them out: a player gets their own hero's
## save file, sees only what the table allows of the others, and edits only what the DM allows.

var lobby: TableLobby


func before_each() -> void:
	lobby = TableLobby.new()
	lobby.setup["seats"] = TableSetup.validate_seats([{"id": "avander", "character": "Avander"}, {"id": "brisky", "character": "Brisky"}]).value
	lobby.ensure_heroes()
	lobby.add_dm("Dee")
	lobby.admit("c_sam00000001", "Sam", "", "")
	lobby.admit("c_kim00000001", "Kim", "", "")
	lobby.handle("c_sam00000001", "claim_seat", {"seat": "avander"})
	lobby.handle("c_kim00000001", "claim_seat", {"seat": "brisky"})


func after_each() -> void:
	lobby = null


func test_every_seat_gets_a_sheet() -> void:
	assert_true(lobby.heroes.has("avander"))
	assert_eq(int(lobby.heroes["avander"]["level"]), int(lobby.setup["rules/starting_level"]))


func test_clean_keeps_numbers_in_range_and_drops_junk() -> void:
	var s := HeroSheet.clean({"level": 99, "abilities": {"str": 50, "dex": 14}, "skills": ["Stealth", "Lockpicking"], "inventory": [{"name": "Rope", "qty": 2}, {"name": ""}, "junk"]}, "x")
	assert_eq(s["level"], 20)
	assert_eq(s["abilities"]["str"], 30)
	assert_eq(s["abilities"]["dex"], 14)
	assert_eq(s["skills"], ["Stealth"])
	assert_eq((s["inventory"] as Array).size(), 1)


func test_numbers_explain_themselves() -> void:
	var s := HeroSheet.clean({"level": 5, "abilities": {"dex": 16}, "skills": ["Stealth"], "expertise": ["Stealth"]}, "brisky")
	var b := HeroSheet.skill_breakdown(s, "Stealth")
	assert_eq(b.total(), 3 + 3 + 3, "Dex +3, proficiency +3, expertise +3 at level 5")
	assert_eq(HeroSheet.proficiency(1), 2)
	assert_eq(HeroSheet.proficiency(17), 6)


func test_a_player_gets_their_own_sheet_and_only_a_glimpse_of_others() -> void:
	lobby.setup["play/party_hp"] = "status"
	var sam_view: Dictionary = lobby.view_for("c_sam00000001")["heroes"]
	assert_true((sam_view["avander"] as Dictionary).has("abilities"), "his own hero in full")
	assert_false((sam_view["brisky"] as Dictionary).has("abilities"), "not Brisky's stats")
	assert_false((sam_view["brisky"] as Dictionary).has("inventory"), "or inventory")
	assert_eq(sam_view["brisky"]["health"], "Healthy")
	var dm_view: Dictionary = lobby.view_for(TableLobby.DM_CLIENT)["heroes"]
	assert_true((dm_view["brisky"] as Dictionary).has("abilities"), "the DM sees every sheet")


func test_players_edit_only_what_the_table_allows() -> void:
	lobby.setup["play/player_sheets"] = "inventory"
	var edit := (lobby.heroes["avander"] as Dictionary).duplicate(true)
	edit["level"] = 20
	edit["inventory"] = [{"name": "Grappling hook", "qty": 1}]
	edit["hp"] = {"max": 999, "current": 3, "temp": 0}
	assert_ok(lobby.handle("c_sam00000001", "edit_hero", {"sheet": edit}))
	var now: Dictionary = lobby.heroes["avander"]
	assert_eq(now["level"], 1, "the level is the DM's")
	assert_eq(now["inventory"][0]["name"], "Grappling hook", "the inventory is his")
	assert_eq(now["hp"]["current"], 3, "so is damage taken")
	assert_eq(now["hp"]["max"], 10, "but not the maximum")
	lobby.setup["play/player_sheets"] = "none"
	assert_err(lobby.handle("c_sam00000001", "edit_hero", {"sheet": edit}), &"dm_keeps")


func test_the_dm_catches_a_hero_up_or_starts_everyone_over() -> void:
	var changed: Array[String] = []
	lobby.hero_changed.connect(func(id: String) -> void: changed.append(id))
	var caught_up := (lobby.heroes["avander"] as Dictionary).duplicate(true)
	caught_up["level"] = 3
	assert_ok(lobby.handle(TableLobby.DM_CLIENT, "set_hero", {"id": "avander", "sheet": caught_up}))
	assert_eq(lobby.heroes["avander"]["level"], 3)
	assert_err(lobby.handle("c_sam00000001", "set_hero", {"id": "avander", "sheet": caught_up}), &"dm_only")
	assert_ok(lobby.handle(TableLobby.DM_CLIENT, "reset_heroes", {}))
	assert_eq(lobby.heroes["avander"]["level"], 1, "start over: fresh sheets")
	assert_true(changed.has("brisky"), "every hero is saved again")


func test_a_story_chapter_is_dm_only_but_the_day_and_the_choice_are_shared() -> void:
	lobby.setup["story/chapter"] = "d2c1"
	lobby.setup["story/day"] = 2
	lobby.setup["story/start"] = "continue"
	var seen: Dictionary = lobby.view_for("c_sam00000001")["setup"]
	assert_false(seen.has("story/chapter"))
	assert_eq(seen["story/day"], 2)
	assert_eq(seen["story/start"], "continue", "players are told whether the DM continues or starts over")
	assert_ok(TableSetup.validate("story/chapter", "d3c2"))
	assert_err(TableSetup.validate("story/chapter", "../../etc"), &"bad_value")
