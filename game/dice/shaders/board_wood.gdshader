shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
// The tray's wooden rim (game/dice/dice_board.gd): varnished hardwood swept along a moulded profile with mitred
// corners. UV.x runs along the grain (world units), UV2 is the position in the profile (outward, up), COLOR.r
// picks a different board per side. Growth rings, pores and fibre streaks follow the grain; a fine dark glue line
// shows where the mitres meet; a brass line is inlaid along the top; a clear varnish coat sits over it all.
// With use_maps the wood is a scanned 4K Poly Haven set (the world cap) (albedo, OpenGL normal, AO/roughness/metal pack;
// assets/hq/manifest.json) laid along each board's grain, every board from its own part of the scan. Without the
// files (a machine that hasn't fetched them) the procedural rings below stand in.

#include "res://game/dice/shaders/board_noise.gdshaderinc"

uniform bool use_maps = false;
uniform sampler2D albedo_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_map : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D arm_map : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float map_size = 6.0;        // world units one tile of the maps covers
uniform vec3 map_tint = vec3(1.0);   // linear multiplier, to sit in the locked lighting like the old wood
uniform float normal_strength = 1.0;
uniform vec3 wood_light : source_color = vec3(0.4, 0.23, 0.12);
uniform vec3 wood_dark : source_color = vec3(0.16, 0.085, 0.045);
uniform vec3 brass : source_color = vec3(0.78, 0.6, 0.32);
uniform float ring_freq = 30.0;
uniform float rim_top = 0.62;
uniform float rim_width = 0.34;
uniform float inlay_width = 0.012;
uniform vec2 tray_half = vec2(3.6, 2.3);  // inner half size, for the mitre lines
uniform float detail = 1.0;   // 0 on Low: no micro-relief
uniform float varnish = 1.0;

varying vec3 q;
varying vec3 lpos;
varying float seed;

void vertex() {
	q = vec3(UV.x, UV2.x, UV2.y);
	lpos = VERTEX;
	seed = COLOR.r;
}

void fragment() {
	vec3 col;
	float rough;
	float ao = 1.0;
	vec2 nxy;
	float figure;
	if (use_maps) {
		// Along the grain: u; across the moulding (outward then up), v; each board its own window of the scan.
		vec2 uv = vec2(q.x, q.y + q.z) / map_size + vec2(seed * 3.7, seed * 5.3);
		col = texture(albedo_map, uv).rgb * map_tint;
		vec3 arm = texture(arm_map, uv).rgb;
		ao = arm.r;
		rough = arm.g * 0.85;
		nxy = (texture(normal_map, uv).xy * 2.0 - 1.0) * normal_strength * mix(0.4, 1.0, detail);
		figure = bvn(uv * 9.0);
		col *= 0.95 + 0.1 * seed;
	} else {
		vec3 w = wood_rings(q, seed, ring_freq);
		figure = bfbm(vec2(q.x * 0.9, w.z * 0.08 + seed * 9.0));
		float streak = bvn(vec2(q.x * 7.0, w.z * 3.0));
		col = mix(wood_light, wood_dark, clamp(w.x * 0.5 + (figure - 0.5) * 0.8, 0.0, 1.0));
		col *= 0.9 + 0.14 * streak;
		col *= 1.0 - 0.22 * w.y;
		col *= 0.93 + 0.14 * seed;   // each board a little different
		rough = 0.38 + 0.2 * w.y + 0.08 * (1.0 - streak);
		// Grain micro-relief: latewood stands proud, pores are tiny pits.
		float e = 0.0012;
		vec3 wx = wood_rings(q + vec3(e, 0.0, 0.0), seed, ring_freq);
		vec3 wy = wood_rings(q + vec3(0.0, e, e), seed, ring_freq);
		float h0 = w.x * 0.6 - w.y;
		nxy = vec2(-((wx.x * 0.6 - wx.y) - h0), -((wy.x * 0.6 - wy.y) - h0)) * 0.5 * detail;
	}
	// Darker low on the outside and down the inner face, where the varnish was never rubbed bright.
	col *= mix(0.8, 1.0, smoothstep(-0.3, rim_top, q.z));
	// Mitre joints: a hairline of dark glue where two boards meet.
	vec2 a = abs(lpos.xz) - tray_half;
	float mitre = abs(a.x - a.y) * 0.7071;
	float px = max(fwidth(mitre), 1e-5);
	float joint = 1.0 - smoothstep(0.0012, 0.0012 + px * 1.5, mitre);
	joint *= step(-0.05, min(a.x, a.y) + 0.05);
	col *= 1.0 - 0.7 * joint;
	float metal = 0.0;
	// The brass inlay along the top centre.
	bool on_top = q.z > rim_top - 0.004 && abs(q.y - rim_width * 0.5) < inlay_width;
	if (on_top) {
		float scratch = bvn(vec2(q.x * 90.0, q.y * 300.0));
		col = brass * (0.85 + 0.25 * scratch);
		metal = 1.0;
		rough = 0.26 + 0.14 * scratch;
	}
	ALBEDO = col;
	AO = on_top ? 1.0 : ao;
	AO_LIGHT_AFFECT = 0.2;
	METALLIC = metal;
	ROUGHNESS = rough;
	SPECULAR = 0.5;
	NORMAL_MAP = on_top ? vec3(0.5, 0.5, 1.0) : vec3(clamp(nxy, -1.0, 1.0) * 0.5 + 0.5, 1.0);
	CLEARCOAT = on_top ? 0.0 : varnish * (1.0 - 0.6 * joint);
	CLEARCOAT_ROUGHNESS = 0.1 + 0.12 * figure;
}
