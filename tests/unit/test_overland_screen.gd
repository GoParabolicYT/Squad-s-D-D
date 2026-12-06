extends TestCase
## The overland screen (ui/screens/overland): it builds on a practice map, shows the HUD, measures trips with
## the world's travel rule, keeps the camera out of the ground and the props, and frees without leaving
## nodes behind. A checkout without the world folder skips these (the screen needs the streamed world), so
## the screen and world classes are loaded by path, never named here.

const SCREEN := "res://ui/screens/overland/overland_screen.gd"
const WORLD_MAP := "res://world/iknoxia.json"


func has_world() -> bool:
	return ResourceLoader.exists("res://world/scripts/world_streamer.gd") and FileAccess.file_exists(WORLD_MAP)


func after_each() -> void:
	OverlandModule.set_reveal_table({})


func make(view_as: String) -> Screen:
	var script: GDScript = load(SCREEN)
	var s: Screen = script.new()
	s.params = {"view_as": view_as}
	tree.root.add_child(s)
	s.on_enter()
	return s


func close(s: Screen) -> void:
	s.on_exit()
	s.queue_free()
	await wait_frames(3)


func test_a_player_screen_builds_shows_the_hud_and_frees_cleanly() -> void:
	if not has_world():
		return
	var root_before := {}
	for n: Node in tree.root.get_children():
		root_before[n.get_instance_id()] = true
	var orphans_before := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	var s := make("player")
	await wait_frames(8)
	var region: Label = s.get("region_label")
	var trip: Label = s.get("trip_label")
	var travel_button: Button = s.get("travel_button")
	assert_false(region.text.is_empty(), "the HUD names the party's region")
	assert_eq(trip.text, "Click the map to measure a trip")
	assert_has((s.get("role_text") as Label).text, "Player")
	assert_null(s.get("dm_tray"), "no DM tray for players")
	# measure a trip 30 miles east of the party
	var st: Dictionary = s.call("state")
	var p := OverlandModule.party(st)
	var mile := OverlandPlaces.METRES_PER_MILE
	s.call("measure_to", float(p["x_m"]) + 30.0 * mile, float(p["z_m"]))
	assert_has(trip.text, " miles / ")
	assert_has(trip.text, " days to ")
	assert_true(travel_button.disabled, "players can't move the party until the DM allows it")
	var total: float = s.call("ruler_length")
	var world: RefCounted = s.get("data")
	var days: float = world.call("travel_days", total, "normal")
	assert_almost(days, OverlandPlaces.travel_days(total, "normal"), 1e-9, "the HUD and the table use the same travel rule")
	assert_has(trip.text, OverlandPlaces.describe(total / mile, days))
	# Tab shows the painted map
	var atlas: Control = s.get("atlas")
	assert_false(atlas.visible)
	var tab := InputEventKey.new()
	tab.keycode = KEY_TAB
	tab.pressed = true
	s.call("_input", tab)
	assert_true(atlas.visible, "Tab opens the atlas")
	assert_true(s.handle_back(), "Esc closes the atlas first")
	assert_false(atlas.visible)
	# every node the screen made (the world, its cells and sites, the HUD) is freed with it
	var made: Array[WeakRef] = [weakref(s)]
	for n: Node in s.find_children("*", "", true, false):
		made.append(weakref(n))
	assert_true(made.size() > 50, "the screen built its world (%d nodes)" % made.size())
	await close(s)
	await wait_frames(2)
	var left := 0
	for r: WeakRef in made:
		if r.get_ref() != null:
			left += 1
	assert_eq(left, 0, "every node of the screen is freed")
	var stayed := 0
	for n: Node in tree.root.get_children():
		if not root_before.has(n.get_instance_id()):
			stayed += 1
	assert_eq(stayed, 0, "and nothing it made stays under the root")
	assert_true(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT) <= orphans_before, "and none is left orphaned")


func test_the_camera_stays_out_of_the_ground_and_the_props() -> void:
	if not has_world():
		return
	var s := make("player")
	var cam: Camera3D = s.get("cam")
	var streamer: Node3D = s.get("streamer")
	var world: RefCounted = s.get("data")
	# low and level, at the closest zoom, turning all the way round over the forest edge
	cam.set("want_pitch", -0.09)
	cam.call("set_distance", 6.0, true)
	var lowest := INF
	for i: int in 40:
		cam.call("orbit", 40.0, 0.0)
		await wait_frames(1)
		var w: PackedFloat64Array = streamer.call("to_world", cam.global_position)
		var ground: float = maxf(float(world.call("height_at", w[0], w[2])), 0.0)
		lowest = minf(lowest, w[1] - ground)
		var content: Node = streamer.get("content")
		var top: float = content.call("top_at", w[0], w[2], 0.5)
		if top > -INF:
			assert_true(w[1] > top, "the camera is above the prop it is over (%.1f m vs %.1f m)" % [w[1], top])
	assert_true(lowest >= 1.2, "the camera stays above the ground (lowest %.2f m)" % lowest)
	await close(s)


