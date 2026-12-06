// The menu's mountains (ui/theme/menu_scene_3d.gd): dark violet rock that lightens with height, and
// pale snow on high slopes that face the sky. Shadows stay violet, never black (docs/ART_DIRECTION.md).
shader_type spatial;
render_mode diffuse_lambert, specular_disabled, cull_disabled;

uniform vec3 rock : source_color = vec3(0.07, 0.058, 0.09);
uniform vec3 rock_high : source_color = vec3(0.12, 0.105, 0.155);
uniform vec3 snow : source_color = vec3(0.55, 0.6, 0.76);
uniform float snow_line = 40.0;
uniform float rim = 0.0;

varying vec3 wpos;
varying vec3 wnorm;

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

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	float n = vnoise(wpos.xz * 0.18) * 0.6 + vnoise(wpos.xz * 0.9) * 0.4;
	vec3 base = mix(rock, rock_high, smoothstep(0.0, snow_line * 1.1, wpos.y));
	float s = smoothstep(snow_line - 4.0, snow_line + 8.0, wpos.y + (n - 0.5) * 14.0) * smoothstep(0.5, 0.82, wnorm.y + (n - 0.5) * 0.3);
	ALBEDO = mix(base * (0.8 + 0.4 * n), snow, s * 0.85);
	ROUGHNESS = 0.8;
	// Rim light only where asked: from this low viewpoint most slopes are seen at a grazing angle, and a rim
	// term would light them all.
	RIM = rim;
	RIM_TINT = 0.15;
}
