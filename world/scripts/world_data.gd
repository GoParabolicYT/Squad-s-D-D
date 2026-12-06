class_name WorldData
extends RefCounted
## Everything the overland world knows about Iknoxia, loaded once and read-only afterwards, so any
## WorkerThreadPool task may query it.
##
## World coordinates are metres: x east, z south (the reference map's +y), y up, origin at the map's
## top-left corner. The world is about 1,629 x 1,086 km, so keep positions as float pairs (64-bit), never
## Vector2/Vector3 (32-bit), when they can exceed ~10 km.
##
## height_at() is the exact twin of the terrain shader (world/shaders/terrain.gdshader): a cubic B-spline
## over 16 base texels plus four octaves of a tiling detail noise whose amplitude follows the ruggedness
## map. Both read the same bytes (tools/world/build_world.py "detail"), so a prop placed at height_at()
## sits on the drawn ground.

const DIR := "res://world/"
const MAP_JSON := "res://world/iknoxia.json"
const STREAMING_JSON := "res://world/data/streaming.json"
const STYLES_JSON := "res://world/data/region_styles.json"
const SITES_JSON := "res://world/data/sites.json"
const METRES_PER_MILE := 1609.344

var info: Dictionary = {}  # world/iknoxia.json
var tune: Dictionary = {}  # world/data/streaming.json
var styles: Dictionary = {}  # world/data/region_styles.json
var site_doc: Dictionary = {}  # world/data/sites.json
var error := ""

var m_per_px := 1060.87  # metres per reference-map pixel
var map_w := 1536  # reference / maps size in px
var map_h := 1024
var width_m := 0.0
var depth_m := 0.0
var height_scale := 3600.0

# Base height: hw x hh float16 texels, h_texel metres each (half a map pixel).
var hw := 0
var hh := 0
var h_texel := 0.0
var heights := PackedFloat32Array()
var height_image: Image  # FORMAT_RH, for the GPU (same values as `heights`)

# Detail noise tile: 512 x 512, two channels (smooth, ridged).
const DT := 512
var detail := PackedFloat32Array()
var detail_image: Image  # FORMAT_RGH
var tile_m := 8192.0
var d_period := PackedFloat64Array()
var d_off_x := PackedFloat64Array()
var d_off_z := PackedFloat64Array()
var d_flat := PackedFloat64Array()
var d_rug := PackedFloat64Array()
var d_ridge := PackedFloat64Array()
var coast0 := 0.0
var coast1 := 0.02

# Per-pixel maps (map_w x map_h), RGBA8 unless noted.
var ground := PackedByteArray()  # sea, river, snow, forest
var shape := PackedByteArray()  # mountain, fields, rugged, calm
var accent_a := PackedByteArray()  # lava, crystal, autumn, wet
var accent_b := PackedByteArray()  # ash, farm, frost, sand
var region_ids := PackedByteArray()  # L8: region index + 1, 0 = sea
var tint := PackedByteArray()  # region grass colour (sRGB) and flower density / 2
var regions: Array[Dictionary] = []
var places: Array[Dictionary] = []
var sites: Array[Dictionary] = []  # sites.json entries with "x", "z" (metres) added
var lines: Array[Dictionary] = []  # sites.json lines with "xs", "zs" (PackedFloat64Array) added


## Loads every file. Returns false (and sets `error`) if something is missing.
func load_world() -> bool:
	info = _json(MAP_JSON)
	tune = _json(STREAMING_JSON)
	styles = _json(STYLES_JSON)
	site_doc = _json(SITES_JSON)
	if info.is_empty() or tune.is_empty():
		error = "world data files are missing"
		return false
	var scale: Dictionary = info.get("scale", {})
	m_per_px = METRES_PER_MILE / float(scale.get("px_per_mile", 1.517))
	var size: Array = info.get("size", [1536, 1024])
	map_w = int(size[0])
	map_h = int(size[1])
	width_m = map_w * m_per_px
	depth_m = map_h * m_per_px
	var wt: Dictionary = tune.get("world", {})
	height_scale = float(wt.get("height_scale_m", 3600.0))
	for r: Variant in info.get("regions", []):
		regions.append(r as Dictionary)
	for p: Variant in info.get("places", []):
		places.append(p as Dictionary)
	if not _load_height() or not _load_detail() or not _load_maps():
		return false
	_load_detail_tuning()
	_load_sites()
	return true


