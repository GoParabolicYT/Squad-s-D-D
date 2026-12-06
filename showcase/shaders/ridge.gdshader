// Distant silhouettes on an inward-facing ring: mountains on the far ring, a pine treeline on the near
// one (spikes > 0). Unshaded, coloured for night haze; the depth fog adds the rest of the aerial fade.
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;

uniform vec3 base_color : source_color = vec3(0.018, 0.022, 0.045);
uniform vec3 rim_color : source_color = vec3(0.16, 0.2, 0.34);
uniform vec3 haze_color : source_color = vec3(0.05, 0.05, 0.10);
uniform float ridge_low = 0.35;
uniform float ridge_high = 0.95;
uniform float freq = 3.0;
uniform float spikes = 0.0;
uniform float seed = 0.0;

float h12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vn(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h12(i), h12(i + vec2(1.0, 0.0)), f.x), mix(h12(i + vec2(0.0, 1.0)), h12(i + vec2(1.0, 1.0)), f.x), f.y);
}

float fbm2(vec2 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 6; i++) {
		s += a * vn(p);
		p = p * 2.07 + 3.1;
		a *= 0.5;
	}
	return s;
}

void fragment() {
	float a = UV.x * 6.2831853;
	vec2 c = vec2(cos(a), sin(a)) * freq + seed;
	float ridge = mix(ridge_low, ridge_high, fbm2(c));
	if (spikes > 0.0) {
		float cells = UV.x * spikes;
		float f = fract(cells);
		float hh = h12(vec2(floor(cells), seed));
		ridge += (0.5 - abs(f - 0.5)) * 2.0 * (0.05 + 0.08 * hh) - 0.05;
	}
	float v = 1.0 - UV.y;
	if (v > ridge) {
		discard;
	}
	float rim = smoothstep(ridge - 0.025, ridge, v);
	vec3 col = mix(haze_color, base_color, smoothstep(0.0, 0.6, v));
	ALBEDO = mix(col, rim_color, rim * 0.45);
}
