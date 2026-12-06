class_name BuildingMaterials
extends RefCounted
## The shared materials of the building kit: one ShaderMaterial per surface set and tint, made once and
## reused by every building (Field Manual A053: per-instance values go through instance uniforms, never
## through cloned materials). Each set uses a Poly Haven 4K PBR set (albedo, OpenGL normal, packed
## AO/roughness/metal) from assets/hq/polyhaven/, imported VRAM-compressed with mipmaps
## (docs/data/asset_quality.json). When a texture set is missing (a test copy without assets/), the set
## falls back to a flat colour so building still works.
##
## A material key is "<set>" or "<set>#<tint index>", e.g. "plaster#2" (ochre lime wash).
## Weather (wetness, snow) is one shared value pushed to every material: set_weather().

const SHADER_1S := preload("res://game/env/buildings/building_surface.gdshader")
const SHADER_2S := preload("res://game/env/buildings/building_surface_2s.gdshader")
const HQ := "res://assets/hq/polyhaven/%s/%s_%s_%s.jpg"

## tex: Poly Haven id; res: file resolution; tile: metres per repeat; two: two-sided (walls, for cutaway);
## flat: fallback colour; tints: colour variants ("#n"); the rest are shader uniforms.
const SETS := {
	"plaster": {"tex": "medieval_wall_01", "tile": 2.6, "two": true, "flat": "d8ccb0", "wear": "8a7458", "edge": 0.55, "wear_w": 0.07, "moss": 0.0, "por": 0.7,
		"tints": ["ffffff", "f6f0e4", "f2dcb0", "f0d0c0", "dfe0d6", "e8d4a8"]},
	"plaster_white": {"tex": "painted_plaster_wall", "tile": 2.4, "two": true, "flat": "d9d6cf", "wear": "7d6a52", "edge": 0.6, "wear_w": 0.07, "moss": 0.0, "por": 0.7,
		"tints": ["ffffff", "fff4e0", "f3e6d6"]},
	"daub": {"tex": "clay_plaster", "tile": 2.2, "two": true, "flat": "8a6a48", "wear": "5a4430", "edge": 0.3, "moss": 0.0, "por": 0.8, "tints": ["ffffff", "e8d8c0"]},
	"timber": {"tex": "rough_wood", "tile": 1.6, "two": true, "flat": "5a4632", "wear": "a08a6a", "edge": 0.45, "wear_w": 0.035, "grain": "v", "por": 0.6,
		"tints": ["8a7560", "6e5a46", "b0a088", "584636", "9c8064"]},
	"timber_new": {"tex": "rough_wood", "tile": 1.6, "two": true, "flat": "a08060", "wear": "c8a880", "edge": 0.2, "grain": "v", "por": 0.6, "tints": ["e8c49a"]},
	"planks": {"tex": "weathered_planks", "tile": 2.0, "two": true, "flat": "4e4438", "wear": "8a7a66", "edge": 0.35, "wear_w": 0.03, "grain": "v", "por": 0.6,
		"tints": ["ffffff", "d8c8b0", "b8a088"]},
	"planks_grey": {"tex": "brown_planks_03", "tile": 1.4, "two": true, "flat": "6a645c", "wear": "a09888", "edge": 0.35, "grain": "v", "por": 0.6,
		"tints": ["ffffff", "e0d0b8", "a8bcd0", "b0c8a0", "d8a898"]},
	"clapboard": {"tex": "dark_planks", "tile": 2.2, "two": true, "flat": "5a5a56", "wear": "8a8478", "edge": 0.3, "por": 0.6, "tints": ["ffffff", "d8c8b0", "c8b8a8"]},
	"boards_log": {"tex": "medieval_wood", "tile": 2.2, "two": true, "flat": "5a5048", "wear": "8a7a66", "edge": 0.3, "grain": "v", "por": 0.6, "tints": ["ffffff", "c8b8a0"]},
	"deck": {"tex": "old_wood_floor", "tile": 2.6, "two": true, "flat": "4a3e32", "wear": "8a7a66", "edge": 0.4, "grain": "u", "por": 0.6, "tints": ["ffffff", "d0c0a8"]},
	"bark": {"tex": "pine_bark", "tile": 1.4, "two": true, "flat": "5a3a26", "wear": "a07a50", "edge": 0.2, "grain": "v", "por": 0.7, "moss": 0.25, "tints": ["ffffff", "c8b8a8", "a89888"]},
	"bark_grey": {"tex": "bark_brown_02", "tile": 1.6, "two": true, "flat": "5e554a", "wear": "a08a6a", "edge": 0.2, "grain": "v", "por": 0.7, "moss": 0.35, "tints": ["ffffff"]},
	"stone": {"tex": "stone_wall", "tile": 2.0, "two": true, "flat": "a49a88", "wear": "c8bea8", "edge": 0.25, "moss": 0.25, "por": 0.5,
		"dirt": "3a3a26", "tints": ["ffffff", "e8e0d0", "d8d8d0", "f0e0c8"]},
	"stone_warm": {"tex": "medieval_blocks_02", "tile": 1.8, "two": true, "flat": "b8946c", "wear": "d8b890", "edge": 0.2, "moss": 0.2, "por": 0.5, "dirt": "3a3424", "tints": ["ffffff", "d8c8b8"]},
	"stone_slate": {"tex": "castle_wall_slates", "tile": 2.4, "two": true, "flat": "6e6e66", "wear": "a8a89c", "edge": 0.2, "moss": 0.3, "por": 0.4, "dirt": "30342a", "tints": ["ffffff", "e0dcd0"]},
	"stone_layer": {"tex": "rustic_stone_wall_02", "tile": 1.6, "two": true, "flat": "8a8070", "wear": "b8ae98", "edge": 0.2, "moss": 0.35, "por": 0.5, "dirt": "30342a", "tints": ["ffffff", "d8d0c0"]},
	"stone_moss": {"tex": "mossy_stone_wall", "tile": 2.2, "two": true, "flat": "4a4a3e", "wear": "8a8a78", "edge": 0.15, "moss": 0.55, "por": 0.5, "dirt": "2a3020", "tints": ["ffffff", "d0d8c8"]},
	"ashlar": {"tex": "red_sandstone_wall", "tile": 2.4, "two": true, "flat": "a8988a", "wear": "d0c0ae", "edge": 0.25, "moss": 0.25, "por": 0.5, "dirt": "34322a", "tints": ["ffffff", "d8d4cc", "e8dcc8"]},
	"ashlar_moss": {"tex": "mossy_sandstone", "tile": 2.4, "two": true, "flat": "8a8a6e", "wear": "b8b8a0", "edge": 0.2, "moss": 0.45, "por": 0.5, "dirt": "2a3020", "tints": ["ffffff", "e0dcd0"]},
	"cut_stone": {"tex": "rock_08", "tile": 1.2, "two": false, "flat": "b0a690", "wear": "e0d8c4", "edge": 0.6, "wear_w": 0.05, "moss": 0.3, "por": 0.5, "dirt": "34322a",
		"tints": ["ffffff", "d8d4cc", "e8d8c0", "c0bcb4"]},
	"flagstone": {"tex": "monastery_stone_floor", "tile": 2.0, "two": false, "flat": "6a5e56", "wear": "9a8e80", "edge": 0.2, "moss": 0.2, "por": 0.5, "tints": ["ffffff"]},
	"cobble": {"tex": "cobblestone_floor_04", "tile": 1.6, "two": false, "flat": "8a8478", "wear": "aaa498", "edge": 0.1, "moss": 0.2, "por": 0.5, "tints": ["ffffff"]},
	"rubble_tri": {"tex": "stone_wall", "tile": 1.6, "two": false, "tri": true, "flat": "8a8070", "wear": "b8ae98", "edge": 0.0, "moss": 0.4, "por": 0.5, "tints": ["ffffff", "c8c0b0"]},
	"thatch": {"tex": "reed_roof_04", "tile": 2.4, "two": false, "flat": "a08a5a", "wear": "6a5a3a", "edge": 0.15, "moss": 0.35, "por": 0.9, "normal": 1.3,
		"dirt": "3a3020", "tints": ["ffffff", "e0d4b8", "c8b898"]},
	"thatch_old": {"tex": "riet_01", "tile": 2.4, "two": false, "flat": "6e6458", "wear": "4a4034", "edge": 0.15, "moss": 0.55, "por": 0.9, "normal": 1.3, "tints": ["ffffff", "e8dcc8"]},
	"shingle": {"tex": "roof_slates_02", "tile": 2.0, "two": false, "flat": "6e665c", "wear": "a09888", "edge": 0.1, "moss": 0.35, "por": 0.6, "tints": ["ffffff", "c8b098", "a89078"]},
	"slate": {"tex": "grey_roof_tiles_02", "tile": 1.5, "two": false, "flat": "4a5058", "wear": "7a8088", "edge": 0.1, "moss": 0.3, "por": 0.3, "tints": ["ffffff", "d8d8e0"]},
	"tile": {"tex": "roof_tiles_14", "tile": 1.5, "two": false, "flat": "7a4a34", "wear": "a07050", "edge": 0.1, "moss": 0.3, "por": 0.4, "tints": ["ffffff", "e8d0c0"]},
	"iron": {"tex": "rusty_metal_02", "res": "2k", "tile": 0.6, "two": false, "flat": "2a2826", "wear": "6a6460", "edge": 0.4, "wear_w": 0.01, "metal": 0.65, "por": 0.1, "tints": ["3a3430"]},
	"glass": {"tex": "", "tile": 1.0, "two": false, "flat": "14181c", "rough": 0.06, "metal": 0.35, "glass": true, "edge": 0.0, "por": 0.0, "tints": ["ffffff"]},
	"dark": {"tex": "", "tile": 1.0, "two": true, "flat": "1a1612", "rough": 0.95, "edge": 0.0, "por": 0.0, "tints": ["ffffff"]},
	"cloth": {"tex": "", "tile": 1.0, "two": true, "flat": "8a2a24", "rough": 0.95, "edge": 0.0, "por": 0.9, "tints": ["ffffff", "2a4a7a", "c8a040", "3a5a2a"]},
	"skull": {"tex": "", "tile": 1.0, "two": false, "flat": "d8ccb0", "rough": 0.7, "edge": 0.0, "por": 0.3, "tints": ["ffffff"]},
}

