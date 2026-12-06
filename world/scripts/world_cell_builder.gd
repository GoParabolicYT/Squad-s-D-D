class_name WorldCellBuilder
extends RefCounted
## Builds one 512 m content cell as plain data, on a WorkerThreadPool thread: trees, bushes, rocks, boulders,
## basalt and crystals, each kind a MultiMesh buffer (16 floats per instance: a 3x4 transform relative to
## the cell centre, then INSTANCE_CUSTOM). Deterministic: the cell's own seed drives everything.
## Nothing goes on water, rivers, steep slopes or settlement footprints; every instance sits at height_at().
##
## Reads only immutable data (WorldData, the parsed styles, the site list), so cells build in parallel.

## How each kind is drawn: visibility range (m), whether it casts shadows, and whether it is split into
## sub-cells (content.sub_cell_m) so its near/far switch follows the camera closely instead of jumping a whole
## 512 m cell at once. Defaults; streaming.json "vegetation.kinds" overrides any field (see kind_specs).
const KINDS := {
	"broadleaf": {"range": [0.0, 240.0], "shadow": true, "sub": true},
	"broadleaf_far": {"range": [220.0, 1600.0], "shadow": false, "sub": true},
	"pine": {"range": [0.0, 240.0], "shadow": true, "sub": true},
	"pine_far": {"range": [220.0, 1600.0], "shadow": false, "sub": true},
	"willow": {"range": [0.0, 700.0], "shadow": true, "sub": true},
	"dead_tree": {"range": [0.0, 240.0], "shadow": true, "sub": true},
	"spiky_dead": {"range": [0.0, 240.0], "shadow": true, "sub": true},
	"dead_far": {"range": [220.0, 1400.0], "shadow": false, "sub": true},
	"bush": {"range": [0.0, 200.0], "shadow": true, "sub": true},
	"rock": {"range": [0.0, 260.0], "shadow": true, "sub": true},
	"boulder": {"range": [0.0, 1600.0], "shadow": true, "sub": false},
	"basalt": {"range": [0.0, 1200.0], "shadow": true, "sub": false},
	"crystal": {"range": [0.0, 1600.0], "shadow": false, "sub": false},
	"path_tile": {"range": [0.0, 700.0], "shadow": false, "sub": true},
}

const PATH_STEP_M := 3.0
const PATH_WIDTH_M := 2.4
const PATH_DEPTH_M := 0.5  ## tiles reach this far into the ground...
const PATH_LIFT_M := 0.035  ## ...and stand this far above it
const PATH_REVEALED := Color(0.56, 0.45, 0.31)  ## packed earth (sRGB; building shader, rubble surface)
const PATH_HIDDEN := Color(0.6, 0.38, 0.3)  ## a faint red cast: the DM's not-yet-revealed routes

## The far LOD that stands in for a near kind beyond its range.
const FAR_OF := {"broadleaf": "broadleaf_far", "pine": "pine_far", "dead_tree": "dead_far", "spiky_dead": "dead_far"}

## Far LOD kinds that also get one whole-cell batch (HLOD, see merge_subcells): far from a cell its far trees
## draw in one call instead of sixteen; nearer, the sub-cell pieces take over so the near/far switch stays
## close to the camera.
const HLOD_KINDS := ["broadleaf_far", "pine_far", "dead_far"]


## KINDS with the overrides from streaming.json "vegetation.kinds" applied.
static func kind_specs(data: WorldData) -> Dictionary:
	var over: Dictionary = (data.tune.get("vegetation", {}) as Dictionary).get("kinds", {})
	var out := {}
	for kind: String in KINDS:
		var spec: Dictionary = (KINDS[kind] as Dictionary).duplicate(true)
		spec.merge(over.get(kind, {}) as Dictionary, true)
		out[kind] = spec
	return out


## The batch key of a sub-celled kind ("pine#5") and the sub-cell centre relative to the cell centre.
static func sub_key(kind: String, lx: float, lz: float, cell: float, sub: float) -> Array:
	var n := maxi(1, int(round(cell / sub)))
	var sx := clampi(floori((lx + cell * 0.5) / sub), 0, n - 1)
	var sz := clampi(floori((lz + cell * 0.5) / sub), 0, n - 1)
	return ["%s#%d" % [kind, sz * n + sx], Vector3((sx + 0.5) * sub - cell * 0.5, 0.0, (sz + 0.5) * sub - cell * 0.5)]


