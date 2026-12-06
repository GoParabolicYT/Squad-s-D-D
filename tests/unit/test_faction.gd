extends TestCase
## Faction influence (C3) grouped by region and type, "what changed since last session", and the faction
## relationship web (C4) with each link revealed on its own.

const DM := CommandContext.DM

var store: StateStore


func before_each() -> void:
	store = StorySample.store(1000)


func run(type: StringName, payload: Dictionary) -> Result:
	return store.dispatch(Command.create(type, payload), CommandContext.new("dm", DM, 1000))


func test_influence_groups_by_region_and_type_ranked() -> void:
	var g := TrackMath.grouped(TrackModule.all(store.state), "influence")
	assert_has(g, "The Sample Vale")
	assert_has(g, "Down River")
	var guilds: Array = g["The Sample Vale"]["Guilds"]
	assert_eq(guilds.size(), 2)
	assert_eq(guilds[0]["name"], "Sample Faction", "highest first")
	assert_eq(guilds[1]["name"], "Bell Tower Chapter")
	var ranked := TrackMath.ranked(TrackModule.all(store.state), "influence")
	assert_eq(ranked[0]["name"], "The Night Market")


func test_what_changed_since_last_session() -> void:
	StorySample.play_session(store)
	var last := SessionModule.last_finished(store.state)
	assert_false(last.is_empty())
	var since := TrackMath.changes_since(TrackModule.all(store.state), int(last["start_seq"]))
	var names: Array = since.map(func(c: Dictionary) -> String: return String(c["name"]))
	assert_eq(names, ["Sample Faction", "The founder's ritual"])
	assert_eq(since[0]["by"], 4)
	assert_eq(since[0]["whys"], ["Saved the ferryman"])
	assert_eq(since[0]["from"], 78)
	assert_eq(since[0]["to_label"], "Very High")
	assert_eq(TrackMath.changes_since(TrackModule.all(store.state), int(last["end_seq"])), [], "nothing since it ended")


func test_links_are_one_per_pair_and_revealed_separately() -> void:
	var links := TrackModule.relations(store.state)
	assert_eq(links.size(), 4)
	var key := TrackModule.relation_id("river_wardens", "sample_faction")
	assert_eq(key, TrackModule.relation_id("sample_faction", "river_wardens"), "order doesn't matter")
	assert_eq(links[key]["kind"], "ally")
	assert_ok(run(TrackModule.RELATE, {"a": "river_wardens", "b": "sample_faction", "kind": "rival"}))
	assert_eq(TrackModule.relations(store.state).size(), 4, "changed, not duplicated")
	assert_eq(TrackModule.relations(store.state)[key]["kind"], "rival")
	assert_eq(TrackModule.relations(store.state)[key]["a_name"], "River Wardens", "names stay with their ends")
	var player := {"id": "ana", "role": "player", "party": "lanterns"}
	var seen: Dictionary = TrackModule.project(store.state, player)["relations"]
	assert_eq(seen.keys(), [key], "only the revealed link")
	var other := TrackModule.relation_id("night_market", "river_wardens")
	assert_ok(run(TrackModule.REVEAL_RELATION, {"id": other, "to": Vis.players(["ana"])}))
	assert_eq(TrackModule.project(store.state, player)["relations"].size(), 2)
	assert_eq(TrackModule.project(store.state, {"id": "ben", "role": "player", "party": "lanterns"})["relations"].size(), 1)
	assert_err(run(TrackModule.RELATE, {"a": "x", "b": "x"}), &"bad_link")
	assert_ok(run(TrackModule.UNRELATE, {"id": other}))
	assert_ok(run(StateStore.UNDO, {}))
	assert_eq(TrackModule.relations(store.state).size(), 4)
