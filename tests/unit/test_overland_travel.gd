extends TestCase
## Overland travel along roads (core/overland): distance along the path, days at the pace, the calendar, the
## DM's secret encounter checks, food, forced marches, and the places the party already knows. Routes and ids
## are synthetic; nothing here comes from a campaign file.

const MILE := 1609.344

var host_store: StateStore
var host_end: LoopbackTransport
var host: HostSession
var dm: ClientSession
var ann: ClientSession
var _ends: Array[LoopbackTransport] = []


static func registry() -> ActionRegistry:
	var reg := Modules.registry()
	if not reg.has_command(OverlandModule.MOVE):
		OverlandModule.register(reg)
	return reg


static func start_state() -> Dictionary:
	var state := Modules.initial_state()
	if not state.has(OverlandModule.ROOT):
		OverlandModule.initial(state)
	return state


func after_each() -> void:
	OverlandModule.set_reveal_table({})
	host = null
	dm = null
	ann = null
	_ends.clear()


func local() -> StateStore:
	return StateStore.new(registry(), start_state())


func send(store: StateStore, type: StringName, payload: Dictionary, actor: String = "dm", role: StringName = CommandContext.DM) -> Result:
	return store.dispatch(Command.create(type, payload, actor), CommandContext.new(actor, role, 1000))


func undo(store: StateStore) -> Result:
	return store.dispatch(Command.create(StateStore.UNDO, {}, "dm"), CommandContext.new("dm", CommandContext.DM, 2000))


func spot(state: Dictionary) -> Vector2:
	var p := OverlandModule.party(state)
	return Vector2(float(p["x_m"]), float(p["z_m"]))


## A bent road starting at the party: `miles` long in three legs (east, south-east, east).
func road(state: Dictionary, miles: float) -> PackedVector2Array:
	var a := spot(state)
	var m := miles * MILE
	var b := a + Vector2(m * 0.4, 0.0)
	var c := b + Vector2(m * 0.3, m * 0.3).normalized() * (m * 0.3)
	var d := c + Vector2(m * 0.3, 0.0)
	return PackedVector2Array([a, b, c, d])


func last_event(store: StateStore, type: StringName) -> GameEvent:
	for i: int in range(store.history.size() - 1, -1, -1):
		if store.history[i].type == type:
			return store.history[i]
	return null


# ------------------------------------------------------------------------------------------------ paths

func test_a_path_follows_the_road_between_two_spots() -> void:
	var r := PackedVector2Array([Vector2(0, 0), Vector2(1000, 0), Vector2(1000, 1000), Vector2(2000, 1000)])
	assert_almost(OverlandPaths.length(r), 3000.0, 0.01)
	var p := OverlandPaths.along(r, Vector2(200, -50), Vector2(1900, 1100))
	assert_eq(p[0], Vector2(200, -50), "starts where the party stands")
	assert_eq(p[1], Vector2(200, 0), "joins the road at the nearest point")
	assert_eq(p[p.size() - 1], Vector2(1900, 1100))
	assert_almost(OverlandPaths.length(p), 50.0 + 800.0 + 1000.0 + 900.0 + 100.0, 0.1)
	var back := OverlandPaths.along(r, Vector2(1900, 1000), Vector2(0, 0))
	assert_almost(OverlandPaths.length(back), 2900.0, 0.1, "the road works both ways")
	assert_eq(OverlandPaths.point_at(r, 1500.0), Vector2(1000, 500))
	assert_almost(OverlandPaths.length(OverlandPaths.cut(r, 2500.0)), 2500.0, 0.01)


func test_the_road_is_taken_only_when_it_helps() -> void:
	var roads := {"fx_road": PackedVector2Array([Vector2(0, 0), Vector2(50000, 0)]), "fx_far": PackedVector2Array([Vector2(0, 90000), Vector2(50000, 90000)])}
	var best := OverlandPaths.best_route(roads, Vector2(1000, 2000), Vector2(48000, -1000))
	assert_eq(String(best.get("id", "")), "fx_road")
	assert_true(OverlandPaths.best_route(roads, Vector2(1000, 40000), Vector2(1500, 40000)).is_empty(), "a short hop off the roads goes straight")
	assert_eq(OverlandPaths.from_array([[1, 2], [3, "x"]]).size(), 0, "a malformed path is refused")


