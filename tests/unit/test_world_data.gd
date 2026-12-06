extends TestCase
## The overland world's data layer (world/scripts): loading, the CPU height query, region lookup, deterministic
## cell scatter, which cells are active around a party, the floating-origin maths, and that streamed props
## sit on the ground the height query describes. The world loads once for the whole file (it is large).

static var _world: WorldData


func world() -> WorldData:
	if _world == null:
		_world = WorldData.new()
		_world.load_world()
	return _world


func test_world_loads_with_its_maps_and_sites() -> void:
	var w := world()
	assert_eq(w.error, "")
	assert_almost(w.m_per_px, 1609.344 / 1.517, 0.01)
	assert_almost(w.width_m, 1536.0 * w.m_per_px, 1.0)
	assert_true(w.regions.size() >= 9, "regions")
	assert_true(w.sites.size() >= 20, "sites")
	assert_eq(w.lines.size(), 1, "the Drakonian wall")
	for s: Dictionary in w.sites:
		assert_true(s.has("x") and s.has("z"), "site %s has metres" % s.get("id"))
		assert_true(w.base_at(float(s["x"]), float(s["z"])) >= 0.0, "site %s is on land" % s.get("id"))
	var tex := w.make_textures()
	assert_true(tex.has("height") and tex.has("detail") and tex.has("tint"))
	var c := w.shader_constants()
	assert_eq(c["periods"], Vector4(8192.0, 1024.0, 128.0, 16.0), "detail periods from streaming.json")


func test_height_query_is_sane_and_continuous() -> void:
	var w := world()
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var top := -INF
	var bottom := INF
	for i: int in 400:
		var x := rng.randf_range(0.0, w.width_m)
		var z := rng.randf_range(0.0, w.depth_m)
		var h := w.height_at(x, z)
		top = maxf(top, h)
		bottom = minf(bottom, h)
		# one metre over, the ground never jumps (smooth B-spline base plus smooth detail)
		assert_true(absf(w.height_at(x + 1.0, z) - h) < 6.0, "continuous at %.0f, %.0f" % [x, z])
		assert_true(h > -w.height_scale and h < w.height_scale * 1.2, "in range at %.0f, %.0f" % [x, z])
	assert_true(top > 1200.0, "mountains rise (highest sample %.0f m)" % top)
	assert_true(bottom < 0.0, "the sea lies below zero (lowest sample %.0f m)" % bottom)
	# the same query twice gives the same answer (no hidden state)
	assert_eq(w.height_at(812345.5, 498765.25), w.height_at(812345.5, 498765.25))


func test_sites_sit_on_flattened_calm_ground() -> void:
	var w := world()
	for id: String in ["aranthor-city", "meadowbrook", "golden-fields"]:
		var s := w.site(id)
		var x := float(s["x"])
		var z := float(s["z"])
		assert_true(w.slope_at(x, z, 4.0) < 0.2, "%s is not on a cliff" % id)


func test_region_lookup_matches_the_map() -> void:
	var w := world()
	var expect := {"aranthor-city": "aranthor", "frostspire-keep": "frosthaven", "drakonia-citadel": "drakonia", "xanthe-spire": "xanthe", "meadowbrook": "greenhaven"}
	for id: String in expect:
		var s := w.site(id)
		assert_eq(w.region_at(float(s["x"]), float(s["z"])), String(expect[id]), id)
	assert_ne(w.region_name("aranthor"), "")
	assert_true(w.style_for("nowhere").has("grass"), "unknown regions fall back to the default style")


func test_miles_and_travel() -> void:
	assert_almost(WorldData.m_to_miles(1609.344), 1.0, 1e-9)
	assert_almost(WorldData.miles_to_m(24.0), 24.0 * 1609.344, 1e-6)
	assert_almost(world().travel_days(WorldData.miles_to_m(24.0), "normal"), 1.0, 0.01)


