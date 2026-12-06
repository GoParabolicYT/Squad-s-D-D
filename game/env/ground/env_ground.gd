class_name EnvGround
extends RefCounted
## The ground of an outdoor map (a map with no image of its own): realistic 4K PBR ground per terrain kind
## (grass, meadow, forest floor, path, road, mud, gravel, riverbed, rock, sand, snow, cobble) blended by
## height and noise, rivers and ponds carved into the ground with EnvWater surfaces over them, wet banks and
## caustics, the table grid drawn on top, and the ground dressed with grass, flowers, undergrowth and
## pebbles from EnvLibrary scatters (MultiMesh, chunked).
##
## The table calls `build_for_map(map, terrain, mpc, rect, params)` and adds the returned node where the board
## plane was (y = 0 is the board top: tokens and props stand there; only water beds dig below it).
## Terrain area kinds (docs/INTERIORS.md "Ground and water kinds"): river, stream, pond, mud, path, road,
## ditch, rubble, tall_grass, undergrowth, fog. Water draws over ground, ground over grass.
## Field Manual: A082, A035, A057, O35 (ground.gdshader), O37 grass, chunked MultiMesh (EnvLibrary.scatter).

const SHADER := "res://game/env/ground/ground.gdshader"
const PH := "res://assets/hq/polyhaven/"
## Ground layers: Poly Haven CC0 4K sets (albedo, OpenGL normal, ARM), tile_m = metres per repeat (the
## set's real size), tint = brightness match between sets.
const SETS := {
	"grass": {"dir": "forrest_ground_01", "files": ["diff_4k.jpg", "nor_gl_4k.jpg", "arm_4k.jpg"], "tile_m": 2.0, "tint": 1.0},
	"meadow": {"dir": "leafy_grass", "files": ["diff_4k.jpg", "nor_gl_4k.jpg", "arm_4k.jpg"], "tile_m": 2.0, "tint": 1.0},
	"forest_floor": {"dir": "forest_leaves_02", "files": ["forest_leaves_02_diffuse_4k.jpg", "forest_leaves_02_nor_gl_4k.jpg", "forest_leaves_02_arm_4k.jpg"], "tile_m": 3.0, "tint": 0.95},
	"forest_ground": {"dir": "forest_ground_04", "files": ["forest_ground_04_diff_4k.jpg", "forest_ground_04_nor_gl_4k.jpg", "forest_ground_04_arm_4k.jpg"], "tile_m": 3.15, "tint": 1.0},
	"path": {"dir": "dirt_floor", "files": ["dirt_floor_diff_4k.jpg", "dirt_floor_nor_gl_4k.jpg", "dirt_floor_arm_4k.jpg"], "tile_m": 2.07, "tint": 1.0},
	"road": {"dir": "rocky_trail", "files": ["diff_4k.jpg", "nor_gl_4k.jpg", "arm_4k.jpg"], "tile_m": 2.0, "tint": 1.0},
	"mud": {"dir": "mud_forest", "files": ["diff_4k.jpg", "nor_gl_4k.jpg", "arm_4k.jpg"], "tile_m": 2.35, "tint": 1.0},
	"gravel": {"dir": "gravel_floor", "files": ["diff_4k.jpg", "nor_gl_4k.jpg", "arm_4k.jpg"], "tile_m": 2.25, "tint": 0.95},
	"riverbed": {"dir": "ganges_river_pebbles", "files": ["diff_4k.jpg", "nor_gl_4k.jpg", "arm_4k.jpg"], "tile_m": 2.16, "tint": 0.9},
	"riverbank": {"dir": "river_small_rocks", "files": ["diff_4k.jpg", "nor_gl_4k.jpg", "arm_4k.jpg"], "tile_m": 2.9, "tint": 1.0},
	"rock": {"dir": "rock_ground", "files": ["diff_4k.jpg", "nor_gl_4k.jpg", "arm_4k.jpg"], "tile_m": 1.5, "tint": 1.0},
	"sand": {"dir": "sand_01", "files": ["diff_4k.jpg", "nor_gl_4k.jpg", "arm_4k.jpg"], "tile_m": 1.5, "tint": 1.0},
	"snow": {"dir": "snow_02", "files": ["diff_4k.jpg", "nor_gl_4k.jpg", "arm_4k.jpg"], "tile_m": 2.0, "tint": 1.0},
	"cobble": {"dir": "cobblestone_floor_04", "files": ["cobblestone_floor_04_diff_4k.jpg", "cobblestone_floor_04_nor_gl_4k.jpg", "cobblestone_floor_04_arm_4k.jpg"], "tile_m": 1.5, "tint": 1.0},
}
## Terrain area kind -> ground layer. Water kinds also carve (metres) and get a water surface.
const KIND_LAYER := {"river": "riverbed", "stream": "riverbed", "pond": "riverbed", "mud": "mud", "path": "path",
	"road": "road", "ditch": "mud", "rubble": "gravel", "tall_grass": "meadow", "undergrowth": "forest_floor",
	"rock": "rock", "sand": "sand", "snow": "snow", "cobble": "cobble", "gravel": "gravel", "forest": "forest_floor"}
