class_name WorldSites
extends RefCounted
## Settlements and landmarks (world/data/sites.json): procedural layouts in each region's style, built from
## the prop kit on a worker thread, then turned into nodes on the main thread by apply_extras(). Also the
## Drakonian great wall (a line, built cell by cell) and DM-only prop sites from campaign/iknoxia_props.json.

const MESH_KINDS := ["box", "cyl", "hex", "cone", "spire", "pyr", "prism", "sphere", "dome", "plane", "tent", "ring", "arch", "hull", "sail", "flagq", "ribbon", "crystal", "crystal_single", "boulder", "broadleaf", "pine", "tall_grass", "tall_grass_far", "river", "broadleaf_far", "pine_far"]

## Detailed models from the shared environment library (game/env, EnvLibrary) that sites may use: trees
## where the camp kit plants one, and the "env" scatters a site's params ask for (bushes, ferns, flowers,
## stumps, logs, mossy rocks). env_have says which this PC has (prepare_env, on the main thread before any
## site builds); a site falls back to its stylised pieces for the rest.
const ENV_KINDS := ["tree_oak", "tree_pine", "bush", "fern", "flower_clump", "stump", "log", "mossy_rock", "boulder", "sapling"]
## A detailed tree hands over to its stylised far LOD at this distance from the site's trees; the far piece
## is the detailed ones' visibility parent, so they swap exactly, with no gap and no double.
const ENV_TREE_HANDOFF_M := 400.0
const ENV_FAR := {"tree_oak": "broadleaf_far", "tree_pine": "pine_far"}
const ENV_KIND_OF := {"broadleaf": "tree_oak", "pine": "tree_pine"}  ## camp-kit tree type -> library kind
static var env_have: Dictionary = {}

## How site kinds draw where the default (all distances, casting shadows) is wrong: meadows switch to a light
## far LOD of the same clumps (same tiles, so the switch leaves no gap), and neither grass nor water casts
## sun shadows.
const SITE_KINDS := {
	"tall_grass": {"range": [0.0, 260.0], "shadow": false},
	"tall_grass_far": {"range": [240.0, 1400.0], "shadow": false},
	"river": {"range": [0.0, 6000.0], "shadow": false},
	# stylised stand-ins for the detailed EnvLibrary trees beyond ENV_TREE_HANDOFF_M (see apply_env)
	"broadleaf_far": {"range": [ENV_TREE_HANDOFF_M, 6000.0], "shadow": false, "fade": false},
	"pine_far": {"range": [ENV_TREE_HANDOFF_M, 6000.0], "shadow": false, "fade": false},
}

const CAMPAIGN_PROPS := "campaign/iknoxia_props.json"  ## found like WorldSecrets.path(): user data, then the project
const CHUNK_INSTANCES := 2500  ## batches bigger than this are split into tiles
const CHUNK_TILE_M := 256.0
const FX_PER_JOB := 4  ## effects applied per main-thread job (particles and lights are the slow part)

static var _particle_mats: Dictionary[String, Material] = {}
static var _process_mats: Dictionary[String, ParticleProcessMaterial] = {}
static var _quads: Dictionary[String, QuadMesh] = {}


## Builds a site as plain data: {"x", "z", "batches", "fx", "life"}. Worker-thread safe.
static func build(data: WorldData, styles: Dictionary, site: Dictionary) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var o := WorldPropKit.Out.new()
	o.data = data
	o.sx = float(site["x"])
	o.sz = float(site["z"])
	var style := data.style_for(String(site.get("region", data.region_at(o.sx, o.sz))))
	var pal := WorldPropKit.palette(style)
	if String(site.get("style", "")) == "skybridge":
		pal["roof"] = Color(0.85, 0.66, 0.24)
		pal["roof_alt"] = Color(0.78, 0.58, 0.2)
		pal["stone"] = Color(0.88, 0.86, 0.8)
		pal["wall"] = Color(0.95, 0.93, 0.88)
		pal["banner"] = Color(0.2, 0.35, 0.75)
	var p: Dictionary = site.get("params", {})
	var rng := RandomNumberGenerator.new()
	rng.seed = int(p.get("seed", hash(String(site.get("id", "")))))
	var villagers := int(p.get("villagers", 0))
	match String(site.get("layout", "")):
		"walled_city":
			_walled_city(o, p, rng, pal, float(site.get("radius_m", 1200.0)))
		"harbour":
			_harbour(o, p, rng, pal)
		"lighthouse":
			WorldPropKit.build(o, "lighthouse", {"height": float(p.get("height_m", 30.0)), "seed": rng.randi()}, 0.0, 0.0, pal)
			WorldPropKit.build(o, "house", {"seed": rng.randi(), "rot_deg": 30.0}, 14.0, 10.0, pal)
		"sky_city":
			_sky_city(o, p, rng, pal)
		"keep":
			_castle(o, p, rng, pal, bool(p.get("icy", false)))
		"pass_gate":
			_pass_gate(o, p, rng, pal)
		"burning_fortress":
			_burning(o, p, rng, pal)
		"village":
			_village(o, p, rng, pal)
		"tavern":
			_tavern_site(o, p, rng, pal)
		"ruins":
			_ruins(o, p, rng, pal)
		"farms":
			_farms(o, p, rng, pal)
		"crystal_city":
			_crystal_city(o, p, rng, pal)
		"dark_fortress":
			_dark_fortress(o, p, rng, pal)
		"ruined_tower":
			_ruined_tower(o, p, rng, pal)
		"waterfall":
			_waterfall(o, p, rng, pal)
		"meadow", "props":
			_meadow(o, p, rng, pal)
		"river_village":
			_river_village(o, p, rng, pal)
	for prop: Variant in site.get("props", []):
		var pd: Dictionary = prop
		var off: Array = pd.get("offset_m", [0, 0])
		WorldPropKit.build(o, String(pd.get("kind", "")), pd, float(off[0]), float(off[1]), pal)
	_env_scatter(o, p, rng)
	var packed := {}
	var offsets := {}
	for kind: String in o.batches:
		_pack(kind, o.batches[kind] as Array, packed, offsets)
	var out := {"x": o.sx, "z": o.sz, "batches": packed, "offsets": offsets, "fx": o.fx, "ms": float(Time.get_ticks_usec() - t0) / 1000.0}
	if not o.env.is_empty():
		out["env"] = o.env
	var birds := int(p.get("birds", 8 if villagers > 0 or String(site.get("layout")) in ["ruins", "keep", "dark_fortress", "crystal_city"] else 0))
	if villagers > 0 or birds > 0:
		var doors: Array = o.doors
		out["life"] = {"villagers": mini(villagers, maxi(0, doors.size() * 3)), "doors": doors, "birds": birds, "radius": float(site.get("radius_m", 200.0)), "seed": rng.randi(), "tunics": _tunics(pal)}
	return out


## Which EnvLibrary kinds this PC has, for the site builders (workers only read it). Main thread, before any
## site builds; also warms the kinds' files on a loader thread.
static func prepare_env() -> void:
	var have := {}
	var warm: Array = []
	var g := Engine.get_main_loop() as SceneTree
	var gfx: Node = g.root.get_node_or_null("Graphics") if g != null else null
	if gfx != null and gfx.has_method("tier"):
		EnvLibrary.set_tier(String(gfx.call("tier")))
	for kind: String in ENV_KINDS:
		have[kind] = EnvLibrary.has(kind)
		if bool(have[kind]):
			warm.append(kind)
	env_have = have
	if not warm.is_empty():
		EnvLibrary.warm(warm)


## Site params "env": [{"kind", "zones": [[x, z, r]], "count", "clear": [[x, z, r]], "height_m"?: [a, b],
## "scale"?: [a, b]}]: that many detailed models at random spots in the zones (never in `clear`), each on
## the lowest ground under it. Kinds this PC lacks are skipped (the site's stylised dressing stays).
static func _env_scatter(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator) -> void:
	for e: Variant in p.get("env", []):
		if not e is Dictionary:
			continue
		var ed: Dictionary = e
		var kind := String(ed.get("kind", ""))
		if not bool(env_have.get(kind, false)):
			continue
		var zones: Array = ed.get("zones", [])
		var clear: Array = ed.get("clear", [])
		var count := int(ed.get("count", 0))
		if zones.is_empty() or count <= 0:
			continue
		var params := {"seed": rng.randi() % 100000}
		for k: String in ["height_m", "scale"]:
			if ed.has(k):
				params[k] = ed[k]
		var total := 0.0
		for z: Variant in zones:
			total += pow(float((z as Array)[2]), 2.0)
		var made := 0
		var tries := 0
		while made < count and tries < count * 8:
			tries += 1
			var pick := rng.randf() * total
			var zone: Array = zones[0]
			for z: Variant in zones:
				pick -= pow(float((z as Array)[2]), 2.0)
				zone = z
				if pick <= 0.0:
					break
			var a := rng.randf() * TAU
			var rr := sqrt(rng.randf()) * float(zone[2])
			var q := Vector2(float(zone[0]) + cos(a) * rr, float(zone[1]) + sin(a) * rr)
			var blocked := false
			for c: Variant in clear:
				if q.distance_to(Vector2(float((c as Array)[0]), float((c as Array)[1]))) < float((c as Array)[2]):
					blocked = true
					break
			if blocked:
				continue
			var y := o.data.lowest_under(o.sx + q.x, o.sz + q.y, 0.4, 0.4, 0.0)
			o.env_put(kind, Vector3(q.x, y, q.y), params)
			made += 1


## The site's detailed EnvLibrary models (r["env"]), scattered under `root` (main thread, after the site's
## batches, so a tree's stylised far piece is there to be its visibility parent).
static func apply_env(root: Node3D, r: Dictionary) -> void:
	for g: Variant in r.get("env", []):
		var gd: Dictionary = g
		var kind := String(gd.get("kind", ""))
		var params: Dictionary = (gd.get("params", {}) as Dictionary).duplicate()
		params["chunk_m"] = 128.0
		var mmi := EnvLibrary.scatter(kind, gd.get("points", []) as Array, params)
		if mmi == null:
			continue
		root.add_child(mmi)
		var far: GeometryInstance3D = null
		if ENV_FAR.has(kind):
			far = root.get_node_or_null(NodePath(String(ENV_FAR[kind]))) as GeometryInstance3D
		if far == null:
			continue
		var all: Array[Node] = [mmi]
		all.append_array(mmi.find_children("*", "MultiMeshInstance3D", true, false))
		for n: Node in all:
			var m := n as GeometryInstance3D
			m.visibility_range_end = 0.0
			m.visibility_range_end_margin = 0.0
			m.visibility_parent = m.get_path_to(far)


