// Paints the sample dungeon's battle-map image once (a stand-in for an imported map): flagstone floors in
// the rooms, rough dark rock elsewhere, soft shadow along the walls and a scatter of rubble. `rooms` is a
// one-pixel-per-cell mask (R = floor, G = rubble), sampled smoothly; the rug is drawn from `rug_rect`.
shader_type canvas_item;

uniform sampler2D rooms : filter_linear;
uniform vec2 cells = vec2(26.0, 17.0);
uniform vec4 rug_rect = vec4(0.0);   // x0, y0, x1, y1 in cells; empty = no rug

// aliasing-free band between depths a and b (cells)
float band(float d, float a, float b) {
	float w = 0.012;
	return smoothstep(a - w, a + w, d) * (1.0 - smoothstep(b - w, b + w, d));
}

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
vec2 hash2(vec2 p) { return fract(sin(vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
float fbm(vec2 p) { return vnoise(p) * 0.5 + vnoise(p * 2.1) * 0.25 + vnoise(p * 4.3) * 0.125 + vnoise(p * 8.7) * 0.0625; }

// distance to the nearest flagstone edge (irregular stones, about 2 per cell)
vec2 voronoi(vec2 x) {
	vec2 n = floor(x); vec2 f = fract(x);
	float d1 = 8.0; float d2 = 8.0; vec2 id = vec2(0.0);
	for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
		vec2 g = vec2(float(i), float(j));
		vec2 o = 0.5 + 0.38 * (hash2(n + g) - 0.5) * 2.0 * 0.5;
		vec2 r = g + o - f;
		float d = max(abs(r.x), abs(r.y)) * 0.75 + length(r) * 0.25;
		if (d < d1) { d2 = d1; d1 = d; id = n + g; } else if (d < d2) { d2 = d; }
	}
	return vec2(d2 - d1, hash(id));
}

float floor_at(vec2 c) { return texture(rooms, c / cells).r; }

void fragment() {
	vec2 c = UV * cells;                       // cell coordinates
	vec4 m = texture(rooms, UV);
	float fl = smoothstep(0.35, 0.65, m.r);
	// blurred floor mask for wall shadows (ambient occlusion painted in)
	float ao = 0.0;
	for (int k = 0; k < 8; k++) {
		float a = float(k) * 0.785398;
		ao += floor_at(c + vec2(cos(a), sin(a)) * 0.45);
	}
	ao = smoothstep(2.5, 8.0, ao);
	vec2 v = voronoi(c * 1.6);
	float grout = smoothstep(0.02, 0.09, v.x);
	vec3 stone = mix(vec3(0.43, 0.40, 0.36), vec3(0.56, 0.52, 0.45), v.y);
	stone *= 0.82 + fbm(c * 3.0) * 0.36;
	stone = mix(stone * 0.55, stone, grout);
	stone *= mix(0.95, 1.05, vnoise(c * 0.5));
	// cracks
	float crack = smoothstep(0.012, 0.0, abs(fbm(c * 1.7) - 0.5)) * 0.5;
	stone *= 1.0 - crack;
	// rug: a deep red field, navy and gold borders, a diamond medallion, worn patches and end fringes
	vec2 rlo = rug_rect.xy;
	vec2 rhi = rug_rect.zw;
	if (rhi.x > rlo.x) {
		vec2 ctr = (rlo + rhi) * 0.5;
		vec2 hs = (rhi - rlo) * 0.5;
		vec2 lp = c - ctr;
		float edge = max(abs(lp.x) - hs.x, abs(lp.y) - hs.y);   // < 0 inside
		float d = -edge;                                          // depth into the rug
		vec3 field = vec3(0.42, 0.075, 0.07);
		float lat = abs(fract((lp.x + lp.y) * 1.4) - 0.5) + abs(fract((lp.x - lp.y) * 1.4) - 0.5);
		field *= 0.88 + 0.16 * smoothstep(0.46, 0.5, lat) - 0.08 * smoothstep(0.12, 0.08, lat);
		vec3 gold = vec3(0.74, 0.56, 0.24);
		vec3 navy = vec3(0.09, 0.1, 0.22);
		vec3 rc = field;
		rc = mix(rc, navy, 1.0 - smoothstep(0.44, 0.47, d));
		rc = mix(rc, gold, band(d, 0.0, 0.07));
		rc = mix(rc, gold, band(d, 0.2, 0.27));
		rc = mix(rc, gold, band(d, 0.5, 0.53));
		// little gold diamonds along the navy border
		vec2 bp = vec2(abs(lp.x) > hs.x - 0.47 ? lp.y : lp.x, 0.0);
		float dd = abs(fract(bp.x * 2.0) - 0.5) * 0.6 + abs(d - 0.36);
		rc = mix(rc, gold * 0.9, (1.0 - smoothstep(0.06, 0.075, dd)) * step(0.3, d) * step(d, 0.42));
		// medallion
		float md = abs(lp.x) / max(hs.x - 0.6, 0.1) + abs(lp.y) / max(hs.y - 0.6, 0.1);
		rc = mix(rc, gold, band(-md, -0.62, -0.55));
		rc = mix(rc, navy, 1.0 - smoothstep(0.5, 0.53, md));
		rc = mix(rc, gold, band(-md, -0.3, -0.25));
		rc = mix(rc, vec3(0.6, 0.16, 0.09), 1.0 - smoothstep(0.17, 0.2, md));
		// weave and wear
		rc *= 0.86 + vnoise(c * 60.0) * 0.12 + sin((c.x + c.y * 0.15) * 190.0) * 0.025;
		rc = mix(rc, rc * 0.72 + vec3(0.04, 0.035, 0.03), smoothstep(0.62, 0.82, fbm(c * 1.4 + 3.1)) * 0.6);
		float inside = 1.0 - smoothstep(-0.012, 0.012, edge);
		// fringe past the short ends, and a soft contact shadow round the rug
		float ends = step(abs(lp.y), hs.y - 0.02) * band(abs(lp.x) - hs.x, 0.0, 0.16);
		float thread = smoothstep(0.35, 0.5, abs(fract(lp.y * 22.0) - 0.5) * 2.0);
		stone *= 1.0 - 0.35 * (1.0 - smoothstep(0.0, 0.14, edge)) * (1.0 - inside);
		stone = mix(stone, vec3(0.78, 0.7, 0.55) * (0.8 + 0.2 * vnoise(c * 30.0)), ends * thread * 0.95);
		stone = mix(stone, rc, inside);
	}
	// rubble
	float rub = smoothstep(0.35, 0.7, m.g);
	vec2 rv = voronoi(c * 6.0);
	float pebble = smoothstep(0.03, 0.12, rv.x) * step(0.45, hash(floor(c * 6.0) + 1.7));
	stone = mix(stone, mix(vec3(0.3, 0.28, 0.25), vec3(0.55, 0.5, 0.42), rv.y) * (0.6 + pebble * 0.5), rub * pebble);
	// rock outside the rooms
	vec3 rock = mix(vec3(0.07, 0.065, 0.075), vec3(0.16, 0.15, 0.15), fbm(c * 2.2));
	rock *= 0.8 + vnoise(c * 11.0) * 0.4;
	vec3 col = mix(rock, stone * mix(0.45, 1.0, ao), fl);
	// a dark rim where floor meets rock
	float rim = fl * (1.0 - smoothstep(0.65, 0.95, m.r));
	col *= 1.0 - rim * 0.4;
	COLOR = vec4(col, 1.0);
}
