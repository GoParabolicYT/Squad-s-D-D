shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// Light focused through a clear die onto the felt (DiceFeel puts one beside every gem or glass die, on the side
// away from the key light): a slowly moving net of bright lines and a focused core, tinted by the die. It is
// added on top of the felt, so it reads as light, and it shifts as the die turns (drift).

uniform vec3 tint : source_color = vec3(1.0);
uniform float strength = 1.0;
uniform vec2 drift = vec2(0.0);
uniform float speed = 0.3;
uniform float scale = 5.0;
uniform int detail = 2;  // pattern layers: 1 on Low

vec2 hash2(vec2 p) {
	p = vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)));
	return fract(sin(p) * 43758.5453);
}

// Distance between the nearest two moving cell points: small along cell borders, which become the bright lines.
float cell_edges(vec2 p, float t) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	float d1 = 8.0;
	float d2 = 8.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 g = vec2(float(x), float(y));
			vec2 o = hash2(i + g);
			o = 0.5 + 0.42 * sin(t + 6.2831 * o);
			float d = length(g + o - f);
			if (d < d1) {
				d2 = d1;
				d1 = d;
			} else if (d < d2) {
				d2 = d;
			}
		}
	}
	return d2 - d1;
}

void fragment() {
	vec2 q = UV - 0.5;
	float d = length(q * vec2(1.0, 1.3)) * 2.0;
	float fall = smoothstep(1.0, 0.1, d);
	float t = TIME * speed;
	vec2 p = q * scale + drift;
	// Bend the cell borders into the soft curves real caustics have.
	p += 0.35 * vec2(sin(p.y * 1.7 + t * 0.8), cos(p.x * 1.5 - t * 0.6));
	float e1 = cell_edges(p, t);
	// Fine filaments, strongest near the focus and gone by the rim (no wide web of lines).
	float lines = exp(-e1 * e1 * 120.0);
	if (detail > 1) {
		float e2 = cell_edges(p * 1.8 + vec2(7.3, 1.7), t * 1.4 + 2.0);
		lines = lines * 0.65 + 0.35 * exp(-e2 * e2 * 160.0);
	}
	lines *= fall * fall;
	// The focus: a tight bright spot inside a soft pool of tinted light.
	float core = exp(-d * d * 12.0) * 0.55;
	float pool = exp(-d * d * 3.0) * 0.14;
	// Focused light is brighter than the body colour it passed through: lean toward white where it's strongest.
	vec3 col = mix(tint, vec3(1.0), clamp(0.3 * lines + 0.35 * core, 0.0, 1.0));
	ALBEDO = col * (lines * 0.55 + core + pool) * fall * strength;
}