## The sub-cell centre (relative to the cell centre) encoded in a batch key; ZERO for whole-cell keys.
static func sub_offset(key: String, cell: float, sub: float) -> Vector3:
	if not key.contains("#"):
		return Vector3.ZERO
	var n := maxi(1, int(round(cell / sub)))
	var i := int(key.get_slice("#", 1))
	return Vector3((i % n + 0.5) * sub - cell * 0.5, 0.0, (floori(float(i) / float(n)) + 0.5) * sub - cell * 0.5)


## The sub-cell batches of `kinds` merged into one whole-cell batch per kind, positions made relative to the
## cell centre: {kind: PackedFloat32Array}. The sub-cell batches stay as they are. Worker-thread safe.
static func merge_subcells(batches: Dictionary, kinds: Array, cell: float, sub: float) -> Dictionary:
	var out := {}
	for key: String in batches:
		var kind := key.get_slice("#", 0)
		if not key.contains("#") or not kind in kinds:
			continue
		var off := sub_offset(key, cell, sub)
		var merged: PackedFloat32Array = out.get(kind, PackedFloat32Array())
		var start := merged.size()
		merged.append_array(batches[key] as PackedFloat32Array)
		for i: int in range(start, merged.size(), 16):
			merged[i + 3] += off.x
			merged[i + 11] += off.z
		out[kind] = merged
	return out


## Pushes an instance of a sub-celled kind: position relative to its sub-cell centre.
static func push_sub(batches: Dictionary, kind: String, b: Basis, p: Vector3, c: Color, cell: float, sub: float) -> void:
	var k: Array = sub_key(kind, p.x, p.z, cell, sub)
	push(batches, String(k[0]), b, p - (k[1] as Vector3), c)


## Smooth value noise 0..1 (world metres), deterministic: clumps open-country trees into groves.
static func vnoise(x: float, z: float, period: float, salt: int) -> float:
	var fx := x / period
	var fz := z / period
	var ix := floori(fx)
	var iz := floori(fz)
	var tx := fx - ix
	var tz := fz - iz
	tx = tx * tx * (3.0 - 2.0 * tx)
	tz = tz * tz * (3.0 - 2.0 * tz)
	var a := _lattice(ix, iz, salt)
	var b := _lattice(ix + 1, iz, salt)
	var c := _lattice(ix, iz + 1, salt)
	var d := _lattice(ix + 1, iz + 1, salt)
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), tz)


static func _lattice(ix: int, iz: int, salt: int) -> float:
	return float(hash(Vector3i(ix, iz, salt)) & 0xFFFF) / 65535.0


## Parses region_styles.json into what the workers need (colours as Color, species weights). Main thread.
static func parse_styles(data: WorldData) -> Dictionary:
	var out := {}
	var all: Dictionary = data.styles.get("regions", {})
	for id: String in all:
		var st: Dictionary = all[id]
		var trees: Array = []
		var total := 0.0
		for t: Variant in st.get("trees", []):
			var pair: Array = t
			total += float(pair[1])
			trees.append([String(pair[0]), total])
		for t: Array in trees:
			t[1] = float(t[1]) / maxf(total, 0.0001)
		var alpine := false  # regions with conifers turn to pines high up; Drakonia's thorn trees stay
		for t: Array in trees:
			alpine = alpine or String(t[0]) in ["pine", "snowy_pine"]
		var cols: Array[Color] = []
		for c: Variant in st.get("tree_colors", ["#4f7a2c"]):
			cols.append(Color.html(String(c)))
		var bushes: Array[Color] = []
		for c: Variant in st.get("bushes", ["#4d6f2a"]):
			bushes.append(Color.html(String(c)))
		out[id] = {
			"trees": trees, "tree_colors": cols, "bushes": bushes,
			"rock": Color.html(String(st.get("rocks", "#9c978a"))),
			"basalt": bool(st.get("basalt", false)),
			"alpine": alpine,
			"hot": (st.get("accents", {}) as Dictionary).has("lava") or (st.get("accents", {}) as Dictionary).has("ash"),
			"frost": (st.get("accents", {}) as Dictionary).has("frost"),
			"moss": 0.0 if id in ["drakonia", "zephyrcliff"] else (0.6 if id == "mirefen" else 0.35),
		}
	out[""] = out.get(String(data.styles.get("default_region", "greenhaven")), {})
	return out