## Packs one kind's instances. Big batches (a city's thousands of wall blocks) are split into 256 m tiles,
## each relative to its tile centre, so they cull and upload in small pieces (keys "box#t3", see `offsets`).
static func _pack(kind: String, arr: Array, packed: Dictionary, offsets: Dictionary) -> void:
	var count := arr.size() / 16
	if count <= CHUNK_INSTANCES:
		packed[kind] = PackedFloat32Array(arr)
		return
	var tiles: Dictionary[Vector2i, Array] = {}
	for i: int in count:
		var t := Vector2i(floori(float(arr[i * 16 + 3]) / CHUNK_TILE_M), floori(float(arr[i * 16 + 11]) / CHUNK_TILE_M))
		if not tiles.has(t):
			tiles[t] = []
		tiles[t].append(i)
	var n := 0
	for t: Vector2i in tiles:
		var cx := (t.x + 0.5) * CHUNK_TILE_M
		var cz := (t.y + 0.5) * CHUNK_TILE_M
		var buf := PackedFloat32Array()
		buf.resize((tiles[t] as Array).size() * 16)
		var o := 0
		for i: int in tiles[t]:
			for k: int in 16:
				buf[o + k] = float(arr[i * 16 + k])
			buf[o + 3] -= cx
			buf[o + 11] -= cz
			o += 16
		var key := "%s#t%d" % [kind, n]
		packed[key] = buf
		offsets[key] = Vector3(cx, 0.0, cz)
		n += 1


static func _tunics(pal: Dictionary) -> Array:
	return [pal["banner"], pal["roof"], pal["trim"], Color(0.55, 0.45, 0.3), Color(0.35, 0.45, 0.25), Color(0.7, 0.62, 0.48), Color(0.5, 0.2, 0.18)]


## Keeps props apart: a coarse grid of placed footprints (site-local circles).
class Spacer:
	extends RefCounted
	var cell := 24.0
	var grid := {}

	func free_at(x: float, z: float, r: float) -> bool:
		var cx := floori(x / cell)
		var cz := floori(z / cell)
		for j in range(-2, 3):
			for i in range(-2, 3):
				var k := Vector2i(cx + i, cz + j)
				if not grid.has(k):
					continue
				for c: Vector3 in grid[k]:
					if Vector2(x - c.x, z - c.y).length() < r + c.z:
						return false
		return true

	func add(x: float, z: float, r: float) -> void:
		var k := Vector2i(floori(x / cell), floori(z / cell))
		if not grid.has(k):
			grid[k] = []
		(grid[k] as Array).append(Vector3(x, z, r))


static func _near_segment(x: float, z: float, ax: float, az: float, bx: float, bz: float) -> float:
	var abx := bx - ax
	var abz := bz - az
	var t := clampf(((x - ax) * abx + (z - az) * abz) / maxf(abx * abx + abz * abz, 0.0001), 0.0, 1.0)
	return Vector2(ax + abx * t - x, az + abz * t - z).length()


# ------------------------------------------------------------------------------------------------ layouts

static func _ring_wall(o: WorldPropKit.Out, pal: Dictionary, r: float, seg_len: float, h: float, towers_every: int, gates: Array, rng: RandomNumberGenerator, stone: Color, tower_roof: String) -> void:
	var n := maxi(8, int(TAU * r / seg_len))
	for i in n:
		var a0 := TAU * i / n
		var a1 := TAU * (i + 1) / n
		var am := (a0 + a1) * 0.5
		var is_gate := false
		for g: float in gates:
			if absf(wrapf(am - g, -PI, PI)) < PI / n:
				is_gate = true
		var p0 := Vector2(cos(a0), sin(a0)) * r
		var p1 := Vector2(cos(a1), sin(a1)) * r
		var mid := (p0 + p1) * 0.5
		var yaw := -atan2(p1.y - p0.y, p1.x - p0.x)
		if is_gate:
			WorldPropKit.build(o, "gate", {"width": p0.distance_to(p1) * 0.55, "height": h + 2.0, "color": stone, "rot_deg": rad_to_deg(yaw), "seed": rng.randi()}, mid.x, mid.y, pal)
		else:
			# split long segments so walls follow the ground in steps
			var steps := maxi(1, int(p0.distance_to(p1) / 24.0))
			for k in steps:
				var q := p0.lerp(p1, (k + 0.5) / steps)
				WorldPropKit.build(o, "wall_segment", {"length": p0.distance_to(p1) / steps + 0.4, "height": h, "thickness": 4.0, "color": stone, "rot_deg": rad_to_deg(yaw)}, q.x, q.y, pal)
		if i % towers_every == 0:
			WorldPropKit.build(o, "tower", {"height": h + 8.0, "radius": 5.0, "color": stone, "roof": tower_roof, "seed": rng.randi()}, p0.x, p0.y, pal)


## `centre_bias` > 1 crowds the houses toward the middle (an old town), 1 spreads them evenly.
static func _houses(o: WorldPropKit.Out, pal: Dictionary, rng: RandomNumberGenerator, sp: Spacer, count: int, r_min: float, r_max: float, streets: Array, extra: Dictionary = {}, centre_bias: float = 1.0) -> void:
	var placed := 0
	var tries := 0
	while placed < count and tries < count * 8:
		tries += 1
		var a := rng.randf() * TAU
		var d := sqrt(lerpf(r_min * r_min, r_max * r_max, pow(rng.randf(), centre_bias)))
		var x := cos(a) * d
		var z := sin(a) * d
		var on_street := false
		for s: Array in streets:
			if _near_segment(x, z, float(s[0]), float(s[1]), float(s[2]), float(s[3])) < float(s[4]):
				on_street = true
				break
		if on_street or not sp.free_at(x, z, 6.0):
			continue
		var p := extra.duplicate()
		p["seed"] = rng.randi()
		# face the centre (or the nearest street) with a little jitter
		p["rot_deg"] = rad_to_deg(-a - PI * 0.5 + rng.randf_range(-0.2, 0.2)) + 180.0
		WorldPropKit.build(o, "house", p, x, z, pal)
		sp.add(x, z, 6.0)
		placed += 1


static func _walled_city(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, radius: float) -> void:
	var R := float(p.get("wall_radius_m", radius * 0.8))
	var stone: Color = pal["stone"]
	var gates := [0.0, PI * 0.5, PI, PI * 1.5]
	_ring_wall(o, pal, R, 70.0, 12.0, maxi(1, int(TAU * R / 70.0 / float(p.get("towers", 14)))), gates, rng, stone, "cone")
	var sp := Spacer.new()
	var streets: Array = []
	for g: float in gates:
		streets.append([cos(g) * (R + 20.0), sin(g) * (R + 20.0), 0.0, 0.0, 9.0])
	streets.append([-R, 0.0, R, 0.0, 0.0])  # placeholder removed below
	streets.pop_back()
	# the castle on its rise: keep, spired towers, an inner wall
	WorldPropKit.build(o, "keep", {"width": 34.0, "height": 26.0, "color": stone * 1.05, "seed": rng.randi()}, 0.0, 0.0, pal)
	sp.add(0, 0, 40.0)
	var spires := int(p.get("spires", 5))
	for i in spires:
		var a := TAU * i / spires + 0.4
		var tp := Vector2(cos(a), sin(a)) * 44.0
		WorldPropKit.build(o, "tower", {"height": rng.randf_range(38.0, 56.0), "radius": 5.0, "color": stone * 1.05, "roof": "spire", "seed": rng.randi()}, tp.x, tp.y, pal)
		sp.add(tp.x, tp.y, 8.0)
	_ring_wall(o, pal, 82.0, 26.0, 9.0, 3, [PI * 0.5], rng, stone, "cone")
	for a in 24:
		sp.add(cos(TAU * a / 24.0) * 82.0, sin(TAU * a / 24.0) * 82.0, 10.0)
	# a cathedral hall with a tall spire, a market square with a well and a statue
	WorldPropKit.build(o, "hall", {"width": 40.0, "depth": 16.0, "color": stone * 1.08, "accent": pal["roof_alt"], "rot_deg": 90.0, "seed": rng.randi()}, 190.0, -150.0, pal)
	WorldPropKit.build(o, "tower", {"height": 52.0, "radius": 5.5, "color": stone * 1.08, "roof": "spire", "seed": rng.randi()}, 190.0, -182.0, pal)
	sp.add(190.0, -160.0, 32.0)
	WorldPropKit.build(o, "well", {}, -150.0, 160.0, pal)
	WorldPropKit.build(o, "statue", {"height": 6.0, "accent": pal["accent"]}, -150.0, 130.0, pal)
	sp.add(-150.0, 145.0, 30.0)
	for i in 6:
		WorldPropKit.build(o, "cart", {"rot_deg": rng.randf() * 360.0, "seed": rng.randi()}, -150.0 + rng.randf_range(-22, 22), 145.0 + rng.randf_range(-20, 20), pal)
	for i in 10:
		var a := rng.randf() * TAU
		var d := rng.randf_range(100.0, R - 60.0)
		WorldPropKit.build(o, "banner_pole", {"height": 8.0, "seed": rng.randi()}, cos(a) * d, sin(a) * d, pal)
	_houses(o, pal, rng, sp, int(p.get("houses", 600)), 100.0, R - 26.0, streets, {"roof": "gable"}, float(p.get("centre_bias", 1.8)))
	# a few hamlet houses and camps outside the gates
	_houses(o, pal, rng, sp, 30, R + 40.0, R + 220.0, streets)