# ------------------------------------------------------------------------------------------------ travel

func test_travel_along_a_road_takes_its_length_and_moves_the_calendar() -> void:
	var s := local()
	assert_ok(send(s, OverlandModule.RULES, {"encounter_on": 0}))
	var path := road(s.state, 107.6)
	var before := CalendarModule.now(s.state)
	assert_ok(send(s, OverlandModule.TRAVEL, {"path": OverlandPaths.to_array(path), "pace": "normal"}))
	var e := last_event(s, OverlandModule.TRAVELLED)
	assert_almost(float(e.payload["metres"]) / MILE, 107.6, 0.05, "the distance along the road, not the straight line")
	assert_almost(float(e.payload["days"]), 4.48, 0.01, "24 miles a day at a normal pace")
	assert_eq(int(e.payload["days_on_road"]), 5, "on the road on five days")
	assert_true(bool(e.payload["arrived"]))
	assert_true(spot(s.state).distance_to(path[path.size() - 1]) < 1.0, "the party is at the road's end")
	var moved := CalendarModule.now(s.state) - before
	assert_eq(moved, int(e.payload["elapsed_min"]))
	assert_eq(moved, 4 * 24 * 60 + roundi(0.483 * 8.0 * 60.0), "four whole days and most of a fifth day's march")
	assert_eq(OverlandModule.trail(s.state).size(), path.size(), "the trail shows where it went")
	assert_ok(undo(s))
	assert_eq(CalendarModule.now(s.state), before, "one Undo takes back the clock too")
	assert_eq(spot(s.state), path[0])
	assert_eq(OverlandModule.trail(s.state).size(), 0)


func test_an_encounter_check_halts_the_march_where_it_happens() -> void:
	var s := local()
	assert_ok(send(s, OverlandModule.RULES, {"encounter_on": 1}))  # every check hits
	var path := road(s.state, 60.0)
	assert_ok(send(s, OverlandModule.TRAVEL, {"path": OverlandPaths.to_array(path), "pace": "normal"}))
	var e := last_event(s, OverlandModule.TRAVELLED)
	assert_false(bool(e.payload["arrived"]))
	assert_eq(int((e.payload["stop"] as Dictionary)["day"]), 1, "the first day's check hit")
	assert_eq((e.payload["checks"] as Array).size(), 1)
	assert_true(OverlandModule.ENCOUNTER_ORDER.has(String((e.payload["stop"] as Dictionary)["time"])))
	assert_true(float(e.payload["metres"]) <= 24.0 * MILE + 0.5, "no further than a day's march")
	assert_true(spot(s.state).distance_to(OverlandPaths.point_at(path, float(e.payload["metres"]))) < 1.0, "halted on the road")
	assert_true(int(e.payload["elapsed_min"]) < 24 * 60)
	# with checks off the same trip arrives
	assert_ok(undo(s))
	assert_ok(send(s, OverlandModule.RULES, {"encounter_on": 0}))
	assert_ok(send(s, OverlandModule.TRAVEL, {"path": OverlandPaths.to_array(path)}))
	assert_true(bool(last_event(s, OverlandModule.TRAVELLED).payload["arrived"]))
	assert_true((last_event(s, OverlandModule.TRAVELLED).payload["checks"] as Array).is_empty())


func test_food_is_eaten_each_day_and_a_shortfall_is_reported() -> void:
	var s := local()
	assert_ok(send(s, OverlandModule.RULES, {"encounter_on": 0}))
	assert_ok(send(s, OverlandModule.SUPPLIES, {"rations": 22, "size": 4}))
	assert_err(send(s, OverlandModule.SUPPLIES, {"rations": 22, "size": 4}), &"no_change")
	assert_err(send(s, OverlandModule.SUPPLIES, {"rations": -7}), &"bad_rations")
	assert_ok(send(s, OverlandModule.TRAVEL, {"path": OverlandPaths.to_array(road(s.state, 100.0))}))  # 5 days
	var e := last_event(s, OverlandModule.TRAVELLED)
	assert_eq(int(e.payload["eaten"]), 20)
	assert_eq(int(OverlandModule.party(s.state)["rations"]), 2)
	assert_ok(send(s, OverlandModule.TRAVEL, {"path": OverlandPaths.to_array(road(s.state, 30.0))}))  # 2 days, 8 needed
	e = last_event(s, OverlandModule.TRAVELLED)
	assert_eq(int(e.payload["eaten"]), 2)
	assert_eq(int(e.payload["short"]), 6, "six person-days without food")
	assert_eq(int(OverlandModule.party(s.state)["rations"]), 0)
	assert_ok(undo(s))
	assert_eq(int(OverlandModule.party(s.state)["rations"]), 2, "Undo gives the food back")