const WATER := {"river": {"carve": 1.3, "preset": "river"}, "stream": {"carve": 0.45, "preset": "river", "flow_speed": 1.3},
	"pond": {"carve": 0.9, "preset": "pond"}}
## Draw order: grass kinds, then ground, then water (later wins where areas overlap).
const ORDER := {"tall_grass": 0, "undergrowth": 0, "forest": 0, "mud": 1, "path": 1, "road": 1, "ditch": 1, "rubble": 1,
	"rock": 1, "sand": 1, "snow": 1, "cobble": 1, "gravel": 1, "river": 2, "stream": 2, "pond": 2}
const MAX_LAYERS := 6
const WATER_Y := -0.035   # the water surface sits just under the board top: tokens on it read as wading
const CARVE_MAX := 1.4

static var _tex: Dictionary = {}
static var tier := "high"


## Whether this PC has the files for a layer.
static func layer_ok(layer: String) -> bool:
	var s: Dictionary = SETS.get(layer, {})
	if s.is_empty():
		return false
	for f: Variant in (s["files"] as Array):
		if not ResourceLoader.exists(PH + String(s["dir"]) + "/" + String(f)):
			return false
	return true


## True when the ground can be drawn here (the base layer's files are on this PC).
static func available(base: String = "grass") -> bool:
	return layer_ok(base)


