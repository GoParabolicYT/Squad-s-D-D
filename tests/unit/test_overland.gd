extends TestCase
## The overland module (core/overland): who may move the party, travel maths, map markers, reveals, and the
## spoiler firewall: a player never receives a hidden place's id before the DM reveals it. Ids here are
## synthetic ("fx_hidden"); nothing comes from a campaign file.

const SECRET_ID := "fx_hidden"

var host_store: StateStore
var host_end: LoopbackTransport
var host: HostSession
var dm: ClientSession
var ann: ClientSession
var bo: ClientSession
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
	bo = null
	_ends.clear()


## A host with the DM and two players seated over loopback.
func table() -> void:
	host_store = StateStore.new(registry(), start_state())
	host_end = LoopbackTransport.new()
	host = HostSession.new(host_store, host_end)
	_ends = [host_end]
	dm = seat("The DM", host.dm_key)
	ann = seat("Ann")
	bo = seat("Bo")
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


func local() -> StateStore:
	return StateStore.new(registry(), start_state())


func send(store: StateStore, type: StringName, payload: Dictionary, actor: String = "dm", role: StringName = CommandContext.DM) -> Result:
	return store.dispatch(Command.create(type, payload, actor), CommandContext.new(actor, role, 1000))


func spot(state: Dictionary, party_id: String = OverlandModule.PARTY) -> Vector2:
	var p := OverlandModule.party(state, party_id)
	return Vector2(float(p.get("x_m", -1.0)), float(p.get("z_m", -1.0)))


# ------------------------------------------------------------------------------------------------ moving

func test_a_new_table_puts_the_party_on_the_map() -> void:
	var state := start_state()
	var p := OverlandModule.party(state)
	assert_false(p.is_empty())
	assert_true(OverlandPlaces.inside(float(p["x_m"]), float(p["z_m"])), "the party starts inside the map")
	assert_eq(String(p["pace"]), "normal")
	assert_false(OverlandModule.players_move(state))


func test_only_the_dm_moves_the_party_until_players_may() -> void:
	var s := local()
	var to := spot(s.state) + Vector2(1000.0, 0.0)
	assert_err(send(s, OverlandModule.MOVE, {"x_m": to.x, "z_m": to.y}, "p1", CommandContext.PLAYER), &"dm_only")
	assert_err(send(s, OverlandModule.RULES, {"players_move": true}, "p1", CommandContext.PLAYER), &"dm_only")
	assert_ok(send(s, OverlandModule.RULES, {"players_move": true}))
	assert_ok(send(s, OverlandModule.MOVE, {"x_m": to.x, "z_m": to.y}, "p1", CommandContext.PLAYER))
	assert_eq(spot(s.state), to)
	assert_err(send(s, OverlandModule.MOVE, {"x_m": to.x + 50.0, "z_m": to.y}, "watcher", CommandContext.SPECTATOR), &"dm_only")
	assert_err(send(s, OverlandModule.MOVE, {"party": "other", "x_m": to.x, "z_m": to.y}, "p1", CommandContext.PLAYER), &"no_party")


func test_a_move_needs_a_spot_on_the_map() -> void:
	var s := local()
	assert_err(send(s, OverlandModule.MOVE, {}), &"no_target")
	assert_err(send(s, OverlandModule.MOVE, {"x_m": -5.0, "z_m": 100.0}), &"off_map")
	assert_err(send(s, OverlandModule.MOVE, {"x_m": "east", "z_m": 100.0}), &"bad_position")
	assert_err(send(s, OverlandModule.MOVE, {"place": "nowhere-at-all"}), &"unknown_place")
	var here := spot(s.state)
	assert_err(send(s, OverlandModule.MOVE, {"x_m": here.x, "z_m": here.y}), &"no_change")
	assert_err(send(s, OverlandModule.MOVE, {"x_m": here.x + 10.0, "z_m": here.y, "pace": "gallop"}), &"bad_pace")


func test_moving_to_a_public_place_by_id() -> void:
	if not FileAccess.file_exists(OverlandPlaces.MAP_JSON):
		return  # a checkout without the world folder knows no places
	var s := local()
	var ids := OverlandPlaces.place_ids()
	assert_true(ids.size() > 5, "the players' map has places")
	var id := ids[0]
	assert_ok(send(s, OverlandModule.MOVE, {"place": id}))
	var p := OverlandPlaces.place(id)
	assert_eq(spot(s.state), Vector2(float(p["x_m"]), float(p["z_m"])))
	assert_eq(String(OverlandModule.party(s.state)["place"]), id)