func test_a_forced_march_goes_further_and_asks_for_con_saves() -> void:
	var s := local()
	assert_ok(send(s, OverlandModule.RULES, {"encounter_on": 0}))
	assert_err(send(s, OverlandModule.TRAVEL, {"path": OverlandPaths.to_array(road(s.state, 50.0)), "hours": 30}), &"bad_hours")
	assert_ok(send(s, OverlandModule.TRAVEL, {"path": OverlandPaths.to_array(road(s.state, 75.0)), "hours": 10}))
	var e := last_event(s, OverlandModule.TRAVELLED)
	assert_almost(float(e.payload["days"]), 75.0 / 30.0, 0.01, "10 hours a day covers 30 miles")
	assert_eq((e.payload["forced"] as Dictionary)["dcs"], [11, 12])
	assert_eq(int((e.payload["forced"] as Dictionary)["days"]), 2, "two full 10-hour days; the last half day is 5 hours")


func test_players_travel_only_when_allowed_and_only_to_places_they_know() -> void:
	var s := local()
	var path := OverlandPaths.to_array(road(s.state, 10.0))
	assert_err(send(s, OverlandModule.TRAVEL, {"path": path}, "p1", CommandContext.PLAYER), &"dm_only")
	assert_ok(send(s, OverlandModule.RULES, {"players_move": true, "encounter_on": 0}))
	assert_err(send(s, OverlandModule.TRAVEL, {"path": path, "to": "fx_hidden"}, "p1", CommandContext.PLAYER), &"unknown_place")
	assert_err(send(s, OverlandModule.RULES, {"encounter_on": 3}, "p1", CommandContext.PLAYER), &"dm_only")
	assert_ok(send(s, OverlandModule.TRAVEL, {"path": path}, "p1", CommandContext.PLAYER))
	assert_err(send(s, OverlandModule.TRAVEL, {"path": [[-10.0, 5.0]]}), &"off_map")
	assert_err(send(s, OverlandModule.TRAVEL, {"path": "east"}), &"bad_path")


# ------------------------------------------------------------------------------------------------ known places

func fixture_doc() -> Dictionary:
	return {"places": [
		{"id": "fx_known", "name": "Fixture Known", "pos": [300, 300], "known_to_party": true},
		{"id": "fx_unknown", "name": "Fixture Unknown", "pos": [320, 300], "known_to_party": false},
		{"id": "fx_unflagged", "name": "Fixture Unflagged", "pos": [340, 300]},
	], "routes": [
		{"id": "fx_known_road", "points": [[300, 300], [320, 300]], "known_to_party": true},
		{"id": "fx_unknown_road", "points": [[320, 300], [340, 300]], "known_to_party": false},
	]}


func test_known_places_are_revealed_once_and_can_be_undone() -> void:
	var s := local()
	var doc := fixture_doc()
	assert_eq(OverlandSecrets.known(doc), {"place": ["fx_known"], "route": ["fx_known_road"]})
	assert_err(send(s, OverlandModule.REVEAL_KNOWN, OverlandSecrets.known(doc), "p1", CommandContext.PLAYER), &"dm_only")
	assert_ok(OverlandSecrets.reveal_known_once(s, doc))
	assert_true(OverlandModule.is_revealed(s.state, "place", "fx_known"))
	assert_true(OverlandModule.is_revealed(s.state, "route", "fx_known_road"))
	assert_false(OverlandModule.is_revealed(s.state, "place", "fx_unknown"))
	assert_false(OverlandModule.is_revealed(s.state, "place", "fx_unflagged"))
	assert_true(OverlandModule.known_done(s.state))
	var made := s.history.size()
	assert_ok(OverlandSecrets.reveal_known_once(s, doc))
	assert_eq(s.history.size(), made, "only the first time")
	assert_ok(undo(s))
	assert_false(OverlandModule.is_revealed(s.state, "place", "fx_known"), "an ordinary DM action: Undo hides them again")
	assert_false(OverlandModule.known_done(s.state))