## Sites whose clearing reaches into a cell: [x, z, r] arrays (world metres).
static func clearings_near(data: WorldData, x0: float, z0: float, size: float, margin: float) -> Array:
	var out: Array = []
	for s in data.sites:
		var r := float(s.get("radius_m", 100.0)) + margin
		var sx := float(s["x"])
		var sz := float(s["z"])
		if sx + r < x0 or sx - r > x0 + size or sz + r < z0 or sz - r > z0 + size:
			continue
		out.append([sx, sz, r])
	for l in data.lines:
		var xs: PackedFloat64Array = l["xs"]
		var zs: PackedFloat64Array = l["zs"]
		var half := float((l.get("params", {}) as Dictionary).get("thickness_m", 6.0)) * 0.5 + 14.0
		for i in xs.size() - 1:
			out.append(["seg", xs[i], zs[i], xs[i + 1], zs[i + 1], half])
	return out


static func _cleared(clear: Array, x: float, z: float) -> bool:
	for c: Array in clear:
		if c.size() == 3:
			var dx := x - float(c[0])
			var dz := z - float(c[1])
			if dx * dx + dz * dz < float(c[2]) * float(c[2]):
				return true
		else:
			var ax := float(c[1])
			var az := float(c[2])
			var bx := float(c[3])
			var bz := float(c[4])
			var abx := bx - ax
			var abz := bz - az
			var t := clampf(((x - ax) * abx + (z - az) * abz) / (abx * abx + abz * abz), 0.0, 1.0)
			var px := ax + abx * t - x
			var pz := az + abz * t - z
			if px * px + pz * pz < float(c[5]) * float(c[5]):
				return true
	return false


static func push(batches: Dictionary, kind: String, b: Basis, p: Vector3, c: Color) -> void:
	if not batches.has(kind):
		batches[kind] = []
	var arr: Array = batches[kind]
	arr.append_array([b.x.x, b.y.x, b.z.x, p.x, b.x.y, b.y.y, b.z.y, p.y, b.x.z, b.y.z, b.z.z, p.z, c.r, c.g, c.b, c.a])


