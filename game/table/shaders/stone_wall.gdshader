// Hand-cut stone blocks for the dungeon's 3D walls (the hybrid look: painted floor, 3D walls). Triplanar in
// world space, so a wall of any length tiles cleanly. Mortar lines, chipped edges, cool shadows.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform vec4 stone_a : source_color = vec4(0.36, 0.34, 0.33, 1.0);
uniform vec4 stone_b : source_color = vec4(0.25, 0.24, 0.26, 1.0);
uniform vec4 mortar : source_color = vec4(0.12, 0.11, 0.12, 1.0);
uniform vec2 block = vec2(0.62, 0.34);   // block width and height, metres
uniform float top_moss = 0.0;

varying vec3 wpos;
varying vec3 wnrm;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

vec3 bricks(vec2 uv, out float rough) {
	vec2 b = uv / block;
	float row = floor(b.y);
	b.x += mod(row, 2.0) * 0.5 + hash(vec2(row, 3.1)) * 0.3;
	vec2 id = floor(b);
	vec2 f = fract(b);
	float jag = vnoise(uv * 23.0) * 0.06;
	float edge = min(min(f.x, 1.0 - f.x) * block.x, min(f.y, 1.0 - f.y) * block.y) - jag;
	float m = smoothstep(0.012, 0.03, edge);
	float tone = hash(id);
	vec3 s = mix(stone_b.rgb, stone_a.rgb, tone) * (0.85 + vnoise(uv * 9.0) * 0.3);
	s *= 0.92 + smoothstep(0.03, 0.09, edge) * 0.08;
	rough = mix(0.95, 0.78, m);
	return mix(mortar.rgb, s, m);
}

void fragment() {
	vec3 n = abs(wnrm);
	float r1; float r2; float r3;
	vec3 cx = bricks(vec2(wpos.z, wpos.y), r1);
	vec3 cz = bricks(vec2(wpos.x, wpos.y), r2);
	vec3 cy = bricks(wpos.xz * 1.3, r3);
	vec3 w = pow(n, vec3(6.0));
	w /= (w.x + w.y + w.z);
	vec3 col = cx * w.x + cy * w.y + cz * w.z;
	ALBEDO = col;
	ROUGHNESS = r1 * w.x + r3 * w.y + r2 * w.z;
	SPECULAR = 0.35;
}
