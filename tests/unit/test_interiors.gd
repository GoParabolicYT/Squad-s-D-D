extends TestCase
## InteriorModule (core/interiors/interior_module.gd): doors and stairs between places, where each hero is,
## and which place every screen shows (follow the turn, everyone their own, the DM's focus).

const Kit := preload("res://tests/unit/test_table_kit.gd")

var s: StateStore


static func store_with_interiors(extra: Dictionary = {}) -> StateStore:
	var reg := ActionRegistry.new()
	TableModule.register(reg)
	InteriorModule.register(reg)
	var state := {"format": 1}
	TableModule.initial(state)
	InteriorModule.initial(state)
	state.merge(extra, true)
	return StateStore.new(reg, state)


func before_each() -> void:
	s = store_with_interiors({"heroes": {"characters": {
		"c_ayla": {"sheet": {"name": "Ayla", "abilities": {"str": 12}}, "meta": {"seat": "ayla", "owner": "p1"}},
		"c_kel": {"sheet": {"name": "Bren", "abilities": {"str": 10}}, "meta": {"seat": "bren", "owner": "p2"}}}}})
	assert_ok(Kit.blank_map(s))
	assert_ok(Kit.run(s, TableModule.MAP_CREATE, {"id": "inn", "name": "Inn floor", "cols": 8, "rows": 8}))
	assert_ok(Kit.token(s, "ayla_t", [4.5, 4.5], {"owner": "p1", "hero": "ayla"}))
	assert_ok(Kit.run(s, InteriorModule.SPACE_SET, {"map": "inn", "name": "The Copper Kettle", "kind": "tavern"}))
	assert_ok(Kit.run(s, InteriorModule.PORTAL_SET, {"portal": {"id": "front", "name": "the front door", "kind": "door",
		"a": {"space": "m", "at": [5, 4.5]}, "b": {"space": "inn", "at": [4, 7.5]}}}))


func _use(hero: String, actor: String, portal: String = "front") -> Result:
	return Kit.run(s, InteriorModule.USE, {"portal": portal, "heroes": [hero]}, actor, Kit.PLAYER)


func _hero_tok(map_id: String, hero: String) -> Dictionary:
	return InteriorModule.hero_token(TableData.map_of(s.state, map_id), hero)


func test_going_through_a_door_moves_the_mini_inside_and_undo_brings_it_back() -> void:
	assert_ok(_use("ayla", "p1"))
	assert_true(_hero_tok("m", "ayla").is_empty(), "the mini left the street")
	var inside := _hero_tok("inn", "ayla")
	assert_false(inside.is_empty(), "and stands in the tavern")
	assert_eq(String(inside["id"]), "ayla_t", "the same mini, same id")
	assert_true(TableData.token_pos(inside).distance_to(Vector2(4, 7.5)) < 1.5, "right by the door")
	assert_eq(String(InteriorModule.location(s.state, "ayla")["space"]), "inn")
	assert_ok(Kit.run(s, StateStore.UNDO, {}, "p1", Kit.PLAYER))
	assert_false(_hero_tok("m", "ayla").is_empty(), "back on the street")
	assert_true(_hero_tok("inn", "ayla").is_empty())


func test_you_walk_up_to_a_door_first_and_a_locked_one_asks_how_you_get_in() -> void:
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "ayla_t", "path": [[1.5, 1.5]]}))
	assert_err(_use("ayla", "p1"), &"too_far")
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "ayla_t", "path": [[4.5, 4.5]]}))
	assert_ok(Kit.run(s, InteriorModule.PORTAL_LOCK, {"id": "front", "locked": true}))
	var r := _use("ayla", "p1")
	assert_err(r, &"locked")
	assert_true(r.message.contains("key"), "it says what you could try")
	assert_ok(Kit.run(s, InteriorModule.USE, {"portal": "front", "heroes": ["ayla"]}), "the DM can always let them through")


