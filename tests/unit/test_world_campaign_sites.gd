extends TestCase
## Campaign sites on the overland world (world/scripts/world_sites.gd, world_camp_kit.gd): the tall-grass
## meadow, the river village and the small camp pieces build on worker-safe data, stand on the ground (nothing
## floats), and a player's screen gets a site only with a revealed place. Synthetic sites at a public spot;
## nothing comes from a campaign file.
##
## Skipped without the world folder (helper mirrors leave it out): world classes are loaded by path.

const SCRIPTS := "res://world/scripts/"

static var _world: Variant = null


func has_world() -> bool:
	return ResourceLoader.exists(SCRIPTS + "world_data.gd") and FileAccess.file_exists("res://world/iknoxia.json")


func cls(file: String) -> Variant:
	return load(SCRIPTS + file + ".gd")


func world() -> Variant:
	if _world == null:
		_world = cls("world_data").new()
		_world.load_world()
	return _world


## A spot on open land: 2.5 km south of the first public village.
func spot() -> Vector2:
	var w: Variant = world()
	for s: Dictionary in (w.sites as Array):
		if String(s.get("layout", "")) == "village":
			return Vector2(float(s["x"]), float(s["z"]) + 2500.0)
	return Vector2(float(w.width_m) * 0.2, float(w.depth_m) * 0.45)


func build(site: Dictionary) -> Dictionary:
	var w: Variant = world()
	var styles: Dictionary = cls("world_cell_builder").call("parse_styles", w)
	return cls("world_sites").call("build", w, styles, site)


## Every instance of a kind in a built site: [world x, y, world z, height (the basis's y scale)].
func instances(r: Dictionary, kind: String) -> Array[Vector4]:
	var out: Array[Vector4] = []
	var batches: Dictionary = r["batches"]
	var offsets: Dictionary = r.get("offsets", {})
	for key: String in batches:
		if key.get_slice("#", 0) != kind:
			continue
		var off: Vector3 = offsets.get(key, Vector3.ZERO)
		var buf: PackedFloat32Array = batches[key]
		for i: int in floori(buf.size() / 16.0):
			var b := i * 16
			var up := Vector3(buf[b + 1], buf[b + 5], buf[b + 9]).length()
			out.append(Vector4(float(r["x"]) + buf[b + 3] + off.x, buf[b + 7], float(r["z"]) + buf[b + 11] + off.z, up))
	return out