func test_undo_walks_the_party_back() -> void:
	var s := local()
	var start := spot(s.state)
	assert_ok(send(s, OverlandModule.MOVE, {"x_m": start.x + 3000.0, "z_m": start.y - 1000.0, "pace": "fast"}))
	assert_eq(String(OverlandModule.party(s.state)["pace"]), "fast")
	assert_ok(s.dispatch(Command.create(StateStore.UNDO, {}, "dm"), CommandContext.new("dm", CommandContext.DM, 2000)))
	assert_eq(spot(s.state), start)
	assert_ok(s.dispatch(Command.create(StateStore.REDO, {}, "dm"), CommandContext.new("dm", CommandContext.DM, 3000)))
	assert_eq(spot(s.state), start + Vector2(3000.0, -1000.0))


func test_the_dm_can_add_a_second_party_and_undo_it() -> void:
	var s := local()
	var at := spot(s.state) + Vector2(5000.0, 0.0)
	assert_ok(send(s, OverlandModule.MOVE, {"party": "scouts", "x_m": at.x, "z_m": at.y}))
	assert_eq(spot(s.state, "scouts"), at)
	assert_ok(s.dispatch(Command.create(StateStore.UNDO, {}, "dm"), CommandContext.new("dm", CommandContext.DM, 2000)))
	assert_true(OverlandModule.party(s.state, "scouts").is_empty())
	assert_eq(OverlandModule.parties(s.state).size(), 1)


func test_pace_changes_and_refuses_nonsense() -> void:
	var s := local()
	assert_ok(send(s, OverlandModule.PACE, {"pace": "slow"}))
	assert_eq(String(OverlandModule.party(s.state)["pace"]), "slow")
	assert_err(send(s, OverlandModule.PACE, {"pace": "slow"}), &"no_change")
	assert_err(send(s, OverlandModule.PACE, {"pace": "sprint"}), &"bad_pace")
	assert_err(send(s, OverlandModule.PACE, {"pace": "fast"}, "p1", CommandContext.PLAYER), &"dm_only")


# ------------------------------------------------------------------------------------------------ travel maths

func test_miles_and_days_follow_the_pace() -> void:
	var mile := OverlandPlaces.METRES_PER_MILE
	assert_almost(OverlandPlaces.miles(24.0 * mile), 24.0, 1e-9)
	assert_almost(OverlandPlaces.travel_days(24.0 * mile, "normal"), 1.0, 1e-9)
	assert_almost(OverlandPlaces.travel_days(18.0 * mile, "slow"), 1.0, 1e-9)
	assert_almost(OverlandPlaces.travel_days(30.0 * mile, "fast"), 1.0, 1e-9)
	assert_almost(OverlandPlaces.travel_days(36.0 * mile, "normal"), 1.5, 1e-9)
	assert_eq(OverlandPlaces.describe_trip(12.0 * mile, "normal"), "12 miles / 0.5 days")
	assert_eq(OverlandPlaces.describe_trip(72.0 * mile, "normal"), "72 miles / 3.0 days")
	var s := local()
	var start := spot(s.state)
	assert_ok(send(s, OverlandModule.MOVE, {"x_m": start.x + 48.0 * mile, "z_m": start.y, "pace": "normal"}))
	var e: GameEvent = s.history.back()
	assert_almost(float(e.payload["days"]), 2.0, 0.001)
	assert_has(s.registry.describe(e), "48 miles / 2.0 days")


func test_the_map_scale_matches_the_painted_scale_bar() -> void:
	assert_almost(OverlandPlaces.m_per_px(), OverlandPlaces.METRES_PER_MILE / 1.517, 0.01)
	assert_almost(OverlandPlaces.width_m(), 1536.0 * OverlandPlaces.m_per_px(), 1.0)


# ------------------------------------------------------------------------------------------------ markers