# ------------------------------------------------------------------------------------------------ loading

func _json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


## A grid written by build_world.py write_grid(): b"LWB1", u32 w, u32 h, u16 channels, u16 type, zlib data.
func _grid(path: String) -> Dictionary:
	var bytes := FileAccess.get_file_as_bytes(DIR + path)
	if bytes.size() < 16 or bytes.slice(0, 4).get_string_from_ascii() != "LWB1":
		error = "can't read %s" % path
		return {}
	var w := bytes.decode_u32(4)
	var h := bytes.decode_u32(8)
	var c := bytes.decode_u16(12)
	var kind := bytes.decode_u16(14)
	var raw := bytes.slice(16).decompress(w * h * c * (2 if kind == 1 else 1), FileAccess.COMPRESSION_DEFLATE)
	return {"w": w, "h": h, "c": c, "kind": kind, "data": raw}


func _load_height() -> bool:
	var bytes := FileAccess.get_file_as_bytes(DIR + "terrain/iknoxia_height.bin")
	hw = map_w * 2
	hh = map_h * 2
	var raw := bytes.decompress(hw * hh * 2, FileAccess.COMPRESSION_DEFLATE)
	if raw.size() != hw * hh * 2:
		error = "can't read the height field"
		return false
	h_texel = m_per_px * 0.5
	height_image = Image.create_from_data(hw, hh, false, Image.FORMAT_RH, raw)
	var f := height_image.duplicate() as Image
	f.convert(Image.FORMAT_RF)
	heights = f.get_data().to_float32_array()
	return true


func _load_detail() -> bool:
	var g := _grid("terrain/iknoxia_detail.bin")
	if g.is_empty() or int(g["w"]) != DT:
		return false
	detail_image = Image.create_from_data(DT, DT, false, Image.FORMAT_RGH, g["data"] as PackedByteArray)
	var f := detail_image.duplicate() as Image
	f.convert(Image.FORMAT_RGF)
	detail = f.get_data().to_float32_array()
	return true


func _load_maps() -> bool:
	var names := ["ground", "shape", "accent_a", "accent_b", "region_ids", "tint"]
	for n: String in names:
		var g := _grid("terrain/iknoxia_%s.bin" % n)
		if g.is_empty():
			return false
		if int(g["w"]) != map_w or int(g["h"]) != map_h:
			error = "map %s has the wrong size" % n
			return false
		set(n, g["data"])
	return true


func _load_detail_tuning() -> void:
	var d: Dictionary = tune.get("detail", {})
	tile_m = float(d.get("tile_m", 8192.0))
	for v: Variant in d.get("periods_m", []):
		d_period.append(float(v))
	for v: Variant in d.get("offsets", []):
		var a: Array = v
		d_off_x.append(float(a[0]))
		d_off_z.append(float(a[1]))
	for v: Variant in d.get("amp_flat_m", []):
		d_flat.append(float(v))
	for v: Variant in d.get("amp_rugged_m", []):
		d_rug.append(float(v))
	for v: Variant in d.get("ridge_mix", []):
		d_ridge.append(float(v))
	var c: Array = d.get("coast_fade_height", [0.0, 0.02])
	coast0 = float(c[0])
	coast1 = float(c[1])


func _load_sites() -> void:
	for s: Variant in site_doc.get("sites", []):
		var site: Dictionary = (s as Dictionary).duplicate(true)
		var p: Array = site.get("pos_px", [0, 0])
		var px := float(p[0])
		var py := float(p[1])
		if site.get("snap_to_land", false):
			var snapped := _nearest_land(px, py, 40)
			px = snapped[0]
			py = snapped[1]
		site["x"] = px * m_per_px
		site["z"] = py * m_per_px
		sites.append(site)
	for l: Variant in site_doc.get("lines", []):
		var line: Dictionary = (l as Dictionary).duplicate(true)
		var xs := PackedFloat64Array()
		var zs := PackedFloat64Array()
		for q: Variant in line.get("points_px", []):
			var a: Array = q
			xs.append(float(a[0]) * m_per_px)
			zs.append(float(a[1]) * m_per_px)
		line["xs"] = xs
		line["zs"] = zs
		lines.append(line)


