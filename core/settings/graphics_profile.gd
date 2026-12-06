class_name GraphicsProfile
extends RefCounted
## Turns the player's graphics settings into concrete renderer numbers. Pure (no nodes, no engine state),
## so the numbers are tested (tests/unit/test_graphics_profile.gd) and the Settings screen can preview a
## choice before it's applied. GraphicsService applies the result to the window, viewports and scenes.
##
## Four independent choices (the user's spec, December 2026):
## - resolution and display mode;
## - AMD FSR 2.2 (Ultra quality / Quality / Medium / Low / Off); with it off, MSAA 8x (default) or 4x;
## - post-processing: High (everything the scene asks for), Low (all of it dialled back a lot), Off (none);
## - base quality: High / Medium / Low, each step about 30 % cheaper (shadows, textures, LOD, particles).
## Post and base quality also map onto the art-direction tiers (docs/ART_DIRECTION.md section 4) via tier().

const RESOLUTIONS: Dictionary[String, Vector2i] = {
	"720p": Vector2i(1280, 720), "900p": Vector2i(1600, 900),  # real windows on 1080p and 1440p monitors
	"1080p": Vector2i(1920, 1080), "1440p": Vector2i(2560, 1440), "2160p": Vector2i(3840, 2160),
}

## AMD's FSR 2 presets: the render resolution per axis, as a fraction of the output.
## Our "Medium" and "Low" are AMD's "Balanced" and "Performance".
const FSR_SCALE: Dictionary[String, float] = {
	"ultra_quality": 1.0 / 1.3, "quality": 1.0 / 1.5, "balanced": 1.0 / 1.7, "performance": 0.5,
}

## Base quality. Each step down is about 30 % less: 0.7, then 0.7 * 0.7 = 0.49.
## Shadow texel density (atlas size / shadow distance) falls with each step: 2048 / 1.0 (High is capped at 2K, owner 2026-12-06),
## then 1024 / 0.7 (71 %), then 512 / 0.49 (51 %), with softer filtering on each step. A mip bias of +0.5 samples textures at 1/sqrt(2) = 71 %
## of their resolution per axis, +1.0 at 50 %.
## Shadow passes (GraphicsService, 2026-12-06 perf pass): "sun_splits" caps the sun's cascades (Low draws one, half
## the sun's shadow passes), "sun_blend" allows blending between them, "omni_paraboloid" renders omni shadows as two
## paraboloids instead of a six-face cube (a third of the passes). Lamp shadows also fade out by tier with distance.
const BASE: Dictionary[String, Dictionary] = {
	"high": {
		# Tuned 2026-12-06 for the group's weakest PC (Radeon RX 7600, Core Ultra 5): SDFGI off (the biggest
		# Forward+ cost, and it hitches as cascades update), a 2048 sun shadow (the owner caps shadows at 2K) with high (not ultra) filtering, and a
		# 160 x 96 fog grid (it was 192 x 128, about 18 x Godot's default).
		"step": 1.0, "shadow_atlas": 2048, "positional_atlas": 2048, "shadow_filter": 3, "shadow_distance": 1.0,
		"anisotropy": 4, "mip_bias": 0.0, "lod_threshold": 1.0, "particles": 1.0, "draw_distance": 1.0,
		"sdfgi": false, "fog_volume": Vector2i(160, 96),
		"sun_splits": 2, "sun_blend": true, "omni_paraboloid": false,
	},
	"medium": {
		"step": 0.7, "shadow_atlas": 1024, "positional_atlas": 1024, "shadow_filter": 2, "shadow_distance": 0.7,
		"anisotropy": 3, "mip_bias": 0.5, "lod_threshold": 1.43, "particles": 0.7, "draw_distance": 0.7,
		"sdfgi": false, "fog_volume": Vector2i(128, 96),
		"sun_splits": 2, "sun_blend": false, "omni_paraboloid": true,
	},
	"low": {
		"step": 0.49, "shadow_atlas": 512, "positional_atlas": 512, "shadow_filter": 1, "shadow_distance": 0.49,
		"anisotropy": 2, "mip_bias": 1.0, "lod_threshold": 2.04, "particles": 0.49, "draw_distance": 0.49,
		"sdfgi": false, "fog_volume": Vector2i(96, 64),
		"sun_splits": 1, "sun_blend": false, "omni_paraboloid": true,
	},
}