## Terrain areas from a map's terrain items (a Dictionary id -> item, or an Array of items), as
## [{"kind", "poly": PackedVector2Array in metres, "label"}], sorted in draw order.
static func areas_from_terrain(terrain: Variant, mpc: float) -> Array[Dictionary]:
	var items: Array = []
	if terrain is Dictionary:
		var keys := (terrain as Dictionary).keys()
		keys.sort()
		for k: Variant in keys:
			items.append((terrain as Dictionary)[k])
	elif terrain is Array:
		items = terrain
	var out: Array[Dictionary] = []
	for it: Variant in items:
		if not (it is Dictionary):
			continue
		var d: Dictionary = it
		var kind := String(d.get("kind", ""))
		if kind.is_empty() or not ORDER.has(kind):
			continue
		var poly := PackedVector2Array()
		for pv: Variant in d.get("poly", []):
			if pv is Array and (pv as Array).size() >= 2:
				poly.append(Vector2(float((pv as Array)[0]), float((pv as Array)[1])) * mpc)
			elif pv is Vector2:
				poly.append((pv as Vector2) * mpc)
			elif pv is Dictionary:
				poly.append(Vector2(float((pv as Dictionary).get("x", 0.0)), float((pv as Dictionary).get("y", 0.0))) * mpc)
		if poly.size() >= 3:
			out.append({"kind": kind, "poly": poly, "label": String(d.get("label", ""))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(ORDER[a["kind"]]) < int(ORDER[b["kind"]]))
	return out


## The ground, water and ground cover of an outdoor map. `rect` is the map's area in world xz metres (the
## board's world_rect). params: "base" (ground layer where no area says otherwise, default "grass"),
## "cover" (scatter grass, flowers, pebbles; default true), "tall_grass" (fill tall_grass and undergrowth
## areas with EnvLibrary grass and plants; default true), "density" (0..1), "grid": {"type": 0 square,
## 1 hex, 2 none, "cell_m", "origin": Vector2, "visible": bool}, "seed". Null when the base layer's files
## aren't on this PC (the table keeps its plain board then).
static func build_for_map(terrain: Variant, mpc: float, rect: Rect2, params: Dictionary = {}) -> Node3D:
	var base := String(params.get("base", "grass"))
	if not layer_ok(base):
		base = "forest_ground" if layer_ok("forest_ground") else ""
	if base.is_empty() or rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return null
	var areas := areas_from_terrain(terrain, mpc)
	areas = _bridge_gaps(areas)
	var layers: Array[String] = [base]
	for a: Dictionary in areas:
		var l := String(KIND_LAYER.get(a["kind"], ""))
		if not l.is_empty() and not layers.has(l) and layer_ok(l) and layers.size() < MAX_LAYERS:
			layers.append(l)
	var root := Node3D.new()
	root.name = "EnvGround"
	var maps := _paint(areas, layers, rect)
	root.add_child(_ground_mesh(rect, layers, maps, params))
	var water := Node3D.new()
	water.name = "Water"
	root.add_child(water)
	for a: Dictionary in areas:
		var w: Dictionary = WATER.get(a["kind"], {})
		if w.is_empty():
			continue
		var wp := {}
		if w.has("flow_speed"):
			wp["flow_speed"] = w["flow_speed"]
		var mi := EnvWater.surface(a["poly"], WATER_Y, String(w["preset"]), wp)
		if mi != null:
			water.add_child(mi)
	if bool(params.get("cover", true)) or bool(params.get("tall_grass", true)):
		root.add_child(_cover(areas, layers, maps, rect, params))
	root.set_meta(&"env_ground_layers", layers)
	return root


## Whether a point (world xz metres) is in a water area of this terrain (the table skips old "pool" props
## standing in a river or pond).
static func is_water(terrain: Variant, mpc: float, at: Vector2) -> bool:
	for a: Dictionary in areas_from_terrain(terrain, mpc):
		if WATER.has(a["kind"]) and Geometry2D.is_point_in_polygon(at, a["poly"]):
			return true
	return false


## A bridge crosses a gap left in the water (the rules need dry cells under it). The look fills that gap so
## the river runs on under the bridge: two water areas of one kind that line up across a gap under 6 m.
static func _bridge_gaps(areas: Array[Dictionary]) -> Array[Dictionary]:
	var out := areas.duplicate()
	var waters: Array[Dictionary] = []
	for a: Dictionary in areas:
		if WATER.has(a["kind"]):
			waters.append(a)
	for i in waters.size():
		for j in range(i + 1, waters.size()):
			if waters[i]["kind"] != waters[j]["kind"]:
				continue
			var ra := _bbox(waters[i]["poly"])
			var rb := _bbox(waters[j]["poly"])
			var gap := Rect2()
			# side by side along x, overlapping in z
			var oz0 := maxf(ra.position.y, rb.position.y)
			var oz1 := minf(ra.end.y, rb.end.y)
			var ox0 := maxf(ra.position.x, rb.position.x)
			var ox1 := minf(ra.end.x, rb.end.x)
			if oz1 - oz0 > 0.5 and ox0 > ox1 and ox0 - ox1 < 6.0:
				gap = Rect2(ox1 - 0.05, oz0, ox0 - ox1 + 0.1, oz1 - oz0)
			elif ox1 - ox0 > 0.5 and oz0 > oz1 and oz0 - oz1 < 6.0:
				gap = Rect2(ox0, oz1 - 0.05, ox1 - ox0, oz0 - oz1 + 0.1)
			if gap.size.x > 0.0:
				var poly := PackedVector2Array([gap.position, Vector2(gap.end.x, gap.position.y), gap.end, Vector2(gap.position.x, gap.end.y)])
				out.append({"kind": waters[i]["kind"], "poly": poly, "label": "under the bridge"})
	return out


static func _bbox(poly: PackedVector2Array) -> Rect2:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in poly:
		lo = lo.min(p)
		hi = hi.max(p)
	return Rect2(lo, hi - lo)


## Rasterises the areas into control maps at 2 px per metre: layer index per pixel (painter's order), the
## carve depth (deepest at 1.6 m inside the water's edge, zero at the edge so the bank cells stay level), and
## wetness up to 1.5 m outside the water. Returns {"w", "h", "ppm", "layer": PackedByteArray, "carve":
## PackedFloat32Array, "wet": PackedFloat32Array, "splat_a": ImageTexture, "splat_b": ImageTexture}.
static func _paint(areas: Array[Dictionary], layers: Array[String], rect: Rect2) -> Dictionary:
	var ppm := 2.0
	var w := clampi(ceili(rect.size.x * ppm), 4, 2048)
	var h := clampi(ceili(rect.size.y * ppm), 4, 2048)
	var sx := rect.size.x / w
	var sz := rect.size.y / h
	var idx := PackedByteArray()
	idx.resize(w * h)
	var water_carve := PackedFloat32Array()
	water_carve.resize(w * h)
	for a: Dictionary in areas:
		var l := String(KIND_LAYER.get(a["kind"], ""))
		var li := layers.find(l)
		var wk: Dictionary = WATER.get(a["kind"], {})
		if li < 0 and wk.is_empty():
			continue
		var poly: PackedVector2Array = a["poly"]
		var bb := _bbox(poly)
		var x0 := clampi(floori((bb.position.x - rect.position.x) / sx), 0, w - 1)
		var x1 := clampi(ceili((bb.end.x - rect.position.x) / sx), 0, w - 1)
		var z0 := clampi(floori((bb.position.y - rect.position.y) / sz), 0, h - 1)
		var z1 := clampi(ceili((bb.end.y - rect.position.y) / sz), 0, h - 1)
		for z in range(z0, z1 + 1):
			for x in range(x0, x1 + 1):
				var c := rect.position + Vector2((x + 0.5) * sx, (z + 0.5) * sz)
				if Geometry2D.is_point_in_polygon(c, poly):
					var i := z * w + x
					if li >= 0:
						idx[i] = li
					if not wk.is_empty():
						water_carve[i] = maxf(water_carve[i], float(wk["carve"]))
	# distance inside / outside the water (chamfer, in metres)
	var inside := _distance(water_carve, w, h, true, sx)
	var outside := _distance(water_carve, w, h, false, sx)
	var carve := PackedFloat32Array()
	carve.resize(w * h)
	var wet := PackedFloat32Array()
	wet.resize(w * h)
	for i in w * h:
		if water_carve[i] > 0.0:
			var k := clampf(inside[i] / 1.6, 0.0, 1.0)
			carve[i] = water_carve[i] * k * k * (3.0 - 2.0 * k) / CARVE_MAX
			wet[i] = 1.0
		else:
			wet[i] = clampf(1.0 - outside[i] / 1.5, 0.0, 1.0) * 0.85
	# soft layer weights: one-hot, then a small blur (the shader's noise warp and height blend do the rest)
	var weights: Array[PackedFloat32Array] = []
	for l in MAX_LAYERS:
		var ch := PackedFloat32Array()
		ch.resize(w * h)
		if l < layers.size():
			for i in w * h:
				if idx[i] == l:
					ch[i] = 1.0
			ch = _blur(ch, w, h, 1)
		weights.append(ch)
	var ba := PackedByteArray()
	ba.resize(w * h * 4)
	var bb := PackedByteArray()
	bb.resize(w * h * 4)
	var w0 := weights[0]
	var w1 := weights[1]
	var w2 := weights[2]
	var w3 := weights[3]
	var w4 := weights[4]
	var w5 := weights[5]
	for i in w * h:
		var o := i * 4
		ba[o] = int(w0[i] * 255.0 + 0.5)
		ba[o + 1] = int(w1[i] * 255.0 + 0.5)
		ba[o + 2] = int(w2[i] * 255.0 + 0.5)
		ba[o + 3] = int(w3[i] * 255.0 + 0.5)
		bb[o] = int(w4[i] * 255.0 + 0.5)
		bb[o + 1] = int(w5[i] * 255.0 + 0.5)
		bb[o + 2] = int(clampf(carve[i], 0.0, 1.0) * 255.0 + 0.5)
		bb[o + 3] = int(clampf(wet[i], 0.0, 1.0) * 255.0 + 0.5)
	var ia := Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, ba)
	var ib := Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, bb)
	return {"w": w, "h": h, "ppm": ppm, "layer": idx, "carve": carve, "wet": wet,
		"splat_a": ImageTexture.create_from_image(ia), "splat_b": ImageTexture.create_from_image(ib)}


