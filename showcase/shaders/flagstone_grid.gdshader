// Lantern board: one flagstone per 5-ft square. Bevelled, individually tinted and tilted stones, cracks,
// moss creeping out of the joints and a few rain puddles (SSR reflects the fire in them). A thin brass
// inlay runs down every joint so the tactical grid always reads (ART_DIRECTION principle 1) without
// glowing like neon; it carries just enough emission to stay visible in shadow.
shader_type spatial;

uniform sampler2D noise_tex : hint_default_white, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D noise_nrm : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform float cell = 1.524;
uniform vec3 stone_a : source_color = vec3(0.19, 0.18, 0.175);
uniform vec3 stone_b : source_color = vec3(0.45, 0.42, 0.38);
uniform vec3 joint_color : source_color = vec3(0.045, 0.05, 0.035);
uniform vec3 moss_color : source_color = vec3(0.08, 0.12, 0.045);
uniform vec3 inlay_color : source_color = vec3(0.86, 0.64, 0.30);
uniform float inlay_glow = 0.35;
uniform float puddles = 1.0;

varying vec3 wpos;
varying vec3 wnrm;

float h12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// Value noise (0..1) worked out in the shader: no texture and no mip level, so masks built on it keep their
// shape at any render resolution, FSR step or tier mip bias.
float vn(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(h12(i), h12(i + vec2(1.0, 0.0)), u.x), mix(h12(i + vec2(0.0, 1.0)), h12(i + vec2(1.0, 1.0)), u.x), u.y);
}

float bevel(vec2 g) {
	vec2 f = abs(fract(g) - 0.5);
	return -smoothstep(0.425, 0.485, max(f.x, f.y));
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec2 p = wpos.xz;
	vec2 g = p / cell + 0.5;
	vec2 id = floor(g);
	vec2 f = fract(g) - 0.5;
	float e = max(abs(f.x), abs(f.y));
	float hs = h12(id);
	float hs2 = h12(id + 7.3);
	float eps = 0.004;
	float h0 = bevel(g);
	float depth = 0.05;
	vec3 nb = normalize(vec3(-(bevel(g + vec2(eps, 0.0)) - h0) / (eps * cell) * depth, 1.0, -(bevel(g + vec2(0.0, eps)) - h0) / (eps * cell) * depth));
	vec3 tilt = vec3(hs - 0.5, 0.0, hs2 - 0.5) * 0.05;
	float big = texture(noise_tex, p * 0.09 + hs * 3.0).r;
	float mid = texture(noise_tex, p * 0.35 + hs2 * 5.0).r;
	float fine = texture(noise_tex, p * 1.6).r;
	vec3 dn = texture(noise_nrm, p * 0.6 + hs).rgb * 2.0 - 1.0;
	vec3 n = normalize(nb + tilt + vec3(dn.x, 0.0, dn.y) * 0.35);
	vec3 c = mix(stone_a, stone_b, clamp(mid * 0.65 + fine * 0.25 + (hs - 0.5) * 0.5 + 0.1, 0.0, 1.0));
	c *= mix(0.85, 1.08, big);
	float crack = smoothstep(0.02, 0.0, abs(mid - 0.5)) * step(0.55, hs2) * (1.0 - smoothstep(0.38, 0.44, e));
	c *= 1.0 - crack * 0.6;
	float joint = smoothstep(0.452, 0.488, e);
	float mossy = smoothstep(0.38, 0.62, big + fine * 0.3);
	float creep = smoothstep(0.40, 0.48, e) * smoothstep(0.55, 0.75, big + fine * 0.4) * 0.8;
	c = mix(c, moss_color * (0.8 + fine * 0.5), creep);
	c = mix(c, mix(joint_color, moss_color, mossy), joint);
	float inlay = smoothstep(0.013, 0.006, 0.5 - e);
	// puddles: in low spots and along joints. Their mask is world-space value noise, never a mipmapped texture:
	// the sampler's mip (render resolution, FSR) and the tier's mip bias would move its edges. fwidth only
	// softens the edge, which stays in place.
	float pn = vn(p * 0.55 + 0.37) * 0.7 + vn(p * 1.3 + 4.1) * 0.3 + (vn(p * 9.0) - 0.5) * 0.04;
	float pw = max(0.0125, fwidth(pn));
	float pud = smoothstep(0.7 - pw, 0.7 + pw, pn) * puddles;
	pud *= 1.0 - inlay;
	float side = 1.0 - smoothstep(0.6, 0.9, wnrm.y);
	vec3 alb = mix(c, c * 0.5, pud);
	alb = mix(alb, inlay_color, inlay);
	ALBEDO = mix(alb, stone_a * 0.8, side);
	METALLIC = inlay * 0.9 * (1.0 - side);
	ROUGHNESS = mix(mix(mix(0.84, 0.72, fine), 0.95, joint), 0.35, inlay);
	ROUGHNESS = mix(ROUGHNESS, 0.04, pud);
	SPECULAR = mix(0.35, 0.5, pud);
	vec3 nf = mix(n, vec3(0.0, 1.0, 0.0), pud * 0.92);
	NORMAL = normalize((VIEW_MATRIX * vec4(mix(nf, normalize(wnrm), side), 0.0)).xyz);
	EMISSION = inlay_color * inlay * inlay_glow * (1.0 - side);
	AO = 1.0 - joint * 0.35;
}