func _nearest_land(px: float, py: float, radius: int) -> PackedFloat64Array:
	var best := PackedFloat64Array([px, py])
	var best_d := INF
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var x := int(px) + dx
			var y := int(py) + dy
			if x < 0 or y < 0 or x >= map_w or y >= map_h:
				continue
			var i := (y * map_w + x) * 4
			if ground[i] > 20:
				continue
			var wx := (x + 0.5) * m_per_px
			var wz := (y + 0.5) * m_per_px
			if base_at(wx, wz) < 0.014:
				continue
			var d := float(dx * dx + dy * dy)
			if d < best_d:
				best_d = d
				best = PackedFloat64Array([x + 0.5, y + 0.5])
	return best


# ------------------------------------------------------------------------------------------------ height

## Base height (normalised, 1.0 = the tallest peaks) at world metres: a cubic B-spline over 16 texels.
func base_at(x: float, z: float) -> float:
	var tx := x / h_texel - 0.5
	var tz := z / h_texel - 0.5
	var ix := floori(tx)
	var iz := floori(tz)
	var fx := tx - ix
	var fz := tz - iz
	var ux := 1.0 - fx
	var uz := 1.0 - fz
	var wx0 := ux * ux * ux / 6.0
	var wx1 := (3.0 * fx * fx * fx - 6.0 * fx * fx + 4.0) / 6.0
	var wx2 := (-3.0 * fx * fx * fx + 3.0 * fx * fx + 3.0 * fx + 1.0) / 6.0
	var wx3 := fx * fx * fx / 6.0
	var wz0 := uz * uz * uz / 6.0
	var wz1 := (3.0 * fz * fz * fz - 6.0 * fz * fz + 4.0) / 6.0
	var wz2 := (-3.0 * fz * fz * fz + 3.0 * fz * fz + 3.0 * fz + 1.0) / 6.0
	var wz3 := fz * fz * fz / 6.0
	var c0 := clampi(ix - 1, 0, hw - 1)
	var c1 := clampi(ix, 0, hw - 1)
	var c2 := clampi(ix + 1, 0, hw - 1)
	var c3 := clampi(ix + 2, 0, hw - 1)
	var r0 := clampi(iz - 1, 0, hh - 1) * hw
	var r1 := clampi(iz, 0, hh - 1) * hw
	var r2 := clampi(iz + 1, 0, hh - 1) * hw
	var r3 := clampi(iz + 2, 0, hh - 1) * hw
	var s0 := wx0 * heights[r0 + c0] + wx1 * heights[r0 + c1] + wx2 * heights[r0 + c2] + wx3 * heights[r0 + c3]
	var s1 := wx0 * heights[r1 + c0] + wx1 * heights[r1 + c1] + wx2 * heights[r1 + c2] + wx3 * heights[r1 + c3]
	var s2 := wx0 * heights[r2 + c0] + wx1 * heights[r2 + c1] + wx2 * heights[r2 + c2] + wx3 * heights[r2 + c3]
	var s3 := wx0 * heights[r3 + c0] + wx1 * heights[r3 + c1] + wx2 * heights[r3 + c2] + wx3 * heights[r3 + c3]
	return wz0 * s0 + wz1 * s1 + wz2 * s2 + wz3 * s3


## Terrain height in metres at world (x, z): what the ground shader draws near the camera.
func height_at(x: float, z: float) -> float:
	var b := base_at(x, z)
	return b * height_scale + detail_at(x, z, b)