## Two-pass chamfer distance (metres) to the nearest pixel outside (`inside` true) or inside the water.
static func _distance(water: PackedFloat32Array, w: int, h: int, inside: bool, px_m: float) -> PackedFloat32Array:
	var d := PackedFloat32Array()
	d.resize(w * h)
	var big := 1e6
	for i in w * h:
		var wet := water[i] > 0.0
		d[i] = big if wet == inside else 0.0
	var a := px_m
	var b := px_m * 1.4142
	for z in h:
		for x in w:
			var i := z * w + x
			if d[i] == 0.0:
				continue
			var v := d[i]
			if x > 0:
				v = minf(v, d[i - 1] + a)
			if z > 0:
				v = minf(v, d[i - w] + a)
				if x > 0:
					v = minf(v, d[i - w - 1] + b)
				if x < w - 1:
					v = minf(v, d[i - w + 1] + b)
			d[i] = v
	for z in range(h - 1, -1, -1):
		for x in range(w - 1, -1, -1):
			var i := z * w + x
			if d[i] == 0.0:
				continue
			var v := d[i]
			if x < w - 1:
				v = minf(v, d[i + 1] + a)
			if z < h - 1:
				v = minf(v, d[i + w] + a)
				if x < w - 1:
					v = minf(v, d[i + w + 1] + b)
				if x > 0:
					v = minf(v, d[i + w - 1] + b)
			d[i] = v
	return d


