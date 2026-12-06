extends TestCase
## The overland world's data layer (world/scripts): loading, the CPU height query, region lookup, deterministic
## cell scatter, which cells are active around a party, the floating-origin maths, that streamed props sit on
## the ground the height query describes, and the DM's hidden places and routes (from a synthetic fixture,
## never the real campaign file). The world loads once for the whole file (it is large).
##
## A checkout without the world folder (helpers' test mirrors leave it out) skips these, so the world classes
## are loaded by path and never named here: naming them would stop this file compiling without the folder.

const SCRIPTS := "res://world/scripts/"

static var _world: Variant = null


func has_world() -> bool:
	return ResourceLoader.exists(SCRIPTS + "world_data.gd") and FileAccess.file_exists("res://world/iknoxia.json")


## A world script by file name ("world_cell_builder"): call its static functions on what this returns.
func cls(file: String) -> Variant:
	return load(SCRIPTS + file + ".gd")


func world() -> Variant:
	if _world == null:
		_world = cls("world_data").new()
		_world.load_world()
	return _world


func test_world_loads_with_its_maps_and_sites() -> void:
	if not has_world():
		return
	var w: Variant = world()
	assert_eq(String(w.error), "")
	assert_almost(float(w.m_per_px), 1609.344 / 1.517, 0.01)
	assert_almost(float(w.width_m), 1536.0 * float(w.m_per_px), 1.0)
	assert_true((w.regions as Array).size() >= 9, "regions")
	assert_true((w.sites as Array).size() >= 20, "sites")
	assert_eq((w.lines as Array).size(), 1, "the Drakonian wall")
	for s: Dictionary in (w.sites as Array):
		assert_true(s.has("x") and s.has("z"), "site %s has metres" % s.get("id"))
		var base: float = w.base_at(float(s["x"]), float(s["z"]))
		assert_true(base >= 0.0, "site %s is on land" % s.get("id"))
	var tex: Dictionary = w.make_textures()
	assert_true(tex.has("height") and tex.has("detail") and tex.has("tint"))
	var c: Dictionary = w.shader_constants()
	assert_eq(c["periods"], Vector4(8192.0, 1024.0, 128.0, 16.0), "detail periods from streaming.json")


## The reference map (world/reference/, the original map art) is for the build tools only: it is git-ignored
## and must never be loaded by the game, so no runtime world script may name it.
func test_runtime_never_loads_the_reference_map() -> void:
	for dir: String in ["res://world/scripts", "res://world/demo", "res://ui/screens/overland", "res://core/overland"]:
		if not DirAccess.dir_exists_absolute(dir):
			continue
		for file: String in DirAccess.get_files_at(dir):
			if not file.ends_with(".gd"):
				continue
			var text := FileAccess.get_file_as_string(dir.path_join(file))
			assert_false(text.contains("world/reference"), "%s names the reference folder" % file)
			assert_false(text.contains("\"reference\""), "%s reads the \"reference\" field" % file)


func test_height_query_is_sane_and_continuous() -> void:
	if not has_world():
		return
	var w: Variant = world()
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var top := -INF
	var bottom := INF
	var scale: float = w.height_scale
	for i: int in 400:
		var x := rng.randf_range(0.0, float(w.width_m))
		var z := rng.randf_range(0.0, float(w.depth_m))
		var h: float = w.height_at(x, z)
		var next: float = w.height_at(x + 1.0, z)
		top = maxf(top, h)
		bottom = minf(bottom, h)
		# one metre over, the ground never jumps (smooth B-spline base plus smooth detail)
		assert_true(absf(next - h) < 6.0, "continuous at %.0f, %.0f" % [x, z])
		assert_true(h > -scale and h < scale * 1.2, "in range at %.0f, %.0f" % [x, z])
	assert_true(top > 1200.0, "mountains rise (highest sample %.0f m)" % top)
	assert_true(bottom < 0.0, "the sea lies below zero (lowest sample %.0f m)" % bottom)
	# the same query twice gives the same answer (no hidden state)
	var a: float = w.height_at(812345.5, 498765.25)
	var b: float = w.height_at(812345.5, 498765.25)
	assert_eq(a, b)