func test_players_move_only_their_own_heroes_and_spectators_none() -> void:
	assert_err(_use("ayla", "p2"), &"not_yours")
	assert_err(Kit.run(s, InteriorModule.USE, {"portal": "front", "heroes": ["ayla"]}, "watcher", CommandContext.SPECTATOR), &"spectator")
	assert_err(Kit.run(s, InteriorModule.PORTAL_SET, {"portal": {"a": {"space": "m", "at": [1, 1]}, "b": {"space": "inn", "at": [1, 1]}}}, "p1", Kit.PLAYER), &"dm_only")


func test_hidden_portals_are_unknown_to_players_until_revealed() -> void:
	assert_ok(Kit.run(s, InteriorModule.PORTAL_SET, {"portal": {"id": "cellar", "name": "the cellar hatch", "kind": "trapdoor", "hidden": true,
		"a": {"space": "m", "at": [4.5, 5]}, "b": {"space": "inn", "at": [1.5, 1.5]}}}))
	assert_err(_use("ayla", "p1", "cellar"), &"no_portal")
	var seen := InteriorModule.project(s.state, {"id": "p1", "role": "player"})
	assert_false((seen["portals"] as Dictionary).has("cellar"), "never sent to players")
	assert_true((InteriorModule.project(s.state, {"id": "dm", "role": "dm"})["portals"] as Dictionary).has("cellar"))
	assert_ok(Kit.run(s, InteriorModule.PORTAL_REVEAL, {"id": "cellar"}))
	assert_ok(_use("ayla", "p1", "cellar"))


func test_the_cameras_follow_whose_turn_it_is_unless_the_dm_says_otherwise() -> void:
	assert_ok(Kit.token(s, "kel_t", [2.5, 2.5], {"owner": "p2", "hero": "bren"}))
	assert_ok(_use("ayla", "p1"))
	assert_ok(Kit.run(s, InteriorModule.TURN, {"hero": "ayla"}))
	var v := InteriorModule.view_for(s.state, "bren", false)
	assert_eq(String(v["space"]), "inn", "Bren's screen goes into the tavern for Ayla's turn")
	assert_eq(String(v["reason"]), "turn")
	assert_eq(TableData.map_for(s.state, "p2"), "inn", "and the table screen itself takes her there")
	assert_eq(TableData.map_for(s.state, "dm"), "inn", "the DM's too")
	assert_eq(String(InteriorModule.view_for(s.state, "bren", false, false)["space"]), "m", "unless she opted out of following")
	assert_ok(Kit.run(s, InteriorModule.MODE, {"mode": "own"}))
	assert_eq(String(InteriorModule.view_for(s.state, "bren", false)["space"]), "m", "free roam: her own place")
	assert_eq(TableData.map_for(s.state, "p2"), "m")
	assert_eq(TableData.map_for(s.state, "p1"), "inn")
	assert_ok(Kit.run(s, InteriorModule.FOCUS, {"space": "m", "at": [7.5, 7.5], "zoom": 12}))
	var f := InteriorModule.view_for(s.state, "ayla", false)
	assert_eq(String(f["space"]), "m", "the DM points everyone at the street")
	assert_eq(String(f["reason"]), "focus")
	assert_eq(TableData.map_for(s.state, "p1"), "m", "Ayla's player is shown the street")
	assert_eq(String((TableData.root(s.state)["look"] as Dictionary).get("map", "")), "m", "and the table's own Look here glides the cameras")
	assert_ok(Kit.run(s, InteriorModule.RELEASE, {}))
	assert_eq(String(InteriorModule.camera(s.state)["mode"]), "own", "back to how it was before the focus")
	assert_err(Kit.run(s, InteriorModule.FOCUS, {"space": "m", "at": [1, 1]}, "p1", Kit.PLAYER), &"dm_only")