static func _harbour(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary) -> void:
	# find the sea: the direction with the most water within ~1 km
	var best_a := 0.0
	var best_n := -1
	for i in 24:
		var a := TAU * i / 24.0
		var n := 0
		for k in range(2, 10):
			if o.data.base_at(o.sx + cos(a) * k * 110.0, o.sz + sin(a) * k * 110.0) < -0.001:
				n += 1
		if n > best_n:
			best_n = n
			best_a = a
	var dir := Vector2(cos(best_a), sin(best_a))
	var shore := 0.0
	for k in 60:
		if o.data.height_at(o.sx + dir.x * k * 20.0, o.sz + dir.y * k * 20.0) < 0.3:
			shore = k * 20.0
			break
	var side := Vector2(-dir.y, dir.x)
	var yaw := atan2(dir.x, dir.y) + PI
	var piers := int(p.get("piers", 4))
	for i in piers:
		var off := (i - (piers - 1) * 0.5) * 60.0
		var at := dir * (shore - 8.0) + side * off
		WorldPropKit.build(o, "dock", {"length": rng.randf_range(45.0, 70.0), "rot_deg": rad_to_deg(yaw)}, at.x, at.y, pal)
		var ship_at := dir * (shore + rng.randf_range(30.0, 55.0)) + side * (off + 12.0)
		if i < int(p.get("ships", 5)):
			WorldPropKit.build(o, "ship", {"length": rng.randf_range(20.0, 32.0), "rot_deg": rad_to_deg(yaw) + rng.randf_range(-8, 8), "seed": rng.randi()}, ship_at.x, ship_at.y, pal)
	for i in 2:
		var at := dir * (shore + rng.randf_range(160.0, 260.0)) + side * rng.randf_range(-200.0, 200.0)
		WorldPropKit.build(o, "ship", {"length": rng.randf_range(26.0, 36.0), "rot_deg": rng.randf() * 360.0, "seed": rng.randi()}, at.x, at.y, pal)
	var sp := Spacer.new()
	var placed := 0
	var tries := 0
	while placed < int(p.get("houses", 70)) and tries < 900:
		tries += 1
		var along := rng.randf_range(-260.0, 260.0)
		var back := rng.randf_range(25.0, 260.0)
		var at := dir * (shore - back) + side * along
		if o.data.height_at(o.sx + at.x, o.sz + at.y) < 1.5 or not sp.free_at(at.x, at.y, 6.5):
			continue
		WorldPropKit.build(o, "house", {"seed": rng.randi(), "rot_deg": rad_to_deg(yaw) + 180.0 + rng.randf_range(-10, 10)}, at.x, at.y, pal)
		sp.add(at.x, at.y, 6.5)
		placed += 1
	var crates_at := dir * (shore - 12.0)
	for i in 14:
		var c := crates_at + side * rng.randf_range(-120.0, 120.0) + dir * rng.randf_range(-8.0, 4.0)
		o.place(c.x, c.y, rng.randf() * TAU, 0.6, 0.6, 0.0)
		o.box(Vector3(1.1, 1.0, 1.1), Vector3(0, -0.2, 0), Color(0.5, 0.36, 0.2), WorldPropKit.S_WOOD)
	WorldPropKit.build(o, "tower", {"height": 16.0, "radius": 4.0, "seed": rng.randi()}, (dir * (shore - 30.0) + side * 300.0).x, (dir * (shore - 30.0) + side * 300.0).y, pal)


static func _sky_city(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary) -> void:
	var n := int(p.get("islands", 6))
	var hover: Array = p.get("hover_m", [320, 600])
	var tops: Array[Vector3] = []
	var gold := Color(0.85, 0.66, 0.24)
	for i in n + 1:
		var c := Vector2.ZERO if i == 0 else Vector2(cos(TAU * i / n), sin(TAU * i / n)) * rng.randf_range(380.0, 560.0)
		var r := 150.0 if i == 0 else rng.randf_range(60.0, 110.0)
		var ground := o.data.highest_under(o.sx + c.x, o.sz + c.y, r, r, 0.0)
		var top := ground + rng.randf_range(float(hover[0]), float(hover[1]))
		tops.append(Vector3(c.x, top, c.y))
		o.frame = Transform3D(Basis(), Vector3(c.x, top, c.y))
		# an upturned crag of earth and rock: a brown soil band under the turf, grey stone tapering below
		o.prim("cyl", Vector3(r * 2.0, 7.0, r * 2.0), Vector3(0, -8.5, 0), Color(0.45, 0.33, 0.22), WorldPropKit.S_RUBBLE)
		o.prim("cone", Vector3(r * 2.0, r * 1.5, r * 2.0), Vector3(0, -8.0, 0), Color(0.5, 0.46, 0.42), WorldPropKit.S_RUBBLE, rng.randf() * TAU, Vector3(PI, 0, 0))
		for k in 3:
			var a := TAU * k / 3.0 + rng.randf()
			var rr := r * rng.randf_range(0.45, 0.7)
			o.prim("cone", Vector3(rr * 2.0, rr * 1.8, rr * 2.0), Vector3(cos(a) * r * 0.45, -r * rng.randf_range(0.4, 0.7), sin(a) * r * 0.45), Color(0.42, 0.39, 0.36), WorldPropKit.S_RUBBLE, rng.randf() * TAU, Vector3(PI, 0, 0))
		o.prim("cyl", Vector3(r * 2.06, 2.5, r * 2.06), Vector3(0, -2.5, 0), Color(0.42, 0.6, 0.26), WorldPropKit.S_PLASTER)
		# a golden-roofed castle on each island
		var cw := 26.0 if i == 0 else 14.0
		o.box(Vector3(cw, cw * 0.9, cw), Vector3.ZERO, pal["wall"] as Color, WorldPropKit.S_STONE)
		o.prim("pyr", Vector3(cw * 0.9, cw * 0.6, cw * 0.9), Vector3(0, cw * 0.9, 0), gold, WorldPropKit.S_METAL)
		var towers := 6 if i == 0 else 3
		for k in towers:
			var a := TAU * k / towers + rng.randf() * 0.3
			var tp := Vector3(cos(a) * cw * 0.85, 0, sin(a) * cw * 0.85)
			var th := rng.randf_range(cw * 1.3, cw * 2.4)
			o.prim("cyl", Vector3(5.0, th, 5.0), tp, pal["wall"] as Color, WorldPropKit.S_STONE)
			o.prim("spire", Vector3(6.4, 9.0, 6.4), tp + Vector3(0, th, 0), gold, WorldPropKit.S_METAL)
			o.add_fx({"fx": "flag", "pos": tp + Vector3(0, th + 9.4, 0), "size": 2.0, "color": pal["banner"], "pole": 2.5})
		for k in (22 if i == 0 else 12):
			var a := rng.randf() * TAU
			var d := rng.randf_range(cw * 1.2, r * 0.85)
			var ts := rng.randf_range(7.0, 11.0)
			WorldCellBuilder.push(o.batches, "broadleaf", Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(Vector3(ts, ts, ts)), Vector3(c.x + cos(a) * d, top - 0.6, c.y + sin(a) * d), Color(0.3, 0.55, 0.2, 0.0) if k % 3 != 0 else Color(0.45, 0.62, 0.22, 0.0))
		# waterfalls pouring off the rim
		for k in (3 if i == 0 else 1):
			var a := rng.randf() * TAU
			var fall := rng.randf_range(160.0, 300.0)
			var rim := Vector3(cos(a) * (r * 0.98), 0, sin(a) * (r * 0.98))
			WorldCellBuilder.push(o.batches, "ribbon", Basis(Vector3.UP, -a - PI * 0.5) * Basis.from_scale(Vector3(rng.randf_range(10.0, 18.0), fall, 10.0)), Vector3(c.x + rim.x, top - fall + 0.3, c.y + rim.z), Color(1, 1, 1, 1.0))
		o.add_fx({"fx": "light", "pos": Vector3(0, -r * 0.6, 0), "color": Color(0.7, 0.85, 1.0), "energy": 3.0, "range": r * 1.4, "flicker": false})
	# rope-and-plank bridges from the centre island to each satellite
	for i in range(1, tops.size()):
		var a := tops[0]
		var b := tops[i]
		var dir := Vector3(b.x - a.x, 0, b.z - a.z).normalized()
		var start := a + dir * 140.0
		var end := b - dir * 70.0
		var length := Vector2(end.x - start.x, end.z - start.z).length()
		var steps := int(length / 4.0)
		var yaw := atan2(dir.x, dir.z)
		o.frame = Transform3D()
		for k in steps:
			var t := (k + 0.5) / steps
			var pos := start.lerp(end, t)
			pos.y -= sin(t * PI) * length * 0.06
			o.prim("box", Vector3(5.0, 0.4, 4.2), pos, Color(0.5, 0.36, 0.2), WorldPropKit.S_WOOD, yaw)
			if k % 3 == 0:
				for s: float in [-1.0, 1.0]:
					o.prim("box", Vector3(0.25, 1.4, 0.25), pos + Vector3(dir.z, 0, -dir.x) * 2.4 * s, Color(0.4, 0.28, 0.16), WorldPropKit.S_WOOD, yaw)


static func _castle(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, icy: bool) -> void:
	var stone: Color = pal["stone"]
	var n := int(p.get("towers", 5))
	var th := float(p.get("tower_height_m", 40.0))
	WorldPropKit.build(o, "keep", {"width": 22.0, "height": 28.0, "seed": rng.randi()}, 0.0, 0.0, pal)
	var pts: Array[Vector2] = []
	for i in n:
		var a := TAU * i / n + 0.3
		pts.append(Vector2(cos(a), sin(a)) * 46.0)
	for i in n:
		var a := pts[i]
		var b := pts[(i + 1) % n]
		var mid := (a + b) * 0.5
		var yaw := -atan2(b.y - a.y, b.x - a.x)
		if i == 0:
			WorldPropKit.build(o, "gate", {"width": a.distance_to(b) * 0.5, "height": 11.0, "rot_deg": rad_to_deg(yaw), "seed": rng.randi()}, mid.x, mid.y, pal)
		else:
			for k in 3:
				var q := a.lerp(b, (k + 0.5) / 3.0)
				WorldPropKit.build(o, "wall_segment", {"length": a.distance_to(b) / 3.0 + 0.4, "height": 10.0, "rot_deg": rad_to_deg(yaw)}, q.x, q.y, pal)
		WorldPropKit.build(o, "tower", {"height": th * rng.randf_range(0.75, 1.1), "radius": 5.5, "roof": "spire", "seed": rng.randi()}, a.x, a.y, pal)
	for i in 6:
		var a := rng.randf() * TAU
		WorldPropKit.build(o, "house", {"seed": rng.randi(), "rot_deg": rng.randf() * 360.0}, cos(a) * rng.randf_range(70.0, 120.0), sin(a) * rng.randf_range(70.0, 120.0), pal)
	if icy:
		for i in 5:
			var a := rng.randf() * TAU
			WorldPropKit.build(o, "crystal_cluster", {"count": 4, "radius": 4.0, "glow": "#bfe4ff", "seed": rng.randi()}, cos(a) * rng.randf_range(60.0, 110.0), sin(a) * rng.randf_range(60.0, 110.0), pal)
	WorldPropKit.build(o, "bonfire", {}, 0.0, 30.0, pal)


static func _downhill(o: WorldPropKit.Out) -> float:
	var e := 40.0
	var gx := o.ground(e, 0) - o.ground(-e, 0)
	var gz := o.ground(0, e) - o.ground(0, -e)
	return atan2(-gx, -gz)