func test_sites_sit_on_flattened_calm_ground() -> void:
	if not has_world():
		return
	var w: Variant = world()
	for id: String in ["aranthor-city", "meadowbrook", "golden-fields"]:
		var s: Dictionary = w.site(id)
		var slope: float = w.slope_at(float(s["x"]), float(s["z"]), 4.0)
		assert_true(slope < 0.2, "%s is not on a cliff" % id)


func test_region_lookup_matches_the_map() -> void:
	if not has_world():
		return
	var w: Variant = world()
	var expect := {"aranthor-city": "aranthor", "frostspire-keep": "frosthaven", "drakonia-citadel": "drakonia", "xanthe-spire": "xanthe", "meadowbrook": "greenhaven"}
	for id: String in expect:
		var s: Dictionary = w.site(id)
		var region: String = w.region_at(float(s["x"]), float(s["z"]))
		assert_eq(region, String(expect[id]), id)
	assert_ne(String(w.region_name("aranthor")), "")
	var style: Dictionary = w.style_for("nowhere")
	assert_true(style.has("grass"), "unknown regions fall back to the default style")


func test_miles_and_travel() -> void:
	if not has_world():
		return
	var wd: Variant = cls("world_data")
	assert_almost(float(wd.m_to_miles(1609.344)), 1.0, 1e-9)
	assert_almost(float(wd.miles_to_m(24.0)), 24.0 * 1609.344, 1e-6)
	var days: float = world().travel_days(float(wd.miles_to_m(24.0)), "normal")
	assert_almost(days, 1.0, 0.01)
	# the table's travel rule (core/overland) is the same one
	for pace: String in ["slow", "normal", "fast"]:
		var d: float = world().travel_days(123456.0, pace)
		assert_almost(d, OverlandPlaces.travel_days(123456.0, pace), 1e-9, pace)


func test_cell_scatter_is_deterministic() -> void:
	if not has_world():
		return
	var w: Variant = world()
	var cb: Variant = cls("world_cell_builder")
	var styles: Dictionary = cb.parse_styles(w)
	var s: Dictionary = w.site("meadowbrook")
	var cx := floori((float(s["x"]) + 900.0) / 512.0)
	var cz := floori((float(s["z"]) + 700.0) / 512.0)
	var a: Dictionary = cb.build(w, styles, cx, cz)
	var b: Dictionary = cb.build(w, styles, cx, cz)
	var ba: Dictionary = a["batches"]
	var bb: Dictionary = b["batches"]
	assert_true(ba.size() > 0, "the cell has content")
	assert_eq(ba.keys(), bb.keys())
	for k: String in ba:
		assert_eq(ba[k], bb[k], "kind %s" % k)
	var other: Dictionary = cb.build(w, styles, cx + 1, cz)
	assert_ne(other["batches"], ba, "neighbouring cells differ")


func test_streamed_trees_and_rocks_sit_on_the_ground() -> void:
	if not has_world():
		return
	var w: Variant = world()
	var cb: Variant = cls("world_cell_builder")
	var styles: Dictionary = cb.parse_styles(w)
	var cell := 512.0
	var sub := 128.0
	var checked := 0
	# a forest near Meadowbrook, Emberwood and the Frosthaven foothills
	for id: String in ["meadowbrook", "ember-tower-north", "frostspire-keep"]:
		var s: Dictionary = w.site(id)
		var cx := floori((float(s["x"]) + 700.0) / cell)
		var cz := floori((float(s["z"]) + 600.0) / cell)
		var r: Dictionary = cb.build(w, styles, cx, cz)
		var mx := float(r["x"])
		var mz := float(r["z"])
		for key: String in r["batches"]:
			var kind := key.get_slice("#", 0)
			if not kind in ["broadleaf", "pine", "willow", "dead_tree", "spiky_dead"]:
				continue
			var off: Vector3 = cb.sub_offset(key, cell, sub)
			var buf: PackedFloat32Array = r["batches"][key]
			for i: int in range(0, buf.size(), 16):
				var x := mx + off.x + buf[i + 3]
				var z := mz + off.z + buf[i + 11]
				var ground: float = w.height_at(x, z)
				var sink := ground - buf[i + 7]
				assert_true(sink >= 0.25 and sink <= 0.55, "%s at %.1f, %.1f sinks %.2f m" % [kind, x, z, sink])
				checked += 1
	assert_true(checked > 50, "checked %d trees" % checked)


