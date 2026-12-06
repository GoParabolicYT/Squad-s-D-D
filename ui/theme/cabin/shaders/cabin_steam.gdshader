shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;
// Faint steam over a cup of coffee (ui/theme/cabin/cabin_table.gd): a card that always faces the camera around its
// upright axis, with wisps rising and curling and fading as they climb. Tinted by the warm room.

#include "res://ui/theme/cabin/shaders/cabin_noise.gdshaderinc"

uniform float strength = 0.22;
uniform float seed = 0.0;
uniform float motion = 1.0;
uniform vec3 tint : source_color = vec3(1.0, 0.86, 0.72);

void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(vec4(normalize(cross(vec3(0.0, 1.0, 0.0), INV_VIEW_MATRIX[2].xyz)), 0.0), vec4(0.0, 1.0, 0.0, 0.0), vec4(normalize(cross(INV_VIEW_MATRIX[0].xyz, vec3(0.0, 1.0, 0.0))), 0.0), MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

void fragment() {
	float h = 1.0 - UV.y;
	float t = TIME * motion;
	float curl = (cn_fbm(vec2(h * 2.0 - t * 0.35, seed)) - 0.5) * 0.5 * h;
	vec2 q = vec2((UV.x - 0.5 + curl) * 3.0, h * 2.2 - t * 0.45 + seed);
	float n = cn_fbm(q * vec2(2.5, 1.4));
	float n2 = cn_fbm(q * vec2(5.0, 2.8) + 3.1);
	float wisp = smoothstep(0.48, 0.8, n * 0.7 + n2 * 0.45);
	float side = 1.0 - smoothstep(0.08, 0.42 + h * 0.08, abs(UV.x - 0.5 + curl));
	float fade = smoothstep(0.0, 0.18, h) * (1.0 - smoothstep(0.45, 1.0, h));
	ALBEDO = tint;
	ALPHA = clamp(wisp * side * fade * strength, 0.0, 1.0);
}
