shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled;
// The hearth fire's body (ui/theme/cabin/cabin_hearth.gd): tongues of flame on crossed cards, rising noise eaten away at
// the edges, white-gold at the heart and deep orange at the tips. Soft where a card meets the logs.

#include "res://ui/theme/cabin/shaders/cabin_noise.gdshaderinc"

uniform float intensity = 3.0;
uniform float seed = 0.0;
uniform float motion = 1.0;
uniform float speed = 1.0;
uniform vec3 hot : source_color = vec3(1.0, 0.86, 0.58);
uniform vec3 mid : source_color = vec3(1.0, 0.46, 0.12);
uniform vec3 cool : source_color = vec3(0.55, 0.1, 0.02);
uniform float soft = 0.06;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;

void fragment() {
	vec2 uv = UV;
	float h = 1.0 - uv.y;
	float t = TIME * motion * speed;
	vec2 q = vec2(uv.x * 2.4 + seed, h * 1.5 - t * 1.25);
	float n = cn_fbm(q * vec2(1.8, 1.5));
	float n2 = cn_fbm(q * vec2(3.6, 2.6) + vec2(7.3, t * 0.4));
	float sway = (cn_fbm(vec2(h * 1.2 - t * 0.6, seed * 3.0)) - 0.5) * 0.35 * h;
	float width = mix(0.44, 0.04, pow(clamp(h, 0.0, 1.0), 0.75));
	float x = abs(uv.x - 0.5 + sway + (n - 0.5) * 0.22 * h);
	float body = 1.0 - smoothstep(width * 0.35, width, x);
	float top = 1.0 - smoothstep(0.3, 1.0, h + (n2 - 0.5) * 0.55);
	float base = smoothstep(0.0, 0.1, h);
	float f = clamp(body * top * base * (0.55 + 0.9 * n), 0.0, 1.0);
	vec3 col = mix(cool, mid, smoothstep(0.05, 0.45, f));
	col = mix(col, hot, smoothstep(0.5, 0.95, f));
	// Soft where the card passes through a log.
	float depth = texture(depth_tex, SCREEN_UV).r;
	vec4 scene = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	float scene_z = -scene.z / scene.w;
	float frag_z = -VERTEX.z;
	float fade = clamp((scene_z - frag_z) / max(soft, 1e-4), 0.0, 1.0);
	ALBEDO = col * f * f * intensity * fade;
}