func test_sub_cell_keys_round_trip() -> void:
	if not has_world():
		return
	var cb: Variant = cls("world_cell_builder")
	for p: Vector2 in [Vector2(-250, -250), Vector2(10, -90), Vector2(255, 255), Vector2(-1, 130)]:
		var k: Array = cb.sub_key("pine", p.x, p.y, 512.0, 128.0)
		var off: Vector3 = cb.sub_offset(String(k[0]), 512.0, 128.0)
		assert_eq(off, k[1] as Vector3)
		assert_true(absf(p.x - off.x) <= 64.01 and absf(p.y - off.z) <= 64.01, "%s lands in its own sub-cell" % p)
	assert_eq(cb.sub_offset("boulder", 512.0, 128.0), Vector3.ZERO)


func test_active_cells_surround_the_party() -> void:
	if not has_world():
		return
	var c: Variant = cls("world_content").new()
	c.data = world()
	c.cell_size = 512.0
	var x := 700000.0
	var z := 500000.0
	var got: Array[Vector2i] = c.cells_around(x, z, 2000.0)
	c.free()
	# about pi r^2 / cell^2 = 48 cells, plus those the circle only clips
	assert_true(got.size() > 45 and got.size() < 90, "%d cells" % got.size())
	var home := Vector2i(floori(x / 512.0), floori(z / 512.0))
	assert_has(got, home)
	for k: Vector2i in got:
		var nx := clampf(x, k.x * 512.0, (k.x + 1) * 512.0)
		var nz := clampf(z, k.y * 512.0, (k.y + 1) * 512.0)
		assert_true(Vector2(x - nx, z - nz).length() <= 2000.0, "cell %s is in range" % k)
	assert_false(got.has(home + Vector2i(6, 0)), "3 km away is not active")


func test_floating_origin_maths() -> void:
	if not has_world():
		return
	var s: Variant = cls("world_streamer").new()
	s.origin_x = 1203456.0
	s.origin_z = 876543.0
	var x := 1203456.0 + 812.25
	var z := 876543.0 - 1500.5
	var local: Vector3 = s.to_local_pos(x, z, 42.0)
	assert_almost(local.x, 812.25, 1e-3)
	assert_almost(local.z, -1500.5, 1e-3)
	var back: PackedFloat64Array = s.to_world(local)
	assert_almost(back[0], x, 1e-3)
	assert_almost(back[1], 42.0, 1e-5)
	assert_almost(back[2], z, 1e-3)
	# a rebase moves the origin; the same world point then has a local position shifted the other way
	s.origin_x = float(s.origin_x) + 2000.0
	s.origin_z = float(s.origin_z) - 2000.0
	var moved: Vector3 = s.to_local_pos(x, z, 42.0)
	assert_almost(moved.x, local.x - 2000.0, 1e-3)
	assert_almost(moved.z, local.z + 2000.0, 1e-3)
	s.free()


# ------------------------------------------------------------------------------------------------ secrets
# A synthetic secrets fixture (never the real campaign file): hidden and revealed places and routes.

const FIXTURE := "user://test_world_secrets_fixture.json"


