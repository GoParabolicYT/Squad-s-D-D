class_name WorldCampKit
extends RefCounted
## More prop-kit pieces (WorldPropKit.build hands these kinds over): the small things of camps, villages and
## lairs that campaign sites are dressed with (campaign/iknoxia_props.json, PROP_KIT.md). Worker-thread safe;
## site-local metres; every piece stands on the ground (place / place_low) and reaches into it.
##
##   bedroll {sleeper, color}            pack {weapons}                 sack {coins}
##   stain {size, color}                 flowers {count, radius, glow}  tree {type, height, color}
##   rowboat {length, color, afloat}     net_rack {length, fish}        stall {color, accent}
##   bunting {to: [dx, dz], height}      hay_bale {target}              herb_garden {width, depth}
##   signpost                            notice_board                   lantern_post {height}
##   palisade {points: [[dx, dz], ...], height, gate: [index, width]}   watchtower {height, width}
##   crypt_door {width}                  rock_outcrop {width, height, depth}
##   firewood {count}                    barrels {count}

const KINDS := ["bedroll", "pack", "sack", "stain", "flowers", "tree", "rowboat", "net_rack", "stall", "bunting", "hay_bale",
	"herb_garden", "signpost", "notice_board", "lantern_post", "palisade", "watchtower", "crypt_door", "rock_outcrop", "firewood", "barrels"]

const WOOD := Color(0.42, 0.29, 0.17)
const DARK_WOOD := Color(0.3, 0.2, 0.12)
const LEATHER := Color(0.4, 0.27, 0.16)
const CANVAS := Color(0.66, 0.6, 0.48)