func test_cell_scatter_is_deterministic() -> void:
	var w := world()
	var styles := WorldCellBuilder.parse_styles(w)
	var s := w.site("meadowbrook")
	var cx := floori((float(s["x"]) + 900.0) / 512.0)
	var cz := floori((float(s["z"]) + 700.0) / 512.0)
	var a := WorldCellBuilder.build(w, styles, cx, cz)
	var b := WorldCellBuilder.build(w, styles, cx, cz)
	var ba: Dictionary = a["batches"]
	var bb: Dictionary = b["batches"]
	assert_true(ba.size() > 0, "the cell has content")
	assert_eq(ba.keys(), bb.keys())
	for k: String in ba:
		assert_eq(ba[k], bb[k], "kind %s" % k)
	var other := WorldCellBuilder.build(w, styles, cx + 1, cz)
	assert_ne(other["batches"], ba, "neighbouring cells differ")


func test_streamed_trees_and_rocks_sit_on_the_ground() -> void:
	var w := world()
	var styles := WorldCellBuilder.parse_styles(w)
	var cell := 512.0
	var sub := 128.0
	var checked := 0
	# a forest near Meadowbrook, Emberwood and the Frosthaven foothills
	for id: String in ["meadowbrook", "ember-tower-north", "frostspire-keep"]:
		var s := w.site(id)
		var cx := floori((float(s["x"]) + 700.0) / cell)
		var cz := floori((float(s["z"]) + 600.0) / cell)
		var r := WorldCellBuilder.build(w, styles, cx, cz)
		var mx := float(r["x"])
		var mz := float(r["z"])
		for key: String in r["batches"]:
			var kind := key.get_slice("#", 0)
			if not kind in ["broadleaf", "pine", "willow", "dead_tree", "spiky_dead"]:
				continue
			var off := WorldCellBuilder.sub_offset(key, cell, sub)
			var buf: PackedFloat32Array = r["batches"][key]
			for i: int in range(0, buf.size(), 16):
				var x := mx + off.x + buf[i + 3]
				var z := mz + off.z + buf[i + 11]
				var sink := w.height_at(x, z) - (buf[i + 7])
				assert_true(sink >= 0.25 and sink <= 0.55, "%s at %.1f, %.1f sinks %.2f m" % [kind, x, z, sink])
				checked += 1
	assert_true(checked > 50, "checked %d trees" % checked)


func test_sub_cell_keys_round_trip() -> void:
	for p: Vector2 in [Vector2(-250, -250), Vector2(10, -90), Vector2(255, 255), Vector2(-1, 130)]:
		var k: Array = WorldCellBuilder.sub_key("pine", p.x, p.y, 512.0, 128.0)
		var off := WorldCellBuilder.sub_offset(String(k[0]), 512.0, 128.0)
		assert_eq(off, k[1] as Vector3)
		assert_true(absf(p.x - off.x) <= 64.01 and absf(p.y - off.z) <= 64.01, "%s lands in its own sub-cell" % p)
	assert_eq(WorldCellBuilder.sub_offset("boulder", 512.0, 128.0), Vector3.ZERO)


func test_active_cells_surround_the_party() -> void:
	var w := world()
	var c := WorldContent.new()
	c.data = w
	c.cell_size = 512.0
	var x := 700000.0
	var z := 500000.0
	var got := c.cells_around(x, z, 2000.0)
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
	var s := WorldStreamer.new()
	s.origin_x = 1203456.0
	s.origin_z = 876543.0
	var x := 1203456.0 + 812.25
	var z := 876543.0 - 1500.5
	var local := s.to_local_pos(x, z, 42.0)
	assert_almost(local.x, 812.25, 1e-3)
	assert_almost(local.z, -1500.5, 1e-3)
	var back := s.to_world(local)
	assert_almost(back[0], x, 1e-3)
	assert_almost(back[1], 42.0, 1e-5)
	assert_almost(back[2], z, 1e-3)
	# a rebase moves the origin; the same world point then has a local position shifted the other way
	s.origin_x += 2000.0
	s.origin_z -= 2000.0
	var moved := s.to_local_pos(x, z, 42.0)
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
	var read := WorldSecrets.read(FIXTURE)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FIXTURE))
	return read


func test_secret_flags_default_to_hidden() -> void:
	assert_true(WorldSecrets.is_revealed({"revealed": true}))
	assert_true(WorldSecrets.is_revealed({"hidden": false}))
	assert_true(WorldSecrets.is_revealed({"visibility": "Public"}))
	assert_true(WorldSecrets.is_revealed({"vis": {"rule": "all"}}))
	assert_false(WorldSecrets.is_revealed({}))
	assert_false(WorldSecrets.is_revealed({"vis": {"rule": "dm_only"}}))
	assert_false(WorldSecrets.is_revealed({"revealed": false}))
	assert_false(WorldSecrets.is_revealed({"hidden": "yes"}))
	assert_eq(WorldSecrets.read("user://no_such_secrets.json"), {})