static func _blur(src: PackedFloat32Array, w: int, h: int, r: int) -> PackedFloat32Array:
	var tmp := PackedFloat32Array()
	tmp.resize(w * h)
	var out := PackedFloat32Array()
	out.resize(w * h)
	var n := float(2 * r + 1)
	for z in h:
		for x in w:
			var s := 0.0
			for k in range(-r, r + 1):
				s += src[z * w + clampi(x + k, 0, w - 1)]
			tmp[z * w + x] = s / n
	for z in h:
		for x in w:
			var s := 0.0
			for k in range(-r, r + 1):
				s += tmp[clampi(z + k, 0, h - 1) * w + x]
			out[z * w + x] = s / n
	return out


static func _texture(path: String) -> Texture2D:
	if not _tex.has(path):
		_tex[path] = load(path) as Texture2D if ResourceLoader.exists(path) else null
	return _tex[path]


## The ground mesh: a grid (0.5 m on Medium and up, 1 m on Low) so river beds can be carved in the vertex
## shader, with the ground material.
static func _ground_mesh(rect: Rect2, layers: Array[String], maps: Dictionary, params: Dictionary) -> MeshInstance3D:
	var mat := ShaderMaterial.new()
	mat.shader = load(SHADER) as Shader
	mat.set_shader_parameter(&"splat_a", maps["splat_a"])
	mat.set_shader_parameter(&"splat_b", maps["splat_b"])
	mat.set_shader_parameter(&"rect_origin", rect.position)
	mat.set_shader_parameter(&"rect_size", rect.size)
	mat.set_shader_parameter(&"layer_count", layers.size())
	mat.set_shader_parameter(&"carve_max", CARVE_MAX)
	mat.set_shader_parameter(&"anti_tile", tier != "low")
	mat.set_shader_parameter(&"caustics", 0.0 if tier == "low" else 1.0)
	var tiles := [2.0, 2.0, 2.0, 2.0, 2.0, 2.0]
	var tints := [1.0, 1.0, 1.0, 1.0, 1.0, 1.0]
	for i in layers.size():
		var s: Dictionary = SETS[layers[i]]
		var files: Array = s["files"]
		var dir := PH + String(s["dir"]) + "/"
		mat.set_shader_parameter(StringName("l%d_albedo" % i), _texture(dir + String(files[0])))
		mat.set_shader_parameter(StringName("l%d_normal" % i), _texture(dir + String(files[1])))
		mat.set_shader_parameter(StringName("l%d_arm" % i), _texture(dir + String(files[2])))
		tiles[i] = float(s["tile_m"])
		tints[i] = float(s["tint"])
	mat.set_shader_parameter(&"tiles_a", Vector4(tiles[0], tiles[1], tiles[2], tiles[3]))
	mat.set_shader_parameter(&"tiles_b", Vector2(tiles[4], tiles[5]))
	mat.set_shader_parameter(&"tints_a", Vector4(tints[0], tints[1], tints[2], tints[3]))
	mat.set_shader_parameter(&"tints_b", Vector2(tints[4], tints[5]))
	var grid: Dictionary = params.get("grid", {})
	mat.set_shader_parameter(&"grid_type", int(grid.get("type", 0)))
	mat.set_shader_parameter(&"cell_m", float(grid.get("cell_m", 1.524)))
	mat.set_shader_parameter(&"grid_origin", grid.get("origin", Vector2.ZERO))
	var gc := Color(0.05, 0.04, 0.06, 0.38 if bool(grid.get("visible", true)) else 0.0)
	mat.set_shader_parameter(&"grid_color", gc)
	var spacing := 1.0 if tier == "low" else 0.5
	var nx := clampi(ceili(rect.size.x / spacing), 1, 1000)
	var nz := clampi(ceili(rect.size.y / spacing), 1, 1000)
	var plane := PlaneMesh.new()
	plane.size = rect.size
	plane.subdivide_width = nx - 1
	plane.subdivide_depth = nz - 1
	var mi := MeshInstance3D.new()
	mi.name = "Ground"
	mi.mesh = plane
	mi.material_override = mat
	mi.position = Vector3(rect.get_center().x, 0.0, rect.get_center().y)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# the carved beds reach below the plane: keep the mesh from being culled when only the bed is in view
	mi.extra_cull_margin = CARVE_MAX
	return mi


