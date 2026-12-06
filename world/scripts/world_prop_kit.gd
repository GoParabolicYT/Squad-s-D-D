class_name WorldPropKit
extends RefCounted
## The data-driven prop kit (world/PROP_KIT.md, world/data/prop_kit.schema.json): builders that turn
## {"kind": ..., params} into instanced parts (unit primitives with a colour and a surface) plus effects
## (fire, smoke, lights, signs, spinning windmill sails). Runs on worker threads: it only produces numbers.
##
## Every builder stands on the ground: place() samples the footprint's corners, puts the floor just above
## the highest one and adds a foundation that reaches 2 m below the lowest, so nothing floats on a slope.
## Surfaces (the building shader's INSTANCE_CUSTOM.a): see the S_* constants.

const S_PLASTER := 0
const S_STONE := 1
const S_ROOF := 2
const S_WOOD := 3
const S_GLOW := 4
const S_METAL := 5
const S_RUBBLE := 6
const S_THATCH := 7
const S_GLASS := 8
const S_CLOTH := 9

const KINDS := ["tower", "keep", "house", "hall", "tavern", "wall_segment", "gate", "ruin_wall", "broken_column", "statue", "obelisk",
	"shrine", "altar", "standing_stones", "monolith", "camp", "bonfire", "well", "cart", "dock", "ship", "ship_wreck", "cave_mouth",
	"bridge", "crystal_cluster", "portal_ring", "great_tree", "banner_pole", "grave_field", "windmill", "lighthouse"]


## Where parts and effects go while a site is being built (site-local metres; y is absolute height).
class Out:
	extends RefCounted
	var data: WorldData
	var sx := 0.0  # site centre, world metres
	var sz := 0.0
	var batches := {}
	var fx: Array = []
	var doors: Array = []  # Vector3 site-local: villagers walk between these
	var frame := Transform3D()
	var low := 0.0  # lowest ground under the current prop's footprint, relative to its floor
	var lights := 0
	var emitters := 0
	var max_lights := 10
	var max_emitters := 14
	## Detailed models from the shared environment library (EnvLibrary) to scatter over the site on the main
	## thread: [{"kind", "params", "points": [Vector3 site-local, on the ground]}], one group per kind+params.
	var env: Array = []
	var _env_at := {}

	func ground(lx: float, lz: float) -> float:
		return data.height_at(sx + lx, sz + lz)

	## Asks for an EnvLibrary model of `kind` standing at site-local `at` (its foot on the ground). Only for
	## kinds WorldSites.env_have says this PC has; otherwise the caller builds a stylised stand-in instead.
	func env_put(kind: String, at: Vector3, params: Dictionary = {}) -> void:
		var key := kind + "|" + JSON.stringify(params, "", true)
		if not _env_at.has(key):
			_env_at[key] = env.size()
			env.append({"kind": kind, "params": params, "points": []})
		((env[int(_env_at[key])] as Dictionary)["points"] as Array).append(at)

	## Starts a prop at site-local (lx, lz) facing yaw, with a footprint of half-extents (hx, hz).
	func place(lx: float, lz: float, yaw: float, hx: float, hz: float, lift: float = 0.15) -> void:
		var lo := data.lowest_under(sx + lx, sz + lz, hx, hz, yaw)
		var hi := data.highest_under(sx + lx, sz + lz, hx, hz, yaw)
		frame = Transform3D(Basis(Vector3.UP, yaw), Vector3(lx, hi + lift, lz))
		low = lo - (hi + lift)

	## Like place() but the frame sits on the lowest corner (rubble, stones that may sink into the slope).
	func place_low(lx: float, lz: float, yaw: float, hx: float, hz: float) -> void:
		var lo := data.lowest_under(sx + lx, sz + lz, hx, hz, yaw)
		frame = Transform3D(Basis(Vector3.UP, yaw), Vector3(lx, lo, lz))
		low = 0.0

	func part(kind: String, xf: Transform3D, c: Color, surface: int) -> void:
		var t := frame * xf
		WorldCellBuilder.push(batches, kind, t.basis, t.origin, Color(c.r, c.g, c.b, float(surface) / 10.0 + 0.001))

	## A primitive of `size` metres with its base centre at `pos` (prop frame), turned by yaw (and tilt).
	func prim(kind: String, size: Vector3, pos: Vector3, c: Color, surface: int, yaw: float = 0.0, tilt: Vector3 = Vector3.ZERO) -> void:
		var b := Basis(Vector3.UP, yaw)
		if tilt != Vector3.ZERO:
			b = Basis.from_euler(tilt) * b
		part(kind, Transform3D(b * Basis.from_scale(size), pos), c, surface)

	func box(size: Vector3, pos: Vector3, c: Color, surface: int, yaw: float = 0.0) -> void:
		prim("box", size, pos, c, surface, yaw)

	## The foundation under the current prop: from 2 m below its lowest ground up to its floor.
	func footing(hx: float, hz: float, c: Color) -> void:
		var depth := -low + 2.0
		box(Vector3(hx * 2.0 + 0.3, depth, hz * 2.0 + 0.3), Vector3(0, low - 2.0, 0), c, S_STONE)

	func add_fx(d: Dictionary) -> void:
		var kind := String(d.get("fx", ""))
		if kind == "light":
			if lights >= max_lights:
				return
			lights += 1
		if kind in ["fire", "smoke", "embers"]:
			if emitters >= max_emitters:
				return
			emitters += 1
		if d.has("pos"):
			d["pos"] = frame * (d["pos"] as Vector3)
		if d.has("basis"):
			d["basis"] = frame.basis * (d["basis"] as Basis)
		fx.append(d)

	func door(local: Vector3) -> void:
		doors.append(frame * local)


# ------------------------------------------------------------------------------------------------ params

static func f(p: Dictionary, key: String, default: float) -> float:
	return float(p.get(key, default))


static func col(p: Dictionary, key: String, default: Color) -> Color:
	var v: Variant = p.get(key)
	if v is String:
		return Color.html(String(v))
	if v is Color:
		return v
	return default


## Building colours of a region style block (region_styles.json "building"), as Colors.
static func palette(style: Dictionary) -> Dictionary:
	var b: Dictionary = style.get("building", {})
	var out := {}
	for k: String in ["wall", "stone", "roof", "roof_alt", "trim", "banner", "accent"]:
		out[k] = Color.html(String(b.get(k, "#888888")))
	out["roof_shape"] = String(b.get("roof_shape", "gable"))
	return out


