class_name LooksExtras
extends Node3D
## The looks' moving extras, High and Ultra only (Low and Medium skip them; docs/ART_DIRECTION.md section 4):
## moving cloud shadows (Field Manual A027: "scroll one low-frequency cloud mask across world coordinates") and
## the forest canopy's light cookie (A026: dappled sunflecks under the leaves, Emberwood's identity).
##
## Both are Decals, so they fall on every material in the area without touching other streams' shaders, and they
## are cast along the light's direction, so the patches land where the sun would put them. Each decal's mask is a
## seamless noise tile repeated (3 x 3 for clouds, 6 x 6 for the canopy); the cloud decal slides with the wind and
## jumps back by one tile, so it never runs out. Cost: two decals and three small textures (768 and 1152 px),
## made once per run.
##
##   var extras := LooksExtras.new()
##   add_child(extras)
##   extras.area = AABB(Vector3(-40, -2, -40), Vector3(80, 12, 80))   # what the map covers
##   extras.apply(look, "high")   # after LooksLibrary.apply(env, sun, look, ...); each look change or blend step

const WIND_DIR := Vector2(0.8, 0.6)    # clouds drift from the south-west
const CLOUD_SCALE := 60.0              # world units per cloud tile at least (big, soft clouds)
const CANOPY_SCALE := 9.0              # world units per canopy tile at least
const CLOUD_REPEATS := 3
const CANOPY_REPEATS := 6

## The map's extent: the decals cover it whatever the light's angle.
var area := AABB(Vector3(-40, -2, -40), Vector3(80, 12, 80))
var clouds: Decal
var canopy: Decal
var _wind := 0.2
var _cloud_strength := 0.0
var _canopy_strength := 0.0
var _drift := Vector2.ZERO
var _sway_t := 0.0
var _source := Vector3.UP

static var _cloud_tex: ImageTexture = null
static var _canopy_tex: ImageTexture = null
static var _canopy_glow: ImageTexture = null


func _ready() -> void:
	clouds = _decal("CloudShadows")
	canopy = _decal("Canopy")
	set_process(false)


## Shows the extras a look asks for ("cloud_shadows", "cookie" == "canopy" with "cookie_strength", "wind", the
## light's direction and colour) if the tier allows them; hides them otherwise.
func apply(look: Dictionary, quality_tier: String) -> void:
	var allowed := bool(LooksLibrary.tier_settings(quality_tier).get("extras", false))
	var lit := float(look.get("light_energy", 0.0)) > 0.05 and not bool(look.get("light_is_moon", false))
	_wind = clampf(float(look.get("wind", 0.2)), 0.0, 1.0)
	_cloud_strength = clampf(float(look.get("cloud_shadows", 0.0)), 0.0, 1.0) if allowed and lit else 0.0
	_canopy_strength = clampf(float(look.get("cookie_strength", 0.0)), 0.0, 1.0) if allowed and String(look.get("cookie", "")) == "canopy" else 0.0
	_source = (look.get("source_dir", Vector3.UP) as Vector3).normalized()
	if _cloud_strength > 0.0 and _cloud_tex == null:
		_cloud_tex = _mask(256, CLOUD_REPEATS, 7, 80.0, 0.48, 0.78, false, false)
	if _canopy_strength > 0.0 and _canopy_tex == null:
		_canopy_tex = _mask(192, CANOPY_REPEATS, 11, 24.0, 0.3, 0.62, true, false)
		_canopy_glow = _mask(192, CANOPY_REPEATS, 11, 24.0, 0.3, 0.62, true, true)
	clouds.visible = _cloud_strength > 0.0
	canopy.visible = _canopy_strength > 0.0
	if clouds.visible:
		clouds.texture_albedo = _cloud_tex
		clouds.albedo_mix = 0.55 * _cloud_strength
	if canopy.visible:
		canopy.texture_albedo = _canopy_tex
		canopy.texture_emission = _canopy_glow
		canopy.albedo_mix = 0.6 * _canopy_strength
		var c: Color = look.get("light_color", Color.WHITE)
		canopy.emission_energy = float(look.get("light_energy", 1.0)) * 0.35 * _canopy_strength
		canopy.modulate = Color(c.r, c.g, c.b, 1.0)
	set_process(clouds.visible or canopy.visible)
	_place()


