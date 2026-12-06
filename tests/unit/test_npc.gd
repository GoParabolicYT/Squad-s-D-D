extends TestCase
## The NPC manager (Phase 9.4): "known as" vs true name, attitudes per character, reveals, and the token
## spec handed to the tabletop.

const DM := CommandContext.DM
const PLAYER := CommandContext.PLAYER

var store: StateStore


func before_each() -> void:
	store = StorySample.store(1000, false)


func run(type: StringName, payload: Dictionary, actor: String = "dm", role: StringName = DM) -> Result:
	return store.dispatch(Command.create(type, payload), CommandContext.new(actor, role, 1000))


func ana() -> Dictionary:
	return {"id": "ana", "role": "player", "party": "lanterns", "character": "ana"}


func test_an_alias_hides_the_true_name_until_revealed() -> void:
	assert_ok(run(NpcModule.CREATE, {"id": "m", "true_name": "Lady Placeholder", "known_as": "Mara the Fishwife", "notes": "Spy.", "voice": "Loud", "stat_block": "srd:monster:spy"}))
	assert_eq(NpcModule.display_name(NpcModule.npc(store.state, "m")), "Mara the Fishwife")
	assert_false(NpcModule.project(store.state, ana()).has("m"), "unknown people aren't sent at all")
	assert_ok(run(NpcModule.REVEAL, {"id": "m", "what": "exists", "to": Vis.everyone()}))
	var seen: Dictionary = NpcModule.project(store.state, ana())["m"]
	assert_eq(seen["name"], "Mara the Fishwife")
	var text := JsonUtil.stringify(seen)
	for secret: String in ["Placeholder", "Spy.", "Loud", "srd:monster:spy"]:
		assert_false(text.contains(secret), "%s stays with the DM" % secret)
	assert_ok(run(NpcModule.REVEAL, {"id": "m", "what": "name", "to": Vis.players(["ana"])}))
	assert_eq(NpcModule.project(store.state, ana())["m"]["name"], "Lady Placeholder")
	assert_eq(NpcModule.project(store.state, {"id": "ben", "role": "player", "party": "lanterns"})["m"]["name"], "Mara the Fishwife", "only Ana learned it")


func test_one_name_means_they_are_known_by_it() -> void:
	assert_ok(run(NpcModule.CREATE, {"id": "k", "true_name": "Hesta Kettle"}))
	var n := NpcModule.npc(store.state, "k")
	assert_eq(n["known_as"], "Hesta Kettle")
	assert_err(run(NpcModule.CREATE, {"role": "nobody"}), &"missing")


func test_attitudes_are_per_character_and_shown_only_to_that_character() -> void:
	assert_ok(run(NpcModule.CREATE, {"id": "b", "true_name": "Brother Example"}))
	assert_ok(run(NpcModule.ATTITUDE, {"id": "b", "character": "ana", "attitude": "friendly"}))
	assert_ok(run(NpcModule.ATTITUDE, {"id": "b", "character": "ben", "attitude": "hostile"}))
	assert_err(run(NpcModule.ATTITUDE, {"id": "b", "character": "ben", "attitude": "hostile"}), &"no_change")
	assert_err(run(NpcModule.ATTITUDE, {"id": "b", "character": "ben", "attitude": "smitten"}), &"bad_attitude")
	assert_eq(store.registry.describe(store.history.back()), "Brother Example is now hostile toward ben")
	assert_ok(run(NpcModule.REVEAL, {"id": "b", "what": "attitudes", "to": Vis.everyone()}))
	var seen: Dictionary = NpcModule.project(store.state, ana())["b"]
	assert_eq(seen["attitude"], "friendly")
	assert_false(JsonUtil.stringify(seen).contains("hostile"), "Ana never sees Ben's")
	assert_ok(run(StateStore.UNDO, {}))
	assert_false(NpcModule.project(store.state, ana()).has("b"), "undoing the reveal hides them again")


func test_hiding_someone_hides_their_name_and_attitudes_too() -> void:
	assert_ok(run(NpcModule.CREATE, {"id": "b", "true_name": "Brother Example", "known_as": "The Bell-ringer"}))
	assert_ok(run(NpcModule.REVEAL, {"id": "b", "what": "name", "to": Vis.everyone()}))
	assert_true(Vis.is_public(NpcModule.npc(store.state, "b")["vis"]), "knowing the name means knowing they exist")
	assert_ok(run(NpcModule.HIDE, {"id": "b", "what": "exists", "from": Vis.everyone()}))
	var n := NpcModule.npc(store.state, "b")
	assert_true(Vis.is_hidden(n["vis"]))
	assert_true(Vis.is_hidden(n["name_vis"]))


func test_players_cannot_change_npcs() -> void:
	assert_ok(run(NpcModule.CREATE, {"id": "b", "true_name": "Brother Example"}))
	assert_err(run(NpcModule.EDIT, {"id": "b", "notes": "ha"}, "ana", PLAYER), &"dm_only")
	assert_err(run(NpcModule.REVEAL, {"id": "b", "to": Vis.everyone()}, "ana", PLAYER), &"dm_only")


func test_token_spec_for_the_tabletop() -> void:
	assert_ok(run(NpcModule.CREATE, {"id": "b", "true_name": "Lady Placeholder", "known_as": "Mara", "portrait": "res://x.png", "stat_block": "srd:monster:spy"}))
	var spec := NpcModule.token_spec(NpcModule.npc(store.state, "b"))
	assert_eq(spec["name"], "Mara", "the token shows the name the table knows")
	assert_eq(spec["npc"], "b")
	assert_eq(spec["stat_block"], "srd:monster:spy")
	assert_true(bool(spec["hidden"]), "an unrevealed NPC spawns hidden")


func test_edit_and_delete_undo() -> void:
	assert_ok(run(NpcModule.CREATE, {"id": "b", "true_name": "Brother Example"}))
	assert_ok(run(NpcModule.EDIT, {"id": "b", "role": "Bell-ringer", "alive": false}))
	assert_eq(NpcModule.npc(store.state, "b")["alive"], false)
	assert_ok(run(NpcModule.DELETE, {"id": "b"}))
	assert_eq(store.registry.describe(store.history.back()), "Removed the NPC Brother Example")
	assert_ok(run(StateStore.UNDO, {}))
	assert_eq(NpcModule.npc(store.state, "b")["role"], "Bell-ringer")