static func _pass_gate(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary) -> void:
	var burned := bool(p.get("burned", false))
	var yaw := _downhill(o)
	var stone: Color = pal["stone"]
	if burned:
		stone = Color(0.22, 0.2, 0.19)
	WorldPropKit.build(o, "gate", {"width": 16.0, "height": 10.0, "rot_deg": rad_to_deg(yaw), "burned": burned, "color": stone, "seed": rng.randi()}, 0.0, 0.0, pal)
	var side := Vector2(cos(yaw), -sin(yaw))
	for s: float in [-1.0, 1.0]:
		for k in 3:
			var q := side * s * (20.0 + k * 13.0)
			if burned and k == 2:
				WorldPropKit.build(o, "ruin_wall", {"length": 13.0, "height": 7.0, "color": stone, "rot_deg": rad_to_deg(yaw), "seed": rng.randi()}, q.x, q.y, pal)
			else:
				WorldPropKit.build(o, "wall_segment", {"length": 13.4, "height": 8.0, "color": stone, "rot_deg": rad_to_deg(yaw)}, q.x, q.y, pal)
	if bool(p.get("watchtower", true)):
		var wt := side * 70.0 + Vector2(sin(yaw), cos(yaw)) * -20.0
		WorldPropKit.build(o, "tower", {"height": 22.0, "radius": 4.5, "color": stone, "roof": "flat" if burned else "cone", "seed": rng.randi()}, wt.x, wt.y, pal)
	if burned:
		for i in 4:
			WorldPropKit.build(o, "bonfire", {"scale": 0.8}, rng.randf_range(-30, 30), rng.randf_range(-20, 20), pal)
	else:
		WorldPropKit.build(o, "camp", {"count": 3, "radius": 5.0}, side.x * -45.0, side.y * -45.0, pal)


static func _burning(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary) -> void:
	var char_ := Color(0.2, 0.18, 0.17)
	var n := int(p.get("fortresses", 3))
	for f in n:
		var c := Vector2.ZERO if f == 0 else Vector2(cos(TAU * f / n), sin(TAU * f / n)) * rng.randf_range(220.0, 360.0)
		WorldPropKit.build(o, "keep", {"width": rng.randf_range(16.0, 24.0), "height": rng.randf_range(14.0, 20.0), "color": char_, "accent": Color(0.15, 0.12, 0.1), "seed": rng.randi()}, c.x, c.y, pal)
		for k in 4:
			var a := TAU * k / 4.0 + 0.6
			var tp := c + Vector2(cos(a), sin(a)) * 30.0
			WorldPropKit.build(o, "tower", {"height": rng.randf_range(10.0, 20.0), "radius": 4.0, "color": char_, "roof": "flat", "seed": rng.randi()}, tp.x, tp.y, pal)
			var wp := c + Vector2(cos(a + PI * 0.25), sin(a + PI * 0.25)) * 30.0
			WorldPropKit.build(o, "ruin_wall", {"length": 18.0, "height": 6.0, "color": char_, "rot_deg": rad_to_deg(-(a + PI * 0.75)), "seed": rng.randi()}, wp.x, wp.y, pal)
		for k in 3:
			var fp := c + Vector2(rng.randf_range(-20, 20), rng.randf_range(-20, 20))
			o.place_low(fp.x, fp.y, 0.0, 1.0, 1.0)
			o.add_fx({"fx": "fire", "pos": Vector3(0, 0.2, 0), "size": rng.randf_range(2.0, 3.5)})
			o.add_fx({"fx": "smoke", "pos": Vector3(0, 4.0, 0), "size": 6.0})
			o.add_fx({"fx": "light", "pos": Vector3(0, 3.0, 0), "color": Color(1.0, 0.45, 0.15), "energy": 4.0, "range": 30.0, "flicker": true})
		o.place_low(c.x, c.y, 0.0, 1.0, 1.0)
		o.add_fx({"fx": "embers", "pos": Vector3(0, 6.0, 0), "size": 8.0})


static func _village(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary) -> void:
	var sp := Spacer.new()
	if bool(p.get("great_hall", true)):
		WorldPropKit.build(o, "hall", {"width": 28.0, "depth": 12.0, "seed": rng.randi(), "rot_deg": 0.0}, 0.0, -30.0, pal)
		sp.add(0, -30, 22.0)
	if bool(p.get("well", true)):
		WorldPropKit.build(o, "well", {}, 8.0, 18.0, pal)
		sp.add(8, 18, 6.0)
	WorldPropKit.build(o, "banner_pole", {"height": 9.0}, -10.0, 12.0, pal)
	WorldPropKit.build(o, "statue", {"height": 3.5}, -14.0, 22.0, pal)
	sp.add(-12, 16, 8.0)
	_houses(o, pal, rng, sp, int(p.get("houses", 24)), 34.0, 210.0, [[0.0, 0.0, 0.0, 400.0, 6.0], [0.0, 0.0, 380.0, 120.0, 6.0]])
	for i in 4:
		var a := rng.randf() * TAU
		WorldPropKit.build(o, "cart", {"rot_deg": rng.randf() * 360.0, "seed": rng.randi()}, cos(a) * rng.randf_range(20, 120), sin(a) * rng.randf_range(20, 120), pal)
	for i in 6:
		var a := rng.randf() * TAU
		var d := rng.randf_range(180.0, 300.0)
		o.place_low(cos(a) * d, sin(a) * d, 0.0, 1.2, 1.2)
		o.prim("cyl", Vector3(2.4, 1.2, 2.4), Vector3(0, -0.3, 0), Color(0.85, 0.7, 0.32), WorldPropKit.S_THATCH)
		o.prim("cone", Vector3(2.6, 1.6, 2.6), Vector3(0, 0.9, 0), Color(0.88, 0.72, 0.34), WorldPropKit.S_THATCH)
	WorldPropKit.build(o, "camp", {"count": 3, "radius": 5.0}, 150.0, 160.0, pal)


static func _tavern_site(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary) -> void:
	var tp := {"sign": String(p.get("sign", "Tavern")), "seed": rng.randi(), "rot_deg": 0.0}
	WorldPropKit.build(o, "tavern", tp, 0.0, 0.0, pal)
	WorldPropKit.build(o, "house", {"width": 10.0, "depth": 6.0, "stories": 1.0, "color": Color(0.5, 0.36, 0.22), "seed": rng.randi(), "rot_deg": 90.0}, -22.0, -4.0, pal)
	WorldPropKit.build(o, "cart", {"rot_deg": 30.0, "seed": rng.randi()}, 14.0, 14.0, pal)
	WorldPropKit.build(o, "well", {}, -8.0, 18.0, pal)
	WorldPropKit.build(o, "bonfire", {"scale": 0.6}, 20.0, -14.0, pal)
	for i in 3:
		WorldPropKit.build(o, "house", {"seed": rng.randi(), "rot_deg": rng.randf() * 360.0}, rng.randf_range(-70, 70), rng.randf_range(35, 75), pal)


static func _ruins(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary) -> void:
	var stone := Color(0.62, 0.6, 0.56)
	var walls := int(p.get("walls", 20))
	for i in walls:
		var a := TAU * i / walls + rng.randf() * 0.1
		var r := rng.randf_range(60.0, 140.0) if i % 3 else 95.0
		WorldPropKit.build(o, "ruin_wall", {"length": rng.randf_range(10.0, 22.0), "height": rng.randf_range(4.0, 12.0), "color": stone, "rot_deg": rad_to_deg(-a + PI * 0.5), "seed": rng.randi(), "count": 5}, cos(a) * r, sin(a) * r, pal)
	for i in int(p.get("columns", 16)):
		var a := rng.randf() * TAU
		var d := rng.randf_range(10.0, 60.0)
		WorldPropKit.build(o, "broken_column", {"height": 8.0, "seed": rng.randi(), "rot_deg": rng.randf() * 360.0}, cos(a) * d, sin(a) * d, pal)
	for i in int(p.get("towers", 3)):
		var a := TAU * i / 3.0 + 0.5
		WorldPropKit.build(o, "tower", {"height": rng.randf_range(10.0, 22.0), "radius": 6.0, "color": stone, "roof": "flat", "seed": rng.randi()}, cos(a) * 120.0, sin(a) * 120.0, pal)
	WorldPropKit.build(o, "statue", {"height": 5.0, "color": Color(0.6, 0.6, 0.58)}, 0.0, 0.0, pal)
	WorldPropKit.build(o, "grave_field", {"count": 20, "radius": 14.0, "seed": rng.randi()}, 170.0, 60.0, pal)
	WorldPropKit.build(o, "camp", {"count": 2, "radius": 4.0}, -40.0, 170.0, pal)


static func _farms(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary) -> void:
	WorldPropKit.build(o, "windmill", {"height": 16.0, "seed": rng.randi()}, 0.0, 0.0, pal)
	var sp := Spacer.new()
	sp.add(0, 0, 14.0)
	for i in int(p.get("farmhouses", 7)):
		var a := TAU * i / 7.0 + rng.randf() * 0.5
		var d := rng.randf_range(80.0, 360.0)
		var c := Vector2(cos(a), sin(a)) * d
		WorldPropKit.build(o, "house", {"seed": rng.randi(), "rot_deg": rng.randf() * 360.0, "accent": Color(0.75, 0.6, 0.3)}, c.x, c.y, pal)
		WorldPropKit.build(o, "hall", {"width": 14.0, "depth": 8.0, "color": Color(0.55, 0.2, 0.15), "accent": Color(0.4, 0.3, 0.2), "seed": rng.randi(), "rot_deg": rng.randf() * 360.0}, c.x + 22.0, c.y + 8.0, pal)
		for k in 4:
			o.place_low(c.x + rng.randf_range(-30, 30), c.y + rng.randf_range(15, 40), 0.0, 1.2, 1.2)
			o.prim("cyl", Vector3(2.2, 1.0, 2.2), Vector3(0, -0.3, 0), Color(0.86, 0.7, 0.32), WorldPropKit.S_THATCH)
			o.prim("cone", Vector3(2.4, 1.4, 2.4), Vector3(0, 0.7, 0), Color(0.9, 0.74, 0.35), WorldPropKit.S_THATCH)
		WorldPropKit.build(o, "cart", {"rot_deg": rng.randf() * 360.0, "seed": rng.randi()}, c.x - 12.0, c.y + 10.0, pal)