func test_a_private_place_is_never_shown_to_outsiders() -> void:
	assert_ok(Kit.token(s, "kel_t", [2.5, 2.5], {"owner": "p2", "hero": "bren"}))
	assert_ok(Kit.run(s, InteriorModule.SPACE_SET, {"map": "inn", "private": true}))
	assert_ok(_use("ayla", "p1"))
	assert_ok(Kit.run(s, InteriorModule.TURN, {"hero": "ayla"}))
	var v := InteriorModule.view_for(s.state, "bren", false)
	assert_eq(String(v["space"]), "m", "Bren stays with her own hero")
	assert_eq(String(v["elsewhere"]), "ayla", "and is told it's Ayla's turn, elsewhere")
	assert_eq(TableData.map_for(s.state, "p2"), "m", "her table screen stays out of the private room")
	assert_eq(TableData.map_for(s.state, "p1"), "inn")
	assert_eq(String(InteriorModule.view_for(s.state, "", true)["space"]), "inn", "the DM follows the turn")
	var seen := InteriorModule.project(s.state, {"id": "p2", "role": "player"})
	assert_eq(String(((seen["where"] as Dictionary)["ayla"] as Dictionary)["space"]), InteriorModule.ELSEWHERE)
	var own := InteriorModule.project(s.state, {"id": "p1", "role": "player"})
	assert_eq(String(((own["where"] as Dictionary)["ayla"] as Dictionary)["space"]), "inn", "Ayla's player knows where Ayla is")


func test_stepping_out_to_the_world_map_parks_the_mini_and_coming_back_restores_it() -> void:
	assert_ok(Kit.run(s, InteriorModule.PORTAL_SET, {"portal": {"id": "out", "name": "the road door", "kind": "door",
		"a": {"space": "overland", "place": "millford"}, "b": {"space": "inn", "at": [7.5, 4.5]}}}))
	assert_ok(_use("ayla", "p1"))
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "inn", "id": "ayla_t", "path": [[6.5, 4.5]]}))
	assert_ok(_use("ayla", "p1", "out"))
	assert_true(_hero_tok("inn", "ayla").is_empty())
	var loc := InteriorModule.location(s.state, "ayla")
	assert_eq(String(loc["space"]), InteriorModule.OVERLAND)
	assert_eq(String((loc["token"] as Dictionary)["id"]), "ayla_t", "the mini waits with the party")
	assert_ok(_use("ayla", "p1", "out"))
	assert_eq(String(_hero_tok("inn", "ayla").get("id", "")), "ayla_t", "the same mini comes back in")


func test_the_dm_can_put_several_heroes_anywhere_and_they_spread_out() -> void:
	assert_ok(Kit.run(s, InteriorModule.PLACE, {"heroes": ["ayla", "bren"], "space": "inn", "at": [3.5, 3.5]}))
	var a := _hero_tok("inn", "ayla")
	var b := _hero_tok("inn", "bren")
	assert_false(a.is_empty())
	assert_false(b.is_empty(), "a hero with no mini yet gets one")
	assert_eq(String(b["name"]), "Bren", "named from her character sheet")
	assert_ne(TableData.token_pos(a), TableData.token_pos(b), "never on top of each other")
	assert_err(Kit.run(s, InteriorModule.PLACE, {"heroes": ["ayla"], "space": "inn", "at": [3.5, 3.5]}, "p1", Kit.PLAYER), &"dm_only")


func test_the_dm_sends_everyone_somewhere_and_one_undo_brings_them_back() -> void:
	assert_ok(Kit.token(s, "kel_t", [2.5, 2.5], {"owner": "p2", "hero": "bren"}))
	assert_eq(JsonUtil.stringify(InteriorModule.heroes_in_play(s.state)), JsonUtil.stringify(["ayla", "bren"]), "'all' means every hero mini")
	var cmd := InteriorModule.teleport_command("all", "inn", [3.5, 3.5])
	assert_eq(StringName(cmd["type"]), InteriorModule.TELEPORT)
	assert_err(Kit.run(s, InteriorModule.TELEPORT, cmd["payload"], "p1", Kit.PLAYER), &"dm_only")
	assert_ok(Kit.run(s, InteriorModule.TELEPORT, cmd["payload"]))
	var a := _hero_tok("inn", "ayla")
	var b := _hero_tok("inn", "bren")
	assert_false(a.is_empty(), "Ayla is in the tavern")
	assert_false(b.is_empty(), "and so is Bren")
	assert_true(_hero_tok("m", "ayla").is_empty() and _hero_tok("m", "bren").is_empty(), "nobody is left on the street")
	assert_ne(TableData.token_pos(a), TableData.token_pos(b), "free squares, never on top of each other")
	assert_true(TableData.token_pos(a).distance_to(Vector2(3.5, 3.5)) < 2.0, "round the spot the DM picked")
	assert_eq(TableData.map_for(s.state, "p1"), "inn", "Ayla's player's screen goes there")
	assert_eq(TableData.map_for(s.state, "p2"), "inn", "and Bren's")
	assert_ok(Kit.run(s, StateStore.UNDO, {}))
	assert_false(_hero_tok("m", "ayla").is_empty(), "one undo puts Ayla back")
	assert_false(_hero_tok("m", "bren").is_empty(), "and Bren")
	assert_true(_hero_tok("inn", "ayla").is_empty())