## Grass, flowers, undergrowth and pebbles over the ground, from the painted layers (MultiMesh scatters).
static func _cover(areas: Array[Dictionary], layers: Array[String], maps: Dictionary, rect: Rect2, params: Dictionary) -> Node3D:
	var root := Node3D.new()
	root.name = "Cover"
	var rng := RandomNumberGenerator.new()
	rng.seed = int(params.get("seed", 1234))
	var density := clampf(float(params.get("density", 1.0)), 0.0, 2.0)
	var w: int = maps["w"]
	var h: int = maps["h"]
	var idx: PackedByteArray = maps["layer"]
	var carve: PackedFloat32Array = maps["carve"]
	var wet: PackedFloat32Array = maps["wet"]
	var tall := bool(params.get("tall_grass", true))
	var cover := bool(params.get("cover", true))
	var sets := {"field": [], "under": [], "sapling": [], "short": [], "flower": [], "pebble": [], "fern": []}
	if tall:
		for a: Dictionary in areas:
			var kind := String(a["kind"])
			if kind != "tall_grass" and kind != "undergrowth":
				continue
			var poly: PackedVector2Array = a["poly"]
			var bb := _bbox(poly)
			var per := 7.0 if kind == "tall_grass" else 2.2   # dense clumps, several deep: a gnome vanishes
			var n := int(bb.size.x * bb.size.y * per * density)
			for i in n:
				var p := Vector2(rng.randf_range(bb.position.x, bb.end.x), rng.randf_range(bb.position.y, bb.end.y))
				if not Geometry2D.is_point_in_polygon(p, poly) or _water_at(p, rect, w, h, carve):
					continue
				if kind == "tall_grass":
					(sets["field"] as Array).append(Vector3(p.x, 0.0, p.y))
				else:
					(sets["under"] as Array).append(Vector3(p.x, 0.0, p.y))
					if rng.randf() < 0.025:   # saplings are 0.1 M-triangle models: a few go a long way
						(sets["sapling"] as Array).append(Vector3(p.x, 0.0, p.y))
					if rng.randf() < 0.35:
						(sets["field"] as Array).append(Vector3(p.x, 0.0, p.y))
	if cover:
		var n := int(rect.size.x * rect.size.y * 3.2 * density)
		var grassy := ["grass", "meadow", "forest_floor", "forest_ground"]
		var stony := ["path", "road", "gravel", "riverbank", "rock"]
		for i in n:
			var p := Vector2(rng.randf_range(rect.position.x, rect.end.x), rng.randf_range(rect.position.y, rect.end.y))
			var px := clampi(int((p.x - rect.position.x) / rect.size.x * w), 0, w - 1)
			var pz := clampi(int((p.y - rect.position.y) / rect.size.y * h), 0, h - 1)
			var pi := pz * w + px
			if carve[pi] > 0.0:
				continue
			var l := layers[idx[pi]] if idx[pi] < layers.size() else ""
			var at := Vector3(p.x, 0.0, p.y)
			if grassy.has(l):
				(sets["short"] as Array).append(at)
				var r := rng.randf()
				if r < 0.05 and l != "forest_floor":
					(sets["flower"] as Array).append(at)
				elif r < 0.07 and (l == "forest_floor" or l == "forest_ground" or wet[pi] > 0.3):
					(sets["fern"] as Array).append(at)
			elif stony.has(l) and rng.randf() < 0.35:
				(sets["pebble"] as Array).append(at)
			elif l == "mud" and rng.randf() < 0.12:
				(sets["short"] as Array).append(at)
	var plan := [["field_grass", "field", {"height_m": [0.95, 1.45], "aspect": 0.8, "chunk_m": 12.0}],
		["undergrowth_plant", "under", {"chunk_m": 12.0}],
		["sapling", "sapling", {"chunk_m": 16.0}],
		["ground_grass", "short", {"chunk_m": 10.0}],
		["flower_clump", "flower", {"chunk_m": 14.0}],
		["fern", "fern", {"chunk_m": 14.0}],
		["pebble", "pebble", {"chunk_m": 12.0}]]
	for e: Array in plan:
		var pts: Array = sets[e[1]]
		var sp: Dictionary = (e[2] as Dictionary).duplicate()
		sp["seed"] = rng.randi()
		var kind := String(e[0])
		if kind == "field_grass" and not EnvLibrary.has(kind):
			kind = "grass_clump"
		var mmi := EnvLibrary.scatter(kind, pts, sp)
		if mmi != null:
			mmi.name = String(e[1]).capitalize()
			root.add_child(mmi)
	return root


static func _water_at(p: Vector2, rect: Rect2, w: int, h: int, carve: PackedFloat32Array) -> bool:
	var px := clampi(int((p.x - rect.position.x) / rect.size.x * w), 0, w - 1)
	var pz := clampi(int((p.y - rect.position.y) / rect.size.y * h), 0, h - 1)
	return carve[pz * w + px] > 0.0


## How many instances the cover of a built ground draws (tests and the perf overlay).
static func cover_count(ground: Node3D) -> int:
	var c := ground.get_node_or_null("Cover")
	if c == null:
		return 0
	var n := 0
	for k in c.get_children():
		n += EnvLibrary.scatter_count(k as MultiMeshInstance3D)
	return n


static func set_tier(name: String) -> void:
	tier = name
