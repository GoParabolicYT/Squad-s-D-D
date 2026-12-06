extends TestCase
## The DM's sky (core/powers): day and night, weather and weather patterns per map, starting from the
## story's own sky for each place and staying that way until the story or the DM moves it; the calendar
## moving the clock; time flowing at a chosen pace; the DM's notes never reaching players.

const Powers := preload("res://tests/unit/test_powers.gd")
const STORY := {"schema": 1, "places": [
	{"match": ["area_d2c1_clearing", "clearing"], "label": "The clearing", "region": "greenhaven_meadows", "hour": 1.0,
	 "weather": {"kind": "fog", "intensity": 0.25, "wind": 0.15}, "note": "DM-ONLY-NOTE"},
	{"match": ["tavern"], "label": "A tavern", "region": "indoors_inn", "hour": 19.5, "weather": {}}]}

var s: StateStore
var _story_file := ""


func before_each() -> void:
	s = StateStore.new(Modules.registry(), Modules.initial_state())
	assert_ok(_run(TableModule.MAP_CREATE, {"id": "m", "name": "The road", "cols": 20, "rows": 20}))


func after_each() -> void:
	s = null
	Store.close()
	Net.stop()
	if not _story_file.is_empty():
		DirAccess.remove_absolute(_story_file)
		_story_file = ""
	SkyStory.reload()


func _run(type: StringName, payload: Dictionary, role: StringName = CommandContext.DM) -> Result:
	return s.dispatch(Command.create(type, payload, "dm"), CommandContext.new("dm", role, 1000))


## The story's sky file on "the DM's PC" (this test profile's user folder).
func _write_story() -> void:
	_story_file = AppPaths.root() + SkyStory.FILE
	DirAccess.make_dir_recursive_absolute(_story_file.get_base_dir())
	var f := FileAccess.open(_story_file, FileAccess.WRITE)
	f.store_string(JSON.stringify(STORY))
	f.close()
	SkyStory.reload()


func test_phases_patterns_and_looks() -> void:
	assert_eq(SkyMath.phase_of(1.0), "night")
	assert_eq(SkyMath.phase_of(6.0), "dawn")
	assert_eq(SkyMath.phase_of(18.5), "dusk")
	assert_eq(SkyMath.phase_of(25.0), "night", "hours wrap round midnight")
	var base := {"kind": "rain", "intensity": 0.8, "wind": 0.3}
	assert_eq(SkyMath.weather_of({"kind": "showers", "elapsed_s": 0.0, "period_s": 600.0}, base), {}, "showers start dry")
	assert_eq(String(SkyMath.weather_of({"kind": "showers", "elapsed_s": 300.0, "period_s": 600.0}, base)["kind"]), "rain", "then it pours")
	var storm := SkyMath.weather_of({"kind": "storm_building", "elapsed_s": 600.0, "period_s": 600.0}, base)
	assert_eq(String(storm["kind"]), "storm")
	assert_true(bool(storm["lightning"]), "a built storm brings lightning")
	assert_eq(SkyMath.weather_of({"kind": "clearing", "elapsed_s": 600.0, "period_s": 600.0}, base), {}, "and a clearing ends clear")
	assert_eq(SkyMath.table_preset({"phase": "night", "weather": {}}), "night_moon")
	assert_eq(SkyMath.table_preset({"phase": "dusk", "weather": {}}), "golden_hour")
	assert_eq(SkyMath.table_preset({"phase": "day", "weather": {"kind": "snow", "intensity": 0.5}}), "winter_snow")
	assert_eq(SkyMath.table_preset({"phase": "night", "indoors": true}), "", "indoors keeps the map's own light")


func test_the_dm_sets_the_sky_and_undo_puts_it_back() -> void:
	assert_ok(_run(PowersModule.SKY_SET, {"map": "m", "sky": {"phase": "night"}, "weather": {"kind": "rain", "intensity": 0.5}}))
	var sky := PowersModule.sky(s.state, "m")
	assert_eq(String(sky["phase"]), "night")
	assert_eq(String(sky["source"]), "dm")
	assert_eq(String((sky["weather"] as Dictionary)["kind"]), "rain")
	assert_err(_run(PowersModule.SKY_SET, {"map": "m", "sky": {"phase": "night"}}), &"no_change")
	assert_err(_run(PowersModule.SKY_SET, {"map": "m", "sky": {"phase": "teatime"}}), &"bad_sky")
	assert_err(_run(PowersModule.SKY_SET, {"map": "m", "sky": {"phase": "day"}}, CommandContext.PLAYER), &"dm_only")
	assert_ok(_run(PowersModule.TIME_FLOW, {"rate": 15}))
	assert_eq(PowersModule.flow_rate(s.state), 15.0)
	assert_ok(_run(StateStore.UNDO, {}))
	assert_eq(PowersModule.flow_rate(s.state), 0.0, "time stands still again")
	assert_ok(_run(StateStore.UNDO, {}))
	assert_eq(String(PowersModule.sky(s.state, "m")["source"]), "", "and the map has its own look back")


