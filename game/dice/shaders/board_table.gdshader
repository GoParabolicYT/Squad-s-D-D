shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
// The old table under the tray (game/dice/dice_board.gd): flat-sawn oak planks (cathedral grain), worn waxed finish,
// fine scratches, dark gaps between planks and butt joints along them. World space, so nothing stretches.

#include "res://game/dice/shaders/board_noise.gdshaderinc"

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
	// The plank's top face cuts the rings at a shallow angle: arches along the board.
	vec3 qq = vec3(wpos.x + offset + seed * 30.0, (across - 0.5) * plank_width, 0.05);
	vec3 w = wood_rings(qq, seed, 7.0);
	float figure = bfbm(vec2((wpos.x + offset) * 0.25, across * 2.0 + seed * 10.0));
	float streak = bvn(vec2((wpos.x + offset) * 5.0, w.z * 2.5));
	vec3 col = mix(wood_light, wood_dark, clamp(w.x * 0.5 + (figure - 0.5) * 0.8, 0.0, 1.0));
	col *= 0.88 + 0.14 * streak;
	col *= 1.0 - 0.15 * w.y;
	col *= 0.8 + 0.35 * seed;
	// Gaps between planks and at the butt joints.
	float pxz = max(fwidth(zc), 1e-5);
	float gap = 1.0 - smoothstep(0.004, 0.004 + pxz * 1.5, min(across, 1.0 - across));
	float pxr = max(fwidth(run), 1e-5);
	float butt = 1.0 - smoothstep(0.0008, 0.0008 + pxr * 1.5, min(fract(run), 1.0 - fract(run)));
	float seam = clamp(gap + butt, 0.0, 1.0);
	col *= 1.0 - 0.8 * seam;
	// Worn finish and scratches (faded out where they'd shimmer).
	float wear_v = bfbm(wpos.xz * 0.3 + 5.0);
	float sx = wpos.x * 2.0 + wpos.z * 30.0;
	float fine = 1.0 - smoothstep(0.02, 0.06, length(fwidth(wpos.xz)));
	float scratches = smoothstep(0.975, 1.0, bvn(vec2(sx, wpos.z * 1.5))) * detail * fine;
	col = mix(col, col * 1.3 + 0.02, scratches * 0.6);
	float worn = smoothstep(0.35, 0.75, wear_v);
	col *= 1.0 + 0.08 * worn;
	float e = 0.002;
	float hx = wood_rings(qq + vec3(e, 0.0, 0.0), seed, 7.0).x - w.x;
	float hy = wood_rings(qq + vec3(0.0, e, 0.0), seed, 7.0).x - w.x;
	ALBEDO = col;
	ROUGHNESS = clamp(mix(0.5, 0.78, worn) + 0.1 * w.y + scratches * 0.15, 0.05, 1.0);
	SPECULAR = 0.35;
	NORMAL_MAP = normalize(vec3(-hx * 0.35 * detail, -hy * 0.35 * detail - seam * 0.4, 1.0)) * 0.5 + 0.5;
	CLEARCOAT = 0.22 * (1.0 - worn);
	CLEARCOAT_ROUGHNESS = 0.35;
}