## The detail part of the height (metres), given the normalised base height there.
func detail_at(x: float, z: float, base: float) -> float:
	var t := clampf((base - coast0) / (coast1 - coast0), 0.0, 1.0)
	var coast := t * t * (3.0 - 2.0 * t)
	if coast <= 0.0:
		return 0.0
	# Ruggedness and calm: bilinear over the shape map (texel centres at +0.5 px).
	var mx := x / m_per_px - 0.5
	var mz := z / m_per_px - 0.5
	var ix := floori(mx)
	var iz := floori(mz)
	var fx := mx - ix
	var fz := mz - iz
	var x0 := clampi(ix, 0, map_w - 1)
	var x1 := clampi(ix + 1, 0, map_w - 1)
	var z0 := clampi(iz, 0, map_h - 1) * map_w
	var z1 := clampi(iz + 1, 0, map_h - 1) * map_w
	var rug := _bil(shape, (z0 + x0) * 4 + 2, (z0 + x1) * 4 + 2, (z1 + x0) * 4 + 2, (z1 + x1) * 4 + 2, fx, fz)
	var calm := _bil(shape, (z0 + x0) * 4 + 3, (z0 + x1) * 4 + 3, (z1 + x0) * 4 + 3, (z1 + x1) * 4 + 3, fx, fz)
	var k := coast * calm
	if k <= 0.0:
		return 0.0
	var sum := 0.0
	for o in d_period.size():
		var su := (x / d_period[o] + d_off_x[o]) * DT
		var sv := (z / d_period[o] + d_off_z[o]) * DT
		var iu := floori(su)
		var iv := floori(sv)
		var fu := su - iu
		var fv := sv - iv
		var u0 := posmod(iu, DT)
		var u1 := posmod(iu + 1, DT)
		var v0 := posmod(iv, DT) * DT
		var v1 := posmod(iv + 1, DT) * DT
		var a := (v0 + u0) * 2
		var b := (v0 + u1) * 2
		var c := (v1 + u0) * 2
		var d := (v1 + u1) * 2
		var sm := lerpf(lerpf(detail[a], detail[b], fu), lerpf(detail[c], detail[d], fu), fv)
		var rd := lerpf(lerpf(detail[a + 1], detail[b + 1], fu), lerpf(detail[c + 1], detail[d + 1], fu), fv)
		var n := lerpf(sm, rd, d_ridge[o] * rug)
		sum += n * lerpf(d_flat[o], d_rug[o], rug)
	return sum * k


func _bil(arr: PackedByteArray, a: int, b: int, c: int, d: int, fx: float, fz: float) -> float:
	var top := lerpf(float(arr[a]), float(arr[b]), fx)
	var bot := lerpf(float(arr[c]), float(arr[d]), fx)
	return lerpf(top, bot, fz) / 255.0


## Steepness (rise over run) by central differences over `step` metres.
func slope_at(x: float, z: float, step: float = 1.5) -> float:
	var dx := height_at(x + step, z) - height_at(x - step, z)
	var dz := height_at(x, z + step) - height_at(x, z - step)
	return sqrt(dx * dx + dz * dz) / (2.0 * step)


## Lowest ground height over a rectangle's corners and centre (for foundations on slopes).
func lowest_under(x: float, z: float, half_x: float, half_z: float, yaw: float) -> float:
	var c := cos(yaw)
	var s := sin(yaw)
	var low := height_at(x, z)
	for k: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		var lx := k.x * half_x
		var lz := k.y * half_z
		low = minf(low, height_at(x + lx * c + lz * s, z - lx * s + lz * c))
	return low


## Highest ground height over a rectangle's corners and centre.
func highest_under(x: float, z: float, half_x: float, half_z: float, yaw: float) -> float:
	var c := cos(yaw)
	var s := sin(yaw)
	var high := height_at(x, z)
	for k: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		var lx := k.x * half_x
		var lz := k.y * half_z
		high = maxf(high, height_at(x + lx * c + lz * s, z - lx * s + lz * c))
	return high


# ------------------------------------------------------------------------------------------------ maps

func _map_index(x: float, z: float) -> int:
	var px := clampi(floori(x / m_per_px), 0, map_w - 1)
	var pz := clampi(floori(z / m_per_px), 0, map_h - 1)
	return pz * map_w + px


## Bilinear RGBA of one of the per-pixel maps ("ground", "shape", "accent_a", "accent_b"), 0..1.
func map_at(map_name: String, x: float, z: float) -> Color:
	var arr: PackedByteArray = get(map_name)
	var mx := x / m_per_px - 0.5
	var mz := z / m_per_px - 0.5
	var ix := floori(mx)
	var iz := floori(mz)
	var fx := mx - ix
	var fz := mz - iz
	var x0 := clampi(ix, 0, map_w - 1)
	var x1 := clampi(ix + 1, 0, map_w - 1)
	var z0 := clampi(iz, 0, map_h - 1) * map_w
	var z1 := clampi(iz + 1, 0, map_h - 1) * map_w
	var out := Color(0, 0, 0, 0)
	for ch in 4:
		out[ch] = _bil(arr, (z0 + x0) * 4 + ch, (z0 + x1) * 4 + ch, (z1 + x0) * 4 + ch, (z1 + x1) * 4 + ch, fx, fz)
	return out


## Sea, river, snow, forest density (0..1).
func ground_at(x: float, z: float) -> Color:
	return map_at("ground", x, z)