func test_markers_belong_to_whoever_placed_them() -> void:
	var s := local()
	var at := spot(s.state)
	assert_ok(send(s, OverlandModule.MARKER_SET, {"id": "m1", "x_m": at.x, "z_m": at.y, "note": "camp here?"}, "p1", CommandContext.PLAYER))
	assert_eq(String((OverlandModule.markers(s.state)["m1"] as Dictionary)["owner"]), "p1")
	assert_err(send(s, OverlandModule.MARKER_CLEAR, {"id": "m1"}, "p2", CommandContext.PLAYER), &"not_yours")
	assert_err(send(s, OverlandModule.MARKER_SET, {"id": "m1", "x_m": at.x, "z_m": at.y, "note": "mine now"}, "p2", CommandContext.PLAYER), &"not_yours")
	assert_err(send(s, OverlandModule.MARKER_SET, {"id": "m2", "x_m": at.x, "z_m": at.y, "shared": true}, "p1", CommandContext.PLAYER), &"dm_only")
	assert_err(send(s, OverlandModule.MARKER_SET, {"x_m": at.x, "z_m": at.y, "note": "x".repeat(300)}, "p1", CommandContext.PLAYER), &"too_long")
	assert_err(send(s, OverlandModule.MARKER_SET, {"x_m": at.x, "z_m": at.y}, "watcher", CommandContext.SPECTATOR), &"spectator")
	assert_ok(send(s, OverlandModule.MARKER_CLEAR, {"id": "m1"}))
	assert_true(OverlandModule.markers(s.state).is_empty())


# ------------------------------------------------------------------------------------------------ reveals

func test_a_reveal_stores_only_the_id_and_a_flag() -> void:
	var s := local()
	assert_err(send(s, OverlandModule.REVEAL, {"kind": "place", "id": SECRET_ID}, "p1", CommandContext.PLAYER), &"dm_only")
	assert_ok(send(s, OverlandModule.REVEAL, {"kind": "place", "id": SECRET_ID, "name": "should be ignored", "x_m": 5.0}))
	var e: GameEvent = s.history.back()
	assert_eq(e.payload.keys().size(), 3, "kind, id and the flag")
	assert_eq(OverlandModule.revealed(s.state, "place"), {SECRET_ID: true})
	assert_err(send(s, OverlandModule.REVEAL, {"kind": "place", "id": SECRET_ID}), &"no_change")
	assert_err(send(s, OverlandModule.REVEAL, {"kind": "npc", "id": "x"}), &"bad_kind")
	assert_ok(send(s, OverlandModule.REVEAL, {"kind": "place", "id": SECRET_ID, "revealed": false}))
	assert_true(OverlandModule.revealed(s.state, "place").is_empty())


func test_projection_hides_unrevealed_ids_and_other_peoples_markers() -> void:
	var s := local()
	var at := spot(s.state) + Vector2(2000.0, 500.0)
	assert_ok(send(s, OverlandModule.MOVE, {"place": SECRET_ID, "x_m": at.x, "z_m": at.y}))
	assert_ok(send(s, OverlandModule.MARKER_SET, {"id": "dm_note", "x_m": at.x, "z_m": at.y, "kind": "note", "note": "ambush", "shared": false}))
	assert_ok(send(s, OverlandModule.MARKER_SET, {"id": "dm_ping", "x_m": at.x, "z_m": at.y}))
	assert_ok(send(s, OverlandModule.MARKER_SET, {"id": "ann_ping", "x_m": at.x, "z_m": at.y}, "ann", CommandContext.PLAYER))
	assert_ok(send(s, OverlandModule.REVEAL, {"kind": "route", "id": "fx_route"}))
	var dm_view := OverlandModule.project(s.state, {"id": "dm", "role": "dm"})
	assert_eq(String((dm_view["parties"]["party"] as Dictionary)["place"]), SECRET_ID)
	assert_eq((dm_view["markers"] as Dictionary).size(), 3)
	var ann_view := OverlandModule.project(s.state, {"id": "ann", "role": "player"})
	assert_eq(String((ann_view["parties"]["party"] as Dictionary)["place"]), "", "an unrevealed place id never reaches a player")
	assert_false(JSON.stringify(ann_view).contains(SECRET_ID))
	assert_eq((ann_view["markers"] as Dictionary).keys(), ["dm_ping", "ann_ping"], "own markers and the DM's shared ping")
	assert_false(JSON.stringify(ann_view).contains("ambush"))
	var bo_view := OverlandModule.project(s.state, {"id": "bo", "role": "player"})
	assert_eq((bo_view["markers"] as Dictionary).keys(), ["dm_ping"])
	assert_eq((bo_view["revealed"]["route"] as Dictionary).keys(), ["fx_route"])
	# once revealed, the place id and the host's drawable part reach the players
	OverlandModule.set_reveal_table({"place": {SECRET_ID: {"x_m": at.x, "z_m": at.y, "name": "Fixture Hollow"}}})
	assert_ok(send(s, OverlandModule.REVEAL, {"kind": "place", "id": SECRET_ID}))
	bo_view = OverlandModule.project(s.state, {"id": "bo", "role": "player"})
	assert_eq(String((bo_view["parties"]["party"] as Dictionary)["place"]), SECRET_ID)
	assert_eq(String((bo_view["revealed"]["place"][SECRET_ID] as Dictionary)["name"]), "Fixture Hollow")
	assert_false(JSON.stringify(s.state).contains("Fixture Hollow"), "the table state holds ids and flags only")


