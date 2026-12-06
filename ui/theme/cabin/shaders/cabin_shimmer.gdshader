shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// Heat shimmer over a flame (ui/theme/cabin/cabin_life.gd): an upright card that faces the camera and bends what is
// behind it a little, in rising, wavering streaks, strongest just above the flame and gone by its top.
// `strength` is the bend in screen units at the card's base.

#include "res://ui/theme/cabin/shaders/cabin_noise.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float strength = 0.0035;
uniform float seed = 0.0;
uniform float motion = 1.0;

void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(vec4(normalize(cross(vec3(0.0, 1.0, 0.0), INV_VIEW_MATRIX[2].xyz)), 0.0), vec4(0.0, 1.0, 0.0, 0.0), vec4(normalize(cross(INV_VIEW_MATRIX[0].xyz, vec3(0.0, 1.0, 0.0))), 0.0), MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

void fragment() {
	float h = 1.0 - UV.y;   // 0 at the flame, 1 at the top
	float t = TIME * motion;
	vec2 q = vec2(UV.x * 3.0 + seed, h * 4.0 - t * 2.2);
	vec2 bend = vec2(cn_fbm(q) - 0.5, (cn_fbm(q * 1.7 + 4.3) - 0.5) * 0.6);
	float across = 1.0 - smoothstep(0.12, 0.5, abs(UV.x - 0.5));
	float along = smoothstep(0.0, 0.12, h) * (1.0 - smoothstep(0.35, 1.0, h));
	float mask = across * along;
	vec2 suv = SCREEN_UV + bend * strength * mask * 2.0;
	ALBEDO = textureLod(screen_tex, suv, 0.0).rgb;
	ALPHA = mask;
}