static func _crystal_city(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary) -> void:
	var spire_h := float(p.get("spire_height_m", 240.0))
	var violet := Color(0.66, 0.36, 1.0)
	WorldPropKit.build(o, "keep", {"width": 30.0, "height": 22.0, "seed": rng.randi()}, 0.0, 0.0, pal)
	o.place(0.0, 0.0, 0.0, 15.0, 15.0)
	WorldCellBuilder.push(o.batches, "crystal_single", Basis.from_scale(Vector3(18.0, spire_h, 18.0)), o.frame * Vector3(0, 20.0, 0), Color(violet.r, violet.g, violet.b, 1.0))
	WorldCellBuilder.push(o.batches, "ring", Basis(Vector3.RIGHT, PI * 0.5) * Basis.from_scale(Vector3(110.0, 110.0, 6.0)), o.frame * Vector3(0, spire_h * 0.62, 0), Color(0.8, 0.6, 1.0, 1.2))
	WorldCellBuilder.push(o.batches, "ring", Basis(Vector3.RIGHT, PI * 0.5) * Basis.from_scale(Vector3(70.0, 70.0, 4.0)), o.frame * Vector3(0, spire_h * 0.8, 0), Color(0.7, 0.5, 1.0, 1.0))
	o.add_fx({"fx": "light", "pos": Vector3(0, spire_h * 0.6, 0), "color": violet, "energy": 8.0, "range": 260.0, "flicker": false})
	o.add_fx({"fx": "light", "pos": Vector3(0, 30.0, 25.0), "color": violet, "energy": 3.0, "range": 60.0, "flicker": false})
	var sp := Spacer.new()
	sp.add(0, 0, 50.0)
	for i in 8:
		var a := TAU * i / 8.0
		var tp := Vector2(cos(a), sin(a)) * rng.randf_range(120.0, 260.0)
		WorldPropKit.build(o, "tower", {"height": rng.randf_range(26.0, 48.0), "radius": 4.5, "roof": "spire", "seed": rng.randi()}, tp.x, tp.y, pal)
		sp.add(tp.x, tp.y, 9.0)
	_houses(o, pal, rng, sp, int(p.get("houses", 220)), 60.0, 640.0, [[0.0, 0.0, 700.0, 0.0, 8.0], [0.0, 0.0, -700.0, 0.0, 8.0], [0.0, 0.0, 0.0, 700.0, 8.0]], {"roof": "cone"})
	for i in int(p.get("crystals", 30)):
		var a := rng.randf() * TAU
		var d := rng.randf_range(60.0, 780.0)
		WorldPropKit.build(o, "crystal_cluster", {"count": rng.randi_range(3, 7), "radius": rng.randf_range(3.0, 7.0), "scale": rng.randf_range(1.0, 2.5), "seed": rng.randi()}, cos(a) * d, sin(a) * d, pal)
	WorldPropKit.build(o, "portal_ring", {"radius": 6.0, "rot_deg": 180.0}, 0.0, 70.0, pal)


static func _dark_fortress(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary) -> void:
	var k := float(p.get("size", 1.0))
	var stone: Color = pal["stone"]
	var w := 260.0 * k
	var corners: Array[Vector2] = [Vector2(-w, -w * 0.7), Vector2(w, -w * 0.7), Vector2(w, w * 0.7), Vector2(-w, w * 0.7)]
	for i in 4:
		var a := corners[i] * 0.5
		var b := corners[(i + 1) % 4] * 0.5
		var yaw := -atan2(b.y - a.y, b.x - a.x)
		var steps := maxi(2, int(a.distance_to(b) / 22.0))
		for s in steps:
			var q := a.lerp(b, (s + 0.5) / steps)
			if i == 2 and s == steps / 2:
				WorldPropKit.build(o, "gate", {"width": 14.0, "height": 14.0, "color": stone, "rot_deg": rad_to_deg(yaw), "seed": rng.randi()}, q.x, q.y, pal)
			else:
				WorldPropKit.build(o, "wall_segment", {"length": a.distance_to(b) / steps + 0.4, "height": 14.0 * maxf(k, 0.6), "thickness": 5.0, "color": stone, "rot_deg": rad_to_deg(yaw)}, q.x, q.y, pal)
		WorldPropKit.build(o, "tower", {"height": rng.randf_range(26.0, 40.0) * maxf(k, 0.6), "radius": 6.0, "color": stone, "roof": "spire", "seed": rng.randi()}, a.x, a.y, pal)
	WorldPropKit.build(o, "keep", {"width": 40.0 * maxf(k, 0.5), "height": 34.0 * maxf(k, 0.5), "color": stone, "seed": rng.randi()}, 0.0, -10.0, pal)
	for i in int(p.get("towers", 6)):
		var a := TAU * i / float(p.get("towers", 6)) + 0.2
		var tp := Vector2(cos(a), sin(a)) * 42.0 * maxf(k, 0.5)
		WorldPropKit.build(o, "tower", {"height": rng.randf_range(45.0, 75.0) * maxf(k, 0.5), "radius": 5.0, "color": stone, "roof": "spire", "seed": rng.randi()}, tp.x, tp.y - 10.0, pal)
	for i in 5:
		o.place_low(rng.randf_range(-w * 0.4, w * 0.4), rng.randf_range(-w * 0.3, w * 0.3), 0.0, 1.0, 1.0)
		o.add_fx({"fx": "light", "pos": Vector3(0, 6.0, 0), "color": Color(1.0, 0.3, 0.08), "energy": 3.5, "range": 40.0, "flicker": true})
		o.add_fx({"fx": "fire", "pos": Vector3(0, 0.3, 0), "size": 1.5})
	for i in 6:
		var a := rng.randf() * TAU
		WorldPropKit.build(o, "banner_pole", {"height": 10.0, "color": pal["banner"]}, cos(a) * w * 0.3, sin(a) * w * 0.25, pal)


static func _ruined_tower(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary) -> void:
	var stone := Color(0.55, 0.52, 0.47)
	WorldPropKit.build(o, "tower", {"height": float(p.get("height_m", 26.0)), "radius": 5.0, "color": stone, "roof": "flat", "seed": rng.randi()}, 0.0, 0.0, pal)
	for i in 4:
		var a := rng.randf() * TAU
		WorldPropKit.build(o, "ruin_wall", {"length": rng.randf_range(6.0, 12.0), "height": rng.randf_range(2.0, 5.0), "color": stone, "rot_deg": rad_to_deg(a), "seed": rng.randi(), "count": 4}, cos(a) * rng.randf_range(12, 26), sin(a) * rng.randf_range(12, 26), pal)
	WorldPropKit.build(o, "broken_column", {"height": 5.0, "color": stone, "seed": rng.randi()}, 9.0, 10.0, pal)


static func _waterfall(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary) -> void:
	var h := float(p.get("height_m", 60.0))
	var w := float(p.get("width_m", 18.0))
	var yaw := _downhill(o)
	var fwd := Vector3(sin(yaw), 0, cos(yaw))
	var side := Vector3(fwd.z, 0, -fwd.x)
	var g := o.data.lowest_under(o.sx, o.sz, w, w, yaw)
	var rock := Color(0.42, 0.41, 0.4)
	o.frame = Transform3D()
	# the cliff: a wall of big boulders behind and beside the fall
	for i in 26:
		var t := rng.randf_range(-1.0, 1.0)
		var yy := rng.randf_range(-0.1, 0.95) * h
		var k := rng.randf_range(0.25, 0.45) * h * (1.0 - absf(yy / h - 0.4) * 0.5)
		var pos := side * t * (w * 1.4 + k * 0.3) - fwd * (k * 0.45 + 2.0) + Vector3(0, g + yy - k * 0.3, 0)
		WorldCellBuilder.push(o.batches, "boulder", Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(Vector3(k, k * 0.9, k)), pos, Color(rock.r, rock.g, rock.b, 0.4))
	WorldCellBuilder.push(o.batches, "ribbon", Basis(Vector3.UP, yaw + PI) * Basis.from_scale(Vector3(w, h, w)), Vector3(0, g - 0.5, 0) + fwd * 1.5, Color(1, 1, 1, 0.0))
	o.frame = Transform3D(Basis(Vector3.UP, yaw), Vector3(0, g, 0))
	o.prim("cyl", Vector3(w * 2.2, 0.6, w * 1.6), Vector3(0, -0.4, w * 0.6), Color(0.15, 0.45, 0.5), WorldPropKit.S_GLASS)
	o.add_fx({"fx": "mist", "pos": Vector3(0, 1.0, w * 0.4), "size": w * 0.6})


# ------------------------------------------------------------------------------------------------ lines

## Wall pieces and towers of every line (the great wall) that pass through a cell, appended to `batches`
## relative to the cell centre (mx, mz). Worker-thread safe.
# ------------------------------------------------------------------------------------------------ campaign layouts

## Ground-hugging strips (roads, rivers): pieces every `step` metres along site-local `pts`, each tilted to the
## ground's slope with its top `lift` above the surface, so they neither float nor vanish.
static func _strip(o: WorldPropKit.Out, pts: Array, kind: String, width: float, lift: float, depth: float, c: Color, step: float = 2.0) -> void:
	for i: int in pts.size() - 1:
		var a := Vector2(float((pts[i] as Array)[0]), float((pts[i] as Array)[1]))
		var b := Vector2(float((pts[i + 1] as Array)[0]), float((pts[i + 1] as Array)[1]))
		var length := a.distance_to(b)
		if length < 0.5:
			continue
		var dir := Vector3((b.x - a.x) / length, 0.0, (b.y - a.y) / length)
		var t := step * 0.5
		while t < length + step * 0.5:
			var q := a.lerp(b, minf(t, length) / length)
			t += step
			var h := o.ground(q.x, q.y)
			var up := Vector3(o.ground(q.x - 1.0, q.y) - o.ground(q.x + 1.0, q.y), 2.0, o.ground(q.x, q.y - 1.0) - o.ground(q.x, q.y + 1.0)).normalized()
			var fwd := (dir - up * dir.dot(up)).normalized()
			var right := up.cross(fwd).normalized()
			var basis := Basis(right * width, up * maxf(depth, 0.01), fwd * (step + 0.6))
			var pos := Vector3(q.x, h, q.y) - up * (depth - lift)
			WorldCellBuilder.push(o.batches, kind, basis, pos, c)


## Water along site-local `pts`: level across the stream and sloping only along it, each piece from one
## sample point to the next, so neighbouring pieces meet edge to edge instead of tilting into steps. The
## level at a point is the ground there, raised to the banks' near ground so neither shore cuts through.
static func _water(o: WorldPropKit.Out, pts: Array, width: float, lift: float, step: float) -> void:
	for i: int in pts.size() - 1:
		var a := Vector2(float((pts[i] as Array)[0]), float((pts[i] as Array)[1]))
		var b := Vector2(float((pts[i + 1] as Array)[0]), float((pts[i + 1] as Array)[1]))
		var length := a.distance_to(b)
		if length < 0.5:
			continue
		var dir := (b - a) / length
		var side := Vector2(-dir.y, dir.x) * width * 0.3
		var right := Vector3.UP.cross(Vector3(dir.x, 0.0, dir.y)).normalized()
		var n := maxi(1, ceili(length / step))
		var prev := Vector3.ZERO
		for k: int in n + 1:
			var q := a.lerp(b, float(k) / n)
			var h := maxf(o.ground(q.x, q.y), minf(o.ground(q.x + side.x, q.y + side.y), o.ground(q.x - side.x, q.y - side.y))) + lift
			var here := Vector3(q.x, h, q.y)
			if k > 0:
				var along := here - prev
				var fwd := along.normalized()
				var up := fwd.cross(right).normalized()
				var basis := Basis(right * width, up * 0.01, fwd * (along.length() + 0.5))
				WorldCellBuilder.push(o.batches, "river", basis, (here + prev) * 0.5, Color(1, 1, 1, 0.0))
			prev = here