static func build(o: WorldPropKit.Out, kind: String, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> bool:
	match kind:
		"bedroll":
			_bedroll(o, p, rng, lx, lz, yaw, s)
		"pack":
			_pack(o, p, rng, lx, lz, yaw, s)
		"sack":
			_sack(o, p, rng, lx, lz, yaw, s)
		"stain":
			o.place_low(lx, lz, yaw, 0.6 * s, 0.6 * s)
			o.prim("cyl", Vector3(1.3, 0.04, 0.8) * WorldPropKit.f(p, "size", 1.0) * s, Vector3(0, -0.01, 0), WorldPropKit.col(p, "color", Color(0.2, 0.05, 0.04)), WorldPropKit.S_RUBBLE)
		"flowers":
			_flowers(o, p, rng, lx, lz, yaw, s)
		"tree":
			_tree(o, p, rng, lx, lz, yaw, s)
		"rowboat":
			_rowboat(o, p, rng, lx, lz, yaw, s)
		"net_rack":
			_net_rack(o, p, rng, lx, lz, yaw, s)
		"stall":
			_stall(o, p, rng, pal, lx, lz, yaw, s)
		"bunting":
			_bunting(o, p, rng, pal, lx, lz, s)
		"hay_bale":
			_hay_bale(o, p, rng, lx, lz, yaw, s)
		"herb_garden":
			_herb_garden(o, p, rng, lx, lz, yaw, s)
		"signpost":
			o.place_low(lx, lz, yaw, 0.2, 0.2)
			o.prim("cyl", Vector3(0.16, 3.2 * s, 0.16), Vector3(0, -0.8, 0), DARK_WOOD, WorldPropKit.S_WOOD)
			o.box(Vector3(1.4, 0.3, 0.06) * s, Vector3(0.45 * s, 1.9 * s, 0), WOOD, WorldPropKit.S_WOOD, 0.15)
			o.box(Vector3(1.3, 0.3, 0.06) * s, Vector3(-0.4 * s, 1.5 * s, 0), WOOD, WorldPropKit.S_WOOD, -0.3)
		"notice_board":
			o.place_low(lx, lz, yaw, 0.9 * s, 0.2)
			for side: float in [-1.0, 1.0]:
				o.prim("cyl", Vector3(0.14, 3.0 * s, 0.14), Vector3(side * 0.8 * s, -0.7, 0), DARK_WOOD, WorldPropKit.S_WOOD)
			o.box(Vector3(1.6, 1.1, 0.08) * s, Vector3(0, 1.0 * s, 0), WOOD, WorldPropKit.S_WOOD)
			o.prim("prism", Vector3(1.9, 0.35, 0.5) * s, Vector3(0, 2.15 * s, 0), DARK_WOOD, WorldPropKit.S_ROOF, PI * 0.5)
			for i: int in 4:
				o.box(Vector3(0.28, 0.36, 0.01) * s, Vector3(rng.randf_range(-0.55, 0.55) * s, rng.randf_range(1.2, 1.85) * s, 0.05), Color(0.88, 0.84, 0.72), WorldPropKit.S_PLASTER)
		"lantern_post":
			var h := WorldPropKit.f(p, "height", 2.6) * s
			o.place_low(lx, lz, yaw, 0.2, 0.2)
			o.prim("cyl", Vector3(0.16, h + 0.6, 0.16), Vector3(0, -0.6, 0), DARK_WOOD, WorldPropKit.S_WOOD)
			o.box(Vector3(0.7, 0.08, 0.08), Vector3(0.3, h - 0.1, 0), DARK_WOOD, WorldPropKit.S_WOOD)
			o.box(Vector3(0.24, 0.34, 0.24), Vector3(0.55, h - 0.5, 0), Color(1.0, 0.78, 0.42), WorldPropKit.S_GLOW)
			o.add_fx({"fx": "light", "pos": Vector3(0.55, h - 0.4, 0), "color": Color(1.0, 0.7, 0.4), "energy": 1.4, "range": 9.0, "flicker": true})
		"palisade":
			_palisade(o, p, rng, lx, lz, s)
		"watchtower":
			_watchtower(o, p, rng, pal, lx, lz, yaw, s)
		"crypt_door":
			_crypt_door(o, p, rng, pal, lx, lz, yaw, s)
		"rock_outcrop":
			_outcrop(o, p, rng, lx, lz, yaw, s)
		"firewood":
			o.place_low(lx, lz, yaw, 1.0 * s, 0.5 * s)
			for i: int in int(WorldPropKit.f(p, "count", 12.0)):
				var row := i % 4
				var lay := floori(i / 4.0)
				o.prim("cyl", Vector3(0.22, 1.1, 0.22) * s, Vector3((row - 1.5) * 0.24 * s, (0.12 + lay * 0.2) * s, -0.55 * s), DARK_WOOD * rng.randf_range(0.85, 1.2), WorldPropKit.S_WOOD, 0.0, Vector3(PI * 0.5, 0, 0))
		"barrels":
			o.place_low(lx, lz, yaw, 1.0 * s, 1.0 * s)
			for i: int in int(WorldPropKit.f(p, "count", 4.0)):
				var a := TAU * i / 4.0 + rng.randf() * 0.3
				o.prim("cyl", Vector3(0.62, 0.95, 0.62) * s, Vector3(cos(a) * 0.55 * s, -0.05, sin(a) * 0.55 * s), WOOD * rng.randf_range(0.85, 1.1), WorldPropKit.S_WOOD)
				for y: float in [0.15, 0.7]:
					o.prim("cyl", Vector3(0.66, 0.05, 0.66) * s, Vector3(cos(a) * 0.55 * s, y * s, sin(a) * 0.55 * s), Color(0.25, 0.25, 0.26), WorldPropKit.S_METAL)
		_:
			return false
	return true


## A bedroll on the ground, optionally with someone lying on it under a blanket.
static func _bedroll(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, lx: float, lz: float, yaw: float, s: float) -> void:
	o.place_low(lx, lz, yaw, 0.5 * s, 1.1 * s)
	var blanket := WorldPropKit.col(p, "color", Color(0.45, 0.32, 0.22))
	o.box(Vector3(0.85, 0.14, 2.0) * s, Vector3(0, -0.04, 0), CANVAS * 0.8, WorldPropKit.S_CLOTH)
	o.prim("cyl", Vector3(0.36, 0.85, 0.36) * s, Vector3(0, 0.12, 0.55 * s), CANVAS * 0.7, WorldPropKit.S_CLOTH, 0.0, Vector3(0, 0, PI * 0.5))
	if bool(p.get("sleeper", true)):
		o.prim("cyl", Vector3(0.46, 1.4, 0.36) * s, Vector3(0.05, 0.3, 0.55 * s), blanket, WorldPropKit.S_CLOTH, 0.0, Vector3(PI * 0.5, 0, 0))
		o.prim("sphere", Vector3(0.26, 0.24, 0.3) * s, Vector3(0.05, 0.22, -0.95 * s), Color(0.72, 0.55, 0.42), WorldPropKit.S_PLASTER)
		o.prim("sphere", Vector3(0.3, 0.12, 0.3) * s, Vector3(0.05, 0.33, -0.98 * s), Color(0.16, 0.12, 0.1), WorldPropKit.S_CLOTH)
		o.prim("cyl", Vector3(0.12, 0.6, 0.12) * s, Vector3(0.4, 0.16, -0.45 * s), blanket * 0.8, WorldPropKit.S_CLOTH, rng.randf_range(-0.4, 0.4), Vector3(PI * 0.5, 0, 0))


## A dropped pack with a rolled blanket, and maybe a sword and a bow beside it.
static func _pack(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, lx: float, lz: float, yaw: float, s: float) -> void:
	o.place_low(lx, lz, yaw, 0.6 * s, 0.6 * s)
	o.box(Vector3(0.5, 0.6, 0.32) * s, Vector3(0, -0.05, 0), LEATHER * rng.randf_range(0.85, 1.1), WorldPropKit.S_CLOTH, 0.0)
	o.prim("cyl", Vector3(0.24, 0.6, 0.24) * s, Vector3(0, 0.62 * s, 0), CANVAS, WorldPropKit.S_CLOTH, 0.0, Vector3(0, 0, PI * 0.5))
	o.box(Vector3(0.46, 0.22, 0.12) * s, Vector3(0, 0.15 * s, 0.2 * s), LEATHER * 0.8, WorldPropKit.S_CLOTH)
	if bool(p.get("weapons", true)):
		o.box(Vector3(0.06, 0.04, 1.0) * s, Vector3(0.55 * s, 0.0, 0.1), Color(0.7, 0.72, 0.75), WorldPropKit.S_METAL, 0.3)
		o.box(Vector3(0.22, 0.05, 0.05) * s, Vector3(0.48 * s, 0.01, -0.35 * s), DARK_WOOD, WorldPropKit.S_WOOD, 0.3)
		o.prim("cyl", Vector3(0.05, 1.4, 0.05) * s, Vector3(-0.6 * s, 0.02, -0.5 * s), DARK_WOOD, WorldPropKit.S_WOOD, 0.4, Vector3(PI * 0.5, 0, 0))


## A heavy sack, its neck tied, a few coins spilled from it.
static func _sack(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, lx: float, lz: float, yaw: float, s: float) -> void:
	o.place_low(lx, lz, yaw, 0.45 * s, 0.45 * s)
	o.prim("sphere", Vector3(0.75, 0.7, 0.65) * s, Vector3(0, -0.12, 0), Color(0.55, 0.46, 0.32), WorldPropKit.S_CLOTH)
	o.prim("cone", Vector3(0.32, 0.38, 0.32) * s, Vector3(0, 0.52 * s, 0), Color(0.5, 0.42, 0.3), WorldPropKit.S_CLOTH)
	o.prim("cyl", Vector3(0.22, 0.06, 0.22) * s, Vector3(0, 0.5 * s, 0), Color(0.3, 0.22, 0.14), WorldPropKit.S_WOOD)
	for i: int in int(WorldPropKit.f(p, "coins", 7.0)):
		var a := rng.randf_range(-0.8, 0.8)
		var d := rng.randf_range(0.42, 0.8) * s
		o.prim("cyl", Vector3(0.05, 0.012, 0.05), Vector3(cos(a) * d, 0.0, sin(a) * d), Color(0.9, 0.72, 0.3), WorldPropKit.S_METAL)
	o.prim("box", Vector3(0.18, 0.1, 0.14) * s, Vector3(0.5 * s, 0.0, -0.15 * s), Color(0.78, 0.76, 0.72), WorldPropKit.S_METAL, 0.7)


## Small pale flowers that glow faintly in the dark.
static func _flowers(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, lx: float, lz: float, yaw: float, s: float) -> void:
	o.place_low(lx, lz, yaw, 0.6 * s, 0.6 * s)
	var glow := WorldPropKit.col(p, "glow", Color(0.78, 0.84, 1.0))
	var r := WorldPropKit.f(p, "radius", 1.0) * s
	for i: int in int(WorldPropKit.f(p, "count", 14.0)):
		var a := rng.randf() * TAU
		var d := sqrt(rng.randf()) * r
		var h := rng.randf_range(0.25, 0.55)
		o.prim("cyl", Vector3(0.02, h + 0.1, 0.02), Vector3(cos(a) * d, -0.1, sin(a) * d), Color(0.2, 0.35, 0.15), WorldPropKit.S_PLASTER)
		o.prim("sphere", Vector3(0.11, 0.07, 0.11), Vector3(cos(a) * d, h, sin(a) * d), glow, WorldPropKit.S_GLOW)


## One tree (a broadleaf, a pine or a dead tree) standing on the ground.
static func _tree(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, lx: float, lz: float, yaw: float, s: float) -> void:
	var type := String(p.get("type", "broadleaf"))
	if not type in ["broadleaf", "pine", "dead_tree", "willow"]:
		type = "broadleaf"
	var h := WorldPropKit.f(p, "height", 12.0) * s * rng.randf_range(0.9, 1.1)
	var leaf := WorldPropKit.col(p, "color", Color(0.3, 0.46, 0.2) if type != "pine" else Color(0.2, 0.34, 0.2))
	o.place_low(lx, lz, rng.randf() * TAU, 0.6, 0.6)
	# a detailed library tree where this PC has one, standing in for the stylised tree up to the hand-over
	# distance; the stylised tree draws beyond it (WorldSites.apply_env)
	var env_kind := String(WorldSites.ENV_KIND_OF.get(type, ""))
	if not env_kind.is_empty() and bool(WorldSites.env_have.get(env_kind, false)) and not bool(p.get("stylised", false)):
		o.env_put(env_kind, o.frame.origin, {"height_m": [h * 0.95, h * 1.05], "seed": rng.randi() % 100000})
		WorldCellBuilder.push(o.batches, type + "_far", o.frame.basis * Basis.from_scale(Vector3(h, h, h)), o.frame * Vector3(0, -0.4, 0), Color(leaf.r, leaf.g, leaf.b, 0.0))
		return
	WorldCellBuilder.push(o.batches, type, o.frame.basis * Basis.from_scale(Vector3(h, h, h)), o.frame * Vector3(0, -0.4, 0), Color(leaf.r, leaf.g, leaf.b, 0.0))


## A small fishing boat: pulled up on the bank, or afloat (its keel at the water line).
static func _rowboat(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, lx: float, lz: float, yaw: float, s: float) -> void:
	var length := WorldPropKit.f(p, "length", 4.2) * s
	var hull := WorldPropKit.col(p, "color", Color(0.4, 0.3, 0.2))
	o.place_low(lx, lz, yaw, 0.8 * s, length * 0.5)
	var y := 0.05 if bool(p.get("afloat", false)) else -0.12
	var tilt := Vector3.ZERO if bool(p.get("afloat", false)) else Vector3(0, 0, 0.12)
	o.prim("hull", Vector3(1.3 * s, 0.6 * s, length), Vector3(0, y, 0), hull, WorldPropKit.S_WOOD, 0.0, tilt)
	for i: int in 2:
		o.box(Vector3(1.1 * s, 0.06, 0.22), Vector3(0, y + 0.42 * s, (i - 0.5) * length * 0.35), hull * 1.2, WorldPropKit.S_WOOD)
	for side: float in [-1.0, 1.0]:
		o.prim("cyl", Vector3(0.06, 2.2 * s, 0.06), Vector3(side * 0.45 * s, y + 0.5 * s, 0.1), DARK_WOOD, WorldPropKit.S_WOOD, 0.0, Vector3(PI * 0.5, 0, side * 0.15))


## Two posts and a rail with nets (and maybe fish) hung to dry.
static func _net_rack(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, lx: float, lz: float, yaw: float, s: float) -> void:
	var length := WorldPropKit.f(p, "length", 4.0) * s
	o.place_low(lx, lz, yaw, length * 0.5, 0.3)
	for side: float in [-1.0, 1.0]:
		o.prim("cyl", Vector3(0.14, 2.8 * s, 0.14), Vector3(side * length * 0.5, -0.6, 0), DARK_WOOD, WorldPropKit.S_WOOD)
	o.box(Vector3(length + 0.2, 0.1, 0.1), Vector3(0, 2.1 * s, 0), DARK_WOOD, WorldPropKit.S_WOOD)
	if bool(p.get("fish", false)):
		for i: int in int(length / 0.3):
			o.box(Vector3(0.1, 0.42, 0.05), Vector3(-length * 0.5 + 0.2 + i * 0.3, 1.75 * s, 0), Color(0.62, 0.64, 0.66) * rng.randf_range(0.85, 1.1), WorldPropKit.S_METAL)
	else:
		o.prim("plane", Vector3(length, 1.0, 1.7 * s), Vector3(0, 1.25 * s, 0.05), Color(0.48, 0.44, 0.36), WorldPropKit.S_CLOTH, 0.0, Vector3(PI * 0.5, 0, 0))
		o.prim("plane", Vector3(length * 0.8, 1.0, 1.2), Vector3(0.3, 0.02, 0.9), Color(0.44, 0.4, 0.33), WorldPropKit.S_CLOTH)


## A market stall: posts, a counter with goods, a striped awning.
static func _stall(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	o.place(lx, lz, yaw, 1.6 * s, 1.0 * s, 0.0)
	var cloth := WorldPropKit.col(p, "color", pal["banner"])
	var stripe := WorldPropKit.col(p, "accent", Color(0.9, 0.86, 0.76))
	for x: float in [-1.4, 1.4]:
		for z: float in [-0.8, 0.8]:
			o.prim("cyl", Vector3(0.12, 2.6 * s - o.low + 0.3, 0.12), Vector3(x * s, o.low - 0.3, z * s), DARK_WOOD, WorldPropKit.S_WOOD)
	o.box(Vector3(3.0, 0.9, 0.7) * s, Vector3(0, o.low, 0.75 * s), WOOD, WorldPropKit.S_WOOD)
	for i: int in 6:
		o.box(Vector3(0.48, 0.05, 2.0) * s, Vector3((-1.25 + i * 0.5) * s, 2.55 * s, 0), cloth if i % 2 == 0 else stripe, WorldPropKit.S_CLOTH)
	for i: int in 5:
		o.prim("sphere", Vector3(0.3, 0.22, 0.3) * s, Vector3(rng.randf_range(-1.2, 1.2) * s, 0.95 * s, 0.75 * s), Color(rng.randf_range(0.5, 0.95), rng.randf_range(0.35, 0.7), rng.randf_range(0.2, 0.5)), WorldPropKit.S_CLOTH)


## A line of pennants on a sagging rope between two poles: from the prop's spot to `to` ([dx, dz]).
static func _bunting(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, s: float) -> void:
	var to: Array = p.get("to", [10.0, 0.0])
	var b := Vector2(lx + float(to[0]), lz + float(to[1]))
	var a := Vector2(lx, lz)
	var h := WorldPropKit.f(p, "height", 4.5) * s
	var ya := o.ground(a.x, a.y)
	var yb := o.ground(b.x, b.y)
	for end: Array in [[a, ya], [b, yb]]:
		var e: Vector2 = end[0]
		o.place_low(e.x, e.y, 0.0, 0.15, 0.15)
		o.prim("cyl", Vector3(0.14, h + 0.8, 0.14), Vector3(0, -0.8, 0), DARK_WOOD, WorldPropKit.S_WOOD)
	o.frame = Transform3D.IDENTITY
	var cols: Array[Color] = [pal["banner"], Color(0.92, 0.78, 0.3), Color(0.2, 0.45, 0.75), Color(0.85, 0.85, 0.8), Color(0.3, 0.6, 0.3)]
	var length := a.distance_to(b)
	var n := maxi(2, int(length / 0.7))
	var yaw := atan2(b.x - a.x, b.y - a.y)
	for i: int in n + 1:
		var t := float(i) / n
		var q := a.lerp(b, t)
		var y := lerpf(ya, yb, t) + h - 0.1 - sin(t * PI) * minf(1.2, length * 0.05)
		o.prim("box", Vector3(0.04, 0.04, length / n + 0.02), Vector3(q.x, y, q.y), Color(0.75, 0.7, 0.6), WorldPropKit.S_CLOTH, yaw)
		if i < n:
			o.prim("box", Vector3(0.32, 0.42, 0.02), Vector3(q.x, y - 0.42, q.y), cols[i % cols.size()], WorldPropKit.S_CLOTH, yaw + PI * 0.5)


## A bale of hay; with `target` an archery butt with painted rings.
static func _hay_bale(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, lx: float, lz: float, yaw: float, s: float) -> void:
	o.place_low(lx, lz, yaw, 0.7 * s, 0.5 * s)
	var straw := Color(0.86, 0.72, 0.38) * rng.randf_range(0.9, 1.05)
	o.box(Vector3(1.4, 0.95, 0.9) * s, Vector3(0, -0.1, 0), straw, WorldPropKit.S_THATCH)
	if bool(p.get("target", false)):
		o.box(Vector3(1.4, 0.95, 0.9) * s, Vector3(0, 0.85 * s, 0), straw, WorldPropKit.S_THATCH)
		for r: Array in [[1.0, Color(0.9, 0.88, 0.8)], [0.7, Color(0.2, 0.35, 0.7)], [0.45, Color(0.8, 0.15, 0.12)], [0.2, Color(0.95, 0.8, 0.2)]]:
			o.prim("cyl", Vector3(float(r[0]), 0.02, float(r[0])) * s, Vector3(0, 1.0 * s, -0.46 * s - float(r[0]) * 0.01), r[1] as Color, WorldPropKit.S_CLOTH, 0.0, Vector3(PI * 0.5, 0, 0))


## A fenced garden with rows of herbs.
static func _herb_garden(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, lx: float, lz: float, yaw: float, s: float) -> void:
	var w := WorldPropKit.f(p, "width", 6.0) * s
	var d := WorldPropKit.f(p, "depth", 9.0) * s
	o.place_low(lx, lz, yaw, w * 0.5, d * 0.5)
	for side: float in [-1.0, 1.0]:
		o.box(Vector3(0.08, 0.9, d), Vector3(side * w * 0.5, -0.2, 0), WOOD, WorldPropKit.S_WOOD)
		o.box(Vector3(w, 0.9, 0.08), Vector3(0, -0.2, side * d * 0.5), WOOD, WorldPropKit.S_WOOD)
	var herbs: Array[Color] = [Color(0.3, 0.5, 0.22), Color(0.5, 0.42, 0.65), Color(0.62, 0.6, 0.3), Color(0.25, 0.42, 0.3), Color(0.7, 0.45, 0.5)]
	var rows := int(d / 1.2)
	for r: int in rows:
		var c := herbs[r % herbs.size()]
		for i: int in int(w / 0.6):
			o.prim("sphere", Vector3(0.45, 0.4, 0.45) * rng.randf_range(0.8, 1.2), Vector3(-w * 0.5 + 0.5 + i * 0.6, 0.0, -d * 0.5 + 0.6 + r * 1.2), c * rng.randf_range(0.85, 1.15), WorldPropKit.S_THATCH)


## A wall of sharpened stakes along `points` ([[dx, dz], ...] from the prop's spot), patched here and there;
## `gate`: [index of the point where a gate opens, its width].
static func _palisade(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, lx: float, lz: float, s: float) -> void:
	var pts: Array = p.get("points", [[0.0, 0.0], [20.0, 0.0]])
	var h := WorldPropKit.f(p, "height", 4.5) * s
	var gate: Array = p.get("gate", [])
	var gate_at := Vector2(INF, INF)
	var gate_w := 0.0
	if gate.size() >= 2 and int(gate[0]) >= 0 and int(gate[0]) < pts.size():
		var gp: Array = pts[int(gate[0])]
		gate_at = Vector2(lx + float(gp[0]), lz + float(gp[1]))
		gate_w = float(gate[1])
	var wood_c := WorldPropKit.col(p, "color", Color(0.4, 0.29, 0.18))
	for i: int in pts.size() - 1:
		var a := Vector2(lx + float((pts[i] as Array)[0]), lz + float((pts[i] as Array)[1]))
		var b := Vector2(lx + float((pts[i + 1] as Array)[0]), lz + float((pts[i + 1] as Array)[1]))
		stakes(o, rng, a, b, h, wood_c, gate_at, gate_w)
	if gate_w > 0.0:
		for side: float in [-1.0, 1.0]:
			var q := gate_at + Vector2(side * (gate_w * 0.5 + 0.4), 0.0)
			o.place_low(q.x, q.y, 0.0, 0.4, 0.4)
			o.prim("cyl", Vector3(0.6, h + 2.6, 0.6), Vector3(0, -1.0, 0), wood_c * 0.85, WorldPropKit.S_WOOD)
		o.place(gate_at.x, gate_at.y, 0.0, gate_w * 0.5 + 0.6, 0.5, 0.0)
		o.box(Vector3(gate_w + 1.6, 0.45, 0.5), Vector3(0, h + 0.8, 0), wood_c * 0.8, WorldPropKit.S_WOOD)


## Stakes from a to b (site-local), skipping a gap of `gap_w` around `gap_at`. Used by the palisade piece and
## by village layouts.
static func stakes(o: WorldPropKit.Out, rng: RandomNumberGenerator, a: Vector2, b: Vector2, h: float, wood_c: Color, gap_at: Vector2 = Vector2(INF, INF), gap_w: float = 0.0) -> void:
	var length := a.distance_to(b)
	var n := maxi(1, int(length / 0.42))
	var patch := 0
	for i: int in n:
		var q := a.lerp(b, (i + 0.5) / n)
		if gap_w > 0.0 and q.distance_to(gap_at) < gap_w * 0.5:
			continue
		if patch <= 0 and rng.randf() < 0.03:
			patch = rng.randi_range(4, 12)
		var c := wood_c * rng.randf_range(0.85, 1.1)
		if patch > 0:
			c = Color(0.62, 0.48, 0.3) * rng.randf_range(0.9, 1.05)  # newer timber where it was patched
			patch -= 1
		var sh := h * rng.randf_range(0.9, 1.08)
		o.place_low(q.x, q.y, 0.0, 0.2, 0.2)
		o.prim("cyl", Vector3(0.38, sh + 0.8, 0.38), Vector3(0, -0.8, 0), c, WorldPropKit.S_WOOD)
		o.prim("cone", Vector3(0.38, 0.55, 0.38), Vector3(0, sh, 0), c * 0.9, WorldPropKit.S_WOOD)
	# two rails behind, holding it together
	var yaw := atan2(b.x - a.x, b.y - a.y)
	var m := (a + b) * 0.5
	o.place_low(m.x, m.y, yaw, 0.2, length * 0.5)
	for y: float in [1.0, h * 0.7]:
		o.prim("box", Vector3(0.14, 0.18, length), Vector3(0.28, y, 0), wood_c * 0.75, WorldPropKit.S_WOOD)


## A timber watchtower: four legs, braces, a fighting platform with a rail and a roof.
static func _watchtower(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var h := WorldPropKit.f(p, "height", 12.0) * s
	var w := WorldPropKit.f(p, "width", 4.0) * s
	o.place(lx, lz, yaw, w * 0.5, w * 0.5, 0.0)
	var wood := WorldPropKit.col(p, "color", WOOD)
	for x: float in [-1.0, 1.0]:
		for z: float in [-1.0, 1.0]:
			o.prim("cyl", Vector3(0.4, h - o.low + 1.0, 0.4), Vector3(x * w * 0.5, o.low - 1.0, z * w * 0.5), wood * 0.85, WorldPropKit.S_WOOD)
	for y: float in [h * 0.3, h * 0.62]:
		for side: float in [-1.0, 1.0]:
			o.prim("box", Vector3(0.16, 0.16, w * 1.4), Vector3(side * w * 0.5, y, 0), wood * 0.75, WorldPropKit.S_WOOD, 0.0, Vector3(0.7, 0, 0))
			o.prim("box", Vector3(w * 1.4, 0.16, 0.16), Vector3(0, y, side * w * 0.5), wood * 0.75, WorldPropKit.S_WOOD, 0.0, Vector3(0, 0, 0.7))
	o.box(Vector3(w + 1.2, 0.3, w + 1.2), Vector3(0, h, 0), wood, WorldPropKit.S_WOOD)
	for side: float in [-1.0, 1.0]:
		o.box(Vector3(w + 1.2, 1.1, 0.12), Vector3(0, h + 0.3, side * (w * 0.5 + 0.6)), wood * 0.9, WorldPropKit.S_WOOD)
		o.box(Vector3(0.12, 1.1, w + 1.2), Vector3(side * (w * 0.5 + 0.6), h + 0.3, 0), wood * 0.9, WorldPropKit.S_WOOD)
	for x: float in [-1.0, 1.0]:
		for z: float in [-1.0, 1.0]:
			o.prim("cyl", Vector3(0.2, 2.4, 0.2), Vector3(x * (w * 0.5 + 0.5), h + 0.3, z * (w * 0.5 + 0.5)), wood * 0.8, WorldPropKit.S_WOOD)
	o.prim("pyr", Vector3(w + 2.2, 2.0 * s, w + 2.2), Vector3(0, h + 2.7, 0), WorldPropKit.col(p, "accent", pal["roof"]), WorldPropKit.S_ROOF)
	o.box(Vector3(0.9, h, 0.12), Vector3(0, 0.0, w * 0.5 + 0.1), wood * 0.7, WorldPropKit.S_WOOD)  # ladder
	o.add_fx({"fx": "light", "pos": Vector3(0, h + 1.4, 0), "color": Color(1.0, 0.68, 0.36), "energy": 1.6, "range": 14.0, "flicker": true})
	o.door(Vector3(0, 0, w * 0.5 + 1.0))


## A stone doorway into a hillside: a mound of earth and boulders, a lintel on two jambs, steps down into the dark.
static func _crypt_door(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, pal: Dictionary, lx: float, lz: float, yaw: float, s: float) -> void:
	var w := WorldPropKit.f(p, "width", 3.0) * s
	var stone := WorldPropKit.col(p, "color", Color(0.5, 0.49, 0.47))
	o.place_low(lx, lz, yaw, w, w)
	for i: int in 9:
		var a := PI * (0.1 + 0.8 * float(i) / 8.0)
		var k := w * rng.randf_range(0.9, 1.5)
		o.prim("boulder", Vector3(k, k * 0.8, k), Vector3(cos(a) * w * 1.3, -0.6, -sin(a) * w * 1.0 - w * 0.4), Color(0.4, 0.38, 0.34) * rng.randf_range(0.85, 1.1), 0, rng.randf() * TAU)
	o.prim("sphere", Vector3(w * 3.2, w * 1.6, w * 2.8), Vector3(0, -w * 0.9, -w * 1.2), Color(0.3, 0.33, 0.22), WorldPropKit.S_RUBBLE)
	for side: float in [-1.0, 1.0]:
		o.box(Vector3(0.7, w * 1.2 + 1.0, 0.8), Vector3(side * (w * 0.5 + 0.35), -1.0, 0), stone, WorldPropKit.S_STONE)
	o.box(Vector3(w + 1.8, 0.7, 1.0), Vector3(0, w * 1.2, 0), stone * 0.9, WorldPropKit.S_STONE)
	o.box(Vector3(w, w * 1.2, 0.3), Vector3(0, -0.6, -0.3), Color(0.015, 0.015, 0.02), WorldPropKit.S_RUBBLE)
	for i: int in 4:
		o.box(Vector3(w, 0.25, 0.6), Vector3(0, -0.15 - i * 0.22, 0.9 - i * 0.45), stone * (0.8 - i * 0.08), WorldPropKit.S_STONE)


## A rocky outcrop or cliff face: big boulders piled into a wall `width` long and `height` tall.
static func _outcrop(o: WorldPropKit.Out, p: Dictionary, rng: RandomNumberGenerator, lx: float, lz: float, yaw: float, s: float) -> void:
	var w := WorldPropKit.f(p, "width", 30.0) * s
	var h := WorldPropKit.f(p, "height", 12.0) * s
	var d := WorldPropKit.f(p, "depth", 10.0) * s
	var rock := WorldPropKit.col(p, "color", Color(0.48, 0.45, 0.41))
	o.place_low(lx, lz, yaw, w * 0.5, d * 0.5)
	var n := maxi(4, int(w / (h * 0.45)))
	for i: int in n:
		var x := -w * 0.5 + (i + 0.5) * w / n + rng.randf_range(-1.0, 1.0)
		var k := h * rng.randf_range(0.55, 0.85)
		o.prim("boulder", Vector3(k * 1.2, k * rng.randf_range(1.1, 1.5), d), Vector3(x, -k * 0.25, rng.randf_range(-0.5, 0.5)), rock * rng.randf_range(0.85, 1.1), 0, rng.randf_range(-0.3, 0.3))
		if rng.randf() < 0.6:
			var k2 := k * 0.6
			o.prim("boulder", Vector3(k2, k2, k2), Vector3(x + rng.randf_range(-2.0, 2.0), k * 0.75, rng.randf_range(-1.0, 1.0)), rock * rng.randf_range(0.8, 1.05), 0, rng.randf() * TAU)
