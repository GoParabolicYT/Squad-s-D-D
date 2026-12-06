extends TestCase
## The lobby's heroes as glue over the one character model (core/heroes/lobby_heroes.gd over core/character):
## hosting links every seat to its party starter character, sitting in a seat makes you its owner, "Start
## over" resets it (the old version is archived), and rolls use the character's own numbers.

const HEROES := ["avander", "brisky"]

var host: HostSession
var lobby: TableLobby
var dm: ClientSession
var loop: LoopbackTransport
var ends: Array[Transport] = []


func before_each() -> void:
	lobby = TableLobby.new()
	lobby.setup = TableSetup.preset(TableSetup.PRESET_STANDARD_2014)
	lobby.setup["seats"] = TableSetup.validate_seats([{"id": "avander", "character": "Avander"}, {"id": "brisky", "character": "Brisky"}]).value
	loop = LoopbackTransport.new()
	host = HostSession.new(StateStore.new(Modules.registry(), Modules.initial_state()), loop, lobby)
	var dm_end := LoopbackTransport.new()
	LoopbackTransport.link(loop, dm_end)
	dm = ClientSession.new(StateStore.new(Modules.registry()), dm_end, "Dee", host.dm_key)
	ends = [loop, dm_end]
	_pump()


func after_each() -> void:
	for t in ends:
		t.close()
	_pump()
	ends.clear()
	host = null
	lobby = null
	dm = null
	loop = null


func _pump() -> void:
	for i in 6:
		for t in ends:
			t.poll()


func _player(display_name: String) -> ClientSession:
	var end := LoopbackTransport.new()
	LoopbackTransport.link(loop, end)
	ends.append(end)
	var s := ClientSession.new(StateStore.new(Modules.registry()), end, display_name, "", {"client_id": "c_" + display_name.to_lower() + "_0000000001"})
	_pump()
	return s


func test_hosting_links_every_seat_to_its_starter_character() -> void:
	host.link_heroes()
	var linked := LobbyHeroes.linked(host.store.state)
	for hero: String in HEROES:
		assert_true(linked.has(hero), "%s has a character" % hero)
	var cards: Dictionary = dm.lobby.get("heroes", {})
	_pump()
	cards = dm.lobby.get("heroes", {})
	assert_eq(String((cards["avander"] as Dictionary)["name"]), "Avander", "from content/characters/party/avander.json")
	assert_false((cards["avander"] as Dictionary).has("sheet"), "the lobby carries public cards, never a sheet")
	host.link_heroes()
	assert_eq(LobbyHeroes.linked(host.store.state).size(), HEROES.size(), "hosting again doesn't duplicate anyone")


func test_whoever_sits_in_a_seat_owns_its_character() -> void:
	host.link_heroes()
	var sam := _player("Sam")
	sam.lobby_request("claim_seat", {"seat": "avander"})
	_pump()
	var chr := String(LobbyHeroes.linked(host.store.state)["avander"])
	assert_eq(String((CharacterModule.record(host.store.state, chr)["meta"] as Dictionary)["owner"]), sam.actor, "Sam owns Avander now")
	sam.lobby_request("claim_seat", {"seat": ""})
	_pump()
	assert_eq(String((CharacterModule.record(host.store.state, chr)["meta"] as Dictionary)["owner"]), "", "and gives him back when he stands up")


func test_start_over_resets_the_characters_and_keeps_the_old_ones() -> void:
	host.link_heroes()
	var chr := String(LobbyHeroes.linked(host.store.state)["avander"])
	dm.lobby_request("reset_heroes")
	_pump()
	assert_true(CharacterModule.archive(host.store.state, chr).size() >= 1, "the old Avander is in the archive")


func test_rolls_use_the_characters_own_numbers() -> void:
	host.link_heroes()
	var chr := String(LobbyHeroes.linked(host.store.state)["brisky"])
	var mods := LobbyHeroes.check_modifiers(host.store.state, chr, "Stealth")
	assert_false(mods.is_empty(), "Stealth has a breakdown on Brisky's sheet")
	var dex := LobbyHeroes.check_modifiers(host.store.state, chr, "Dexterity check")
	assert_eq(dex.size(), 1)
	assert_eq(LobbyHeroes.check_modifiers(host.store.state, chr, "Juggling"), [], "an unknown check adds nothing")


func test_lobby_sheet_ops_point_to_the_character_sheet() -> void:
	var r := lobby.handle(TableLobby.DM_CLIENT, "set_hero", {"id": "avander", "sheet": {}})
	assert_err(r, &"use_sheet")


