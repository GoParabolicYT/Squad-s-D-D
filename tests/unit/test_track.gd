extends TestCase
## The Tracks engine (section 6): ranges, tiers, named states, how much players see, change history,
## alerts, and undo.

const DM := CommandContext.DM
const PLAYER := CommandContext.PLAYER

var store: StateStore


func before_each() -> void:
	store = StorySample.store(1000, false)


func run(type: StringName, payload: Dictionary, actor: String = "dm", role: StringName = DM, at: int = 1000) -> Result:
	return store.dispatch(Command.create(type, payload), CommandContext.new(actor, role, at))


func t(id: String) -> Dictionary:
	return TrackModule.track(store.state, id)


func ana() -> Dictionary:
	return {"id": "ana", "role": "player", "party": "lanterns"}


func test_presets_give_tiers_and_editable_labels() -> void:
	assert_ok(run(TrackModule.CREATE, {"id": "i", "preset": "influence", "name": "Sample Faction", "value": 72}))
	assert_eq(TrackMath.label(t("i")), "High")
	assert_eq(TrackMath.label(t("i"), 95), "Supreme")
	assert_eq(TrackMath.label(t("i"), 3), "Minor")
	assert_ok(run(TrackModule.EDIT, {"id": "i", "tiers": [{"at": 50, "label": "Strong"}, {"at": 0, "label": "Weak"}]}))
	assert_eq(TrackMath.label(t("i")), "Strong", "the DM's own labels")
	assert_err(run(TrackModule.CREATE, {"preset": "nonsense", "name": "x"}), &"bad_preset")
	assert_err(run(TrackModule.CREATE, {"preset": "influence", "name": "x", "value": 500}), &"out_of_range")


func test_changes_are_clamped_relative_and_recorded_with_who_when_why() -> void:
	assert_ok(run(TrackModule.CREATE, {"id": "i", "preset": "influence", "name": "Sample Faction", "value": 95}))
	assert_ok(run(TrackModule.ADJUST, {"id": "i", "by": 10, "why": "Won the vote"}, "dm", DM, 5000))
	assert_eq(t("i")["value"], 100, "clamped to the top")
	var h: Dictionary = (t("i")["history"] as Array).back()
	assert_eq(h["by"], 5, "the stored change is what really moved")
	assert_eq(h["from"], 95)
	assert_eq(h["to"], 100)
	assert_eq(h["why"], "Won the vote")
	assert_eq(h["actor"], "dm")
	assert_eq(h["at_ms"], 5000)
	assert_err(run(TrackModule.ADJUST, {"id": "i", "by": 1}), &"at_limit")
	assert_eq(store.registry.describe(store.history[1]), "Sample Faction rose by 5 (Won the vote)")
	assert_ok(run(StateStore.UNDO, {}))
	assert_eq(t("i")["value"], 95, "undo puts back exactly what moved")
	assert_eq((t("i")["history"] as Array).size(), 2, "undo is history too")
	assert_true(bool((t("i")["history"] as Array).back()["undo"]))


func test_set_is_a_relative_change() -> void:
	assert_ok(run(TrackModule.CREATE, {"id": "i", "preset": "influence", "name": "X", "value": 50}))
	assert_ok(run(TrackModule.SET_VALUE, {"id": "i", "value": 30, "why": "Scandal"}))
	assert_eq(t("i")["value"], 30)
	assert_eq((t("i")["history"] as Array).back()["by"], -20)
	assert_err(run(TrackModule.SET_VALUE, {"id": "i", "value": 30}), &"no_change")


func test_only_the_dm_moves_tracks() -> void:
	assert_ok(run(TrackModule.CREATE, {"id": "i", "preset": "influence", "name": "X"}))
	assert_err(run(TrackModule.ADJUST, {"id": "i", "by": 1}, "ana", PLAYER), &"dm_only")


