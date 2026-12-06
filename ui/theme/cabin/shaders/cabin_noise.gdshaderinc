// Small noise helpers for the cabin's shaders (ui/theme/cabin/shaders/).

float cn_hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

vec2 cn_hash22(vec2 p) {
	float n = cn_hash21(p);
	return vec2(n, cn_hash21(p + n + 17.17));
}

float cn_value(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = cn_hash21(i);
	float b = cn_hash21(i + vec2(1.0, 0.0));
	float c = cn_hash21(i + vec2(0.0, 1.0));
	float d = cn_hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float cn_fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		v += a * cn_value(p);
		p = p * 2.03 + vec2(1.7, 9.2);
		a *= 0.5;
	}
	return v;
}

// Distance to the nearest cell point (0 at a point, ~1 between): bubbles and frost crystals.
float cn_cells(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	float best = 8.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 g = vec2(float(x), float(y));
			vec2 o = cn_hash22(i + g);
			best = min(best, length(g + o - f));
		}
	}
	return best;
}