## The cell at grid (cx, cz). Returns {"key", "x", "z" (centre, world m), "batches": {kind: PackedFloat32Array}}.
## `routes` (WorldSecrets.routes_in_metres; DM view, or revealed ones) are laid as path tiles.
## `extra_clear`: more clearings, [x, z, r] (the campaign's sites, which data.sites doesn't list).
static func build(data: WorldData, styles: Dictionary, cx: int, cz: int, routes: Array = [], extra_clear: Array = []) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var content: Dictionary = data.tune.get("content", {})
	var veg: Dictionary = data.tune.get("vegetation", {})
	var size := float(content.get("cell_size_m", 512.0))
	var x0 := cx * size
	var z0 := cz * size
	var mx := x0 + size * 0.5
	var mz := z0 + size * 0.5
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector2i(cx, cz)) ^ 0x5EED
	var batches := {}
	var clear := clearings_near(data, x0, z0, size, float(veg.get("site_clear_margin_m", 25.0)))
	for c: Variant in extra_clear:
		var cc: Array = c
		var r := float(cc[2])
		if float(cc[0]) + r >= x0 and float(cc[0]) - r <= x0 + size and float(cc[1]) + r >= z0 and float(cc[1]) - r <= z0 + size:
			clear.append([float(cc[0]), float(cc[1]), r])
	for r: Dictionary in routes:  # keep paths free of trees and rocks
		var xs: PackedFloat64Array = r["xs"]
		var zs: PackedFloat64Array = r["zs"]
		for i: int in xs.size() - 1:
			if maxf(xs[i], xs[i + 1]) < x0 - 10.0 or minf(xs[i], xs[i + 1]) > x0 + size + 10.0 or maxf(zs[i], zs[i + 1]) < z0 - 10.0 or minf(zs[i], zs[i + 1]) > z0 + size + 10.0:
				continue
			clear.append(["seg", xs[i], zs[i], xs[i + 1], zs[i + 1], PATH_WIDTH_M + 1.5])
	var max_slope := float(veg.get("max_slope", 0.62))
	var sink := float(veg.get("tree_sink_m", 0.4))
	var spacing := float(veg.get("tree_spacing_m", 8.5))
	var open_chance := float(veg.get("open_tree_chance", 0.045))
	var sub := float(content.get("sub_cell_m", 128.0))
	var grove_m := float(veg.get("grove_period_m", 220.0))
	var far_keep := float(veg.get("far_tree_keep", 0.55))
	var far_fill := float(veg.get("far_tree_fill", 1.22))
	var n := int(size / spacing)
	# --- trees
	for j in n:
		for i in n:
			var x := x0 + (i + rng.randf()) * spacing
			var z := z0 + (j + rng.randf()) * spacing
			var roll := rng.randf()
			var g := data.ground_at(x, z)
			var forest := g.a
			var p := forest * forest * 1.15
			if forest < 0.6:
				# open country and thin woods: trees gather in groves and copses, with lone trees between
				var grove := vnoise(x, z, grove_m, 11) * 0.65 + vnoise(x, z, grove_m * 0.3, 12) * 0.35
				var clump := 0.2 + 5.0 * smoothstep(0.55, 0.85, grove)
				p = maxf(p, open_chance) * lerpf(clump, 1.0, smoothstep(0.3, 0.6, forest))
			if roll > p:
				continue
			if g.r > 0.25 or g.g > 0.3:
				continue
			var b := data.base_at(x, z)
			if b < 0.007 or b > 0.62:
				continue
			if not clear.is_empty() and _cleared(clear, x, z):
				continue
			var h := data.height_at(x, z)
			var hx := data.height_at(x + 2.0, z)
			var hz := data.height_at(x, z + 2.0)
			var slope := Vector2(hx - h, hz - h).length() / 2.0
			if slope > max_slope:
				continue
			var region := data.region_at(x, z)
			var st: Dictionary = styles.get(region, styles[""])
			var species := _pick(st["trees"] as Array, rng.randf())
			if b > 0.48 and species != "snowy_pine" and bool(st["alpine"]):
				species = "snowy_pine" if st.get("frost", false) or b > 0.55 else "pine"
			var cols: Array[Color] = st["tree_colors"]
			var col := cols[rng.randi() % cols.size()]
			col = Color(col.r * rng.randf_range(0.85, 1.12), col.g * rng.randf_range(0.85, 1.12), col.b * rng.randf_range(0.85, 1.1))
			var snow := 0.0
			if species == "snowy_pine" or g.b > 0.3:
				snow = clampf(0.55 + g.b * 0.5 + rng.randf() * 0.25, 0.0, 1.0)
			var yaw := rng.randf() * TAU
			var kind := species
			var w := 1.0
			var ht := 1.0
			match species:
				"broadleaf", "autumn_broadleaf", "violet_tree":
					kind = "broadleaf"
					ht = rng.randf_range(8.0, 14.0)
					w = ht * rng.randf_range(0.85, 1.05)
				"poplar":
					kind = "broadleaf"
					ht = rng.randf_range(12.0, 17.0)
					w = ht * 0.5
				"pine", "snowy_pine":
					kind = "pine"
					ht = rng.randf_range(10.0, 20.0)
					w = ht * rng.randf_range(0.6, 0.75)
				"willow":
					ht = rng.randf_range(8.0, 12.0)
					w = ht * rng.randf_range(1.0, 1.2)
				"dead_tree":
					ht = rng.randf_range(6.0, 11.0)
					w = ht * rng.randf_range(0.7, 0.9)
				"spiky_dead":
					ht = rng.randf_range(6.0, 10.0)
					w = ht * rng.randf_range(0.6, 0.8)
				"crystal_cluster":
					kind = "crystal"
					ht = rng.randf_range(2.5, 7.0)
					w = ht * rng.randf_range(0.7, 1.0)
					col = Color(0.62, 0.32, 1.0) if rng.randf() < 0.7 else Color(0.4, 0.5, 1.0)
					snow = rng.randf_range(0.6, 1.0)
				_:
					kind = "broadleaf"
					ht = 10.0
					w = 10.0
			var basis := Basis(Vector3.UP, yaw).scaled(Vector3(w, ht, w))
			var pos := Vector3(x - mx, h - sink * clampf(ht / 12.0, 0.75, 1.25), z - mz)  # roots 0.3-0.5 m into the ground
			if kind == "crystal":
				push(batches, kind, basis, pos, Color(col.r, col.g, col.b, snow))
			else:
				push_sub(batches, kind, basis, pos, Color(col.r, col.g, col.b, snow), size, sub)
			# the far LOD keeps about half the trees, a little fuller, so distant woods cost a quarter
			if FAR_OF.has(kind) and rng.randf() < far_keep:
				var fb := basis.scaled(Vector3(far_fill, 1.0, far_fill))
				push_sub(batches, String(FAR_OF[kind]), fb, pos, Color(col.r, col.g, col.b, snow), size, sub)
	# --- bushes, rocks, boulders, basalt, crystals
	var centre_shape := data.biome_at(mx, mz)
	var mountain := centre_shape.r
	var region_c := data.region_at(mx, mz)
	var stc: Dictionary = styles.get(region_c, styles[""])
	var bushes := int(float(veg.get("bush_per_cell", 260)) * (0.4 + data.ground_at(mx, mz).a))
	var rocks := int(float(veg.get("rock_per_cell", 70)) + float(veg.get("rock_mountain_per_cell", 320)) * mountain)
	var crystals := int(40.0 * data.map_at("accent_a", mx, mz).g)
	for k in bushes + rocks + crystals:
		var x := x0 + rng.randf() * size
		var z := z0 + rng.randf() * size
		var g := data.ground_at(x, z)
		if g.r > 0.25 or g.g > 0.3:
			continue
		var b := data.base_at(x, z)
		if b < 0.004:
			continue
		if not clear.is_empty() and _cleared(clear, x, z):
			continue
		var region := data.region_at(x, z)
		var st: Dictionary = styles.get(region, stc)
		var yaw := rng.randf() * TAU
		if k < bushes:
			if b > 0.5 or g.b > 0.5:
				continue
			var r := rng.randf_range(0.8, 2.2)
			var h := data.lowest_under(x, z, r * 0.4, r * 0.4, 0.0)
			var cols: Array[Color] = st["bushes"]
			var col := cols[rng.randi() % cols.size()] * rng.randf_range(0.85, 1.15)
			push_sub(batches, "bush", Basis(Vector3.UP, yaw).scaled(Vector3(r, r * rng.randf_range(0.6, 0.9), r)), Vector3(x - mx, h - 0.15 * r, z - mz), Color(col.r, col.g, col.b, 0.8 if g.b > 0.3 else 0.0), size, sub)
		elif k < bushes + rocks:
			var big := rng.randf() < 0.12 + mountain * 0.3
			var r := rng.randf_range(2.5, 7.0) if big else rng.randf_range(0.4, 1.8)
			var h := data.lowest_under(x, z, r * 0.5, r * 0.5, yaw)
			var kind := "boulder" if big else "rock"
			if st.get("basalt", false) and rng.randf() < 0.5:
				kind = "basalt"
			var col: Color = st["rock"]
			col = col * rng.randf_range(0.8, 1.15)
			var moss := float(st["moss"])
			if (g.b > 0.3 or b > 0.5) and not bool(st["hot"]):
				moss = 1.5 + clampf(g.b, 0.3, 0.5)
			var rb := Basis(Vector3.UP, yaw).rotated(Vector3(rng.randf() - 0.5, 0, rng.randf() - 0.5).normalized(), rng.randf() * 0.25).scaled(Vector3(r, r * rng.randf_range(0.55, 0.95), r * rng.randf_range(0.8, 1.2)))
			var rp := Vector3(x - mx, h + r * 0.12, z - mz)
			if kind == "rock":
				push_sub(batches, kind, rb, rp, Color(col.r, col.g, col.b, moss), size, sub)
			else:
				push(batches, kind, rb, rp, Color(col.r, col.g, col.b, moss))
		else:
			var r := rng.randf_range(1.2, 4.5)
			var h := data.lowest_under(x, z, r * 0.2, r * 0.2, 0.0)
			var col := Color(0.62, 0.32, 1.0) if rng.randf() < 0.65 else Color(0.38, 0.5, 1.0)
			push(batches, "crystal", Basis(Vector3.UP, yaw).scaled(Vector3(r * 0.8, r, r * 0.8)), Vector3(x - mx, h - 0.1 * r, z - mz), Color(col.r, col.g, col.b, rng.randf_range(0.6, 1.0)))
	WorldSites.build_lines_in_cell(data, x0, z0, size, mx, mz, batches)
	if not routes.is_empty():
		lay_paths(data, routes, x0, z0, size, mx, mz, sub, batches)
	var packed := {}
	for kind: String in batches:
		packed[kind] = PackedFloat32Array(batches[kind] as Array)
	return {"key": Vector2i(cx, cz), "x": mx, "z": mz, "batches": packed, "ms": float(Time.get_ticks_usec() - t0) / 1000.0}