static var _mats: Dictionary = {}
static var _tex: Dictionary = {}
static var _noise: NoiseTexture2D
static var _wet := 0.0
static var _snow := 0.0


## The shared material for a key ("set" or "set#tint"). Unknown sets give the "dark" material.
static func get_material(key: String) -> ShaderMaterial:
	if _mats.has(key):
		return _mats[key]
	var parts := key.split("#")
	var set_id := parts[0]
	var tint_i := int(parts[1]) if parts.size() > 1 else 0
	var s: Dictionary = SETS.get(set_id, SETS["dark"])
	var m := ShaderMaterial.new()
	m.shader = SHADER_2S if bool(s.get("two", false)) else SHADER_1S
	var tints: Array = s.get("tints", ["ffffff"])
	var tint := Color(String(tints[clampi(tint_i, 0, tints.size() - 1)]))
	var tex_id := String(s.get("tex", ""))
	var res := String(s.get("res", "4k"))
	var albedo := _texture(tex_id, "diff", res)
	var normal := _texture(tex_id, "nor_gl", res)
	var arm := _texture(tex_id, "arm", res)
	var textured := albedo != null and normal != null and arm != null
	m.set_shader_parameter("has_textures", textured)
	if textured:
		m.set_shader_parameter("albedo_tex", albedo)
		m.set_shader_parameter("normal_tex", normal)
		m.set_shader_parameter("arm_tex", arm)
	m.set_shader_parameter("noise_tex", noise())
	m.set_shader_parameter("triplanar", bool(s.get("tri", false)))
	m.set_shader_parameter("base_tint", tint)
	m.set_shader_parameter("flat_color", Color(String(s.get("flat", "808080"))) * tint)
	m.set_shader_parameter("flat_roughness", float(s.get("rough", 0.85)))
	m.set_shader_parameter("metallic_value", float(s.get("metal", 0.0)))
	m.set_shader_parameter("tile_m", float(s.get("tile", 2.0)))
	m.set_shader_parameter("normal_strength", float(s.get("normal", 1.0)))
	m.set_shader_parameter("edge_wear", float(s.get("edge", 0.3)))
	m.set_shader_parameter("wear_width", float(s.get("wear_w", 0.05)))
	m.set_shader_parameter("wear_color", Color(String(s.get("wear", "9a8a70"))))
	m.set_shader_parameter("dirt_color", Color(String(s.get("dirt", "3a3024"))))
	m.set_shader_parameter("moss_amount", float(s.get("moss", 0.15)))
	m.set_shader_parameter("porosity", float(s.get("por", 0.6)))
	m.set_shader_parameter("glass", bool(s.get("glass", false)))
	m.set_shader_parameter("wetness", _wet)
	m.set_shader_parameter("snow", _snow)
	_mats[key] = m
	return m