func fixture() -> Dictionary:
	var doc := {
		"places": [
			{"id": "fx_a", "pos": [253.0, 457.0], "name": "Fixture A", "revealed": true},
			{"id": "fx_b", "pos": [260.0, 450.0], "name": "Fixture B", "vis": {"rule": "dm_only"}},
			{"id": "fx_c", "pos": [262.0, 452.0], "name": "Fixture C"},
			{"id": "fx_bad", "name": "No position"},
		],
		"routes": [
			{"id": "r_open", "points": [[250.5, 455.5], [252.5, 455.5]], "hidden": false},
			{"id": "r_secret", "stops": ["meadowbrook", "fx_a", "fx_c"]},
			{"id": "r_flat", "points": [240.0, 440.0, 245.0, 441.0, 248.0, 446.0], "visibility": "public"},
			{"id": "r_short", "points": [[1.0, 1.0]], "revealed": true},
			{"id": "r_broken", "stops": ["no_such_place", "fx_b"], "revealed": true},
		],
	}
	var f := FileAccess.open(FIXTURE, FileAccess.WRITE)
	f.store_string(JSON.stringify(doc))
	f.close()
	var read: Dictionary = cls("world_secrets").read(FIXTURE)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FIXTURE))
	return read


func test_secret_flags_default_to_hidden() -> void:
	if not has_world():
		return
	var ws: Variant = cls("world_secrets")
	assert_true(bool(ws.is_revealed({"revealed": true})))
	assert_true(bool(ws.is_revealed({"hidden": false})))
	assert_true(bool(ws.is_revealed({"visibility": "Public"})))
	assert_true(bool(ws.is_revealed({"vis": {"rule": "all"}})))
	assert_false(bool(ws.is_revealed({})))
	assert_false(bool(ws.is_revealed({"vis": {"rule": "dm_only"}})))
	assert_false(bool(ws.is_revealed({"revealed": false})))
	assert_false(bool(ws.is_revealed({"hidden": "yes"})))
	assert_eq(ws.read("user://no_such_secrets.json"), {})
	assert_eq(ws.read(ws.NO_FILE), {}, "a player's screen reads nothing")


func test_the_campaign_file_is_looked_for_in_user_data_first() -> void:
	if not has_world():
		return
	var ws: Variant = cls("world_secrets")
	var mine := AppPaths.root() + String(ws.FILE)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(mine.get_base_dir()))
	var f := FileAccess.open(mine, FileAccess.WRITE)
	f.store_string(JSON.stringify({"places": [{"id": "fx_user", "pos": [10, 10]}]}))
	f.close()
	assert_eq(String(ws.path()), mine, "an exported build finds the DM's file in user data")
	var doc: Dictionary = ws.read()
	assert_eq(String(((doc["places"] as Array)[0] as Dictionary)["id"]), "fx_user")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(mine))
	assert_ne(String(ws.path()), mine)


func test_hidden_places_and_routes_only_reach_the_dm() -> void:
	if not has_world():
		return
	var w: Variant = world()
	var ws: Variant = cls("world_secrets")
	var doc := fixture()
	var all: Array = ws.places(doc, true)
	assert_eq(all.size(), 3, "every place with a position, for the DM")
	var shown: Array = ws.places(doc, false)
	assert_eq(shown.size(), 1, "players see revealed places only")
	assert_eq(String((shown[0] as Dictionary)["id"]), "fx_a")
	var dm: Array = ws.routes(doc, w, true)
	var ids: Array[String] = []
	for r: Dictionary in dm:
		ids.append(String(r["id"]))
	assert_eq(ids, ["r_open", "r_secret", "r_flat"] as Array[String], "routes with two or more points")
	assert_eq(((dm[1] as Dictionary)["px"] as PackedVector2Array).size(), 3, "stops resolve to a site and fixture places")
	assert_eq(((dm[2] as Dictionary)["px"] as PackedVector2Array).size(), 3, "a flat x, y list")
	var players: Array = ws.routes(doc, w, false)
	assert_eq(players.size(), 2, "players never get a hidden route")
	for r: Dictionary in players:
		assert_true(bool(r["revealed"]))


