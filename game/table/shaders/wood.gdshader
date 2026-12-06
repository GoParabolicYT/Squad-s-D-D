// Procedural oiled wood for the table and the board's carved frame: long grain along `grain_axis`,
// growth rings, fine pores and a satin finish. World-space, so pieces line up without UVs.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform vec4 dark : source_color = vec4(0.16, 0.085, 0.045, 1.0);
uniform vec4 light : source_color = vec4(0.42, 0.24, 0.12, 1.0);
uniform float scale = 0.35;            // grain features per metre
uniform int grain_axis = 0;            // 0 = along x, 1 = along z
uniform float plank_m = 2.4;           // plank width (0 = no planks)
uniform float roughness_base = 0.48;

varying vec3 wpos;
varying vec3 wnrm;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
float fbm(vec2 p) { return vnoise(p) * 0.5 + vnoise(p * 2.03) * 0.25 + vnoise(p * 4.1) * 0.125 + vnoise(p * 8.3) * 0.0625; }

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 p = wpos * scale;
	// along = direction of the grain, across = across it (use y on vertical faces so edges read as end grain)
	float along = grain_axis == 0 ? p.x : p.z;
	float across = grain_axis == 0 ? p.z : p.x;
	if (abs(wnrm.y) < 0.5) {
		across = abs(dot(wnrm.xz, grain_axis == 0 ? vec2(0, 1) : vec2(1, 0))) > 0.5 ? p.y * 3.0 : across;
	}
	float plank = plank_m > 0.0 ? floor((grain_axis == 0 ? wpos.z : wpos.x) / plank_m) : 0.0;
	float seam = plank_m > 0.0 ? abs(fract((grain_axis == 0 ? wpos.z : wpos.x) / plank_m) - 0.5) : 0.0;
	float warp = fbm(vec2(along * 0.35, across * 2.0 + plank * 7.3)) * 2.2;
	float rings = fract(across * 6.0 + warp + plank * 0.37);
	float ring_line = smoothstep(0.0, 0.18, rings) * smoothstep(1.0, 0.55, rings);
	float pores = vnoise(vec2(along * 60.0, across * 900.0)) * 0.35;
	float tone = clamp(0.35 + ring_line * 0.45 + fbm(vec2(along * 0.2, plank * 3.1)) * 0.3 - pores * 0.4, 0.0, 1.0);
	vec3 col = mix(dark.rgb, light.rgb, tone);
	col *= mix(0.7, 1.0, smoothstep(0.495, 0.47, seam));  // dark plank seams
	ALBEDO = col;
	ROUGHNESS = roughness_base + pores * 0.3;
	SPECULAR = 0.45;
}