## Builds one prop at site-local (lx, lz). `pal` is a palette(); p holds the prop's params (PROP_KIT.md).
static func build(o: Out, kind: String, p: Dictionary, lx: float, lz: float, pal: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(p.get("seed", hash(Vector2(lx, lz))))
	var yaw := deg_to_rad(f(p, "rot_deg", 0.0))
	var s := f(p, "scale", 1.0)
	match kind:
		"tower":
			_tower(o, p, rng, pal, lx, lz, yaw, s)
		"keep":
			_keep(o, p, rng, pal, lx, lz, yaw, s)
		"house":
			_house(o, p, rng, pal, lx, lz, yaw, s, false)
		"hall":
			_hall(o, p, rng, pal, lx, lz, yaw, s)
		"tavern":
			_tavern(o, p, rng, pal, lx, lz, yaw, s)
		"wall_segment":
			_wall_segment(o, p, rng, pal, lx, lz, yaw, s)
		"gate":
			_gate(o, p, rng, pal, lx, lz, yaw, s)
		"ruin_wall":
			_ruin_wall(o, p, rng, pal, lx, lz, yaw, s)
		"broken_column":
			_broken_column(o, p, rng, pal, lx, lz, yaw, s)
		"statue":
			_statue(o, p, rng, pal, lx, lz, yaw, s)
		"obelisk":
			_obelisk(o, p, rng, pal, lx, lz, yaw, s)
		"shrine":
			_shrine(o, p, rng, pal, lx, lz, yaw, s)
		"altar":
			_altar(o, p, rng, pal, lx, lz, yaw, s)
		"standing_stones":
			_standing_stones(o, p, rng, pal, lx, lz, yaw, s)
		"monolith":
			_monolith(o, p, rng, pal, lx, lz, yaw, s)
		"camp":
			_camp(o, p, rng, pal, lx, lz, yaw, s)
		"bonfire":
			_bonfire(o, p, rng, pal, lx, lz, yaw, s)
		"well":
			_well(o, p, rng, pal, lx, lz, yaw, s)
		"cart":
			_cart(o, p, rng, pal, lx, lz, yaw, s)
		"dock":
			_dock(o, p, rng, pal, lx, lz, yaw, s)
		"ship":
			_ship(o, p, rng, pal, lx, lz, yaw, s, false)
		"ship_wreck":
			_ship(o, p, rng, pal, lx, lz, yaw, s, true)
		"cave_mouth":
			_cave_mouth(o, p, rng, pal, lx, lz, yaw, s)
		"bridge":
			_bridge(o, p, rng, pal, lx, lz, yaw, s)
		"crystal_cluster":
			_crystals(o, p, rng, pal, lx, lz, yaw, s)
		"portal_ring":
			_portal_ring(o, p, rng, pal, lx, lz, yaw, s)
		"great_tree":
			_great_tree(o, p, rng, pal, lx, lz, yaw, s)
		"banner_pole":
			_banner_pole(o, p, rng, pal, lx, lz, yaw, s)
		"grave_field":
			_grave_field(o, p, rng, pal, lx, lz, yaw, s)
		"windmill":
			_windmill(o, p, rng, pal, lx, lz, yaw, s)
		"lighthouse":
			_lighthouse(o, p, rng, pal, lx, lz, yaw, s)
		_:
			WorldCampKit.build(o, kind, p, rng, pal, lx, lz, yaw, s)


# ------------------------------------------------------------------------------------------------ pieces

static func _roof(o: Out, shape: String, w: float, d: float, y: float, h: float, c: Color, yaw: float = 0.0) -> void:
	match shape:
		"cone", "spire":
			o.prim("pyr" if shape == "cone" else "spire", Vector3(w * 1.12, h * (1.6 if shape == "spire" else 1.15), d * 1.12), Vector3(0, y, 0), c, S_ROOF, yaw)
		_:
			o.prim("prism", Vector3(w + 0.6, h, d + 0.5), Vector3(0, y, 0), c, S_ROOF, yaw)


static func _crenels(o: Out, w: float, d: float, y: float, c: Color, size: float = 0.7) -> void:
	var n := maxi(2, int(w / (size * 2.0)))
	for i in n:
		var x := -w * 0.5 + (i + 0.5) * w / n
		o.box(Vector3(size, size, 0.5), Vector3(x, y, d * 0.5 - 0.25), c, S_STONE)
		o.box(Vector3(size, size, 0.5), Vector3(x, y, -d * 0.5 + 0.25), c, S_STONE)
	var m := maxi(1, int(d / (size * 2.0)))
	for i in m:
		var z := -d * 0.5 + (i + 0.5) * d / m
		o.box(Vector3(0.5, size, size), Vector3(w * 0.5 - 0.25, y, z), c, S_STONE)
		o.box(Vector3(0.5, size, size), Vector3(-w * 0.5 + 0.25, y, z), c, S_STONE)


static func _round_crenels(o: Out, r: float, y: float, c: Color) -> void:
	var n := maxi(6, int(TAU * r / 1.4))
	for i in n:
		var a := TAU * i / n
		o.box(Vector3(0.7, 0.8, 0.45), Vector3(cos(a) * (r - 0.2), y, sin(a) * (r - 0.2)), c, S_STONE, -a + PI * 0.5)


static func _window_slits(o: Out, r: float, y0: float, y1: float, glow: Color, rng: RandomNumberGenerator) -> void:
	var y := y0
	while y < y1:
		var a := rng.randf() * TAU
		o.prim("box", Vector3(0.35, 0.9, 0.2), Vector3(cos(a) * (r + 0.02), y, sin(a) * (r + 0.02)), glow, S_GLASS, -a + PI * 0.5)
		y += rng.randf_range(3.0, 5.0)


static func _tower(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var h := f(p, "height", 18.0) * s
	var r := f(p, "radius", 3.5) * s
	var stone := col(p, "color", pal["stone"])
	var roof := col(p, "accent", pal["roof"])
	o.place(lx, lz, yaw, r, r)
	o.prim("cyl", Vector3(r * 2.0 + 0.4, -o.low + 2.0, r * 2.0 + 0.4), Vector3(0, o.low - 2.0, 0), stone * 0.85, S_STONE)
	o.prim("cyl", Vector3(r * 2.0, h, r * 2.0), Vector3.ZERO, stone, S_STONE)
	o.prim("cyl", Vector3(r * 2.0 + 0.6, 0.5, r * 2.0 + 0.6), Vector3(0, h, 0), stone * 0.9, S_STONE)
	_window_slits(o, r, 3.0, h - 2.0, Color(0.1, 0.1, 0.14), rng)
	var shape := String(p.get("roof", pal.get("roof_shape", "cone")))
	if shape == "flat":
		_round_crenels(o, r + 0.3, h + 0.5, stone)
	else:
		o.prim("spire" if shape == "spire" else "cone", Vector3(r * 2.4, r * (2.6 if shape == "spire" else 1.8), r * 2.4), Vector3(0, h + 0.5, 0), roof, S_ROOF)
		o.prim("cyl", Vector3(0.1, 2.0, 0.1), Vector3(0, h + 0.5 + r * (2.6 if shape == "spire" else 1.8), 0), Color(0.3, 0.25, 0.2), S_METAL)
		o.add_fx({"fx": "flag", "pos": Vector3(0.05, h + 1.6 + r * (2.6 if shape == "spire" else 1.8), 0), "size": 1.4 * s, "color": col(p, "banner", pal["banner"])})
	o.box(Vector3(1.4, 2.4, 0.3), Vector3(0, 0, r - 0.05), Color(0.28, 0.18, 0.1), S_WOOD)
	o.door(Vector3(0, 0, r + 1.5))


static func _keep(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var w := f(p, "width", 16.0) * s
	var h := f(p, "height", 20.0) * s
	var stone := col(p, "color", pal["stone"])
	var roof := col(p, "accent", pal["roof"])
	o.place(lx, lz, yaw, w * 0.5 + 2.0, w * 0.5 + 2.0)
	o.footing(w * 0.5, w * 0.5, stone * 0.8)
	o.box(Vector3(w, h, w), Vector3.ZERO, stone, S_STONE)
	o.box(Vector3(w + 0.8, 0.6, w + 0.8), Vector3(0, h, 0), stone * 0.9, S_STONE)
	_crenels(o, w + 0.8, w + 0.8, h + 0.6, stone)
	o.prim("pyr", Vector3(w * 0.7, h * 0.45, w * 0.7), Vector3(0, h + 0.6, 0), roof, S_ROOF)
	for cx: float in [-1.0, 1.0]:
		for cz: float in [-1.0, 1.0]:
			var tp := Vector3(cx * w * 0.5, 0, cz * w * 0.5)
			o.prim("cyl", Vector3(4.0 * s, h + 5.0 * s, 4.0 * s), tp, stone * 0.95, S_STONE)
			o.prim("cone", Vector3(5.0 * s, 6.0 * s, 5.0 * s), tp + Vector3(0, h + 5.0 * s, 0), roof, S_ROOF)
	for i in 8:
		var side := i % 4
		var a := side * PI * 0.5
		var y := rng.randf_range(4.0, h - 3.0)
		var off := rng.randf_range(-w * 0.3, w * 0.3)
		var pos := Basis(Vector3.UP, a) * Vector3(off, y, w * 0.5 + 0.05)
		o.prim("box", Vector3(1.0, 1.6, 0.2), pos, Color(1.0, 0.72, 0.4), S_GLASS, a)
	o.box(Vector3(3.0, 4.5, 0.4), Vector3(0, 0, w * 0.5 + 0.05), Color(0.3, 0.2, 0.1), S_WOOD)
	o.prim("arch", Vector3(3.6, 3.6, 0.8), Vector3(0, 3.2, w * 0.5 + 0.2), stone * 0.9, S_STONE)
	o.add_fx({"fx": "flag", "pos": Vector3(0, h + 0.6 + h * 0.45 + 0.2, 0), "size": 2.2 * s, "color": col(p, "banner", pal["banner"]), "pole": 4.0 * s})
	o.door(Vector3(0, 0, w * 0.5 + 3.0))


static func _house(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float, quiet: bool) -> void:
	var w := f(p, "width", rng.randf_range(6.0, 9.0)) * s
	var d := f(p, "depth", rng.randf_range(5.0, 7.0)) * s
	var stories := int(f(p, "stories", 1.0 + float(rng.randf() < 0.35)))
	var wall_h := 3.2 * stories * s
	var wall := col(p, "color", pal["wall"])
	wall = wall * rng.randf_range(0.9, 1.06)
	var roof := col(p, "accent", pal["roof"] if rng.randf() < 0.65 else pal["roof_alt"])
	var trim: Color = pal["trim"]
	var shape := String(p.get("roof", "gable" if pal.get("roof_shape", "gable") != "spire" else "gable"))
	o.place(lx, lz, yaw, w * 0.5, d * 0.5)
	o.footing(w * 0.5, d * 0.5, pal["stone"] as Color)
	var surface := S_PLASTER if rng.randf() < 0.6 else S_STONE
	o.box(Vector3(w, wall_h, d), Vector3.ZERO, wall, surface)
	if surface == S_PLASTER and rng.randf() < 0.6:
		# half-timbering: dark beams at the corners and along the floor line
		for cx: float in [-0.5, 0.5]:
			for cz: float in [-0.5, 0.5]:
				o.box(Vector3(0.3, wall_h, 0.3), Vector3(cx * w, 0, cz * d), trim, S_WOOD)
		o.box(Vector3(w + 0.05, 0.25, d + 0.05), Vector3(0, wall_h * 0.5, 0), trim, S_WOOD)
	var roof_h := rng.randf_range(2.6, 3.6) * s
	if shape == "cone" and w < 7.5 * s:
		_roof(o, "cone", w, d, wall_h, roof_h * 1.2, roof)
	else:
		o.prim("prism", Vector3(w + 0.7, roof_h, d + 0.6), Vector3(0, wall_h, 0), roof, S_THATCH if pal.get("roof_shape") == "thatch" else S_ROOF)
	if rng.randf() < 0.7:
		var cx := rng.randf_range(-w * 0.3, w * 0.3)
		o.box(Vector3(0.8, roof_h + 1.0, 0.8), Vector3(cx, wall_h, d * 0.15), pal["stone"] as Color, S_STONE)
		if not quiet and rng.randf() < 0.25:
			o.add_fx({"fx": "smoke", "pos": Vector3(cx, wall_h + roof_h + 1.2, d * 0.15), "size": 1.0})
	o.box(Vector3(1.1, 2.1, 0.15), Vector3(0, 0, d * 0.5 + 0.02), Color(0.32, 0.2, 0.11), S_WOOD)
	for i in 2 * stories:
		var side := -1.0 if i % 2 == 0 else 1.0
		var y := 1.1 + float(i / 2) * 3.2 * s
		o.box(Vector3(0.8, 0.9, 0.12), Vector3(side * w * 0.3, y, d * 0.5 + 0.03), Color(0.85, 0.65, 0.4), S_GLASS)
		o.box(Vector3(0.12, 0.9, 0.8), Vector3(side * w * 0.5 + side * 0.03, y, 0), Color(0.85, 0.65, 0.4), S_GLASS)
	o.door(Vector3(0, 0, d * 0.5 + 1.2))


static func _hall(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var w := f(p, "width", 26.0) * s
	var d := f(p, "depth", 11.0) * s
	var h := 5.0 * s
	var wood := col(p, "color", Color(0.45, 0.3, 0.18))
	var roof := col(p, "accent", pal["roof"])
	o.place(lx, lz, yaw, w * 0.5, d * 0.5)
	o.footing(w * 0.5, d * 0.5, pal["stone"] as Color)
	o.box(Vector3(w, h, d), Vector3.ZERO, wood, S_WOOD)
	o.prim("prism", Vector3(w + 1.4, 7.0 * s, d + 1.6), Vector3(0, h, 0), roof, S_ROOF, PI * 0.5 * 0.0)
	for gx: float in [-0.5, 0.5]:
		o.prim("box", Vector3(0.5, 3.5 * s, 0.5), Vector3(gx * (w + 1.0), h + 5.5 * s, 0), pal["trim"] as Color, S_WOOD, 0.0, Vector3(0, 0, 0.5 * gx))
	o.box(Vector3(2.6, 3.4, 0.25), Vector3(0, 0, d * 0.5 + 0.02), Color(0.3, 0.18, 0.1), S_WOOD)
	for i in 6:
		var x := -w * 0.4 + i * w * 0.16
		o.box(Vector3(1.0, 1.4, 0.12), Vector3(x, 1.8, d * 0.5 + 0.03), Color(1.0, 0.7, 0.4), S_GLASS)
	for side: float in [-1.0, 1.0]:
		o.add_fx({"fx": "flag", "pos": Vector3(side * 2.2, 3.6, d * 0.5 + 0.5), "size": 1.2, "color": col(p, "banner", pal["banner"]), "pole": 0.0, "hang": true})
		o.add_fx({"fx": "light", "pos": Vector3(side * 2.0, 2.8, d * 0.5 + 0.8), "color": Color(1.0, 0.7, 0.4), "energy": 1.2, "range": 7.0, "flicker": true})
		o.box(Vector3(0.25, 0.4, 0.25), Vector3(side * 2.0, 2.6, d * 0.5 + 0.6), Color(1.0, 0.65, 0.3), S_GLOW)
	o.door(Vector3(0, 0, d * 0.5 + 2.5))


static func _tavern(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var q := p.duplicate()
	q["width"] = 12.0
	q["depth"] = 8.0
	q["stories"] = 2.0
	_house(o, q, rng, pal, lx, lz, yaw, s, false)
	var w := 12.0 * s
	var d := 8.0 * s
	# the sign: a post with an arm and a hanging board (its text is a Label3D)
	var sp := Vector3(w * 0.5 + 1.5, 0, d * 0.5 + 1.5)
	o.box(Vector3(0.25, 4.2, 0.25), sp + Vector3(0, o.low - 0.5, 0), Color(0.3, 0.2, 0.12), S_WOOD)
	o.box(Vector3(1.6, 0.18, 0.18), sp + Vector3(-0.7, 3.8, 0), Color(0.3, 0.2, 0.12), S_WOOD)
	o.box(Vector3(1.3, 0.8, 0.08), sp + Vector3(-0.9, 2.85, 0), col(p, "accent", Color(0.55, 0.15, 0.12)), S_WOOD)
	var text := String(p.get("sign", "Tavern"))
	o.add_fx({"fx": "label", "pos": sp + Vector3(-0.9, 3.25, 0.06), "text": text, "size": 0.18})
	o.add_fx({"fx": "label", "pos": sp + Vector3(-0.9, 3.25, -0.06), "text": text, "size": 0.18, "flip": true})
	for i in 3:
		var bp := Vector3(-w * 0.5 + 1.0 + i * 0.9, 0, d * 0.5 + 1.0)
		o.prim("cyl", Vector3(0.7, 1.0, 0.7), bp + Vector3(0, o.low - 0.1, 0), Color(0.42, 0.28, 0.15), S_WOOD)
	o.add_fx({"fx": "light", "pos": Vector3(0, 2.7, d * 0.5 + 0.9), "color": Color(1.0, 0.66, 0.35), "energy": 1.6, "range": 9.0, "flicker": true})
	o.box(Vector3(0.3, 0.45, 0.3), Vector3(0, 2.5, d * 0.5 + 0.5), Color(1.0, 0.65, 0.3), S_GLOW)


static func _wall_segment(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var length := f(p, "length", 12.0)
	var h := f(p, "height", 8.0) * s
	var t := f(p, "thickness", 3.0) * s
	var stone := col(p, "color", pal["stone"])
	o.place(lx, lz, yaw, length * 0.5, t * 0.5, 0.0)
	o.box(Vector3(length + 0.05, h - o.low + 2.0, t), Vector3(0, o.low - 2.0, 0), stone, S_STONE)
	var n := maxi(1, int(length / 1.6))
	for i in n:
		var x := -length * 0.5 + (i + 0.5) * length / n
		o.box(Vector3(0.8, 0.9, 0.5), Vector3(x, h, t * 0.5 - 0.25), stone, S_STONE)
		o.box(Vector3(0.8, 0.9, 0.5), Vector3(x, h, -t * 0.5 + 0.25), stone, S_STONE)
	o.box(Vector3(length + 0.1, 0.35, t + 0.3), Vector3(0, h - 0.35, 0), stone * 0.88, S_STONE)


static func _gate(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var w := f(p, "width", 14.0) * s
	var h := f(p, "height", 10.0) * s
	var stone := col(p, "color", pal["stone"])
	var burned := bool(p.get("burned", false))
	o.place(lx, lz, yaw, w * 0.5 + 3.0, 4.0)
	o.footing(w * 0.5 + 3.0, 4.0, stone * 0.8)
	o.box(Vector3(w, h, 6.0 * s), Vector3.ZERO, stone, S_STONE)
	_crenels(o, w, 6.0 * s, h, stone)
	o.box(Vector3(4.6 * s, 6.0 * s, 6.4 * s), Vector3(0, 0, 0), Color(0.05, 0.04, 0.04), S_RUBBLE)
	o.prim("arch", Vector3(5.6 * s, 5.6 * s, 6.6 * s), Vector3(0, 5.6 * s * 0.5 + 0.8, 0), stone * 0.9, S_STONE)
	if not burned:
		o.box(Vector3(4.2 * s, 5.4 * s, 0.3), Vector3(0, 0, 3.0 * s), Color(0.35, 0.22, 0.12), S_WOOD)
	for side: float in [-1.0, 1.0]:
		var tp := Vector3(side * (w * 0.5 + 1.0), 0, 0)
		o.prim("cyl", Vector3(7.0 * s, h + 4.0 * s, 7.0 * s), tp, stone * 0.95, S_STONE)
		if burned:
			_round_crenels(o, 3.6 * s, h + 4.0 * s, stone * 0.6)
			o.add_fx({"fx": "smoke", "pos": tp + Vector3(0, h + 4.5 * s, 0), "size": 3.0})
		else:
			o.prim("cone", Vector3(8.0 * s, 6.0 * s, 8.0 * s), tp + Vector3(0, h + 4.0 * s, 0), pal["roof"] as Color, S_ROOF)
			o.add_fx({"fx": "flag", "pos": tp + Vector3(0, h + 10.2 * s, 0), "size": 1.5 * s, "color": pal["banner"], "pole": 2.0})
		o.add_fx({"fx": "light", "pos": tp + Vector3(0, 3.0, 4.2 * s), "color": Color(1.0, 0.6, 0.3), "energy": 1.3, "range": 8.0, "flicker": true})
		o.box(Vector3(0.3, 0.6, 0.3), tp + Vector3(0, 2.6, 3.7 * s), Color(1.0, 0.6, 0.25), S_GLOW)
	if burned:
		o.add_fx({"fx": "embers", "pos": Vector3(0, 1.0, 3.0), "size": 2.0})
		for i in 6:
			o.prim("box", Vector3(rng.randf_range(0.6, 1.4), rng.randf_range(0.4, 0.9), rng.randf_range(0.6, 1.4)), Vector3(rng.randf_range(-6, 6), o.low * 0.0 - 0.2, rng.randf_range(4.0, 9.0)), Color(0.1, 0.09, 0.08), S_RUBBLE, rng.randf() * TAU)


static func _ruin_wall(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var length := f(p, "length", 10.0) * s
	var h := f(p, "height", 6.0) * s
	var stone := col(p, "color", pal["stone"])
	o.place_low(lx, lz, yaw, length * 0.5, 1.2)
	var n := maxi(3, int(length / 1.4))
	for i in n:
		var x := -length * 0.5 + (i + 0.5) * length / n
		var hh := h * clampf(1.0 - absf(float(i) / n - 0.4) * 1.6 + rng.randf_range(-0.3, 0.2), 0.12, 1.0)
		o.box(Vector3(length / n + 0.05, hh + 1.5, 1.6 * s), Vector3(x, -1.5, 0), stone * rng.randf_range(0.85, 1.05), S_STONE)
	for i in int(f(p, "count", 6.0)):
		var r := rng.randf_range(0.5, 1.2) * s
		o.prim("box", Vector3(r, r * 0.7, r * 1.2), Vector3(rng.randf_range(-length * 0.6, length * 0.6), -0.25 * r, rng.randf_range(1.2, 4.0) * (1.0 if rng.randf() < 0.5 else -1.0)), stone * 0.9, S_RUBBLE, rng.randf() * TAU, Vector3(rng.randf() * 0.3, 0, rng.randf() * 0.3))


static func _broken_column(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var h := f(p, "height", 6.0) * s * rng.randf_range(0.4, 1.0)
	var stone := col(p, "color", Color(0.82, 0.8, 0.74))
	o.place(lx, lz, yaw, 1.0 * s, 1.0 * s, 0.0)
	o.box(Vector3(2.0 * s, 0.6 - o.low + 1.0, 2.0 * s), Vector3(0, o.low - 1.0, 0), stone * 0.9, S_STONE)
	o.prim("cyl", Vector3(1.3 * s, h, 1.3 * s), Vector3(0, 0.6, 0), stone, S_STONE)
	o.prim("cyl", Vector3(1.32 * s, 0.6, 1.32 * s), Vector3(0, 0.6 + h - 0.3, 0), stone * 0.9, S_RUBBLE, 0.0, Vector3(0.2, 0, 0.1))
	var fallen := rng.randf_range(2.0, 4.0) * s
	o.prim("cyl", Vector3(1.2 * s, fallen, 1.2 * s), Vector3(rng.randf_range(2.0, 3.0) * s, 0.3, 0), stone * 0.95, S_STONE, rng.randf() * TAU, Vector3(0, 0, PI * 0.5))


static func _statue(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var stone := col(p, "color", Color(0.75, 0.74, 0.7))
	var k := s * f(p, "height", 4.0) / 4.0
	o.place(lx, lz, yaw, 1.4 * k, 1.4 * k)
	o.footing(1.4 * k, 1.4 * k, stone * 0.8)
	o.box(Vector3(2.8 * k, 1.2 * k, 2.8 * k), Vector3.ZERO, stone * 0.85, S_STONE)
	o.prim("cyl", Vector3(0.9 * k, 1.4 * k, 0.9 * k), Vector3(0, 1.2 * k, 0), stone, S_PLASTER)
	o.prim("cone", Vector3(1.4 * k, 1.6 * k, 1.0 * k), Vector3(0, 1.2 * k, 0), stone, S_PLASTER)
	o.box(Vector3(1.1 * k, 1.3 * k, 0.6 * k), Vector3(0, 2.5 * k, 0), stone, S_PLASTER)
	o.prim("sphere", Vector3(0.55 * k, 0.6 * k, 0.55 * k), Vector3(0, 3.8 * k, 0), stone, S_PLASTER)
	o.prim("box", Vector3(0.12 * k, 1.8 * k, 0.12 * k), Vector3(0.7 * k, 2.4 * k, 0.3 * k), col(p, "accent", stone), S_METAL, 0.0, Vector3(0, 0, -0.3))


static func _obelisk(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var h := f(p, "height", 9.0) * s
	var stone := col(p, "color", Color(0.3, 0.29, 0.32))
	o.place(lx, lz, yaw, 1.4 * s, 1.4 * s)
	o.footing(1.4 * s, 1.4 * s, stone)
	o.box(Vector3(2.6 * s, 0.6, 2.6 * s), Vector3.ZERO, stone * 0.9, S_STONE)
	o.prim("box", Vector3(1.4 * s, h, 1.4 * s), Vector3(0, 0.6, 0), stone, S_RUBBLE)
	o.prim("pyr", Vector3(1.4 * s, 1.2 * s, 1.4 * s), Vector3(0, 0.6 + h, 0), col(p, "accent", Color(0.85, 0.65, 0.3)), S_METAL)
	if p.has("glow"):
		o.box(Vector3(0.25, h * 0.7, 1.45 * s), Vector3(0, 1.5, 0), col(p, "glow", Color(0.5, 0.8, 1.0)), S_GLOW)


static func _shrine(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var stone := col(p, "color", pal["stone"])
	o.place(lx, lz, yaw, 2.5 * s, 2.5 * s)
	o.footing(2.5 * s, 2.5 * s, stone * 0.8)
	o.box(Vector3(5.0 * s, 0.5, 5.0 * s), Vector3.ZERO, stone * 0.9, S_STONE)
	for cx: float in [-1.0, 1.0]:
		for cz: float in [-1.0, 1.0]:
			o.prim("cyl", Vector3(0.4, 3.2 * s, 0.4), Vector3(cx * 2.0 * s, 0.5, cz * 2.0 * s), stone, S_STONE)
	o.prim("pyr", Vector3(5.6 * s, 2.0 * s, 5.6 * s), Vector3(0, 0.5 + 3.2 * s, 0), col(p, "accent", pal["roof"]), S_ROOF)
	o.box(Vector3(1.2, 1.0, 0.8), Vector3(0, 0.5, 0), stone, S_STONE)
	var glow := col(p, "glow", Color(1.0, 0.85, 0.5))
	o.prim("sphere", Vector3(0.5, 0.5, 0.5), Vector3(0, 1.6, 0), glow, S_GLOW)
	o.add_fx({"fx": "light", "pos": Vector3(0, 2.0, 0), "color": glow, "energy": 1.4, "range": 8.0, "flicker": false})


static func _altar(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var stone := col(p, "color", Color(0.55, 0.53, 0.5))
	o.place(lx, lz, yaw, 1.6 * s, 1.0 * s)
	o.footing(1.6 * s, 1.0 * s, stone * 0.8)
	o.box(Vector3(3.2 * s, 1.1 * s, 2.0 * s), Vector3.ZERO, stone, S_STONE)
	o.box(Vector3(3.5 * s, 0.25, 2.3 * s), Vector3(0, 1.1 * s, 0), stone * 0.9, S_STONE)
	var glow := col(p, "glow", Color(1.0, 0.75, 0.4))
	for i in int(f(p, "count", 5.0)):
		var cp := Vector3(rng.randf_range(-1.3, 1.3) * s, 1.35 * s, rng.randf_range(-0.8, 0.8) * s)
		o.prim("cyl", Vector3(0.12, rng.randf_range(0.2, 0.45), 0.12), cp, Color(0.95, 0.92, 0.8), S_PLASTER)
		o.prim("sphere", Vector3(0.08, 0.14, 0.08), cp + Vector3(0, 0.45, 0), glow, S_GLOW)
	o.add_fx({"fx": "light", "pos": Vector3(0, 2.0 * s, 0), "color": glow, "energy": 1.0, "range": 6.0, "flicker": true})


static func _standing_stones(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var n := int(f(p, "count", 9.0))
	var r := f(p, "radius", 9.0) * s
	var stone := col(p, "color", Color(0.5, 0.5, 0.52))
	o.place_low(lx, lz, yaw, 0.5, 0.5)
	var base := o.frame
	for i in n:
		var a := TAU * i / n
		var px := cos(a) * r
		var pz := sin(a) * r
		var g := o.data.lowest_under(o.sx + base.origin.x + px, o.sz + base.origin.z + pz, 1.0, 1.0, 0.0) - base.origin.y
		var h := rng.randf_range(3.0, 5.0) * s
		o.prim("box", Vector3(1.4 * s, h + 1.5, 0.8 * s), Vector3(px, g - 1.5, pz), stone * rng.randf_range(0.85, 1.1), S_RUBBLE, -a + PI * 0.5, Vector3(rng.randf_range(-0.06, 0.06), 0, rng.randf_range(-0.06, 0.06)))
	if p.has("glow"):
		o.add_fx({"fx": "light", "pos": Vector3(0, 1.5, 0), "color": col(p, "glow", Color(0.5, 0.8, 1.0)), "energy": 1.5, "range": r * 1.2, "flicker": false})


static func _monolith(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var h := f(p, "height", 12.0) * s
	var stone := col(p, "color", Color(0.12, 0.11, 0.14))
	o.place_low(lx, lz, yaw, 2.0 * s, 1.0 * s)
	o.prim("box", Vector3(3.6 * s, h + 2.0, 1.8 * s), Vector3(0, -2.0, 0), stone, S_RUBBLE, 0.0, Vector3(0.03, 0, 0.02))
	var glow := col(p, "glow", Color(0.45, 0.7, 1.0))
	for i in 4:
		o.box(Vector3(0.9 * s, 0.25, 1.85 * s), Vector3(rng.randf_range(-0.8, 0.8) * s, h * (0.25 + 0.15 * i), 0), glow, S_GLOW)
	o.add_fx({"fx": "light", "pos": Vector3(0, h * 0.5, 2.0 * s), "color": glow, "energy": 1.5, "range": 12.0, "flicker": false})


static func _camp(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var n := int(f(p, "count", 4.0))
	var r := f(p, "radius", 6.0) * s
	var cloth := col(p, "color", Color(0.72, 0.62, 0.45))
	o.place_low(lx, lz, yaw, 1.0, 1.0)
	var base := o.frame
	_fire_pit(o, rng, 1.0, Vector3.ZERO)
	for i in n:
		var a := TAU * i / n + rng.randf() * 0.4
		var px := cos(a) * r
		var pz := sin(a) * r
		var g := o.data.lowest_under(o.sx + base.origin.x + px, o.sz + base.origin.z + pz, 1.6, 1.6, 0.0) - base.origin.y
		o.prim("tent", Vector3(3.2 * s, 2.6 * s, 3.2 * s), Vector3(px, g - 0.1, pz), cloth * rng.randf_range(0.8, 1.1), S_CLOTH, rng.randf() * TAU)
		o.prim("cyl", Vector3(0.5, 0.5, 2.2), Vector3(cos(a) * r * 0.45, -0.15, sin(a) * r * 0.45), Color(0.35, 0.22, 0.12), S_WOOD, -a, Vector3(PI * 0.5, 0, 0))


static func _fire_pit(o: Out, rng: RandomNumberGenerator, size: float, at: Vector3) -> void:
	for i in 8:
		var a := TAU * i / 8.0
		o.prim("sphere", Vector3(0.45, 0.35, 0.45) * size, at + Vector3(cos(a) * 0.9 * size, -0.1, sin(a) * 0.9 * size), Color(0.45, 0.43, 0.4), S_RUBBLE)
	for i in 3:
		o.prim("cyl", Vector3(0.22, 1.3, 0.22) * size, at + Vector3(0, 0.0, 0), Color(0.25, 0.15, 0.08), S_WOOD, TAU * i / 3.0, Vector3(1.2, 0, 0))
	o.prim("sphere", Vector3(0.7, 0.25, 0.7) * size, at + Vector3(0, -0.05, 0), Color(1.0, 0.45, 0.12), S_GLOW)
	o.add_fx({"fx": "fire", "pos": at + Vector3(0, 0.2, 0), "size": size})
	o.add_fx({"fx": "light", "pos": at + Vector3(0, 1.2 * size, 0), "color": Color(1.0, 0.55, 0.22), "energy": 2.2 * size, "range": 10.0 * size, "flicker": true})


static func _bonfire(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	o.place_low(lx, lz, yaw, 1.5 * s, 1.5 * s)
	_fire_pit(o, rng, 1.8 * s, Vector3.ZERO)
	o.add_fx({"fx": "smoke", "pos": Vector3(0, 3.0 * s, 0), "size": 2.0 * s})


static func _well(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var stone := col(p, "color", pal["stone"])
	o.place(lx, lz, yaw, 1.4 * s, 1.4 * s, 0.0)
	o.prim("cyl", Vector3(2.6 * s, 1.0 - o.low + 1.0, 2.6 * s), Vector3(0, o.low - 1.0, 0), stone, S_STONE)
	o.prim("cyl", Vector3(2.0 * s, 0.1, 2.0 * s), Vector3(0, 0.95, 0), Color(0.08, 0.15, 0.2), S_GLASS)
	for side: float in [-1.0, 1.0]:
		o.box(Vector3(0.2, 2.4 * s, 0.2), Vector3(side * 1.1 * s, 0.5, 0), Color(0.35, 0.22, 0.12), S_WOOD)
	o.box(Vector3(2.6 * s, 0.15, 0.15), Vector3(0, 2.6 * s, 0), Color(0.35, 0.22, 0.12), S_WOOD)
	o.prim("prism", Vector3(2.0 * s, 0.9 * s, 3.0 * s), Vector3(0, 2.8 * s, 0), col(p, "accent", pal["roof"]), S_ROOF, PI * 0.5)
	o.prim("cyl", Vector3(0.45, 0.5, 0.45), Vector3(0, 1.4, 0), Color(0.4, 0.27, 0.15), S_WOOD)


static func _cart(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var wood := col(p, "color", Color(0.45, 0.3, 0.16))
	o.place(lx, lz, yaw, 1.6 * s, 1.0 * s, 0.0)
	o.box(Vector3(3.0 * s, 0.25, 1.6 * s), Vector3(0, 0.75 * s, 0), wood, S_WOOD)
	for side: float in [-1.0, 1.0]:
		o.box(Vector3(3.0 * s, 0.6 * s, 0.1), Vector3(0, 1.0 * s, side * 0.8 * s), wood * 0.9, S_WOOD)
		o.prim("cyl", Vector3(1.3 * s, 0.15, 1.3 * s), Vector3(0.4 * s, 0.65 * s, side * 0.9 * s), wood * 0.7, S_WOOD, 0.0, Vector3(PI * 0.5, 0, 0))
	o.box(Vector3(2.2 * s, 0.12, 0.12), Vector3(-2.5 * s, 0.6 * s, 0.4 * s), wood, S_WOOD)
	o.box(Vector3(2.2 * s, 0.12, 0.12), Vector3(-2.5 * s, 0.6 * s, -0.4 * s), wood, S_WOOD)
	if rng.randf() < 0.6:
		o.prim("sphere", Vector3(1.8, 0.9, 1.2) * s, Vector3(0.2, 1.0 * s, 0), col(p, "accent", Color(0.85, 0.7, 0.35)), S_THATCH)


static func _dock(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var length := f(p, "length", 40.0) * s
	var wood := col(p, "color", Color(0.42, 0.29, 0.17))
	var deck_y := 1.4
	o.frame = Transform3D(Basis(Vector3.UP, yaw), Vector3(lx, maxf(o.ground(lx, lz), 0.0), lz))
	var start := o.frame.origin.y
	var top := maxf(start, 0.0) + 0.3 if start > 0.5 else deck_y
	o.frame.origin.y = 0.0
	o.box(Vector3(4.0 * s, 0.35, length), Vector3(0, top, -length * 0.5), wood, S_WOOD)
	var n := int(length / 5.0)
	for i in n + 1:
		var z := -float(i) * length / maxf(1.0, n)
		for side: float in [-1.0, 1.0]:
			var world := o.frame * Vector3(side * 1.8 * s, 0, z)
			var g := minf(o.data.height_at(o.sx + world.x, o.sz + world.z), 0.0)
			o.prim("cyl", Vector3(0.4, top - g + 1.5, 0.4), Vector3(side * 1.8 * s, g - 1.5, z), wood * 0.8, S_WOOD)
	o.add_fx({"fx": "light", "pos": Vector3(1.6, top + 2.2, -length), "color": Color(1.0, 0.7, 0.4), "energy": 1.0, "range": 7.0, "flicker": true})
	o.box(Vector3(0.15, 2.3, 0.15), Vector3(1.7, top, -length), Color(0.2, 0.15, 0.1), S_WOOD)
	o.box(Vector3(0.3, 0.4, 0.3), Vector3(1.7, top + 2.1, -length), Color(1.0, 0.65, 0.3), S_GLOW)


static func _ship(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float, wreck: bool) -> void:
	var length := f(p, "length", 26.0) * s
	var hullc := col(p, "color", Color(0.38, 0.24, 0.13))
	var sail := col(p, "accent", Color(0.93, 0.89, 0.8))
	var tilt := Vector3.ZERO
	var base_y := -0.9 * s
	if wreck:
		tilt = Vector3(rng.randf_range(-0.15, 0.15), 0, rng.randf_range(0.25, 0.45))
		base_y = maxf(o.ground(lx, lz), -2.0) - 1.6 * s
	o.frame = Transform3D(Basis(Vector3.UP, yaw) * Basis.from_euler(tilt), Vector3(lx, base_y, lz))
	o.prim("hull", Vector3(length * 0.34, length * 0.3, length), Vector3.ZERO, hullc, S_WOOD)
	o.box(Vector3(length * 0.2, 0.4, length * 0.25), Vector3(0, length * 0.28 * 0.3 / 0.3 * 0.3 + length * 0.05, length * 0.3), hullc * 0.8, S_WOOD)
	var masts := 2 if length > 18.0 else 1
	for m in masts:
		var z := -length * 0.18 + m * length * 0.36
		var mh := length * (0.85 if m == 0 else 0.7)
		if wreck and m == 1:
			o.prim("cyl", Vector3(0.45, mh * 0.4, 0.45), Vector3(0, length * 0.08, z), hullc * 0.6, S_WOOD)
			continue
		o.prim("cyl", Vector3(0.5 * s, mh, 0.5 * s), Vector3(0, length * 0.08, z), hullc * 0.7, S_WOOD)
		if not wreck:
			o.prim("sail", Vector3(length * 0.42, mh * 0.55, length * 0.42), Vector3(0, length * 0.08 + mh * 0.3, z - 0.3), sail, S_CLOTH)
			o.box(Vector3(length * 0.45, 0.25, 0.25), Vector3(0, length * 0.08 + mh * 0.86, z - 0.3), hullc * 0.7, S_WOOD)
			if m == 0:
				o.add_fx({"fx": "flag", "pos": Vector3(0, length * 0.08 + mh, z), "size": 1.6 * s, "color": col(p, "banner", pal["banner"]), "pole": 0.0})
		else:
			o.prim("sail", Vector3(length * 0.3, mh * 0.3, length * 0.3), Vector3(0, length * 0.08 + mh * 0.5, z - 0.3), sail * 0.7, S_CLOTH, 0.4)


static func _cave_mouth(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var r := f(p, "radius", 6.0) * s
	var rock := col(p, "color", Color(0.45, 0.43, 0.4))
	o.place_low(lx, lz, yaw, r, r * 0.6)
	o.box(Vector3(r * 1.3, r * 1.1, r * 0.8), Vector3(0, -0.5, -r * 0.2), Color(0.02, 0.02, 0.025), S_RUBBLE)
	var n := int(f(p, "count", 14.0))
	for i in n:
		var a := PI * (float(i) / (n - 1))
		var rr := r * rng.randf_range(0.75, 0.95)
		var pos := Vector3(cos(a) * rr, sin(a) * rr * 1.1 - 1.0, rng.randf_range(-0.3, 0.6) * r * 0.3)
		var k := r * rng.randf_range(0.35, 0.55)
		o.prim("boulder", Vector3(k, k, k), pos, rock * rng.randf_range(0.8, 1.1), 0, rng.randf() * TAU)


static func _bridge(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var length := f(p, "length", 30.0)
	var w := f(p, "width", 5.0) * s
	var stone := col(p, "color", pal["stone"])
	var a := Vector3(lx, 0, lz) + Basis(Vector3.UP, yaw) * Vector3(0, 0, -length * 0.5)
	var b := Vector3(lx, 0, lz) + Basis(Vector3.UP, yaw) * Vector3(0, 0, length * 0.5)
	var ya := o.ground(a.x, a.z)
	var yb := o.ground(b.x, b.z)
	var deck := maxf(ya, yb) + 0.4
	o.frame = Transform3D(Basis(Vector3.UP, yaw), Vector3(lx, deck, lz))
	o.box(Vector3(w, 0.8, length + 2.0), Vector3(0, -0.8, 0), stone, S_STONE)
	for side: float in [-1.0, 1.0]:
		o.box(Vector3(0.4, 1.0, length + 2.0), Vector3(side * (w * 0.5 - 0.2), 0, 0), stone * 0.9, S_STONE)
	var piers := maxi(1, int(length / 12.0))
	for i in piers + 1:
		var z := -length * 0.5 + i * length / piers
		var wp := o.frame * Vector3(0, 0, z)
		var g := o.data.lowest_under(o.sx + wp.x, o.sz + wp.z, w * 0.5, 1.0, yaw) - deck
		o.box(Vector3(w * 0.8, -g + 1.2, 2.0), Vector3(0, g - 2.0, z), stone * 0.85, S_STONE)


static func _crystals(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var n := int(f(p, "count", 6.0))
	var r := f(p, "radius", 5.0) * s
	var glow := col(p, "glow", col(p, "color", Color(0.62, 0.32, 1.0)))
	o.place_low(lx, lz, yaw, 0.5, 0.5)
	var base := o.frame
	for i in n:
		var a := rng.randf() * TAU
		var d := r * sqrt(rng.randf())
		var px := cos(a) * d
		var pz := sin(a) * d
		var g := o.data.lowest_under(o.sx + base.origin.x + px, o.sz + base.origin.z + pz, 0.5, 0.5, 0.0) - base.origin.y
		var h := rng.randf_range(2.0, 6.0) * s
		WorldCellBuilder.push(o.batches, "crystal", base.basis * Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(Vector3(h * 0.7, h, h * 0.7)), base * Vector3(px, g - 0.3, pz), Color(glow.r, glow.g, glow.b, rng.randf_range(0.7, 1.0)))
	if n > 0:
		o.add_fx({"fx": "light", "pos": Vector3(0, 2.5 * s, 0), "color": glow, "energy": 1.8, "range": r * 2.5, "flicker": false})


static func _portal_ring(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var r := f(p, "radius", 4.0) * s
	var glow := col(p, "glow", Color(0.6, 0.35, 1.0))
	var stone := col(p, "color", pal["stone"])
	o.place(lx, lz, yaw, r * 0.6, 1.2)
	o.footing(r * 0.6, 1.2, stone)
	o.box(Vector3(r * 1.2, 0.8, 2.4), Vector3.ZERO, stone, S_STONE)
	WorldCellBuilder.push(o.batches, "ring", o.frame.basis * Basis.from_scale(Vector3(r * 2.0, r * 2.0, r * 2.0)), o.frame * Vector3(0, 0.6, 0), Color(glow.r, glow.g, glow.b, 1.0))
	o.prim("box", Vector3(r * 1.5, r * 1.5, 0.05), Vector3(0, 0.6 + r * 0.25, 0), glow * 0.7, S_GLOW)
	o.add_fx({"fx": "light", "pos": Vector3(0, r + 0.6, 1.5), "color": glow, "energy": 2.0, "range": r * 4.0, "flicker": false})


static func _great_tree(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var h := f(p, "height", 34.0) * s
	var leaf := col(p, "color", Color(0.3, 0.55, 0.22))
	o.place_low(lx, lz, yaw, h * 0.08, h * 0.08)
	WorldCellBuilder.push(o.batches, "broadleaf", o.frame.basis * Basis.from_scale(Vector3(h * 1.1, h, h * 1.1)), o.frame * Vector3(0, -1.0, 0), Color(leaf.r, leaf.g, leaf.b, 0.0))
	for i in 6:
		var a := TAU * i / 6.0 + rng.randf() * 0.4
		o.prim("cyl", Vector3(h * 0.03, h * 0.18, h * 0.03), Vector3(cos(a) * h * 0.05, -0.6, sin(a) * h * 0.05), Color(0.3, 0.2, 0.12), S_WOOD, -a, Vector3(0, 0, 0.9))
	if p.has("glow"):
		o.add_fx({"fx": "light", "pos": Vector3(0, h * 0.4, 0), "color": col(p, "glow", Color(0.6, 1.0, 0.6)), "energy": 1.5, "range": h, "flicker": false})


static func _banner_pole(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var h := f(p, "height", 7.0) * s
	o.place_low(lx, lz, yaw, 0.2, 0.2)
	o.prim("cyl", Vector3(0.22, h + 1.0, 0.22), Vector3(0, -1.0, 0), Color(0.3, 0.2, 0.12), S_WOOD)
	o.prim("sphere", Vector3(0.35, 0.35, 0.35), Vector3(0, h, 0), Color(0.85, 0.65, 0.3), S_METAL)
	o.add_fx({"fx": "flag", "pos": Vector3(0.1, h - 0.3, 0), "size": 1.6 * s, "color": col(p, "color", pal["banner"]), "pole": 0.0})


static func _grave_field(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var n := int(f(p, "count", 16.0))
	var r := f(p, "radius", 10.0) * s
	var stone := col(p, "color", Color(0.55, 0.55, 0.56))
	o.place_low(lx, lz, yaw, 0.5, 0.5)
	var base := o.frame
	var cols := maxi(2, int(sqrt(float(n))))
	for i in n:
		var px := (float(i % cols) / (cols - 1) - 0.5) * r * 1.6 + rng.randf_range(-0.3, 0.3)
		var pz := (float(i / cols) / maxf(1.0, n / cols) - 0.5) * r * 1.6
		var g := o.data.lowest_under(o.sx + base.origin.x + px, o.sz + base.origin.z + pz, 0.5, 0.3, 0.0) - base.origin.y
		var k := rng.randf_range(0.8, 1.2)
		if rng.randf() < 0.25:
			o.box(Vector3(0.18, 1.5 * k + 0.6, 0.18), Vector3(px, g - 0.6, pz), stone, S_STONE)
			o.box(Vector3(0.8 * k, 0.18, 0.18), Vector3(px, g + 0.75 * k, pz), stone, S_STONE)
		else:
			o.prim("box", Vector3(0.7 * k, 1.0 * k + 0.5, 0.2), Vector3(px, g - 0.5, pz), stone * rng.randf_range(0.8, 1.05), S_STONE, rng.randf_range(-0.1, 0.1), Vector3(rng.randf_range(-0.1, 0.1), 0, 0))


static func _windmill(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var h := f(p, "height", 14.0) * s
	var wall := col(p, "color", Color(0.9, 0.86, 0.76))
	var roof := col(p, "accent", Color(0.45, 0.3, 0.2))
	o.place(lx, lz, yaw, 3.2 * s, 3.2 * s)
	o.footing(3.2 * s, 3.2 * s, pal["stone"] as Color)
	o.prim("cone", Vector3(7.0 * s, h * 1.6, 7.0 * s), Vector3.ZERO, wall, S_PLASTER)
	o.prim("cyl", Vector3(4.6 * s, h * 0.1, 4.6 * s), Vector3(0, h * 0.6, 0), wall * 0.95, S_PLASTER)
	o.prim("cone", Vector3(5.2 * s, 3.6 * s, 5.2 * s), Vector3(0, h * 0.68, 0), roof, S_ROOF)
	o.box(Vector3(1.3, 2.2, 0.2), Vector3(0, 0, 3.1 * s), Color(0.32, 0.2, 0.1), S_WOOD)
	o.box(Vector3(0.6, 0.6, 0.2), Vector3(0, h * 0.45, 2.1 * s), Color(0.8, 0.6, 0.35), S_GLASS)
	o.add_fx({"fx": "windmill", "pos": Vector3(0, h * 0.74, 2.7 * s), "basis": Basis(), "size": h * 0.75, "color": Color(0.88, 0.84, 0.74)})
	o.door(Vector3(0, 0, 4.5 * s))


static func _lighthouse(o: Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var h := f(p, "height", 30.0) * s
	var white := col(p, "color", Color(0.93, 0.92, 0.88))
	var red := col(p, "accent", Color(0.72, 0.16, 0.12))
	o.place(lx, lz, yaw, 4.0 * s, 4.0 * s)
	o.footing(4.0 * s, 4.0 * s, pal["stone"] as Color)
	o.prim("cyl", Vector3(9.0 * s, 1.5, 9.0 * s), Vector3.ZERO, pal["stone"] as Color, S_STONE)
	var bands := 5
	for i in bands:
		var y0 := 1.5 + h * float(i) / bands
		var r0 := lerpf(3.4, 2.4, float(i) / bands) * s
		o.prim("cyl", Vector3(r0 * 2.0, h / bands + 0.02, r0 * 2.0), Vector3(0, y0, 0), white if i % 2 == 0 else red, S_PLASTER)
	o.prim("cyl", Vector3(6.4 * s, 0.5, 6.4 * s), Vector3(0, 1.5 + h, 0), Color(0.2, 0.2, 0.22), S_METAL)
	o.prim("cyl", Vector3(3.6 * s, 3.0 * s, 3.6 * s), Vector3(0, 2.0 + h, 0), Color(1.0, 0.9, 0.6), S_GLOW)
	o.prim("cone", Vector3(4.4 * s, 2.6 * s, 4.4 * s), Vector3(0, 2.0 + h + 3.0 * s, 0), red, S_ROOF)
	o.add_fx({"fx": "light", "pos": Vector3(0, 3.5 + h, 0), "color": Color(1.0, 0.88, 0.6), "energy": 6.0, "range": 60.0, "flicker": false})
	o.add_fx({"fx": "beam", "pos": Vector3(0, 3.5 + h, 0), "size": 60.0})
	o.box(Vector3(1.4, 2.4, 0.3), Vector3(0, 1.5, 3.3 * s), Color(0.3, 0.2, 0.1), S_WOOD)
