// Lantern stone: triplanar weathered stone for ruins, steps, columns and rocks. Per-object tint, rain
// streaks down the faces, cracks, moss on up-facing surfaces and at the foot, a damp darker base.
// Works on MultiMesh too (the per-object seed comes from MODEL_MATRIX, which includes the instance).
shader_type spatial;

uniform sampler2D noise_tex : hint_default_white, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D noise_nrm : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 stone_a : source_color = vec3(0.25, 0.235, 0.225);
uniform vec3 stone_b : source_color = vec3(0.48, 0.45, 0.41);
uniform vec3 moss_a : source_color = vec3(0.06, 0.09, 0.04);
uniform vec3 moss_b : source_color = vec3(0.15, 0.19, 0.075);
uniform float scale = 0.55;
uniform float moss = 0.55;
uniform float ground_y = -0.32;
uniform float tint_var = 0.22;
uniform float bump = 0.8;
uniform float displace = 0.0;

varying vec3 wpos;
varying vec3 wnrm;
varying vec3 seed_pos;

float h13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

void vertex() {
	if (displace > 0.0) {
		float d = textureLod(noise_tex, VERTEX.xz * 0.9 + VERTEX.y * 0.37 + MODEL_MATRIX[3].xz * 0.1, 0.0).r;
		float d2 = textureLod(noise_tex, VERTEX.zy * 2.1 + 0.5, 0.0).r;
		VERTEX += NORMAL * ((d - 0.5) * displace + (d2 - 0.5) * displace * 0.35);
	}
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	seed_pos = MODEL_MATRIX[3].xyz;
}

vec3 tri_w(vec3 n) {
	vec3 w = pow(abs(n), vec3(6.0));
	return w / (w.x + w.y + w.z);
}

float tri1(vec3 p, vec3 w) {
	return texture(noise_tex, p.zy).r * w.x + texture(noise_tex, p.xz).r * w.y + texture(noise_tex, p.xy).r * w.z;
}

vec3 tri_n(vec3 p, vec3 n, vec3 w) {
	vec2 nx = texture(noise_nrm, p.zy).rg * 2.0 - 1.0;
	vec2 ny = texture(noise_nrm, p.xz).rg * 2.0 - 1.0;
	vec2 nz = texture(noise_nrm, p.xy).rg * 2.0 - 1.0;
	vec3 d = vec3(0.0, nx.y, nx.x) * w.x + vec3(ny.x, 0.0, ny.y) * w.y + vec3(nz.x, nz.y, 0.0) * w.z;
	return normalize(n + d * bump);
}

void fragment() {
	vec3 n = normalize(wnrm);
	vec3 w = tri_w(n);
	vec3 p = wpos * scale;
	float big = tri1(p * 0.25 + 3.1, w);
	float mid = tri1(p, w);
	float fine = tri1(p * 4.0 + 7.7, w);
	float streak = tri1(wpos * vec3(1.6, 0.12, 1.6), w);
	float s = h13(floor(seed_pos * 3.1) + 0.5);
	vec3 c = mix(stone_a, stone_b, clamp(mid * 0.7 + fine * 0.3 + (s - 0.5) * tint_var * 2.0, 0.0, 1.0));
	c *= mix(1.0, 0.62, smoothstep(0.45, 0.75, streak) * (1.0 - abs(n.y)));
	float crack = smoothstep(0.025, 0.0, abs(fine - 0.5)) * smoothstep(0.42, 0.62, big);
	c *= 1.0 - crack * 0.55;
	float hgt = wpos.y - ground_y;
	c *= mix(0.6, 1.0, smoothstep(0.0, 0.9, hgt));
	vec3 nn = tri_n(p * 1.7, n, w);
	float m_top = smoothstep(0.45, 0.85, nn.y) * smoothstep(0.42, 0.62, big + moss * 0.45 - 0.2 + mid * 0.2);
	float m_foot = smoothstep(0.7, 0.0, hgt) * smoothstep(0.35, 0.6, mid + moss * 0.3);
	float m = clamp(max(m_top, m_foot) * moss * 1.6, 0.0, 1.0);
	ALBEDO = mix(c, mix(moss_a, moss_b, fine), m);
	ROUGHNESS = mix(mix(0.76, 0.92, fine), 0.97, m);
	SPECULAR = 0.4;
	NORMAL = normalize((VIEW_MATRIX * vec4(nn, 0.0)).xyz);
	AO = 1.0 - crack * 0.25;
}