## A river through the site: water that follows the ground, with reeds along both banks.
static func _river(o: WorldPropKit.Out, pts: Array, width: float, rng: RandomNumberGenerator) -> void:
	_water(o, pts, width, 0.12, 3.0)
	_strip(o, pts, "path_tile", width + 3.0, 0.03, 0.4, Color(0.3, 0.26, 0.2, 0.601), 3.0)  # muddy banks under it
	for i: int in pts.size() - 1:
		var a := Vector2(float((pts[i] as Array)[0]), float((pts[i] as Array)[1]))
		var b := Vector2(float((pts[i + 1] as Array)[0]), float((pts[i + 1] as Array)[1]))
		var length := a.distance_to(b)
		var dir := (b - a) / maxf(length, 0.01)
		var side := Vector2(-dir.y, dir.x)
		var n := int(length / 2.5)
		for k: int in n:
			for sgn: float in [-1.0, 1.0]:
				if rng.randf() < 0.45:
					continue
				var q := a + dir * (k * 2.5 + rng.randf() * 2.0) + side * sgn * (width * 0.5 + rng.randf_range(-0.6, 1.4))
				var sc := rng.randf_range(0.7, 1.3)
				_grass(o, Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc * 1.3, sc * 1.4, sc * 1.3)), Vector3(q.x, o.ground(q.x, q.y) - 0.1, q.y), Color(0.36, 0.5, 0.26))


## One tall-grass clump and its far LOD (WorldMeshes "tall_grass" / "tall_grass_far").
static func _grass(o: WorldPropKit.Out, basis: Basis, pos: Vector3, c: Color) -> void:
	WorldCellBuilder.push(o.batches, "tall_grass", basis, pos, c)
	WorldCellBuilder.push(o.batches, "tall_grass_far", basis, pos, c)


## Tall meadow grass (well above a person's waist, up to head height and more) over `zones` ([x, z, r]),
## thinner toward the edges, never in `clear` ([x, z, r]) and trampled flat along `paths`.
static func _tall_grass(o: WorldPropKit.Out, g: Dictionary, rng: RandomNumberGenerator) -> void:
	var zones: Array = g.get("zones", [[0.0, 0.0, float(g.get("radius", 100.0))]])
	var clear: Array = g.get("clear", [])
	var paths: Array = g.get("paths", [])
	var pw := float(g.get("path_width", 1.6))
	var spacing := float(g.get("spacing", 1.3))
	var hmin := float(g.get("min_height", 1.5))
	var hmax := float(g.get("max_height", 2.5))
	var col := WorldPropKit.col(g, "color", Color(0.64, 0.6, 0.36))
	for zone: Variant in zones:
		var zc := Vector2(float((zone as Array)[0]), float((zone as Array)[1]))
		var r := float((zone as Array)[2])
		var x := -r
		while x <= r:
			var z := -r
			while z <= r:
				var q := zc + Vector2(x + rng.randf_range(-0.45, 0.45) * spacing, z + rng.randf_range(-0.45, 0.45) * spacing)
				z += spacing * (1.0 if Vector2(x, z).length() < r * 0.55 else 1.6)
				var d := q.distance_to(zc)
				var edge := r * (0.82 + 0.18 * sin(atan2(q.y - zc.y, q.x - zc.x) * 5.0 + r))
				if d > edge or (d > r * 0.6 and rng.randf() < 0.35):
					continue
				var cleared := false
				for c: Variant in clear:
					var cc := Vector2(float((c as Array)[0]), float((c as Array)[1]))
					if q.distance_to(cc) < float((c as Array)[2]) * (0.85 + 0.3 * rng.randf()):
						cleared = true
						break
				if cleared:
					continue
				var trodden := false
				for path: Variant in paths:
					var pts: Array = path
					for i: int in pts.size() - 1:
						var a: Array = pts[i]
						var b: Array = pts[i + 1]
						if _near_segment(q.x, q.y, float(a[0]), float(a[1]), float(b[0]), float(b[1])) < pw * 0.5 + rng.randf() * 0.5:
							trodden = true
							break
					if trodden:
						break
				var tint := col * rng.randf_range(0.82, 1.12)
				var y := o.ground(q.x, q.y)
				if trodden:
					if rng.randf() < 0.5:
						var flat := Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3.RIGHT, 1.35)
						_grass(o, flat.scaled(Vector3(1.6, 1.4, 1.6)), Vector3(q.x, y + 0.02, q.y), Color(tint.r * 0.8, tint.g * 0.75, tint.b * 0.6))
					continue
				var h := rng.randf_range(hmin, hmax) * (1.0 if d < r * 0.75 else 0.85)
				var w := rng.randf_range(1.5, 2.1)
				_grass(o, Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(w, h, w)), Vector3(q.x, y - 0.08, q.y), tint)
			x += spacing
	if g.has("turf"):
		_turf(o, zones, paths, pw, WorldPropKit.col(g, "turf", Color(0.45, 0.43, 0.24)), rng)


## Meadow ground under tall grass ("turf": a colour): thatch-textured tiles that follow the ground, every 3 m
## over the inner part of the zones (where the clumps stand thick), so bare rock on a hillside reads as matted
## grass between the clumps. Never on the trodden paths, whose own tiles lie there.
static func _turf(o: WorldPropKit.Out, zones: Array, paths: Array, pw: float, c: Color, rng: RandomNumberGenerator) -> void:
	const STEP := 3.0
	for zone: Variant in zones:
		var zc := Vector2(float((zone as Array)[0]), float((zone as Array)[1]))
		var r := float((zone as Array)[2]) * 0.7  # inside the thick of the grass: the thinning edge shows the ground
		var x := -r
		while x <= r:
			var z := -r
			while z <= r:
				var q := zc + Vector2(x, z)
				z += STEP
				if q.distance_to(zc) > r:
					continue
				var on_path := false
				for path: Variant in paths:
					var pts: Array = path
					for i: int in pts.size() - 1:
						var a: Array = pts[i]
						var b: Array = pts[i + 1]
						if _near_segment(q.x, q.y, float(a[0]), float(a[1]), float(b[0]), float(b[1])) < pw * 0.5 + 2.2:
							on_path = true
							break
					if on_path:
						break
				if on_path:
					continue
				var h := o.ground(q.x, q.y)
				var up := Vector3(o.ground(q.x - 1.0, q.y) - o.ground(q.x + 1.0, q.y), 2.0, o.ground(q.x, q.y - 1.0) - o.ground(q.x, q.y + 1.0)).normalized()
				var fwd := (Vector3.FORWARD - up * Vector3.FORWARD.dot(up)).normalized()
				var right := up.cross(fwd).normalized()
				# the outer band's tiles shrink and turn, so the turf ends in loose patches, not a stepped square edge
				var k := clampf((r - q.distance_to(zc)) / (r * 0.35), 0.35, 1.0)
				if k < 1.0:
					var yaw := rng.randf() * TAU
					fwd = fwd.rotated(up, yaw)
					right = right.rotated(up, yaw)
				var tint := c * rng.randf_range(0.85, 1.12)
				WorldCellBuilder.push(o.batches, "path_tile", Basis(right * 3.4 * k, up * 0.3, fwd * 3.4 * k), Vector3(q.x, h, q.y) - up * (0.3 - 0.015), Color(tint.r, tint.g, tint.b, 0.701))
			x += STEP


## A meadow site: tall grass (params "tall_grass") around whatever props the campaign file sets in it.
static func _meadow(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary) -> void:
	var river: Array = p.get("river", [])
	if river.size() >= 2:
		_river(o, river, float(p.get("river_width", 6.0)), rng)
	if p.get("tall_grass") is Dictionary:
		_tall_grass(o, p["tall_grass"] as Dictionary, rng)
	for r: Variant in p.get("roads", []):
		_strip(o, r as Array, "path_tile", float(p.get("road_width", 3.0)), 0.03, 0.35, Color(0.42, 0.34, 0.24, 0.601))


## A river village behind a palisade: params
##   "river": [[x, z], ...] and "river_width"; "roads": [[[x, z], ...], ...] and "road_width";
##   "palisade": {"centre": [x, z], "radius", "height", "gates": [degrees, ...], "ditch": bool};
##   "houses", "houses_in": [x, z, r] (where houses go), "keep_clear": [[x, z, r], ...] (landmarks' plots);
##   "tall_grass" (as a meadow). Landmarks (hall, tavern, bridge, tower...) come as the site's props.
static func _river_village(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary) -> void:
	var river: Array = p.get("river", [])
	var rw := float(p.get("river_width", 8.0))
	if river.size() >= 2:
		_river(o, river, rw, rng)
	var roads: Array = p.get("roads", [])
	var road_w := float(p.get("road_width", 3.5))
	for r: Variant in roads:
		_strip(o, r as Array, "path_tile", road_w, 0.03, 0.35, Color(0.45, 0.37, 0.27, 0.601))
	var sp := Spacer.new()
	for c: Variant in p.get("keep_clear", []):
		sp.add(float((c as Array)[0]), float((c as Array)[1]), float((c as Array)[2]))
	var pal_d: Dictionary = p.get("palisade", {})
	var pc := Vector2.ZERO
	var pr := 0.0
	if not pal_d.is_empty():
		pc = Vector2(float((pal_d.get("centre", [0, 0]) as Array)[0]), float((pal_d.get("centre", [0, 0]) as Array)[1]))
		pr = float(pal_d.get("radius", 250.0))
		_ring_palisade(o, pal_d, pc, pr, river, rw, rng)
	# houses inside the walls, off the roads and the river, facing the nearest road
	var area: Array = p.get("houses_in", [pc.x, pc.y, maxf(60.0, pr - 18.0)])
	var ac := Vector2(float(area[0]), float(area[1]))
	var ar := float(area[2])
	var want := int(p.get("houses", 60))
	var placed := 0
	var tries := 0
	while placed < want and tries < want * 12:
		tries += 1
		var q := ac + Vector2.from_angle(rng.randf() * TAU) * ar * sqrt(rng.randf())
		if not sp.free_at(q.x, q.y, 7.0) or _near_line(q, river) < rw * 0.5 + 9.0:
			continue
		var best := INF
		var face := 0.0
		for r: Variant in roads:
			var pts: Array = r
			for i: int in pts.size() - 1:
				var a := Vector2(float((pts[i] as Array)[0]), float((pts[i] as Array)[1]))
				var b := Vector2(float((pts[i + 1] as Array)[0]), float((pts[i + 1] as Array)[1]))
				var d := _near_segment(q.x, q.y, a.x, a.y, b.x, b.y)
				if d < best:
					best = d
					var ab := b - a
					var t := clampf((q - a).dot(ab) / maxf(ab.length_squared(), 0.01), 0.0, 1.0)
					var at := a + ab * t
					face = atan2(at.x - q.x, at.y - q.y)
		if best < road_w * 0.5 + 6.0:
			continue
		WorldPropKit.build(o, "house", {"seed": rng.randi(), "rot_deg": rad_to_deg(face) + rng.randf_range(-6.0, 6.0)}, q.x, q.y, pal)
		sp.add(q.x, q.y, 7.5)
		placed += 1
	if p.get("tall_grass") is Dictionary:
		_tall_grass(o, p["tall_grass"] as Dictionary, rng)