func _process(delta: float) -> void:
	_drift += WIND_DIR.normalized() * (1.5 + 9.0 * _wind) * delta
	_sway_t += delta
	_place()


## Puts each decal over the area, cast along the light, slid by the wind and wrapped by one tile.
func _place() -> void:
	var up := _source if _source.y > 0.15 else Vector3(_source.x, 0.15, _source.z).normalized()
	var x_axis := up.cross(Vector3.FORWARD if absf(up.z) < 0.9 else Vector3.RIGHT).normalized()
	var z_axis := x_axis.cross(up).normalized()
	# A low sun stretches the patches along the ground; the decal is sized for that too.
	var reach := maxf(area.size.x, area.size.z) / maxf(up.y, 0.3)
	for d: Decal in [clouds, canopy]:
		if not d.visible:
			continue
		var is_cloud := d == clouds
		var repeats := float(CLOUD_REPEATS if is_cloud else CANOPY_REPEATS)
		# Each tile is big enough that (repeats - 1) tiles still cover the area while the decal slides by one.
		var tile := maxf(CLOUD_SCALE if is_cloud else CANOPY_SCALE, reach / (repeats - 1.0))
		var shift := Vector2(fposmod(_drift.x, tile), fposmod(_drift.y, tile)) if is_cloud else Vector2(sin(_sway_t * 0.7), cos(_sway_t * 0.53)) * 0.06
		d.global_transform = Transform3D(Basis(x_axis, up, z_axis), area.get_center() + x_axis * (shift.x - tile * 0.5) + z_axis * (shift.y - tile * 0.5))
		d.size = Vector3(repeats * tile, area.size.y + 40.0, repeats * tile)


func _decal(node_name: String) -> Decal:
	var d := Decal.new()
	d.name = node_name
	d.visible = false
	d.upper_fade = 0.05
	d.lower_fade = 0.05
	d.normal_fade = 0.2
	d.modulate = Color.BLACK
	add_child(d)
	return d


## A seamless noise tile repeated `repeats` x `repeats` as an RGBA texture: black with the mask in alpha (or, for
## `glow`, the gaps' bright spots in white with alpha 1). Smooth noise for clouds; cellular for the canopy's gaps.
static func _mask(tile: int, repeats: int, seed: int, period: float, lo: float, hi: float, cellular: bool, glow: bool) -> ImageTexture:
	var noise := FastNoiseLite.new()
	noise.seed = seed
	noise.frequency = 1.0 / period
	if cellular:
		noise.noise_type = FastNoiseLite.TYPE_CELLULAR
		noise.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
	else:
		noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		noise.fractal_octaves = 4
	var src := noise.get_seamless_image(tile, tile)
	src.convert(Image.FORMAT_L8)
	var bytes := src.get_data()
	var out := PackedByteArray()
	out.resize(tile * tile * 4)
	for i in range(tile * tile):
		var v := float(bytes[i]) / 255.0
		var m := clampf((v - lo) / (hi - lo), 0.0, 1.0)
		m = m * m * (3.0 - 2.0 * m)
		if cellular:
			m = 1.0 - m   # cellular distance: small in the cells' middles -> the gaps between leaves
		var o := i * 4
		if glow:
			var spot := int(255.0 * pow(1.0 - m, 3.0))
			out[o] = spot
			out[o + 1] = spot
			out[o + 2] = spot
			out[o + 3] = 255
		else:
			out[o] = 0
			out[o + 1] = 0
			out[o + 2] = 0
			out[o + 3] = int(255.0 * m)
	var one := Image.create_from_data(tile, tile, false, Image.FORMAT_RGBA8, out)
	var big := Image.create(tile * repeats, tile * repeats, false, Image.FORMAT_RGBA8)
	for y in range(repeats):
		for x in range(repeats):
			big.blit_rect(one, Rect2i(0, 0, tile, tile), Vector2i(x * tile, y * tile))
	big.generate_mipmaps()
	return ImageTexture.create_from_image(big)
