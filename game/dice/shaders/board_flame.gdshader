shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled;
// A candle flame: a soft teardrop billboard that flickers.

#include "res://game/dice/shaders/board_noise.gdshaderinc"

uniform vec3 core : source_color = vec3(1.0, 0.85, 0.55);
uniform vec3 outer : source_color = vec3(1.0, 0.45, 0.12);
uniform float energy = 6.0;
uniform float flicker_seed = 0.0;
uniform float motion = 1.0;   // 0 with reduced motion: a still flame

void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float t = TIME * 7.0 * motion + flicker_seed;
	p.x += (bvn(vec2(t, p.y * 2.0)) - 0.5) * 0.25 * (1.0 - p.y) * 0.5;
	// Teardrop: wide at the bottom, pointed at the top.
	float width = mix(0.55, 0.08, smoothstep(-0.6, 1.0, -p.y));
	float d = length(vec2(p.x / max(width, 0.05), (p.y - 0.25) * 0.85));
	float a = smoothstep(1.0, 0.2, d);
	float hot = smoothstep(0.6, 0.0, d);
	vec3 c = mix(outer, core, hot);
	ALBEDO = c * a * energy * (0.9 + 0.2 * motion * bvn(vec2(t * 0.7, 1.0)));
	ALPHA = a;
}