## Post-processing. Booleans are permissions: an effect shows only when the scene itself uses it AND the
## preset allows it, so each location keeps its own lighting identity. Scales multiply the scene's values.
## Low keeps volumetric fog, thinner and on a coarser grid ("fog_detail" per axis, so about 30 % of the
## froxels): the art direction's "high" tier has volumetric fog "low", and a night scene's haze is most of
## its mood. Without it Low looked almost the same as Off.
## Distortion (heat shimmer over lights and flames, blast shockwaves) and god rays (light streaming from
## bright lamps and the sky) reach shaders through the global uniforms lantern_distortion and
## lantern_god_rays, which GraphicsService keeps equal to these scales.
const POST: Dictionary[String, Dictionary] = {
	"high": {
		"ssao": true, "ssao_scale": 1.0, "ssao_quality": 2, "ssil": true, "ssil_quality": 1, "ssr": true,
		"glow": true, "glow_scale": 1.0, "volumetric_fog": true, "fog_scale": 1.0, "fog_detail": 1.0, "dof": true, "adjustments": true,
		"distortion": true, "distortion_scale": 1.0, "god_rays": true, "god_rays_scale": 1.0,
	},
	"low": {
		"ssao": true, "ssao_scale": 0.5, "ssao_quality": 1, "ssil": false, "ssil_quality": 0, "ssr": false,
		"glow": true, "glow_scale": 0.5, "volumetric_fog": true, "fog_scale": 0.6, "fog_detail": 0.67, "dof": false, "adjustments": true,
		"distortion": true, "distortion_scale": 0.6, "god_rays": true, "god_rays_scale": 0.5,
	},
	"off": {
		"ssao": false, "ssao_scale": 0.0, "ssao_quality": 0, "ssil": false, "ssil_quality": 0, "ssr": false,
		"glow": false, "glow_scale": 0.0, "volumetric_fog": false, "fog_scale": 0.0, "fog_detail": 1.0, "dof": false, "adjustments": false,
		"distortion": false, "distortion_scale": 0.0, "god_rays": false, "god_rays_scale": 0.0,
	},
}
## The smallest volumetric fog grid we ever ask for (froxels across, depth slices).
const FOG_VOLUME_MIN := Vector2i(64, 48)


## The resolution a setting asks for. "auto" is the monitor's own.
static func target_resolution(resolution: String, monitor: Vector2i) -> Vector2i:
	if RESOLUTIONS.has(resolution):
		return RESOLUTIONS[resolution]
	return monitor if monitor.x > 0 and monitor.y > 0 else RESOLUTIONS["1080p"]


## Everything the renderer needs, from the settings `values` (key -> value, as Settings stores them),
## the size of the 3D view in pixels (`view`) and the monitor's size.
static func compute(values: Dictionary, view: Vector2i, monitor: Vector2i) -> Dictionary:
	var mode := String(values.get("display/window_mode", "borderless"))
	var resolution := String(values.get("display/resolution", "auto"))
	var upscaler := String(values.get("graphics/upscaler", "off"))
	var quality := String(values.get("graphics/quality", "high"))
	var post := String(values.get("graphics/post", "high"))
	if not BASE.has(quality):
		quality = "high"
	if not POST.has(post):
		post = "high"
	var fsr := FSR_SCALE.has(upscaler)
	var target := target_resolution(resolution, monitor)
	var out: Dictionary = {}
	out.merge(BASE[quality])
	out.merge(POST[post])
	var fog: Vector2i = out["fog_volume"]
	var detail := float(out["fog_detail"])
	out["fog_volume"] = Vector2i(maxi(FOG_VOLUME_MIN.x, roundi(fog.x * detail)), maxi(FOG_VOLUME_MIN.y, roundi(fog.y * detail)))
	out["quality"] = quality
	out["post"] = post
	out["window_mode"] = mode
	out["resolution"] = resolution
	out["target"] = target
	out["upscaler"] = upscaler
	out["fsr"] = fsr
	out["msaa"] = 0 if fsr else int(values.get("graphics/msaa", 8))
	# Full screen: the window is the monitor, so a chosen resolution becomes the 3D render size.
	# A window: the window is already that size. Text and menus always draw at the window's own size.
	var ratio := 1.0
	if mode != "windowed" and view.y > 0:
		ratio = float(target.y) / float(view.y)
	var scale := clampf(minf(ratio, 1.0) * FSR_SCALE[upscaler], 0.25, 1.0) if fsr else clampf(ratio, 0.25, 2.0)
	out["render_scale"] = scale
	out["render_size"] = Vector2i(roundi(view.x * scale), roundi(view.y * scale))
	out["output_size"] = view
	out["supersampling"] = not fsr and scale > 1.001
	out["tier"] = tier(quality, post)
	return out


## The art-direction tier (docs/data/art_direction.json "quality_tiers") these choices correspond to.
static func tier(quality: String, post: String) -> String:
	match quality:
		"low":
			return "low"
		"medium":
			return "medium"
	return "ultra" if post == "high" else "high"


## A rough relative GPU cost: 1.0 is native 1080p with everything on High and MSAA off. Only for the
## Settings screen's meter, so people can see which choices matter; never for decisions.
static func relative_cost(p: Dictionary) -> float:
	var size: Vector2i = p["render_size"]
	var pixels := float(size.x * size.y) / (1920.0 * 1080.0)
	var msaa := 1.0 + 0.09 * float(int(p["msaa"]))  # 8x adds roughly 70 % on our scenes
	var post := {"high": 1.0, "low": 0.72, "off": 0.55}[String(p["post"])] as float
	var base := 0.55 + 0.45 * float(p["step"])
	var fsr_overhead := 0.06 if bool(p["fsr"]) else 0.0
	return pixels * msaa * post * base + fsr_overhead