func test_a_tall_grass_meadow_grows_head_high_grass_on_the_ground() -> void:
	if not has_world():
		return
	var at := spot()
	var site := {"id": "fx_meadow", "x": at.x, "z": at.y, "layout": "meadow", "radius_m": 80.0, "params": {"seed": 3,
		"tall_grass": {"zones": [[0, 0, 40]], "clear": [[0, 0, 6]], "paths": [[[0, 0], [0, -40]]], "turf": "#6c6a3c"}},
		"props": [{"kind": "bedroll", "offset_m": [1, 1]}, {"kind": "pack", "offset_m": [-2, 1]}, {"kind": "sack", "offset_m": [0, 2.5]}]}
	var r := build(site)
	var grass := instances(r, "tall_grass")
	assert_true(grass.size() > 500, "a meadow of clumps (%d)" % grass.size())
	var w: Variant = world()
	var standing := 0
	for g: Vector4 in grass:
		var ground: float = w.height_at(g.x, g.z)
		assert_true(g.y <= ground + 0.1 and g.y >= ground - 0.3, "a clump stands on the ground")
		assert_true(Vector2(g.x - at.x, g.z - at.y).length() > 4.0, "the camp itself is clear")
		if g.w >= 1.4:
			standing += 1
	assert_true(standing * 2 > grass.size(), "most clumps are 1.5 m or taller")
	assert_eq(instances(r, "tall_grass_far").size(), grass.size(), "every clump has its far LOD")
	assert_true(instances(r, "box").size() > 0, "the camp's things are built")
	# the turf under the grass: tiles whose top face lies just on the ground, none on the trodden path
	var tiles := 0
	var edge_small := 0
	var inner_full := 0
	var batches: Dictionary = r["batches"]
	var offsets: Dictionary = r.get("offsets", {})
	for key: String in batches:
		if key.get_slice("#", 0) != "path_tile":
			continue
		var off: Vector3 = offsets.get(key, Vector3.ZERO)
		var buf: PackedFloat32Array = batches[key]
		for i: int in range(0, buf.size(), 16):
			var top := Vector3(float(r["x"]) + off.x + buf[i + 3] + buf[i + 1], buf[i + 7] + buf[i + 5], float(r["z"]) + off.z + buf[i + 11] + buf[i + 9])
			var above: float = top.y - w.height_at(top.x, top.z)
			assert_true(above > -0.05 and above < 0.08, "a turf tile lies on the ground (%.3f)" % above)
			assert_false(absf(top.x - at.x) < 0.8 and top.z < at.y - 2.0 and top.z > at.y - 38.0, "no turf on the path")
			tiles += 1
			var side := Vector3(buf[i], buf[i + 4], buf[i + 8]).length()
			var from_middle := Vector2(top.x - at.x, top.z - at.y).length()
			if absf(buf[i + 15] - 0.701) > 0.002:  # the trodden path's own tiles
				continue
			if from_middle > 26.0:
				edge_small += int(side < 3.0)
			elif from_middle < 15.0:
				inner_full += int(side > 3.3)
	assert_true(tiles > 150, "turf under the meadow (%d tiles)" % tiles)
	assert_true(edge_small > 5, "the turf's edge thins out in smaller patches (%d)" % edge_small)
	assert_true(inner_full > 20, "full tiles in the thick of the grass (%d)" % inner_full)


func test_a_river_village_has_water_walls_and_houses_on_the_ground() -> void:
	if not has_world():
		return
	var at := spot()
	var site := {"id": "fx_village", "x": at.x, "z": at.y, "layout": "river_village", "radius_m": 260.0, "params": {"seed": 5,
		"river": [[-200, 10], [0, 0], [200, -10]], "river_width": 8.0, "roads": [[[0, -150], [0, 150]]],
		"palisade": {"centre": [0, 0], "radius": 120, "gates": [90, 270]}, "houses": 20, "houses_in": [0, 0, 100]},
		"props": [{"kind": "bridge", "offset_m": [0, 0], "length": 14}, {"kind": "rowboat", "offset_m": [-30, 3], "afloat": true, "rot_deg": 90},
			{"kind": "watchtower", "offset_m": [40, 40]}, {"kind": "net_rack", "offset_m": [20, 14]}, {"kind": "stall", "offset_m": [12, -20]},
			{"kind": "bunting", "offset_m": [-20, -20], "to": [20, 0]}, {"kind": "hay_bale", "offset_m": [30, -30], "target": true},
			{"kind": "herb_garden", "offset_m": [-40, -40]}, {"kind": "crypt_door", "offset_m": [-60, 60]}, {"kind": "rock_outcrop", "offset_m": [60, -60]},
			{"kind": "tree", "offset_m": [50, 70], "type": "pine"}, {"kind": "palisade", "offset_m": [-80, -80], "points": [[0, 0], [10, 0], [20, 0]], "gate": [1, 3]}]}
	var r := build(site)
	var w: Variant = world()
	var water := instances(r, "river")
	assert_true(water.size() > 50, "a river runs through it")
	for q: Vector4 in water:
		var ground: float = w.height_at(q.x, q.z)
		assert_true(absf(q.y - ground) < 0.6, "the water follows the ground")
	var stakes := instances(r, "cone")
	assert_true(stakes.size() > 500, "a ring of sharpened stakes (%d)" % stakes.size())
	assert_true(instances(r, "prism").size() + instances(r, "pyr").size() > 10, "roofs")
	# every stake reaches into the ground: its base is at or below the lowest ground around it
	for q: Vector4 in instances(r, "cyl"):
		if q.w > 3.0 and q.w < 7.0:
			var lowest: float = w.lowest_under(q.x, q.z, 0.25, 0.25, 0.0)
			assert_true(q.y <= lowest + 0.05, "a post starts in the ground (nothing floats)")