func test_the_reveal_table_turns_pixels_into_metres() -> void:
	var t := OverlandSecrets.reveal_table(fixture_doc())
	var per := OverlandPlaces.m_per_px()
	assert_almost(float(((t["place"] as Dictionary)["fx_known"] as Dictionary)["x_m"]), 300.0 * per, 0.01)
	var pts: Array = ((t["route"] as Dictionary)["fx_unknown_road"] as Dictionary)["points"]
	assert_almost(float((pts[1] as Array)[0]), 340.0 * per, 0.01)


# ------------------------------------------------------------------------------------------------ at the table

func table() -> void:
	host_store = StateStore.new(registry(), start_state())
	host_end = LoopbackTransport.new()
	host = HostSession.new(host_store, host_end)
	_ends = [host_end]
	dm = seat("The DM", host.dm_key)
	ann = seat("Ann")
	pump()


func seat(display_name: String, key: String = "") -> ClientSession:
	var end := LoopbackTransport.new()
	LoopbackTransport.link(host_end, end)
	_ends.append(end)
	return ClientSession.new(StateStore.new(registry()), end, display_name, key)


func pump(rounds: int = 8) -> void:
	for i: int in rounds:
		for end in _ends:
			end.poll()
		if host != null:
			host.tick()  # T1: a player's fresh snapshot goes out from tick(), at most one per RESYNC_EVERY_MS
	var until := Time.get_ticks_msec() + HostSession.RESYNC_EVERY_MS * 16
	while host != null and not host._resync_due.is_empty() and Time.get_ticks_msec() < until:
		OS.delay_msec(10)
		host.tick()
		for end in _ends:
			end.poll()
	for end in _ends:
		end.poll()


func test_players_see_the_march_but_never_the_dms_rolls_or_unknown_places() -> void:
	table()
	var doc := fixture_doc()
	OverlandModule.set_reveal_table(OverlandSecrets.reveal_table(doc))
	assert_ok(OverlandSecrets.reveal_known_once(host_store, doc))
	pump()
	var seen := JSON.stringify(ann.store.state) + JSON.stringify(ann.store.to_snapshot())
	assert_true(OverlandModule.is_revealed(ann.store.state, "place", "fx_known"), "the player sees what the party knows")
	assert_true(seen.contains("Fixture Known"))
	for secret: String in ["fx_unknown", "Fixture Unknown", "fx_unflagged", "fx_unknown_road"]:
		assert_false(seen.contains(secret), "the player never receives %s" % secret)
	assert_ok(dm.request(OverlandModule.RULES, {"encounter_on": 1}))
	var path := road(host_store.state, 40.0)
	assert_ok(dm.request(OverlandModule.TRAVEL, {"path": OverlandPaths.to_array(path), "route": "fx_unknown_road", "to": "fx_unknown"}))
	pump()
	assert_true(spot(ann.store.state).distance_to(spot(host_store.state)) < 0.01, "the banner is where the DM sees it")
	assert_eq(OverlandModule.trail(ann.store.state).size(), OverlandModule.trail(host_store.state).size(), "and its trail")
	var got := last_event(ann.store, OverlandModule.TRAVELLED)
	assert_true(got != null, "the march arrives as an event the screen can animate")
	assert_true((got.payload["path"] as Array).size() >= 2)
	for key: String in ["checks", "stop", "encounter_on"]:
		assert_false(got.payload.has(key), "the DM's %s stays on the DM's side" % key)
	var wire := JSON.stringify(got.payload) + JSON.stringify(ann.store.state)
	assert_false(wire.contains("fx_unknown"), "an unrevealed destination or road isn't named")
	assert_true(last_event(dm.store, OverlandModule.TRAVELLED).payload.has("checks"), "the DM sees the rolls")