func test_the_story_default_applies_once_and_never_over_the_dm() -> void:
	assert_ok(_run(PowersModule.SKY_DEFAULT, {"map": "m", "sky": {"hour": 1.0, "region": "greenhaven_meadows", "note": "DM-ONLY-NOTE"}, "weather": {"kind": "fog", "intensity": 0.25}}))
	assert_eq(String(PowersModule.sky(s.state, "m")["source"]), "story")
	assert_err(_run(PowersModule.SKY_DEFAULT, {"map": "m", "sky": {"hour": 12.0}}), &"no_change", "a map with a sky keeps it")
	var player := PowersModule.project(s.state, {"id": "p1", "role": "player"})
	assert_false(JSON.stringify(player).contains("DM-ONLY-NOTE"), "players get the sky, not the DM's notes")
	var e := {"type": String(PowersModule.SKY_DEFAULTED), "payload": {"map": "m", "sky": {"hour": 1.0, "note": "DM-ONLY-NOTE"}, "weather": {}}}
	assert_false(JSON.stringify(PowersModule.project_event(e, {"id": "p1", "role": "player"}, s.state)).contains("DM-ONLY-NOTE"))


func test_the_hosts_sky_clock_follows_the_story_the_calendar_and_time() -> void:
	_write_story()
	var dm := Net.host_local("Dee")
	Store.open(dm)
	var sam := Net.add_test_player("Sam")
	for i in 6:
		Net.poll()
	var ctx := CommandContext.new(HostSession.DM_ACTOR, CommandContext.DM, 1000)
	assert_ok(Net.host_store.dispatch(Command.create(TableModule.MAP_CREATE, {"id": "clear", "name": "Tall grass (area_d2c1_clearing)", "cols": 24, "rows": 24}), ctx))
	assert_ok(Net.host_store.dispatch(Command.create(TableModule.MAP_CREATE, {"id": "inn", "name": "Borin's tavern", "cols": 24, "rows": 17}), ctx))
	Net.tick_sky(0.0)
	var sky := PowersModule.sky(Net.host_store.state, "clear")
	assert_eq(String(sky["source"]), "story", "the clearing starts at the story's sky")
	assert_eq(String(sky["phase"]), "night")
	assert_eq(String((sky["weather"] as Dictionary).get("kind", "")), "fog", "with thin mist")
	assert_true(bool(PowersModule.sky(Net.host_store.state, "inn")["indoors"]), "the tavern keeps its own light")
	# The calendar moves on two hours: the sky with it.
	assert_ok(Net.host_store.dispatch(Command.create(CalendarModule.ADVANCE, {"minutes": 120}), ctx))
	Net.tick_sky(0.0)
	assert_almost(float(PowersModule.sky(Net.host_store.state, "clear")["hour"]), 3.0, 0.01, "two hours later")
	# Time flows at an hour a minute: ten seconds is ten minutes.
	assert_ok(Net.host_store.dispatch(Command.create(PowersModule.TIME_FLOW, {"rate": 60}), ctx))
	Net.tick_sky(Net.SKY_TICK_S)
	assert_almost(float(PowersModule.sky(Net.host_store.state, "clear")["hour"]), 3.0 + 60.0 * Net.SKY_TICK_S / 3600.0, 0.01)
	# A storm builds over a minute.
	assert_ok(Net.host_store.dispatch(Command.create(PowersModule.SKY_SET, {"map": "clear", "weather": {"kind": "rain", "intensity": 0.6},
		"sky": {"pattern": {"kind": "storm_building", "period_s": 60}}}), ctx))
	for i in 7:
		Net.tick_sky(Net.SKY_TICK_S)
	var w: Dictionary = PowersModule.sky(Net.host_store.state, "clear")["weather"]
	assert_eq(String(w.get("kind", "")), "storm", "the storm broke")
	# As NetService's frame does: the host ticks (a player's due snapshot goes out at most every 250 ms) and polls.
	for i in 12:
		Net.host.tick()
		Net.poll()
		OS.delay_msec(40)
	var theirs := PowersModule.sky(sam.store.state, "clear")
	assert_eq(String((theirs["weather"] as Dictionary).get("kind", "")), "storm", "Sam's PC has the same sky")
	assert_false(JSON.stringify(sam.store.state.get(PowersModule.ROOT, {})).contains("DM-ONLY-NOTE"), "and no DM notes")


func test_the_world_effects_follow_the_sky() -> void:
	var v: Node3D = Powers.FakeView.new()
	assert_ok(_run(PowersModule.SKY_SET, {"map": "m", "sky": {"phase": "dusk", "region": "greenhaven_road"}}))
	var fx := WorldFxView.new()
	fx.view = v
	tree.root.add_child(v)
	v.add_child(fx)
	v.set("link", TableLink.local(s))
	await wait_frames(2)
	assert_eq(fx.sky_preset(), "golden_hour", "dusk on the road looks like golden hour")
	assert_ok((v.get("link") as TableLink).request(PowersModule.SKY_SET, {"map": "m", "sky": {"phase": "night"}}))
	await wait_frames(1)
	assert_eq(fx.sky_preset(), "night_moon")
	(v.get("link") as TableLink).detach()
	v.queue_free()


func test_the_weather_sets_the_wind_in_the_trees_and_water() -> void:
	assert_true(float(WorldFxView.wind_for({})["strength"]) < 1.0, "a clear night is nearly still")
	assert_true(float(WorldFxView.wind_for({"kind": "rain", "intensity": 0.5, "wind": 0.3})["strength"]) >= 0.7, "rain brings a breeze")
	assert_true(float(WorldFxView.wind_for({"kind": "storm", "intensity": 1.0, "wind": 1.0})["strength"]) >= 2.5, "a storm bends the trees")
	assert_true(float(WorldFxView.wind_for({"kind": "storm", "intensity": 1.0, "wind": 1.0})["strength"]) <= 3.0)