func test_players_get_a_site_only_with_its_revealed_place() -> void:
	if not has_world():
		return
	var w: Variant = world()
	var at := spot()
	var spec := {"layout": "meadow", "radius_m": 50.0, "x_m": at.x, "z_m": at.y, "props": [{"kind": "sack"}]}
	var sent := {"place": {"fx_spot": {"x_m": at.x, "z_m": at.y, "name": "Fixture Spot", "site": spec}, "fx_bare": {"x_m": at.x + 900.0, "z_m": at.y, "name": "Fixture Bare"}}}
	var doc: Dictionary = cls("world_secrets").call("from_reveals", sent, w)
	var sites: Array = cls("world_sites").call("sites_from_doc", doc, w)
	assert_eq(sites.size(), 1, "only the place that has a site")
	assert_eq(String((sites[0] as Dictionary)["id"]), "camp_fx_spot")
	assert_almost(float((sites[0] as Dictionary)["x"]), at.x, 0.01)
	assert_eq((cls("world_sites").call("sites_from_doc", {}, w) as Array).size(), 0, "nothing revealed, nothing built")


func test_a_site_asks_for_library_trees_and_dressing_where_this_pc_has_them() -> void:
	if not has_world():
		return
	var sites: GDScript = cls("world_sites")
	sites.call("prepare_env")
	var have: Dictionary = sites.get("env_have")
	var at := spot()
	var site := {"id": "fx_dressed", "x": at.x, "z": at.y, "layout": "meadow", "radius_m": 60.0, "params": {"seed": 9,
		"env": [{"kind": "fern", "zones": [[0, 0, 20]], "count": 25, "clear": [[0, 0, 5]]}, {"kind": "fx_missing_kind", "zones": [[0, 0, 20]], "count": 5}]},
		"props": [{"kind": "tree", "offset_m": [8, 0], "type": "broadleaf", "height": 12}]}
	var r := build(site)
	var w: Variant = world()
	var groups: Array = r.get("env", [])
	if bool(have.get("tree_oak", false)):
		# the library tree up close, its stylised far piece beyond the hand-over
		assert_eq(instances(r, "broadleaf").size(), 0, "no stylised near tree")
		assert_eq(instances(r, "broadleaf_far").size(), 1, "the stylised far piece")
		var found := false
		for g: Variant in groups:
			if String((g as Dictionary)["kind"]) == "tree_oak":
				found = true
				var p: Vector3 = ((g as Dictionary)["points"] as Array)[0]
				assert_almost(p.x, 8.0, 0.01)
				assert_true(p.y <= w.height_at(at.x + 8.0, at.y) + 0.01, "the tree's foot is on the lowest ground under it")
		assert_true(found, "a library oak where the camp kit planted a broadleaf")
	else:
		assert_eq(instances(r, "broadleaf").size(), 1, "without the library: the stylised tree")
	for g: Variant in groups:
		assert_ne(String((g as Dictionary)["kind"]), "fx_missing_kind", "kinds this PC lacks are skipped")
		if String((g as Dictionary)["kind"]) == "fern":
			var pts: Array = (g as Dictionary)["points"]
			assert_eq(pts.size(), 25)
			for p: Vector3 in pts:
				assert_true(Vector2(p.x, p.z).length() >= 5.0 and Vector2(p.x, p.z).length() <= 20.0, "in the zone, out of the clearing")
				assert_true(absf(p.y - w.height_at(at.x + p.x, at.y + p.z)) < 1.0, "on the ground")
	assert_eq(bool(have.get("fern", false)), groups.any(func(g: Variant) -> bool: return String((g as Dictionary)["kind"]) == "fern"))