# ------------------------------------------------------------------------------------------------ at a real table

func test_a_party_move_reaches_every_seat_at_the_same_spot() -> void:
	table()
	assert_true(dm.is_dm() and ann.is_joined() and bo.is_joined())
	var to := spot(host_store.state) + Vector2(12000.0, -4000.0)
	assert_ok(dm.request(OverlandModule.MOVE, {"x_m": to.x, "z_m": to.y, "pace": "slow"}))
	pump()
	for who: ClientSession in [dm, ann, bo]:
		assert_eq(spot(who.store.state), to, "%s sees the party at the same spot" % who.display_name)
		assert_eq(String(OverlandModule.party(who.store.state)["pace"]), "slow")
	# players travel too once the DM allows it, and everyone follows
	assert_ok(ann.request(OverlandModule.MOVE, {"x_m": to.x + 100.0, "z_m": to.y}))
	pump()
	assert_eq(spot(bo.store.state), to, "refused: players may not move the party yet")
	assert_ok(dm.request(OverlandModule.RULES, {"players_move": true}))
	pump()
	assert_ok(ann.request(OverlandModule.MOVE, {"x_m": to.x + 100.0, "z_m": to.y}))
	pump()
	for who: ClientSession in [dm, ann, bo]:
		assert_eq(spot(who.store.state), to + Vector2(100.0, 0.0))


func test_players_never_receive_an_unrevealed_id_over_the_wire() -> void:
	table()
	var at := spot(host_store.state) + Vector2(3000.0, 3000.0)
	assert_ok(dm.request(OverlandModule.MOVE, {"place": SECRET_ID, "x_m": at.x, "z_m": at.y}))
	assert_ok(dm.request(OverlandModule.MARKER_SET, {"id": "dm_secret_note", "x_m": at.x, "z_m": at.y, "kind": "note", "note": "fx note", "shared": false}))
	assert_ok(ann.request(OverlandModule.MARKER_SET, {"id": "ann_ping", "x_m": at.x, "z_m": at.y}))
	pump()
	assert_eq(String(OverlandModule.party(dm.store.state)["place"]), SECRET_ID)
	for who: ClientSession in [ann, bo]:
		var seen := JSON.stringify(who.store.state) + JSON.stringify(who.store.to_snapshot())
		assert_false(seen.contains(SECRET_ID), "%s never receives the hidden id" % who.display_name)
		assert_false(seen.contains("fx note"))
		assert_eq(spot(who.store.state), at, "but the party is where everyone else sees it")
	assert_true(OverlandModule.markers(ann.store.state).has("ann_ping"))
	assert_false(OverlandModule.markers(bo.store.state).has("ann_ping"), "a player's ping is theirs (and the DM's)")
	assert_true(OverlandModule.markers(dm.store.state).has("ann_ping"))
	# the reveal arrives as a fresh projected snapshot carrying what to draw
	OverlandModule.set_reveal_table({"place": {SECRET_ID: {"x_m": at.x, "z_m": at.y, "name": "Fixture Hollow"}}})
	assert_ok(dm.request(OverlandModule.REVEAL, {"kind": "place", "id": SECRET_ID}))
	pump()
	for who: ClientSession in [ann, bo]:
		var shown := OverlandModule.revealed(who.store.state, "place")
		assert_true(shown.has(SECRET_ID), "%s now knows the place" % who.display_name)
		assert_eq(String((shown[SECRET_ID] as Dictionary)["name"]), "Fixture Hollow")
		assert_eq(String(OverlandModule.party(who.store.state)["place"]), SECRET_ID)