## Tint variants a set offers (for seeded variety).
static func tint_count(set_id: String) -> int:
	var s: Dictionary = SETS.get(set_id, {})
	return (s.get("tints", ["ffffff"]) as Array).size()


## Grain direction of a set's texture ("u", "v" or "" for none): BuildingMesh lines it up with a piece's
## long axis so timbers and logs show grain along their length.
static func grain(set_id: String) -> String:
	var s: Dictionary = SETS.get(set_id.split("#")[0], {})
	return String(s.get("grain", ""))


## One wetness (0..1) and snow cover (0..1) for every building material (A097, A098): the weather state.
static func set_weather(wetness: float, snow: float) -> void:
	_wet = clampf(wetness, 0.0, 1.0)
	_snow = clampf(snow, 0.0, 1.0)
	for k: String in _mats:
		var m: ShaderMaterial = _mats[k]
		m.set_shader_parameter("wetness", _wet)
		m.set_shader_parameter("snow", _snow)


## How many distinct materials exist right now (tests check sharing).
static func material_count() -> int:
	return _mats.size()


## True when the 4K set for a material set is on disk (and imported).
static func has_textures(set_id: String) -> bool:
	var s: Dictionary = SETS.get(set_id, {})
	var tex_id := String(s.get("tex", ""))
	return not tex_id.is_empty() and _texture(tex_id, "diff", String(s.get("res", "4k"))) != null


## Every Poly Haven texture id the kit uses (for the sidecar/manifest audit).
static func texture_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for k: String in SETS:
		var t := String((SETS[k] as Dictionary).get("tex", ""))
		if not t.is_empty() and not out.has(t):
			out.append(t)
	return out


static func noise() -> NoiseTexture2D:
	if _noise == null:
		var n := FastNoiseLite.new()
		n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		n.frequency = 0.02
		n.fractal_octaves = 4
		n.seed = 7
		_noise = NoiseTexture2D.new()
		_noise.width = 256
		_noise.height = 256
		_noise.seamless = true
		_noise.generate_mipmaps = true
		_noise.noise = n
	return _noise


static func _texture(tex_id: String, map: String, res: String) -> Texture2D:
	if tex_id.is_empty():
		return null
	var path := HQ % [tex_id, tex_id, map, res]
	if _tex.has(path):
		return _tex[path]
	var t: Texture2D = null
	if ResourceLoader.exists(path):
		t = load(path) as Texture2D
	_tex[path] = t
	return t