func test_hidden_places_and_routes_only_reach_the_dm() -> void:
	var w := world()
	var doc := fixture()
	assert_eq(WorldSecrets.places(doc, true).size(), 3, "every place with a position, for the DM")
	var shown := WorldSecrets.places(doc, false)
	assert_eq(shown.size(), 1, "players see revealed places only")
	assert_eq(String(shown[0]["id"]), "fx_a")
	var dm := WorldSecrets.routes(doc, w, true)
	var ids: Array[String] = []
	for r: Dictionary in dm:
		ids.append(String(r["id"]))
	assert_eq(ids, ["r_open", "r_secret", "r_flat"] as Array[String], "routes with two or more points")
	assert_eq((dm[1]["px"] as PackedVector2Array).size(), 3, "stops resolve to a site and fixture places")
	assert_eq((dm[2]["px"] as PackedVector2Array).size(), 3, "a flat x, y list")
	var players := WorldSecrets.routes(doc, w, false)
	assert_eq(players.size(), 2, "players never get a hidden route")
	for r: Dictionary in players:
		assert_true(bool(r["revealed"]))


func test_routes_become_paths_on_the_ground() -> void:
	var w := world()
	var routes := WorldSecrets.routes_in_metres(WorldSecrets.routes(fixture(), w, true), w)
	var styles := WorldCellBuilder.parse_styles(w)
	var x := 251.5 * w.m_per_px
	var z := 455.5 * w.m_per_px
	var r := WorldCellBuilder.build(w, styles, floori(x / 512.0), floori(z / 512.0), routes)
	var mx := float(r["x"])
	var mz := float(r["z"])
	var tiles := 0
	for key: String in r["batches"]:
		var kind := key.get_slice("#", 0)
		var off := WorldCellBuilder.sub_offset(key, 512.0, 128.0)
		var buf: PackedFloat32Array = r["batches"][key]
		for i: int in range(0, buf.size(), 16):
			var px := mx + off.x + buf[i + 3]
			var pz := mz + off.z + buf[i + 11]
			if kind == "path_tile":
				# the centre of the tile's top face sits just above the ground
				var top := Vector3(px + buf[i + 1], buf[i + 7] + buf[i + 5], pz + buf[i + 9])
				var above := top.y - w.height_at(top.x, top.z)
				assert_true(above > -0.02 and above < 0.12, "path tile top %.3f m above the ground" % above)
				tiles += 1
			elif kind in ["broadleaf", "pine", "willow", "dead_tree", "spiky_dead", "rock"]:
				assert_true(absf(pz - z) > 2.4 or px < 250.5 * w.m_per_px - 3.0 or px > 252.5 * w.m_per_px + 3.0, "nothing grows on the path")
	assert_true(tiles > 100, "%d path tiles in the cell" % tiles)
	# without routes the same cell has no path at all
	var plain := WorldCellBuilder.build(w, styles, floori(x / 512.0), floori(z / 512.0))
	for key: String in plain["batches"]:
		assert_false(key.begins_with("path_tile"))


func test_atlas_view_draws_routes_for_the_dm_only() -> void:
	var w := world()
	var doc := fixture()
	var dm := WorldAtlasView.new()
	dm.size = Vector2(1200, 900)
	dm.setup(w, doc, true)
	var player := WorldAtlasView.new()
	player.setup(w, doc, false)
	assert_eq(dm.routes.size(), 3)
	assert_eq(dm.pins.size(), 3)
	assert_eq(player.routes.size(), 2)
	assert_eq(player.pins.size(), 1)
	var p := Vector2(812.0, 431.0)
	var back := dm.view_to_px(dm.px_to_view(p))
	assert_almost(back.x, p.x, 0.01)
	assert_almost(back.y, p.y, 0.01)
	var rect := dm.map_rect()
	assert_almost(rect.size.x / rect.size.y, 1.5, 0.001, "the map keeps its aspect")
	dm.free()
	player.free()
