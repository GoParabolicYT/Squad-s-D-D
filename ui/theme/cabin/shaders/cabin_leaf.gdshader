shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;
// Autumn leaves drifting past the window (ui/theme/cabin/cabin_outside.gd), drawn by GPU particles: each leaf tumbles
// on its own axis, has its own colour (from the particle colour) and a leaf outline with a midrib, cut from the quad.

#include "res://ui/theme/cabin/shaders/cabin_noise.gdshaderinc"

uniform float motion = 1.0;

varying vec3 leaf_col;

mat3 axis_angle(vec3 a, float ang) {
	float c = cos(ang);
	float s = sin(ang);
	float t = 1.0 - c;
	return mat3(vec3(t * a.x * a.x + c, t * a.x * a.y + s * a.z, t * a.x * a.z - s * a.y),
			vec3(t * a.x * a.y - s * a.z, t * a.y * a.y + c, t * a.y * a.z + s * a.x),
			vec3(t * a.x * a.z + s * a.y, t * a.y * a.z - s * a.x, t * a.z * a.z + c));
}

void vertex() {
	float id = float(INSTANCE_ID);
	vec3 ax = normalize(vec3(cn_hash21(vec2(id, 1.0)) - 0.5, cn_hash21(vec2(id, 2.0)) - 0.5, cn_hash21(vec2(id, 3.0)) - 0.5) + vec3(0.0, 0.001, 0.0));
	float ang = TIME * motion * (1.5 + 2.5 * cn_hash21(vec2(id, 4.0))) + id;
	mat3 r = axis_angle(ax, ang);
	VERTEX = r * VERTEX;
	NORMAL = r * NORMAL;
	leaf_col = COLOR.rgb;
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float w = 0.62 * (1.0 - p.y * p.y) * (0.85 + 0.15 * sin(p.y * 9.0));
	if (abs(p.x) > w || abs(p.y) > 0.98) {
		discard;
	}
	float rib = 1.0 - smoothstep(0.0, 0.05, abs(p.x));
	float veins = 1.0 - smoothstep(0.0, 0.04, abs(fract((p.y + abs(p.x) * 0.8) * 4.0) - 0.5) - 0.42);
	vec3 col = leaf_col * (0.85 + 0.25 * cn_value(UV * 9.0));
	col *= 1.0 - 0.25 * max(rib, veins * 0.5);
	ALBEDO = col;
	ROUGHNESS = 0.75;
	BACKLIGHT = col * 0.6;
}
