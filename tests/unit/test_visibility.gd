extends TestCase
## The spoiler firewall's projection layer (core/net/visibility.gd) on its own: the rules, finding every
## module's project() through the registry, the generic "vis" pass, and hidden events keeping their place.
## test_leak.gd checks the whole path byte for byte through HostSession.

const PLAYER_V := {"id": "p_a", "actor": "p_a", "role": "player", "seen": ["tok_1"], "known": ["lore_door"], "languages": ["elvish"]}
const WATCHER_V := {"id": "p_w", "actor": "p_w", "role": "spectator", "seen": [], "known": [], "languages": []}
const DM_V := {"id": "dm", "actor": "dm", "role": "dm"}


func full_registry() -> ActionRegistry:
	var reg := ActionRegistry.new()
	CounterModule.register(reg)
	StoryModules.register_all(reg)
	TableModule.register(reg)
	ChatModule.register(reg)
	PresenceModule.register(reg)
	return reg


func full_state() -> Dictionary:
	var state := {"format": 1}
	CounterModule.initial(state)
	StoryModules.initial_all(state)
	TableModule.initial(state)
	ChatModule.initial(state)
	PresenceModule.initial(state)
	return state


func test_rules() -> void:
	assert_true(Visibility.allows(null, PLAYER_V))
	assert_true(Visibility.allows("public", WATCHER_V))
	assert_false(Visibility.allows("dm_only", PLAYER_V))
	assert_true(Visibility.allows("dm_only", DM_V))
	assert_true(Visibility.allows("party", PLAYER_V))
	assert_false(Visibility.allows("party", WATCHER_V), "spectators aren't in the party")
	assert_true(Visibility.allows({"players": ["p_a"]}, PLAYER_V))
	assert_false(Visibility.allows({"players": ["p_b"]}, PLAYER_V))
	assert_true(Visibility.allows({"if_seen": "tok_1"}, PLAYER_V))
	assert_true(Visibility.allows("if_seen", PLAYER_V, {}, "tok_1"))
	assert_false(Visibility.allows("if_seen", PLAYER_V, {}, "tok_2"))
	assert_true(Visibility.allows({"if_known": "lore_door"}, PLAYER_V))
	assert_true(Visibility.allows({"if_language": "elvish"}, PLAYER_V))
	assert_false(Visibility.allows({"if_language": "draconic"}, PLAYER_V))
	assert_true(Visibility.allows({"any": ["dm_only", {"players": ["p_a"]}]}, PLAYER_V))
	assert_false(Visibility.allows({"all": ["party", {"if_known": "nope"}]}, PLAYER_V))
	assert_false(Visibility.allows("made_up_rule", PLAYER_V), "unknown rules fail closed")
	assert_false(Visibility.allows({"players": ["p_a"], "extra": 1}, PLAYER_V), "one rule per object")
	assert_eq(Visibility.role_for("co_dm"), Visibility.DM, "a co-DM sees what the DM sees")
	assert_eq(Visibility.role_for("spectator"), Visibility.SPECTATOR)


func test_every_module_with_project_is_found_through_the_registry() -> void:
	var vis := Visibility.new(full_registry())
	var roots := PackedStringArray()
	for p in vis.projectors:
		roots.append(String(p["root"]))
	for root: String in ["chat", "presence", "table", "story/notes", "tables", "session"]:
		assert_true(roots.has(root), "%s is projected" % root)
	assert_eq(vis.unprojected_roots(full_state()), PackedStringArray(), "every root of a full table is covered")
	var reg := full_registry()
	reg.command(&"secrets.keep", SecretModule.handle)
	reg.event(&"secrets.kept", SecretModule.reduce)
	var with_secret := full_state()
	with_secret["secrets"] = {"plot": "the duke is the dragon"}
	assert_eq(Visibility.new(reg).unprojected_roots(with_secret), PackedStringArray(["secrets"]),
		"a module without project() is named (HostSession warns about it in debug builds)")


func test_objects_with_a_rule_are_removed_and_rules_never_travel() -> void:
	var vis := Visibility.new(full_registry())
	var state := full_state()
	state["demo"] = {"items": [
		{"id": "x_open", "label": "a lantern"},
		{"id": "x_secret", "label": "a trapdoor", "vis": "dm_only"},
		{"id": "x_known", "label": "the old door", "vis": {"if_known": "lore_door"}, "vis_fields": {"dc": "dm_only"}, "dc": 17},
	]}
	var seen: Dictionary = vis.project_state(state, PLAYER_V)
	var items: Array = (seen["demo"] as Dictionary)["items"]
	assert_eq(items.size(), 2)
	assert_eq(items[0], {"id": "x_open", "label": "a lantern"})
	assert_eq(items[1], {"id": "x_known", "label": "the old door"}, "no rule, no DM-only field")
	assert_false(JSON.stringify(seen).contains("x_secret"))
	assert_eq(vis.project_state(state, DM_V), state, "the DM sees everything, rules included")


func test_hidden_events_keep_their_place_in_line() -> void:
	var vis := Visibility.new(full_registry())
	var state := full_state()
	var note := {"id": "ev1", "seq": 41, "type": String(NotesModule.CREATED), "actor": "dm", "role": "dm", "at_ms": 5, "tx": "t1",
		"payload": {"note": {"id": "n1", "text": "SECRET_DC_17"}}}
	var r := vis.project_event(note, PLAYER_V, state)
	assert_eq(r["event"]["type"], String(Visibility.ROOT_EVENT), "a fresh copy of the notes as this player may see them")
	assert_eq(r["event"]["seq"], 41, "same place in line")
	assert_false(JSON.stringify(r["event"]).contains("SECRET"))
	assert_false(r["resync"], "one module's change doesn't cost a whole snapshot")
	assert_eq(vis.project_event(note, DM_V, state)["event"], note)
	var line := {"id": "ev2", "seq": 42, "type": String(ChatModule.POSTED), "payload": {"message": {"id": "m1", "text": "psst"}, "vis": Vis.players(["p_b", "p_c"])}}
	assert_eq(vis.project_event(line, PLAYER_V, state)["event"]["type"], String(ActionRegistry.HIDDEN_EVENT), "someone else's whisper")
	assert_false(vis.project_event(line, PLAYER_V, state)["resync"], "chat carries its own rule: no fresh view needed")


func test_a_replica_applies_the_placeholder_and_stays_in_step() -> void:
	var s := StateStore.new(full_registry(), full_state())
	var placeholder: GameEvent = GameEvent.from_dict(Visibility.hidden_placeholder({"seq": 1, "at_ms": 9})).value
	assert_ok(s.apply_events([placeholder] as Array[GameEvent]))
	assert_eq(s.last_seq, 1, "the replica moved on by one")
	assert_true(s.registry.has_event(ActionRegistry.HIDDEN_EVENT), "every registry knows the placeholder")
	assert_err(s.undo_target("p_a", CommandContext.PLAYER), &"nothing_to_undo", "a placeholder is never something to undo")


## A module that forgot project(): the firewall names its root.
class SecretModule:
	const ROOT := "secrets"

	static func handle(_state: Dictionary, _cmd: Command, _ctx: CommandContext) -> Result:
		return Result.success([])

	static func reduce(_state: Dictionary, _e: GameEvent) -> PackedStringArray:
		return PackedStringArray()