func test_the_library_plants_sway_with_the_overlands_wind() -> void:
	if not has_world():
		return
	EnvLibrary.set_wind(Vector2(0.0, 1.0), 0.0)  # still air from the north, so the screen's wind shows
	var s := make("player")
	await wait_frames(3)
	var w := EnvLibrary.wind
	assert_true(absf(w.x - 0.8) < 0.01 and absf(w.y - 0.6) < 0.01, "the overland's wind direction (%s)" % w)
	var t: float = (s.get("streamer") as Node3D).get("_wind_t")
	var gust := 1.0 + 0.35 * sin(t * 0.23)
	assert_true(t > 0.0 and absf(w.z - gust) < 0.01, "the overland's gust (%.3f vs %.3f)" % [w.z, gust])
	await close(s)
	EnvLibrary.set_wind(Vector2(0.8, 0.6), 1.0)


func test_the_dm_moves_the_party_and_lets_players_travel() -> void:
	if not has_world():
		return
	var s := make("dm")
	await wait_frames(2)
	assert_has((s.get("role_text") as Label).text, "DM")
	assert_not_null(s.get("dm_tray"))
	var st: Dictionary = s.call("state")
	var start := OverlandModule.party(st).duplicate()
	s.call("measure_to", float(start["x_m"]) + 5000.0, float(start["z_m"]) + 2000.0)
	var travel_button: Button = s.get("travel_button")
	assert_false(travel_button.disabled)
	s.call("travel")
	st = s.call("state")
	var now := OverlandModule.party(st)
	assert_ne(Vector2(float(now["x_m"]), float(now["z_m"])), Vector2(float(start["x_m"]), float(start["z_m"])), "the party travelled")
	assert_true((s.get("ruler_xs") as PackedFloat64Array).is_empty(), "the ruler clears after travelling")
	var toggle: CheckButton = s.get("players_move_toggle")
	toggle.button_pressed = true
	assert_true(OverlandModule.players_move(s.call("state")), "the DM let players move the party")
	await close(s)


func test_a_trip_follows_the_road_and_the_party_marches_with_a_report() -> void:
	if not has_world():
		return
	var s := make("dm")
	await wait_frames(2)
	var start := OverlandModule.party(s.call("state")).duplicate()
	var px := float(start["x_m"])
	var pz := float(start["z_m"])
	var world: RefCounted = s.get("data")
	var dir := 1.0 if px < float(world.get("width_m")) * 0.5 else -1.0
	# a fixture road that starts 2 km from the party and bends twice on its way 60 km off
	var road := [[px + dir * 2000.0, pz], [px + dir * 30000.0, pz + 900.0], [px + dir * 60000.0, pz]]
	OverlandModule.set_reveal_table({"route": {"fx_road": {"points": road}}})
	assert_true(s.call("send", OverlandModule.RULES, {"encounter_on": 0}).ok, "no encounters on this trip")
	s.call("measure_to", px + dir * 60000.0, pz + 300.0)
	assert_eq(String(s.get("ruler_route")), "fx_road", "the ruler takes the road")
	var xs: PackedFloat64Array = s.get("ruler_xs")
	assert_true(xs.size() >= 4, "the ruler follows the road's bends (%d points)" % xs.size())
	var total: float = s.call("ruler_length")
	assert_true(total > 60000.0 and total < 64000.0, "road length plus the walks on and off it (%.0f m)" % total)
	assert_has((s.get("trip_label") as Label).text, "along ")
	var zs: PackedFloat64Array = s.get("ruler_zs")
	var end := Vector2(xs[xs.size() - 1], zs[zs.size() - 1])
	s.call("travel")
	var now := OverlandModule.party(s.call("state"))
	assert_almost(float(now["x_m"]), end.x, 1.0)
	assert_almost(float(now["z_m"]), end.y, 1.0)
	await wait_frames(3)
	assert_true(bool(s.call("marching")), "the banner marches along the road instead of jumping")
	var report: Label = s.get("report_label")
	assert_true((s.get("report_box") as Control).visible, "the journey report shows")
	assert_has(report.text, "Arrived")
	assert_true(OverlandModule.trail(s.call("state")).size() >= 4, "the trail keeps the road's bends")
	await close(s)
