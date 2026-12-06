// A small stylised flame on a camera-facing quad: a flickering teardrop, white-gold core, orange body and a
// red tip, added on top of the scene. Kept below the glow blow-out point so it reads as fire, not a lamp.
shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec4 color : source_color = vec4(1.0, 0.62, 0.3, 1.0);
uniform float energy = 1.4;
uniform float seed = 0.0;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}

void vertex() {
	// face the camera, keeping the model's scale
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
}

void fragment() {
	float t = TIME * 2.4 + seed;
	float y = 1.0 - UV.y;                   // 0 at the base, 1 at the tip
	float x = (UV.x - 0.5) * 2.0;
	float n = vnoise(vec2(x * 2.2 + seed, y * 3.2 - t * 2.1));
	float n2 = vnoise(vec2(x * 5.0 - seed, y * 6.0 - t * 3.4));
	x += (n - 0.5) * 0.45 * y + (n2 - 0.5) * 0.12 * y;
	float w = 0.62 * (1.0 - smoothstep(0.18, 0.95, y)) * smoothstep(-0.05, 0.22, y) + 0.02;
	float d = abs(x) / w;
	float tip = 1.0 - smoothstep(0.7, 0.98, y + (n - 0.5) * 0.35);
	float body = (1.0 - smoothstep(0.55, 1.0, d)) * tip;
	float core = (1.0 - smoothstep(0.0, 0.6, d)) * (1.0 - smoothstep(0.12, 0.5, y));
	vec3 deep = color.rgb * vec3(1.0, 0.42, 0.22);
	vec3 col = mix(deep, color.rgb, smoothstep(0.0, 0.7, 1.0 - d) * (1.0 - y * 0.6));
	col = mix(col, vec3(1.0, 0.9, 0.7), core * 0.85);
	float a = clamp(body, 0.0, 1.0);
	ALBEDO = col * energy * (0.75 + 0.25 * n2);
	ALPHA = a;
}