## Mountain factor, open fields, ruggedness, calm (0..1).
func biome_at(x: float, z: float) -> Color:
	return map_at("shape", x, z)


## The region id ("aranthor", ...) at world metres, or "" at sea.
func region_at(x: float, z: float) -> String:
	var idx := int(region_ids[_map_index(x, z)])
	if idx <= 0 or idx > regions.size():
		return ""
	return String(regions[idx - 1].get("id", ""))


## The style block for a region (region_styles.json), falling back to the default region.
func style_for(region_id: String) -> Dictionary:
	var all: Dictionary = styles.get("regions", {})
	if all.has(region_id):
		return all[region_id]
	return all.get(String(styles.get("default_region", "greenhaven")), {})


func region_name(region_id: String) -> String:
	for r in regions:
		if String(r.get("id", "")) == region_id:
			return String(r.get("name", region_id))
	return ""


func is_sea(x: float, z: float) -> bool:
	return base_at(x, z) < 0.0 and ground[_map_index(x, z) * 4] > 127


# ------------------------------------------------------------------------------------------------ places

func place(id: String) -> Dictionary:
	for p in places:
		if String(p.get("id", "")) == id:
			return p
	return {}


func site(id: String) -> Dictionary:
	for s in sites:
		if String(s.get("id", "")) == id:
			return s
	return {}


## World metres of a reference-map pixel coordinate (x or y).
func px_to_m(px: float) -> float:
	return px * m_per_px


func m_to_px(m: float) -> float:
	return m / m_per_px


static func m_to_miles(m: float) -> float:
	return m / METRES_PER_MILE


static func miles_to_m(miles: float) -> float:
	return miles * METRES_PER_MILE


## Days of overland travel for a distance at a pace ("slow", "normal", "fast").
func travel_days(metres: float, pace: String = "normal") -> float:
	var t: Dictionary = info.get("travel_miles_per_day", {})
	return m_to_miles(metres) / float(t.get(pace, 24))


# ------------------------------------------------------------------------------------------------ GPU

## The GPU copies of the maps, made from the very bytes height_at() reads. Main thread only.
func make_textures() -> Dictionary:
	var out := {}
	out["height"] = ImageTexture.create_from_image(height_image)
	out["detail"] = ImageTexture.create_from_image(detail_image)
	for n: String in ["ground", "shape", "accent_a", "accent_b", "tint"]:
		var img := Image.create_from_data(map_w, map_h, false, Image.FORMAT_RGBA8, get(n) as PackedByteArray)
		var smooth := img.duplicate() as Image
		smooth.generate_mipmaps()
		out[n] = ImageTexture.create_from_image(img)  # exact (texelFetch)
		out[n + "_smooth"] = ImageTexture.create_from_image(smooth)  # filtered, for shading
	var dsm := detail_image.duplicate() as Image
	dsm.generate_mipmaps()
	out["detail_smooth"] = ImageTexture.create_from_image(dsm)
	return out


## Uniform values shared by the terrain shader and anything else that reproduces height_at().
func shader_constants() -> Dictionary:
	var fades: Array = (tune.get("detail", {}) as Dictionary).get("gpu_fade_m", [])
	var f0 := Vector4(1e9, 1e9, 1e9, 1e9)
	var f1 := Vector4(2e9, 2e9, 2e9, 2e9)
	for i in mini(fades.size(), 4):
		var p: Array = fades[i]
		f0[i] = float(p[0])
		f1[i] = float(p[1])
	return {
		"h_texel": h_texel,
		"height_scale": height_scale,
		"hsize": Vector2(hw, hh),
		"map_size": Vector2(map_w, map_h),
		"tile_m": tile_m,
		"periods": Vector4(d_period[0], d_period[1], d_period[2], d_period[3]),
		"offs_x": Vector4(d_off_x[0], d_off_x[1], d_off_x[2], d_off_x[3]),
		"offs_z": Vector4(d_off_z[0], d_off_z[1], d_off_z[2], d_off_z[3]),
		"amp_flat": Vector4(d_flat[0], d_flat[1], d_flat[2], d_flat[3]),
		"amp_rug": Vector4(d_rug[0], d_rug[1], d_rug[2], d_rug[3]),
		"ridge_mix": Vector4(d_ridge[0], d_ridge[1], d_ridge[2], d_ridge[3]),
		"coast": Vector2(coast0, coast1),
		"fade0": f0,
		"fade1": f1,
	}