func test_table_reveals_become_what_players_can_draw() -> void:
	if not has_world():
		return
	var w: Variant = world()
	var ws: Variant = cls("world_secrets")
	var doc := fixture()
	# the DM's view: a reveal at the table counts like a revealed flag in the file
	var with: Dictionary = ws.with_reveals(doc, {"place": {"fx_c": true}, "route": {"r_secret": true}})
	assert_eq((ws.places(with, false) as Array).size(), 2)
	assert_eq((ws.routes(with, w, false) as Array).size(), 3)
	# the host's table holds the drawable part of every hidden entry, in metres
	var table: Dictionary = ws.reveal_table(doc, w)
	var c: Dictionary = (table["place"] as Dictionary)["fx_c"]
	assert_almost(float(c["x_m"]), 262.0 * float(w.m_per_px), 0.01)
	assert_eq(((table["route"] as Dictionary)["r_secret"]["points"] as Array).size(), 3)
	# a player's screen turns what the host sent for revealed ids back into a document to draw
	var sent := {"place": {"fx_c": c, "fx_unknown": true}, "route": {"r_secret": (table["route"] as Dictionary)["r_secret"]}}
	var drawn: Dictionary = ws.from_reveals(sent, w)
	var places: Array = ws.places(drawn, false)
	assert_eq(places.size(), 1, "only entries with a position are drawn")
	assert_almost(((places[0] as Dictionary)["pos"] as Vector2).x, 262.0, 0.001)
	assert_eq((ws.routes(drawn, w, false) as Array).size(), 1)


func test_routes_become_paths_on_the_ground() -> void:
	if not has_world():
		return
	var w: Variant = world()
	var ws: Variant = cls("world_secrets")
	var cb: Variant = cls("world_cell_builder")
	var routes: Array = ws.routes_in_metres(ws.routes(fixture(), w, true), w)
	var styles: Dictionary = cb.parse_styles(w)
	var per: float = w.m_per_px
	var x := 251.5 * per
	var z := 455.5 * per
	var r: Dictionary = cb.build(w, styles, floori(x / 512.0), floori(z / 512.0), routes)
	var mx := float(r["x"])
	var mz := float(r["z"])
	var tiles := 0
	for key: String in r["batches"]:
		var kind := key.get_slice("#", 0)
		var off: Vector3 = cb.sub_offset(key, 512.0, 128.0)
		var buf: PackedFloat32Array = r["batches"][key]
		for i: int in range(0, buf.size(), 16):
			var px := mx + off.x + buf[i + 3]
			var pz := mz + off.z + buf[i + 11]
			if kind == "path_tile":
				# the centre of the tile's top face sits just above the ground
				var top := Vector3(px + buf[i + 1], buf[i + 7] + buf[i + 5], pz + buf[i + 9])
				var ground: float = w.height_at(top.x, top.z)
				var above := top.y - ground
				assert_true(above > -0.02 and above < 0.12, "path tile top %.3f m above the ground" % above)
				tiles += 1
			elif kind in ["broadleaf", "pine", "willow", "dead_tree", "spiky_dead", "rock"]:
				assert_true(absf(pz - z) > 2.4 or px < 250.5 * per - 3.0 or px > 252.5 * per + 3.0, "nothing grows on the path")
	assert_true(tiles > 100, "%d path tiles in the cell" % tiles)
	# without routes the same cell has no path at all
	var plain: Dictionary = cb.build(w, styles, floori(x / 512.0), floori(z / 512.0))
	for key: String in plain["batches"]:
		assert_false(key.begins_with("path_tile"))


func test_atlas_view_draws_routes_for_the_dm_only() -> void:
	if not has_world():
		return
	var w: Variant = world()
	var doc := fixture()
	var view: Variant = cls("world_atlas_view")
	var dm: Control = view.new()
	dm.size = Vector2(1200, 900)
	dm.call("setup", w, doc, true)
	var player: Control = view.new()
	player.call("setup", w, doc, false)
	assert_eq((dm.get("routes") as Array).size(), 3)
	assert_eq((dm.get("pins") as Array).size(), 3)
	assert_eq((player.get("routes") as Array).size(), 2)
	assert_eq((player.get("pins") as Array).size(), 1)
	var p := Vector2(812.0, 431.0)
	var back: Vector2 = dm.call("view_to_px", dm.call("px_to_view", p))
	assert_almost(back.x, p.x, 0.01)
	assert_almost(back.y, p.y, 0.01)
	var rect: Rect2 = dm.call("map_rect")
	assert_almost(rect.size.x / rect.size.y, 1.5, 0.001, "the map keeps its aspect")
	dm.free()
	player.free()
