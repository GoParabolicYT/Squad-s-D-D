shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
// The old table under the tray (game/dice/dice_board.gd): worn planks with dark gaps between them and butt joints
// along them, a waxed finish, fine scratches. World space, so nothing stretches.
// With use_maps the wood itself is a scanned 4K Poly Haven set (the world cap) (albedo, OpenGL normal, AO/roughness/metal pack;
// assets/hq/manifest.json): every plank samples its own random part of it, so the tile never repeats along a row.
// Without the files (a machine that hasn't fetched them) the procedural wood below stands in.

#include "res://game/dice/shaders/board_noise.gdshaderinc"

uniform bool use_maps = false;
uniform sampler2D albedo_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_map : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D arm_map : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float map_size = 7.0;        // world units one tile of the maps covers
uniform vec3 map_tint = vec3(1.0);   // linear multiplier, to sit in the locked lighting like the old wood
uniform float normal_strength = 1.0;
uniform vec3 wood_light : source_color = vec3(0.3, 0.19, 0.11);
uniform vec3 wood_dark : source_color = vec3(0.1, 0.06, 0.035);
uniform float plank_width = 2.3;
uniform float plank_length = 9.0;
uniform float detail = 1.0;

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float zc = wpos.z / plank_width;
	float plank = floor(zc);
	float across = zc - plank;
	float offset = bh21(vec2(plank, 3.0)) * 40.0;
	float run = (wpos.x + offset) / plank_length;
	float piece = floor(run);
	float seed = bh21(vec2(plank * 7.0 + piece, 11.0));
	// Gaps between planks and at the butt joints.
	float pxz = max(fwidth(zc), 1e-5);
	float gap = 1.0 - smoothstep(0.004, 0.004 + pxz * 1.5, min(across, 1.0 - across));
	float pxr = max(fwidth(run), 1e-5);
	float butt = 1.0 - smoothstep(0.0008, 0.0008 + pxr * 1.5, min(fract(run), 1.0 - fract(run)));
	float seam = clamp(gap + butt, 0.0, 1.0);
	float wear_v = bfbm(wpos.xz * 0.3 + 5.0);
	float worn = smoothstep(0.35, 0.75, wear_v);
	float sx = wpos.x * 2.0 + wpos.z * 30.0;
	float fine = 1.0 - smoothstep(0.02, 0.06, length(fwidth(wpos.xz)));
	float scratches = smoothstep(0.975, 1.0, bvn(vec2(sx, wpos.z * 1.5))) * detail * fine;
	vec3 col;
	float rough;
	float ao = 1.0;
	vec2 nxy;
	if (use_maps) {
		// Each plank (and each piece along it) reads its own window of the scan; the grain runs along x.
		vec2 shift = vec2(bh21(vec2(plank, piece * 3.0 + 17.0)), bh21(vec2(piece, plank * 5.0 + 29.0)));
		vec2 uv = vec2(wpos.x + offset, (across - 0.5) * plank_width) / map_size + shift * 7.0;
		col = texture(albedo_map, uv).rgb * map_tint;
		vec3 arm = texture(arm_map, uv).rgb;
		ao = arm.r;
		rough = arm.g;
		nxy = (texture(normal_map, uv).xy * 2.0 - 1.0) * normal_strength * mix(0.35, 1.0, detail);
		col *= 0.88 + 0.24 * seed;   // boards from different trees
	} else {
		// The plank's top face cuts the rings at a shallow angle: arches along the board.
		vec3 qq = vec3(wpos.x + offset + seed * 30.0, (across - 0.5) * plank_width, 0.05);
		vec3 w = wood_rings(qq, seed, 7.0);
		float figure = bfbm(vec2((wpos.x + offset) * 0.25, across * 2.0 + seed * 10.0));
		float streak = bvn(vec2((wpos.x + offset) * 5.0, w.z * 2.5));
		col = mix(wood_light, wood_dark, clamp(w.x * 0.5 + (figure - 0.5) * 0.8, 0.0, 1.0));
		col *= 0.88 + 0.14 * streak;
		col *= 1.0 - 0.15 * w.y;
		col *= 0.8 + 0.35 * seed;
		rough = mix(0.5, 0.78, worn) + 0.1 * w.y;
		float e = 0.002;
		float hx = wood_rings(qq + vec3(e, 0.0, 0.0), seed, 7.0).x - w.x;
		float hy = wood_rings(qq + vec3(0.0, e, 0.0), seed, 7.0).x - w.x;
		nxy = vec2(-hx, -hy) * 0.35 * detail;
	}
	col *= 1.0 - 0.8 * seam;
	// Worn finish and scratches (faded out where they'd shimmer).
	col = mix(col, col * 1.3 + 0.02, scratches * 0.6);
	col *= 1.0 + 0.08 * worn;
	ALBEDO = col;
	AO = ao;
	AO_LIGHT_AFFECT = 0.25;
	ROUGHNESS = clamp(rough + scratches * 0.15 + (use_maps ? 0.08 * (worn - 0.5) : 0.0), 0.05, 1.0);
	SPECULAR = 0.35;
	NORMAL_MAP = vec3(clamp(nxy + vec2(0.0, -seam * 0.4), -1.0, 1.0) * 0.5 + 0.5, 1.0);
	CLEARCOAT = 0.22 * (1.0 - worn);
	CLEARCOAT_ROUGHNESS = 0.35;
}