func test_a_teleport_lands_at_a_door_or_the_way_in_and_says_why_it_cannot() -> void:
	assert_ok(Kit.run(s, InteriorModule.TELEPORT, InteriorModule.teleport_command(["ayla"], "inn", [], "front")["payload"]))
	assert_true(TableData.token_pos(_hero_tok("inn", "ayla")).distance_to(Vector2(4, 7.5)) < 1.6, "just inside the tavern's front door")
	assert_ok(Kit.run(s, InteriorModule.TELEPORT, {"heroes": ["ayla"], "space": "m"}))
	assert_true(TableData.token_pos(_hero_tok("m", "ayla")).distance_to(Vector2(5, 4.5)) < 1.6, "no spot given: by the way in")
	assert_err(Kit.run(s, InteriorModule.TELEPORT, {"heroes": ["ayla"], "portal": "nope"}), &"no_portal")
	assert_err(Kit.run(s, InteriorModule.TELEPORT, {"heroes": ["ayla"], "space": "attic"}), &"no_map")
	assert_err(Kit.run(s, InteriorModule.TELEPORT, {"heroes": ["ayla"], "space": "inn", "at": [99, 99]}), &"off_map")
	assert_err(Kit.run(s, InteriorModule.TELEPORT, {"heroes": [], "space": "inn"}), &"no_heroes")
	assert_err(Kit.run(s, InteriorModule.TELEPORT, {"heroes": ["ayla"]}), &"no_place")


func test_every_door_says_where_it_leads_and_every_place_has_a_way_out() -> void:
	var street := InteriorModule.portals_in(s.state, "m", false)
	assert_eq(InteriorModule.portal_hint(s.state, street[0]), "Enter The Copper Kettle")
	var inside := InteriorModule.portals_in(s.state, "inn", false)
	assert_true(InteriorModule.portal_hint(s.state, inside[0]).begins_with("Out to "), "and from inside, the way back out")
	assert_ok(Kit.run(s, TableModule.MAP_CREATE, {"id": "loft", "name": "Loft", "cols": 6, "rows": 6}))
	assert_ok(Kit.run(s, InteriorModule.SPACE_SET, {"map": "loft", "name": "The Copper Kettle: Loft", "kind": "tavern"}))
	assert_ok(Kit.run(s, InteriorModule.PORTAL_SET, {"portal": {"id": "stair", "name": "the stairs", "kind": "stairs", "locked": true,
		"a": {"space": "inn", "at": [1.5, 1.5]}, "b": {"space": "loft", "at": [1.5, 1.5]}}}))
	var up: Dictionary = {}
	for p in InteriorModule.portals_in(s.state, "inn", false):
		if String(p["id"]) == "stair":
			up = p
	assert_eq(InteriorModule.portal_hint(s.state, up), "Take the stairs to The Copper Kettle: Loft (locked)")
	assert_true(InteriorModule.spaces_without_exit(s.state).is_empty(), "every place has a visible way out")
	assert_ok(Kit.run(s, InteriorModule.PORTAL_REVEAL, {"id": "stair", "hidden": true}))
	assert_has(InteriorModule.spaces_without_exit(s.state), "loft", "a loft whose only stair is hidden is flagged")
	var dests := InteriorModule.destinations(s.state)
	assert_eq(String(dests[0]["space"]), InteriorModule.OVERLAND, "the world map comes first")
	var spots := -1
	for d: Dictionary in dests:
		if String(d["space"]) == "inn":
			spots = (d["spots"] as Array).size()
	assert_eq(spots, 2, "the tavern offers its front door and its (hidden) stairs as spots for the DM")
	# a gate with both ends on one map says what it is, not where it goes
	assert_ok(Kit.run(s, InteriorModule.PORTAL_SET, {"portal": {"id": "yard_gate", "kind": "gate", "locked": true,
		"a": {"space": "inn", "at": [1.5, 5.5]}, "b": {"space": "inn", "at": [2.5, 5.5]}}}))
	assert_eq(InteriorModule.portal_hint(s.state, _entry("inn", "yard_gate")), "Through the gate (locked)")
	# out on a village street, its own road to the world map leads away from it ("the open road", not "Millford");
	# a building's door onto that town still names the town
	assert_ok(Kit.run(s, InteriorModule.SPACE_SET, {"map": "m", "name": "Millford", "kind": "village", "place": "millford"}))
	assert_ok(Kit.run(s, InteriorModule.SPACE_SET, {"map": "inn", "name": "The Copper Kettle", "kind": "tavern", "place": "millford"}))
	assert_ok(Kit.run(s, InteriorModule.PORTAL_SET, {"portal": {"id": "road", "kind": "path",
		"a": {"space": "m", "at": [0.5, 4.5]}, "b": {"space": InteriorModule.OVERLAND, "place": "millford"}}}))
	assert_ok(Kit.run(s, InteriorModule.PORTAL_SET, {"portal": {"id": "back", "kind": "door",
		"a": {"space": "inn", "at": [7.5, 4.5]}, "b": {"space": InteriorModule.OVERLAND, "place": "millford"}}}))
	assert_eq(InteriorModule.portal_hint(s.state, _entry("m", "road")), "On to the open road")
	assert_eq(InteriorModule.portal_hint(s.state, _entry("inn", "back")), "Out to Millford", "a building's door names its town (here from the town's own street map, as the world map has no Millford)")


