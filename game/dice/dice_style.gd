class_name DiceStyle
extends RefCounted
## Turns a dice set's style (DiceSet.style_for) into materials: the dice shaders for procedural dice, and tinted /
## glow-adjusted copies of a model pack's own materials. Per-die values (variation, dim, flash) are instance
## uniforms, so every die of a set shares one material.
##
## Glow is the DM's alone (owner's rule): only dice built with `allow_glow` (the DM's) emit light or drive bloom.
## Players' glowing numbers become bright painted ink; their emissive model sets keep a faint, non-blooming tint
## so the numbers still read.

const BODY_SHADER := preload("res://game/dice/shaders/dice_body.gdshader")
const GEM_SHADER := preload("res://game/dice/shaders/dice_gem.gdshader")
const PATTERNS: Array[String] = ["none", "marble", "galaxy", "speckle", "inclusions", "wood_grain", "crackle", "two_tone"]
const NUMBER_STYLES: Array[String] = ["painted", "engraved", "embossed", "glowing"]


## A material for a procedural die of `kind` in `style`.
static func material_for(style: Dictionary, kind: String, allow_glow: bool = false) -> ShaderMaterial:
	var skins := DiceSet.skins()
	var material := String(style.get("material", "resin"))
	var def: Dictionary = (skins.get("materials", {}) as Dictionary).get(material, {})
	var finish: Dictionary = (skins.get("finishes", {}) as Dictionary).get(String(style.get("finish", "gloss")), {})
	var gem := String(def.get("shader", "body")) == "gem"
	var m := ShaderMaterial.new()
	m.shader = GEM_SHADER if gem else BODY_SHADER
	m.set_shader_parameter("glyph_atlas", DiceGlyphs.atlas(String(style.get("font", "classic"))))
	m.set_shader_parameter("atlas_columns", float(DiceGlyphs.COLUMNS))
	m.set_shader_parameter("atlas_rows", float(DiceGlyphs.rows()))
	m.set_shader_parameter("primary", color(style, "primary"))
	m.set_shader_parameter("secondary", color(style, "secondary"))
	m.set_shader_parameter("ink", color(style, "ink"))
	m.set_shader_parameter("glow_color", color(style, "glow_color"))
	m.set_shader_parameter("pattern", maxi(PATTERNS.find(String(style.get("pattern", "none"))), 0))
	m.set_shader_parameter("pattern_scale", float(style.get("pattern_scale", 1.0)))
	var numbers := maxi(NUMBER_STYLES.find(String(style.get("numbers", "painted"))), 0)
	m.set_shader_parameter("number_style", numbers)
	var glow := float(style.get("glow", 0.0)) if allow_glow else 0.0
	var arcane := material == "arcane"
	if numbers == 3 and not allow_glow:
		m.set_shader_parameter("number_style", 0)
	m.set_shader_parameter("glow", glow if (numbers == 3 or arcane) else glow * 0.25)
	m.set_shader_parameter("body_glow", maxf(glow * 0.3, 0.25) if (arcane and allow_glow) else 0.0)
	m.set_shader_parameter("die_radius", float(DieGeometry.RADIUS_MM.get(kind, 11.5)))
	var roughness := float(style.get("roughness", finish.get("roughness", def.get("roughness", 0.3))))
	if gem:
		m.set_shader_parameter("roughness_amount", roughness)
		m.set_shader_parameter("clarity", 0.95 if material == "glass" else 0.75)
		m.set_shader_parameter("inner_glow", (float(def.get("glow", 0.3)) + glow * 0.2) if allow_glow else 0.0)
		m.set_shader_parameter("rim_glow", float(def.get("rim", 0.4)) if allow_glow else 0.0)
		m.set_shader_parameter("refraction", 0.05 if material == "glass" else 0.08)
	else:
		m.set_shader_parameter("pattern_glow", 1.0 if allow_glow else 0.0)
		m.set_shader_parameter("metallic_amount", float(style.get("metallic", def.get("metallic", 0.0))))
		m.set_shader_parameter("roughness_amount", roughness)
		m.set_shader_parameter("clearcoat_amount", minf(float(def.get("clearcoat", 0.5)), float(finish.get("clearcoat", 1.0))) if not finish.is_empty() else float(def.get("clearcoat", 0.5)))
		m.set_shader_parameter("subsurface", float(def.get("sss", 0.0)))
		m.set_shader_parameter("rim_glow", float(def.get("rim", 0.0)) * (1.0 if glow > 0.0 else 0.4) if allow_glow else 0.0)
	return m


## A copy of a model pack's material with the set's tint, finish and glow applied. role: "body" or "numbers".
static func tweak_model_material(source: Material, role: String, style: Dictionary, emissive_set: bool, allow_glow: bool = false) -> Material:
	if not (source is BaseMaterial3D):
		return source
	var m := (source as BaseMaterial3D).duplicate() as BaseMaterial3D
	var tint := color(style, "tint")
	if role != "numbers":
		m.albedo_color = m.albedo_color * Color(tint.r, tint.g, tint.b, 1.0)
	match String(style.get("finish", "")):
		"matte":
			m.roughness = maxf(m.roughness, 0.72)
			m.metallic_specular = 0.35
		"gloss":
			m.roughness = minf(m.roughness, 0.35)
	var glow := float(style.get("glow", 0.0))
	if emissive_set and (role == "numbers" or m.emission_enabled):
		m.emission_enabled = glow > 0.0 or not allow_glow
		m.emission = color(style, "glow_color")
		# Players' dice never glow: a faint tint well under the bloom threshold keeps the numbers readable.
		m.emission_energy_multiplier = glow if allow_glow else 0.3
	# Crisp baked numbers: trilinear + anisotropic filtering on every map.
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


static func color(style: Dictionary, key: String) -> Color:
	var text := String(style.get(key, "#ffffff"))
	return Color.html(text) if Color.html_is_valid(text) else Color.WHITE
