extends TestCase
## Who may move a hero's token comes from the lobby (TableLobby.can_control): its player while here, the DM
## piloting a dropped player's hero, a stand-in the DM picked. The host's rules (TablePermissions) and a
## player's UI (TableView.can_control's rule, TablePermissions.decide) give the same answer.

const Kit := preload("res://tests/unit/test_table_kit.gd")

var s: StateStore
var lobby: TableLobby
var sam := ""
var kim := ""


func before_each() -> void:
	s = Kit.store()
	Kit.blank_map(s)
	lobby = TableLobby.new()
	lobby.setup = TableSetup.preset(TableSetup.PRESET_OUR_CAMPAIGN)
	lobby.setup["seats"] = TableSetup.validate_seats([{"id": "s1", "character": "Avander", "player": "Sam"}, {"id": "s2", "character": "Brisky", "player": "Lee"}]).value
	lobby.setup["seats/absent"] = "dm_pilots"
	lobby.add_dm("Dee")
	assert_ok(lobby.admit("c_sam00000001", "Sam", "", ""))
	assert_ok(lobby.admit("c_kim00000001", "Kim", "", ""))
	sam = String(lobby.person("c_sam00000001")["actor"])
	kim = String(lobby.person("c_kim00000001")["actor"])
	lobby.handle(TableLobby.DM_CLIENT, "start", {})
	TablePermissions.use_lobby(lobby)
	Kit.token(s, "avander", [2.5, 2.5], {"owner": sam, "hero": "s1"})
	Kit.token(s, "orc", [6.5, 6.5])


func after_each() -> void:
	TablePermissions.use_lobby(null)


func move(who: String, role: StringName = Kit.PLAYER) -> Result:
	var at: Array = [float(Kit.tok(s, "avander")["x"]) + 1.0, float(Kit.tok(s, "avander")["y"])]
	return Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "avander", "path": [at]}, who, role)


func test_a_player_moves_their_own_hero_and_nobody_elses() -> void:
	assert_ok(move(sam))
	assert_err(move(kim), &"not_yours")
	assert_err(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "orc", "path": [[5.5, 6.5]]}, sam, Kit.PLAYER), &"not_yours")


func test_a_dropped_players_hero_is_piloted_by_the_dm_until_they_rejoin() -> void:
	lobby.disconnected("c_sam00000001")
	assert_eq(lobby.effective_stand_in("s1"), "dm")
	assert_ok(move(HostSession.DM_ACTOR, Kit.DM), "the DM pilots the hero")
	assert_err(move(kim), &"not_yours", "another player can't take it")
	assert_err(move(sam), &"not_yours", "a late command from the dropped seat is refused")
	assert_ok(lobby.admit("c_sam00000001", "Sam", "", String(lobby.person("c_sam00000001")["resume"])))
	assert_ok(move(sam), "control returns when they rejoin")
	assert_err(move(kim), &"not_yours")


func test_a_stand_in_the_dm_picks_may_move_the_hero() -> void:
	lobby.disconnected("c_sam00000001")
	assert_ok(lobby.handle(TableLobby.DM_CLIENT, "set_stand_in", {"seat": "s1", "who": kim}))
	assert_ok(move(kim))
	var turn := Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "avander", "patch": {"facing": 180}}, kim, Kit.PLAYER)
	assert_ok(turn, "the stand-in may turn it too")


func test_a_token_the_lobby_doesnt_know_goes_by_its_owner() -> void:
	Kit.token(s, "familiar", [4.5, 4.5], {"owner": kim})
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "familiar", "path": [[5.5, 4.5]]}, kim, Kit.PLAYER))
	TablePermissions.use_lobby(null)
	assert_ok(move(sam), "no lobby: the owner moves their token")
	assert_err(move(kim), &"not_yours")


func test_the_ui_rule_matches_the_host() -> void:
	var tok := Kit.tok(s, "avander")
	assert_eq(TokenModule.hero_of(tok), "s1")
	assert_eq(TokenModule.hero_of({"model": "greythorn"}), "greythorn", "a party model id is its hero")
	assert_eq(TokenModule.hero_of({"model": "res://monsters/orc.glb"}), "")
	lobby.disconnected("c_sam00000001")
	# a player's lobby view lists the heroes they may act for; their UI asks the same rule the host does
	for who: String in [sam, kim]:
		var controls: PackedStringArray = lobby.heroes_controlled_by(who)
		assert_eq(TablePermissions.decide(tok, who, controls.has("s1")), TablePermissions.controls_token(tok, who))
	assert_false(TablePermissions.decide(tok, sam, false), "the lobby's no beats ownership")
	assert_true(TablePermissions.decide(tok, sam, null), "no lobby word: the owner decides")