func test_a_hero_mini_always_belongs_to_its_player_so_their_fog_sees_through_it() -> void:
	# Bren has no mini yet: the one the DM's PLACE makes is her player's, so p2's fog opens around it
	assert_ok(Kit.run(s, InteriorModule.PLACE, {"heroes": ["bren"], "space": "inn", "at": [3.5, 3.5]}))
	var b := _hero_tok("inn", "bren")
	assert_eq(String(b.get("owner", "")), "p2", "a fresh mini belongs to the player who claimed the hero")
	assert_has(VisionQuery.visible_ids(s.state, "inn", "p2")["tokens"], String(b["id"]), "and that player sees it")
	assert_ok(Kit.run(s, StateStore.UNDO, {}))
	# a mini the DM laid down without an owner gets one when it goes through a door, and keeps it coming back
	assert_ok(Kit.token(s, "kel_t", [5.5, 4.5], {"hero": "bren"}))
	assert_ok(Kit.run(s, InteriorModule.USE, {"portal": "front", "heroes": ["bren"]}))
	var inside := _hero_tok("inn", "bren")
	assert_eq(String(inside.get("owner", "")), "p2", "through the door, it's her player's")
	assert_has(VisionQuery.visible_ids(s.state, "inn", "p2")["tokens"], String(inside["id"]))
	assert_ok(_use("bren", "p2"), "so her player can walk her back out")
	assert_has(VisionQuery.visible_ids(s.state, "m", "p2")["tokens"], String(_hero_tok("m", "bren")["id"]), "and still sees her")
	assert_ok(_use("ayla", "p1"))
	assert_eq(String(_hero_tok("inn", "ayla").get("owner", "")), "p1", "an owned mini keeps its owner")