func test_six_seats_with_a_placeholder_for_the_sixth_hero() -> void:
	var seats := TableSetup.party_seats()
	assert_true(seats.size() >= 6, "room for six players")
	var by_id := {}
	for s: Variant in seats:
		by_id[String((s as Dictionary)["id"])] = s
	assert_eq(String((by_id.get("vax", {}) as Dictionary).get("color", "")), "#ff8fd0", "Vax's seat matches his pink ring")
	lobby.setup["seats"] = TableSetup.validate_seats([{"id": "hero6", "character": "Hero 6"}]).value
	host.link_heroes()
	var chr := String(LobbyHeroes.linked(host.store.state).get("hero6", ""))
	assert_false(chr.is_empty(), "the generic seat gets a placeholder character")
	assert_eq(CharacterOps.name_of(CharacterModule.record(host.store.state, chr)), "Hero 6")


func test_removing_a_seat_unlinks_its_character_and_keeps_the_sheet() -> void:
	host.link_heroes()
	var chr := String(LobbyHeroes.linked(host.store.state)["brisky"])
	var gone := [""]
	host.hero_removed.connect(func(hero: String, _c: String) -> void: gone[0] = hero)
	dm.lobby_request("remove_seat", {"seat": "brisky"})
	_pump()
	assert_eq(gone[0], "brisky", "the table hears it (to drop the token)")
	assert_false(LobbyHeroes.linked(host.store.state).has("brisky"), "unlinked from the seat")
	assert_false(CharacterModule.record(host.store.state, chr).is_empty(), "but the character and its sheet are kept")


func test_the_interiors_camera_follows_whose_turn_it_is() -> void:
	var sam := _player("Sam")
	sam.lobby_request("claim_seat", {"seat": "avander"})
	_pump()
	var cmd := LobbyHeroes.turn_command(lobby, sam.actor)
	assert_eq(String(cmd.payload["hero"]), "avander", "Sam's turn: the cameras go to Avander's place")
	var r := host.store.dispatch(cmd, CommandContext.new(HostSession.DM_ACTOR, CommandContext.DM, 0))
	assert_true(r.ok or r.code == &"no_change", r.message)
	assert_eq(String(InteriorModule.camera(host.store.state).get("turn", "")), "avander")
	assert_eq(String(LobbyHeroes.turn_command(lobby, "").payload["hero"]), "", "a monster's turn: nobody's hero")


func test_a_players_sheet_roll_is_rolled_on_the_dms_pc() -> void:
	var sam := _player("Sam")
	var heard: Array = []
	sam.turns_changed.connect(func(view: Dictionary) -> void: heard.append(view))
	var req := SheetRolls.to_request(RollHook.d20("check", "Stealth", 7))
	assert_ok(sam.turn_request("free_roll", {"request": req.to_dict(), "seed": "abc"}))
	_pump()
	assert_false(heard.is_empty(), "the turn view came back")
	var rolls: Array = (heard.back() as Dictionary).get("rolls", [])
	assert_eq(rolls.size(), 1)
	assert_eq(String((rolls[0] as Dictionary)["actor"]), sam.actor)
	var total := int(((rolls[0] as Dictionary)["result"] as Dictionary)["total"])
	assert_true(total >= 8 and total <= 27, "1d20+7")


func test_the_setup_sets_milestone_levelling_and_new_heroes_start_at_its_level() -> void:
	lobby.setup["rules/levelling"] = "milestone"
	lobby.setup["rules/starting_level"] = 3
	host.link_heroes()
	assert_eq(String(CharacterModule.policy(host.store.state)["levelling"]), "milestone", "the campaign follows the setup")
	var brisky := CharacterModule.record(host.store.state, String(LobbyHeroes.linked(host.store.state)["brisky"]))
	assert_eq(CharacterData.total_level(brisky["sheet"]), 3, "Brisky's starter is caught up to level 3")
	var hp := int(CharacterData.read(brisky, "sheet/hp/current", 0))
	assert_true(hp > 10, "with level-3 hit points (%d)" % hp)
	var stub := LobbyHeroes.at_level({"sheet": {"name": "Hero 6"}}, 3)
	assert_eq(int((stub["meta"] as Dictionary)["target_level"]), 3, "a hero with no class yet is marked to finish at level 3")
	lobby.setup["rules/starting_level"] = 5
	host.link_heroes()
	brisky = CharacterModule.record(host.store.state, String(LobbyHeroes.linked(host.store.state)["brisky"]))
	assert_eq(CharacterData.total_level(brisky["sheet"]), 3, "an existing hero isn't changed: only new ones start at the setup's level")