## Lays the routes that cross this cell as a trodden path: flat earth tiles every PATH_STEP_M, each tilted to
## the ground's own slope (normal from height_at) with its top a few centimetres above the surface, so the
## path neither floats nor vanishes. Skips the sea and rivers.
static func lay_paths(data: WorldData, routes: Array, x0: float, z0: float, size: float, mx: float, mz: float, sub: float, batches: Dictionary) -> void:
	for r: Dictionary in routes:
		var xs: PackedFloat64Array = r["xs"]
		var zs: PackedFloat64Array = r["zs"]
		var col := PATH_REVEALED if bool(r.get("revealed", false)) else PATH_HIDDEN
		for i: int in xs.size() - 1:
			var ax := xs[i]
			var az := zs[i]
			var bx := xs[i + 1]
			var bz := zs[i + 1]
			if maxf(ax, bx) < x0 or minf(ax, bx) > x0 + size or maxf(az, bz) < z0 or minf(az, bz) > z0 + size:
				continue
			var length := Vector2(bx - ax, bz - az).length()
			if length < 0.5:
				continue
			var dir := Vector3((bx - ax) / length, 0.0, (bz - az) / length)
			# the stretch of this segment inside the cell (slab clipping), walked on a global step grid
			var t0 := 0.0
			var t1 := length
			for axis: int in 2:
				var a := ax if axis == 0 else az
				var d := dir.x if axis == 0 else dir.z
				var lo := x0 if axis == 0 else z0
				if absf(d) < 1e-9:
					if a < lo or a >= lo + size:
						t1 = -1.0
					continue
				var ta := (lo - a) / d
				var tb := (lo + size - a) / d
				t0 = maxf(t0, minf(ta, tb))
				t1 = minf(t1, maxf(ta, tb))
			if t1 <= t0:
				continue
			var t := ceilf(t0 / PATH_STEP_M) * PATH_STEP_M
			while t < t1:
				var x := ax + dir.x * t
				var z := az + dir.z * t
				t += PATH_STEP_M
				if x < x0 or x >= x0 + size or z < z0 or z >= z0 + size:
					continue
				if data.base_at(x, z) < 0.003 or data.ground_at(x, z).g > 0.5:
					continue
				var h := data.height_at(x, z)
				var up := Vector3(data.height_at(x - 1.0, z) - data.height_at(x + 1.0, z), 2.0, data.height_at(x, z - 1.0) - data.height_at(x, z + 1.0)).normalized()
				var fwd := (dir - up * dir.dot(up)).normalized()
				var right := up.cross(fwd).normalized()
				var b := Basis(right * PATH_WIDTH_M, up * PATH_DEPTH_M, fwd * (PATH_STEP_M + 0.6))
				var pos := Vector3(x - mx, h, z - mz) - up * (PATH_DEPTH_M - PATH_LIFT_M)
				var shade := 0.9 + 0.2 * vnoise(x, z, 9.0, 21)
				push_sub(batches, "path_tile", b, pos, Color(col.r * shade, col.g * shade, col.b * shade, 0.601), size, sub)


static func _pick(table: Array, roll: float) -> String:
	for t: Array in table:
		if roll <= float(t[1]):
			return String(t[0])
	return "broadleaf" if table.is_empty() else String((table.back() as Array)[0])
