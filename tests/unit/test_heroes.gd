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