func test_players_get_each_move_without_hidden_doors_or_private_rooms() -> void:
	var p1 := {"id": "p1", "role": "player"}
	var p2 := {"id": "p2", "role": "player"}
	assert_ok(Kit.run(s, InteriorModule.PORTAL_SET, {"portal": {"id": "cellar", "name": "the cellar hatch", "kind": "trapdoor", "hidden": true,
		"a": {"space": "m", "at": [4.5, 5]}, "b": {"space": "inn", "at": [1.5, 1.5]}}}))
	assert_null(InteriorModule.project_event(_last(InteriorModule.PORTAL_CHANGED), p1, s.state), "a hidden door never goes out")
	assert_ok(Kit.run(s, InteriorModule.USE, {"portal": "cellar", "heroes": ["ayla"]}))
	var moved := _last(InteriorModule.WHERE_CHANGED)
	assert_eq(String((moved["payload"] as Dictionary)["via"]), "the cellar hatch", "the DM's history names it")
	var seen: Variant = InteriorModule.project_event(moved, p2, s.state)
	assert_true(seen is Dictionary, "a move in a public place is sent as an event, not a snapshot")
	assert_false(JsonUtil.stringify(seen).contains("cellar hatch"), "but never names the hidden door")
	assert_eq(String((((seen as Dictionary)["payload"] as Dictionary)["after"] as Dictionary)["space"]), "inn")
	assert_eq(InteriorModule.project_event(moved, {"id": "dm", "role": "dm"}, s.state), moved, "the DM gets it as it is")
	assert_ok(Kit.run(s, InteriorModule.SPACE_SET, {"map": "inn", "private": true}))
	assert_not_null(InteriorModule.project_event(_last(InteriorModule.SPACE_CHANGED), p2, s.state), "a place's own settings go as they are")
	assert_ok(Kit.run(s, InteriorModule.PLACE, {"heroes": ["ayla"], "space": "m", "at": [2.5, 2.5]}))
	var out := _last(InteriorModule.WHERE_CHANGED)
	assert_null(InteriorModule.project_event(out, p2, s.state), "leaving a private room: someone else's player gets a fresh snapshot")
	assert_not_null(InteriorModule.project_event(out, p1, s.state), "Ayla's own player gets the event")
	assert_ok(Kit.run(s, InteriorModule.PORTAL_REVEAL, {"id": "cellar"}))
	assert_null(InteriorModule.project_event(_last(InteriorModule.PORTAL_CHANGED), p1, s.state), "a reveal comes by snapshot")


func _last(type: StringName) -> Dictionary:
	for i in range(s.history.size() - 1, -1, -1):
		var e: Dictionary = s.history[i].to_dict()
		if StringName(str(e.get("type", ""))) == type:
			return e
	return {}


func _entry(space: String, id: String) -> Dictionary:
	for p in InteriorModule.portals_in(s.state, space, true):
		if String(p["id"]) == id:
			return p
	return {}


func test_everything_replays_to_the_same_state() -> void:
	assert_ok(_use("ayla", "p1"))
	assert_ok(Kit.run(s, InteriorModule.TURN, {"hero": "ayla"}))
	assert_ok(Kit.run(s, InteriorModule.FOCUS, {"space": "inn", "at": [2.5, 2.5]}))
	var fresh := store_with_interiors()
	var start := {"format": 1, "heroes": (s.state["heroes"] as Dictionary).duplicate(true)}
	TableModule.initial(start)
	InteriorModule.initial(start)
	assert_ok(fresh.replay(s.history, start))
	assert_eq(JsonUtil.stringify(fresh.state), JsonUtil.stringify(s.state), "reducers are deterministic")


func test_the_loading_screen_says_where_and_why() -> void:
	assert_ok(Kit.token(s, "kel_t", [2.5, 2.5], {"owner": "p2", "hero": "bren"}))
	assert_ok(_use("ayla", "p1"))
	assert_ok(Kit.run(s, InteriorModule.TURN, {"hero": "ayla"}))
	var d := SpaceDirector.destination(s.state, "inn", "bren", false, 3)
	assert_eq(String(d["title"]), "The Copper Kettle")
	assert_eq(String(d["mode"]), "turn", "Bren's screen is following Ayla's turn")
	assert_eq(String(d["who"]), "Ayla")
	assert_has(d["tips_tags"], "tavern")
	assert_has(d["art_tags"], "tavern")
	assert_eq(String(SpaceDirector.destination(s.state, "inn", "ayla", false)["mode"]), "enter", "Ayla herself is just going in")
	assert_ok(Kit.run(s, InteriorModule.FOCUS, {"space": "m", "at": [1.5, 1.5]}))
	assert_eq(String(SpaceDirector.destination(s.state, "m", "bren", false)["mode"]), "focus")