func test_players_see_only_what_the_display_allows() -> void:
	assert_ok(run(TrackModule.CREATE, {"id": "i", "preset": "influence", "name": "Sample Faction", "value": 72, "notes": "Secret plan"}))
	assert_eq(TrackModule.project(store.state, ana())["tracks"], {}, "DM-only by default")
	assert_ok(run(TrackModule.REVEAL, {"id": "i", "to": Vis.everyone(), "display": "label"}))
	var shown: Dictionary = TrackModule.project(store.state, ana())["tracks"]["i"]
	assert_eq(shown["label"], "High")
	assert_false(shown.has("value"), "label only: no number")
	assert_false(JsonUtil.stringify(shown).contains("72"))
	assert_false(JsonUtil.stringify(shown).contains("Secret plan"))
	assert_false(shown.has("history"))
	assert_ok(run(TrackModule.EDIT, {"id": "i", "display": "bar"}))
	shown = TrackModule.project(store.state, ana())["tracks"]["i"]
	assert_almost(float(shown["bar"]), 0.75, 0.001, "a vague bar: quarters only")
	assert_false(shown.has("label"))
	assert_ok(run(TrackModule.EDIT, {"id": "i", "display": "exact"}))
	assert_eq(TrackModule.project(store.state, ana())["tracks"]["i"]["value"], 72)
	assert_ok(run(TrackModule.EDIT, {"id": "i", "display": "hidden"}))
	assert_eq(TrackModule.project(store.state, ana())["tracks"], {}, "hidden overrides who may see it")


func test_named_states_for_standing_and_stance() -> void:
	assert_ok(run(TrackModule.CREATE, {"id": "s", "preset": "standing", "name": "Testville", "party": "lanterns"}))
	assert_eq(TrackMath.label(t("s")), "Neutral")
	assert_eq(TrackMath.range_of(t("s")), Vector2i(0, 5))
	assert_ok(run(TrackModule.ADJUST, {"id": "s", "by": 2}))
	assert_eq(TrackMath.label(t("s")), "Honoured")
	assert_ok(run(TrackModule.CREATE, {"id": "st", "preset": "stance", "name": "Toward the Crown"}))
	assert_eq(TrackMath.range_of(t("st")), Vector2i(0, 2), "a 3-state scale")
	assert_err(run(TrackModule.EDIT, {"id": "s", "states": ["Banned", "Welcome"]}), &"out_of_range", "a shorter scale can't strand the value")


func test_tier_alerts_fire_once_on_crossing() -> void:
	assert_ok(run(TrackModule.CREATE, {"id": "i", "preset": "influence", "name": "Sample Faction", "value": 70}))
	var r := run(TrackModule.ADJUST, {"id": "i", "by": 2})
	assert_eq((r.value as Array).size(), 1, "no tier change, no alert")
	r = run(TrackModule.ADJUST, {"id": "i", "by": 5})
	assert_eq((r.value as Array).size(), 2, "crossing into Very High raises an alert")
	var alerts := TrackModule.alerts(store.state)
	assert_eq(alerts.size(), 1)
	assert_eq(alerts[0]["message"], "Sample Faction is now Very High.")
	assert_ok(run(TrackModule.DISMISS, {"id": alerts[0]["id"]}))
	assert_eq(TrackModule.alerts(store.state).size(), 0)
	assert_ok(run(StateStore.UNDO, {}))
	assert_eq(TrackModule.alerts(store.state).size(), 1, "dismissing can be undone")
	assert_eq(TrackModule.project(store.state, ana())["alerts"], [], "alerts are the DM's")


func test_replay_rebuilds_the_same_tracks() -> void:
	StorySample.fill(store, 1000)
	StorySample.play_session(store)
	var replica := StateStore.new(StorySample.registry())
	assert_ok(replica.replay(store.history, StorySample.initial_state()))
	assert_eq(JsonUtil.stringify(replica.state), JsonUtil.stringify(store.state), "reducers are deterministic")
