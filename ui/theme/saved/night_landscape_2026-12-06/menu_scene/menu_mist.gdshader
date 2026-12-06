// Banks of mist lying between the mountain ranges (ui/theme/menu_scene_3d.gd): soft noise drifting
// sideways, warmed where the arcane circle's light falls on it (`warm_x`, across the bank, 0..1), fading
// out at every edge so the quad never shows.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

uniform vec3 color : source_color = vec3(0.17, 0.13, 0.24);
uniform vec3 warm : source_color = vec3(0.85, 0.52, 0.26);
uniform float warm_x = 0.6;
uniform float warmth = 0.5;
uniform float density = 0.3;
uniform float drift = 0.25;
uniform float motion = 1.0;
uniform float seed = 0.0;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash12(i), hash12(i + vec2(1.0, 0.0)), f.x), mix(hash12(i + vec2(0.0, 1.0)), hash12(i + vec2(1.0, 1.0)), f.x), f.y);
}

float fbm(vec2 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		s += a * vnoise(p);
		p = p * 2.07 + 0.31;
		a *= 0.5;
	}
	return s;
}

void fragment() {
	float t = TIME * motion;
	vec2 p = vec2(UV.x * 7.0 + t * drift * 0.05 + seed * 17.0, UV.y * 1.8 + seed * 3.0);
	float n = fbm(p + vec2(fbm(p * 0.5 + t * 0.01), 0.0));
	float edge = smoothstep(0.0, 0.45, UV.y) * smoothstep(1.0, 0.6, UV.y) * smoothstep(0.0, 0.18, UV.x) * smoothstep(1.0, 0.82, UV.x);
	float lit = exp(-pow((UV.x - warm_x) / 0.16, 2.0)) * warmth;
	ALBEDO = mix(color, warm, lit);
	ALPHA = clamp(smoothstep(0.3, 0.75, n) * density * edge * (1.0 + lit * 0.5), 0.0, 1.0);
}
