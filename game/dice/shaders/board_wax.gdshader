shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
// Beeswax candles (game/dice/dice_board.gd): soft translucent wax that glows near the flame, a molten top,
// and a few drips running down from the rim.

#include "res://game/dice/shaders/board_noise.gdshaderinc"

uniform vec3 wax : source_color = vec3(0.86, 0.74, 0.5);
uniform float height = 0.82;
uniform float glow = 1.0;

varying float y01;   // 0 at the foot, 1 at the top
varying float around;

void vertex() {
	y01 = clamp(VERTEX.y / height + 0.5, 0.0, 1.0);
	around = atan(VERTEX.z, VERTEX.x + 1e-4);
}

void fragment() {
	float y = clamp(y01, 0.0, 1.0);   // never negative: pow() of a negative is NaN, and NaN spreads through blur
	float drip_len = bvn(vec2(around * 2.4, 3.0));
	drip_len = drip_len * drip_len * 0.45;
	float drip = (1.0 - smoothstep(drip_len - 0.03, drip_len, 1.0 - y)) * step(0.3, drip_len);
	float mottle = bfbm(vec2(around * 3.0, y * 6.0));
	vec3 col = wax * (0.9 + 0.14 * mottle);
	col = mix(col, wax * 1.08, drip * 0.6);
	col *= mix(0.82, 1.0, smoothstep(0.0, 0.5, y));
	float top = smoothstep(0.82, 1.0, y);
	ALBEDO = col;
	ROUGHNESS = mix(0.55, 0.28, max(drip, top));
	SPECULAR = 0.4;
	SSS_STRENGTH = 0.7;
	BACKLIGHT = wax * 0.45;
	// Light from the flame scattering down through the wax.
	EMISSION = vec3(1.0, 0.55, 0.22) * (pow(y, 10.0) * 1.4 + top * 0.5) * glow;
}