## A ring of stakes (with a ditch outside it) around `pc`, open at the gates and where the river runs through.
static func _ring_palisade(o: WorldPropKit.Out, d: Dictionary, pc: Vector2, pr: float, river: Array, rw: float, rng: RandomNumberGenerator) -> void:
	var h := float(d.get("height", 4.6))
	var gates: Array = d.get("gates", [])
	var seg := 8.0
	var n := maxi(12, int(TAU * pr / seg))
	var wood := Color(0.4, 0.29, 0.18)
	for i: int in n:
		var a0 := TAU * i / n
		var a1 := TAU * (i + 1) / n
		var mid := pc + Vector2.from_angle((a0 + a1) * 0.5) * pr
		var at_gate := false
		for g: Variant in gates:
			if absf(angle_difference(deg_to_rad(float(g)), (a0 + a1) * 0.5)) * pr < seg * 0.6:
				at_gate = true
		if at_gate:
			_ring_gate(o, mid, (a0 + a1) * 0.5, seg - 1.5, h, wood)
			continue
		if river.size() >= 2 and _near_line(mid, river) < rw * 0.5 + 2.0:
			continue
		var a := pc + Vector2.from_angle(a0) * pr
		var b := pc + Vector2.from_angle(a1) * pr
		WorldCampKit.stakes(o, rng, a, b, h, wood)
		if bool(d.get("ditch", true)):
			var da := pc + Vector2.from_angle(a0) * (pr + 3.2)
			var db := pc + Vector2.from_angle(a1) * (pr + 3.2)
			_strip(o, [[da.x, da.y], [db.x, db.y]], "path_tile", 2.6, 0.02, 0.5, Color(0.24, 0.19, 0.14, 0.601), 4.0)


## A timber gateway in a ring palisade at angle `theta` (the gap is `width` wide): two tall posts, a lintel,
## the two gate leaves swung open outward.
static func _ring_gate(o: WorldPropKit.Out, mid: Vector2, theta: float, width: float, h: float, wood: Color) -> void:
	var tangent := Vector2(-sin(theta), cos(theta))
	var out := Vector2(cos(theta), sin(theta))
	for side: float in [-1.0, 1.0]:
		var q := mid + tangent * side * (width * 0.5 + 0.4)
		o.place_low(q.x, q.y, 0.0, 0.4, 0.4)
		o.prim("cyl", Vector3(0.65, h + 2.8, 0.65), Vector3(0, -1.0, 0), wood * 0.85, WorldPropKit.S_WOOD)
		o.prim("cone", Vector3(0.65, 0.7, 0.65), Vector3(0, h + 1.8, 0), wood * 0.8, WorldPropKit.S_WOOD)
		var leaf := q - tangent * side * 0.3 + out * (width * 0.25)
		o.place_low(leaf.x, leaf.y, -theta - PI * 0.5 + side * 1.2, width * 0.25, 0.15)
		o.box(Vector3(width * 0.48, h * 0.85, 0.22), Vector3(0, -0.1, 0), wood * 0.95, WorldPropKit.S_WOOD)
	o.place(mid.x, mid.y, -theta - PI * 0.5, width * 0.5 + 0.6, 0.5, 0.0)
	o.box(Vector3(width + 1.8, 0.5, 0.55), Vector3(0, h + 1.0, 0), wood * 0.8, WorldPropKit.S_WOOD)


## Distance from q to a polyline of [x, z] pairs (INF for none).
static func _near_line(q: Vector2, pts: Array) -> float:
	var best := INF
	for i: int in pts.size() - 1:
		var a: Array = pts[i]
		var b: Array = pts[i + 1]
		best = minf(best, _near_segment(q.x, q.y, float(a[0]), float(a[1]), float(b[0]), float(b[1])))
	return best


static func build_lines_in_cell(data: WorldData, x0: float, z0: float, size: float, mx: float, mz: float, batches: Dictionary) -> void:
	for l in data.lines:
		var xs: PackedFloat64Array = l["xs"]
		var zs: PackedFloat64Array = l["zs"]
		var p: Dictionary = l.get("params", {})
		var pal := WorldPropKit.palette(data.style_for(String(l.get("region", ""))))
		var step := 22.0
		var tower_every := float(p.get("tower_every_m", 520.0))
		var walked := 0.0
		for i in xs.size() - 1:
			var ax := xs[i]
			var az := zs[i]
			var bx := xs[i + 1]
			var bz := zs[i + 1]
			var length := Vector2(bx - ax, bz - az).length()
			var n := int(length / step)
			if minf(ax, bx) > x0 + size + 50.0 or maxf(ax, bx) < x0 - 50.0 or minf(az, bz) > z0 + size + 50.0 or maxf(az, bz) < z0 - 50.0:
				walked += n * step
				continue
			var yaw := -atan2(bz - az, bx - ax)
			for k in n:
				var t := (k + 0.5) / n
				var px := ax + (bx - ax) * t
				var pz := az + (bz - az) * t
				var d := walked + k * step
				if px < x0 or px >= x0 + size or pz < z0 or pz >= z0 + size:
					continue
				var o := WorldPropKit.Out.new()
				o.data = data
				o.sx = mx
				o.sz = mz
				o.batches = batches
				WorldPropKit.build(o, "wall_segment", {"length": length / n + 0.5, "height": float(p.get("height_m", 14.0)), "thickness": float(p.get("thickness_m", 6.0)), "rot_deg": rad_to_deg(yaw)}, px - mx, pz - mz, pal)
				if fmod(d, tower_every) < step:
					WorldPropKit.build(o, "tower", {"height": float(p.get("height_m", 14.0)) + 12.0, "radius": 6.0, "roof": "spire", "seed": int(d)}, px - mx, pz - mz, pal)
			walked += n * step


# ------------------------------------------------------------------------------------------------ campaign props

## DM view: the campaign file's sites (campaign/iknoxia_props.json, see PROP_KIT.md), built like the public
## ones. Nothing from the file is printed or logged; without the file there are none.
static func load_campaign_props(data: WorldData) -> Array[Dictionary]:
	return sites_from_specs(campaign_specs(data), data)


## The campaign file's sites by key (the place id they dress, else "site_<n>"): each entry as written, with its
## centre resolved to "x_m" / "z_m" (world metres) from "pos" (map pixels), else its place: a public site or
## place, or a hidden place in the DM's secrets file. {} without the file.
static func campaign_specs(data: WorldData) -> Dictionary:
	var out := {}
	var file := WorldSecrets.campaign_path(CAMPAIGN_PROPS)
	if file.is_empty():
		return out
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(file))
	if not parsed is Dictionary:
		return out
	var hidden := {}
	for pl in WorldSecrets.places(WorldSecrets.read(), true):
		hidden[String(pl["id"])] = pl["pos"]
	var i := 0
	for s: Variant in (parsed as Dictionary).get("sites", []):
		if not s is Dictionary:
			continue
		var sd: Dictionary = (s as Dictionary).duplicate(true)
		var key := String(sd.get("place_id", "site_%d" % i))
		i += 1
		var at: Variant = null
		if sd.get("pos") is Array and (sd["pos"] as Array).size() >= 2:
			at = Vector2(float((sd["pos"] as Array)[0]), float((sd["pos"] as Array)[1])) * data.m_per_px
		elif sd.has("place_id"):
			var base := data.site(key)
			var pl := data.place(key)
			if not base.is_empty():
				at = Vector2(float(base["x"]), float(base["z"]))
			elif not pl.is_empty():
				var pp: Array = pl.get("pos", [0, 0])
				at = Vector2(float(pp[0]), float(pp[1])) * data.m_per_px
			elif hidden.has(key):
				at = (hidden[key] as Vector2) * data.m_per_px
		if at == null:
			continue
		var v: Vector2 = at
		sd["x_m"] = float(v.x)
		sd["z_m"] = float(v.y)
		out[key] = sd
	return out


## Site dicts (as WorldContent builds them) from campaign specs ({key: spec with "x_m", "z_m"}).
static func sites_from_specs(specs: Dictionary, data: WorldData) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for key: Variant in specs:
		var sd: Variant = specs[key]
		if not (sd is Dictionary) or not (sd as Dictionary).has("x_m"):
			continue
		var spec: Dictionary = sd
		var params: Dictionary = (spec.get("params", {}) as Dictionary).duplicate(true) if spec.get("params") is Dictionary else {}
		if not params.has("seed"):
			params["seed"] = hash(String(key)) % 100000
		var x := float(spec["x_m"])
		var z := float(spec["z_m"])
		var radius := float(spec.get("radius_m", 120.0))
		var off: Array = spec.get("clear_offset_m", [0.0, 0.0]) if spec.get("clear_offset_m") is Array else [0.0, 0.0]
		out.append({"id": "camp_" + String(key), "layout": String(spec.get("layout", "props")), "props": spec.get("props", []), "radius_m": radius,
			"clear_m": float(spec.get("clear_radius_m", radius)), "clear_x": x + float(off[0]), "clear_z": z + float(off[1]),
			"params": params, "x": x, "z": z, "region": data.region_at(x, z)})
	return out


## The campaign sites a player's screen may build: those the host sent with revealed places (the "site" of a
## place in WorldSecrets.from_reveals()).
static func sites_from_doc(doc: Dictionary, data: WorldData) -> Array[Dictionary]:
	var specs := {}
	for e: Variant in doc.get("places", []):
		if e is Dictionary and (e as Dictionary).get("site") is Dictionary:
			specs[String((e as Dictionary).get("id", ""))] = (e as Dictionary)["site"]
	return sites_from_specs(specs, data)


# ------------------------------------------------------------------------------------------------ main thread

## Turns a site's effects and life into nodes under `root` in one go. Main thread. (WorldContent spreads the
## same work over frames with apply_fx and finish_extras.)
static func apply_extras(root: Node3D, r: Dictionary, streamer: WorldStreamer) -> void:
	var state := {}
	apply_fx(root, r.get("fx", []) as Array, state)
	finish_extras(root, r, streamer, state)


