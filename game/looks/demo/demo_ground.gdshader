shader_type spatial;
// The looks demo's ground (game/looks/demo/looks_demo.gd): grass and bare earth with a path, which shows the
// weather the way the real maps will (the looks' global inputs): wet ground darkens and turns glossy, snow lies
// on the flats. Demo only; the maps' own ground shaders read the same values from the shader globals.

uniform vec3 grass : source_color = vec3(0.2, 0.3, 0.1);
uniform vec3 earth : source_color = vec3(0.32, 0.25, 0.16);
uniform vec3 stone : source_color = vec3(0.42, 0.41, 0.38);
uniform float wetness = 0.0;
uniform float snow = 0.0;
uniform float base_roughness = 0.9;

varying vec3 wpos;

float h21(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vn(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h21(i), h21(i + vec2(1.0, 0.0)), f.x), mix(h21(i + vec2(0.0, 1.0)), h21(i + vec2(1.0, 1.0)), f.x), f.y);
}

float fbm(vec2 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		s += vn(p) * a;
		p = p * 2.03 + vec2(1.7, 9.2);
		a *= 0.5;
	}
	return s;
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = wpos.xz;
	float patchy = fbm(p * 0.18);
	float fine = fbm(p * 2.5);
	// A path from the camera toward the cottage.
	float path = 1.0 - smoothstep(0.6, 1.4, abs(p.x - sin(p.y * 0.25) * 1.5));
	path *= smoothstep(12.0, 6.0, p.y) * smoothstep(-14.0, -8.0, p.y);
	vec3 col = mix(grass * (0.7 + 0.6 * fine), earth * (0.8 + 0.4 * fine), clamp(smoothstep(0.55, 0.75, patchy) + path, 0.0, 1.0));
	col = mix(col, stone * (0.8 + 0.4 * fine), smoothstep(0.78, 0.86, fbm(p * 0.6 + 4.0)) * 0.8);
	float rough = base_roughness;
	// Wet: darker, glossier, puddles in the hollows.
	float puddle = smoothstep(0.58, 0.66, patchy + path * 0.3) * wetness;
	col *= 1.0 - 0.35 * wetness;
	rough = mix(rough, 0.35, wetness * 0.6);
	rough = mix(rough, 0.05, puddle);
	col = mix(col, col * 0.6, puddle);
	// Snow settles first on the open ground, last on the path.
	float cover = smoothstep(1.0 - snow, 1.0 - snow + 0.25, fbm(p * 0.9 + 11.0) * 0.7 + 0.3 - path * 0.3);
	col = mix(col, vec3(0.86, 0.89, 0.94), cover);
	rough = mix(rough, 0.7, cover);
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = 0.5;
}