## Adds some of a site's effects (fire, smoke, lights, signs); flags, flickering lights and spinners are
## collected in `state` for finish_extras.
static func apply_fx(root: Node3D, fx: Array, state: Dictionary) -> void:
	if not state.has("flags"):
		state["flags"] = []
		state["flicker"] = []
		state["spin"] = []
	var flags: Array = state["flags"]
	var flicker: Array = state["flicker"]
	var spinners: Array = state["spin"]
	for e: Variant in fx:
		var d: Dictionary = e
		var pos: Vector3 = d.get("pos", Vector3.ZERO)
		var size := float(d.get("size", 1.0))
		match String(d.get("fx", "")):
			"fire":
				root.add_child(_flames(pos, size))
			"smoke":
				root.add_child(_smoke(pos, size, Color(0.16, 0.15, 0.15), 0.5))
			"mist":
				root.add_child(_smoke(pos, size, Color(0.92, 0.96, 1.0), 0.35))
			"embers":
				root.add_child(_embers(pos, size))
			"light":
				var l := OmniLight3D.new()
				l.light_color = d.get("color", Color(1, 0.7, 0.4))
				l.light_energy = float(d.get("energy", 1.0))
				l.omni_range = float(d.get("range", 8.0))
				l.omni_attenuation = 1.3
				l.shadow_enabled = false
				l.light_volumetric_fog_energy = 0.0
				l.distance_fade_enabled = true
				l.distance_fade_begin = 300.0
				l.distance_fade_length = 100.0
				l.position = pos
				root.add_child(l)
				if d.get("flicker", false):
					flicker.append(l)
			"label":
				var lb := Label3D.new()
				lb.text = String(d.get("text", ""))
				lb.pixel_size = 0.004
				lb.font_size = int(48 * float(d.get("size", 0.18)) / 0.18)
				lb.modulate = Color(1.0, 0.93, 0.7)
				lb.outline_modulate = Color(0.15, 0.07, 0.03)
				lb.outline_size = 10
				lb.position = pos
				if d.get("flip", false):
					lb.rotation.y = PI
				lb.visibility_range_end = 60.0
				root.add_child(lb)
			"flag":
				flags.append(d)
			"windmill", "beam":
				spinners.append(d)


## The flags (one MultiMesh) and the site's life (villagers, birds, flicker, spinners). Main thread.
static func finish_extras(root: Node3D, r: Dictionary, streamer: WorldStreamer, state: Dictionary) -> void:
	var flags: Array = state.get("flags", [])
	var flicker: Array = state.get("flicker", [])
	var spinners: Array = state.get("spin", [])
	if not flags.is_empty():
		_add_flags(root, flags)
	if r.has("life") or not flicker.is_empty() or not spinners.is_empty():
		var life := WorldLife.new()
		life.name = "Life"
		root.add_child(life)
		life.setup(streamer, root, r.get("life", {}) as Dictionary, flicker, spinners)


## Shared particle process materials and quads, one per effect and size step (creating them is slow).
static func _process_mat(kind: String, size: float) -> ParticleProcessMaterial:
	var key := "%s_%.2f" % [kind, size]
	if _process_mats.has(key):
		return _process_mats[key]
	var pm := ParticleProcessMaterial.new()
	_process_mats[key] = pm
	return pm


static func _quad(size: Vector2) -> QuadMesh:
	var key := "%.2f_%.2f" % [size.x, size.y]
	if not _quads.has(key):
		var q := QuadMesh.new()
		q.size = size
		_quads[key] = q
	return _quads[key]


static func _add_flags(root: Node3D, flags: Array) -> void:
	var cloth := PackedFloat32Array()
	var poles := PackedFloat32Array()
	for d: Dictionary in flags:
		var pos: Vector3 = d["pos"]
		var size := float(d.get("size", 1.5))
		var c: Color = d.get("color", Color(0.2, 0.3, 0.7))
		var pole := float(d.get("pole", 0.0))
		var top := pos + Vector3(0, pole, 0)
		var b := Basis.from_scale(Vector3(size * 1.5, size, 1.0))
		if d.get("hang", false):
			b = Basis(Vector3.FORWARD, -PI * 0.5) * Basis.from_scale(Vector3(size * 1.8, size * 0.8, 1.0))
		cloth.append_array([b.x.x, b.y.x, b.z.x, top.x, b.x.y, b.y.y, b.z.y, top.y - (0.0 if d.get("hang", false) else size * 0.5), b.x.z, b.y.z, b.z.z, top.z, c.r, c.g, c.b, 1.0])
		if pole > 0.0:
			poles.append_array([0.15, 0, 0, pos.x, 0, pole + 0.4, 0, pos.y, 0, 0, 0.15, pos.z, 0.3, 0.22, 0.14, 0.301])
	for pair: Array in [["flagq", cloth], ["cyl", poles]]:
		var buf: PackedFloat32Array = pair[1]
		if buf.is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = WorldMeshes.get_mesh(String(pair[0]))
		mm.instance_count = buf.size() / 16
		mm.buffer = buf
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.material_override = WorldMeshes.material_for(String(pair[0]))
		mmi.visibility_range_end = 1500.0
		root.add_child(mmi)


## Loads the particle shaders up front (WorldContent.setup), so the first fire doesn't stall a frame: the
## draw materials, and one of each effect so its process material's shader is built (the cached process
## materials keep those shaders alive for the run).
static func warm_particles() -> void:
	for kind: String in ["fire", "embers", "smoke"]:
		_particle_mat(kind)
	var probes: Array[GPUParticles3D] = [_flames(Vector3.ZERO, 1.0), _embers(Vector3.ZERO, 1.0), _smoke(Vector3.ZERO, 1.0, Color(0.16, 0.15, 0.15), 0.5)]
	for p: GPUParticles3D in probes:
		p.process_material.get_rid()
		p.free()


static func _particle_mat(kind: String) -> Material:
	if _particle_mats.has(kind):
		return _particle_mats[kind]
	var m := ShaderMaterial.new()
	if kind == "smoke":
		m.shader = load("res://world/shaders/smoke_particle.gdshader") as Shader
		m.set_shader_parameter("density", 0.55)
	else:
		m.shader = load("res://world/shaders/fire_particle.gdshader") as Shader
		m.set_shader_parameter("energy", 2.5 if kind == "fire" else 6.0)
	_particle_mats[kind] = m
	return m


static func _grad(stops: Array) -> GradientTexture1D:
	var g := Gradient.new()
	var offs := PackedFloat32Array()
	var cols := PackedColorArray()
	for s: Array in stops:
		offs.append(float(s[0]))
		cols.append(s[1] as Color)
	g.offsets = offs
	g.colors = cols
	var t := GradientTexture1D.new()
	t.gradient = g
	return t


static func _flames(at: Vector3, size_in: float) -> GPUParticles3D:
	var size := maxf(0.25, snappedf(size_in, 0.25))
	var p := GPUParticles3D.new()
	p.amount = 40
	p.lifetime = 0.8
	p.preprocess = 1.0
	p.position = at
	var fresh := not _process_mats.has("fire_%.2f" % size)
	var pm := _process_mat("fire", size)
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.35 * size
	pm.direction = Vector3.UP
	pm.spread = 12.0
	pm.initial_velocity_min = 0.8 * size
	pm.initial_velocity_max = 1.6 * size
	pm.gravity = Vector3(0, 1.5 * size, 0)
	pm.scale_min = 0.8
	pm.scale_max = 1.5
	if fresh:
		pm.color_ramp = _grad([[0.0, Color(1.0, 0.8, 0.4, 1.0)], [0.35, Color(1.0, 0.5, 0.12, 0.85)], [1.0, Color(0.6, 0.1, 0.02, 0.0)]])
	p.process_material = pm
	p.draw_pass_1 = _quad(Vector2(0.9, 0.9) * size)
	p.material_override = _particle_mat("fire")
	p.visibility_aabb = AABB(Vector3(-3, -1, -3) * size, Vector3(6, 8, 6) * size)
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return p


static func _embers(at: Vector3, size_in: float) -> GPUParticles3D:
	var size := maxf(0.25, snappedf(size_in, 0.25))
	var p := GPUParticles3D.new()
	p.amount = 60
	p.lifetime = 4.0
	p.preprocess = 4.0
	p.position = at
	var fresh := not _process_mats.has("embers_%.2f" % size)
	var pm := _process_mat("embers", size)
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = size
	pm.direction = Vector3.UP
	pm.spread = 30.0
	pm.initial_velocity_min = 0.5
	pm.initial_velocity_max = 2.0
	pm.gravity = Vector3(0.3, 0.4, 0)
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 1.5
	if fresh:
		pm.color_ramp = _grad([[0.0, Color(1.0, 0.75, 0.35, 1.0)], [0.6, Color(1.0, 0.4, 0.1, 0.8)], [1.0, Color(0.6, 0.1, 0.02, 0.0)]])
	p.process_material = pm
	p.draw_pass_1 = _quad(Vector2(0.12, 0.12))
	p.material_override = _particle_mat("embers")
	p.visibility_aabb = AABB(Vector3(-20, -5, -20), Vector3(40, 40, 40))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return p


static func _smoke(at: Vector3, size_in: float, c: Color, alpha: float) -> GPUParticles3D:
	var size := maxf(0.25, snappedf(size_in, 0.25))
	var p := GPUParticles3D.new()
	p.amount = 24
	p.lifetime = 7.0
	p.preprocess = 7.0
	p.position = at
	var tag := "smoke%s" % c.to_html(false)
	var fresh := not _process_mats.has("%s_%.2f" % [tag, size])
	var pm := _process_mat(tag, size)
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.3 * size
	pm.direction = Vector3.UP
	pm.spread = 10.0
	pm.initial_velocity_min = 0.6 * sqrt(size)
	pm.initial_velocity_max = 1.1 * sqrt(size)
	pm.gravity = Vector3(0.25, 0.15, 0.1)
	pm.scale_min = 0.8
	pm.scale_max = 1.4
	if fresh:
		var sc := Curve.new()
		sc.add_point(Vector2(0, 0.35))
		sc.add_point(Vector2(1, 1.0))
		var ct := CurveTexture.new()
		ct.curve = sc
		pm.scale_curve = ct
		pm.color_ramp = _grad([[0.0, Color(c.r, c.g, c.b, 0.0)], [0.12, Color(c.r, c.g, c.b, alpha)], [1.0, Color(c.r * 1.2, c.g * 1.2, c.b * 1.25, 0.0)]])
	p.process_material = pm
	p.draw_pass_1 = _quad(Vector2(2.2, 2.2) * size)
	p.material_override = _particle_mat("smoke")
	p.visibility_aabb = AABB(Vector3(-15, -2, -15) * size, Vector3(30, 40, 30) * size)
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return p
