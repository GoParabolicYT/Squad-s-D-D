// Small noise helpers for the board shaders (game/dice/dice_board.gd, tray_surface.gdshader).
// The lattice hash works on integers: a float "fract(sin)"-style hash gives a different value for the same corner
// when the GPU compiler rounds the two cells' arithmetic differently, which shows up as hard seams along the cells.

float bhash(ivec2 c) {
	uvec2 q = uvec2(c);
	q = 1103515245u * ((q >> 1u) ^ q.yx);
	uint n = 1103515245u * (q.x ^ (q.y >> 3u));
	return float(n) * (1.0 / 4294967295.0);
}

// A random value per unit cell (p is floored).
float bh21(vec2 p) {
	return bhash(ivec2(floor(p)));
}

float bvn(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 u = f * f * (3.0 - 2.0 * f);
	ivec2 c = ivec2(i);
	float a = bhash(c);
	float b = bhash(c + ivec2(1, 0));
	float d = bhash(c + ivec2(0, 1));
	float e = bhash(c + ivec2(1, 1));
	return mix(mix(a, b, u.x), mix(d, e, u.x), u.y);
}

float bfbm(vec2 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		s += a * bvn(p);
		p = mat2(vec2(1.6, 1.2), vec2(-1.2, 1.6)) * p + vec2(3.1, 1.7);
		a *= 0.5;
	}
	return s;
}

// Wood: growth rings around the tree's pith, seen in a board cut from it. q.x runs along the grain; q.yz is the
// cross-section (world units). Returns x: latewood (0 earlywood .. 1 the dark band), y: pores (short dark dashes
// along the grain), z: the ring coordinate (for things that follow the rings).
vec3 wood_rings(vec3 q, float seed, float ring_freq) {
	// The log isn't a perfect cylinder: rings drift slowly along the board, with a small short wobble.
	float wander = bfbm(vec2(q.x * 0.35, seed * 17.0)) * 0.22 + bvn(vec2(q.x * 2.2, seed * 23.0 + 5.0)) * 0.012;
	vec2 pith = vec2(0.6 + seed * 1.4, -0.9 - seed * 0.8);
	float r = (length(q.yz - pith) + wander) * ring_freq;
	// Uneven years: some rings wide, some tight.
	r += bvn(vec2(r * 0.23, seed * 31.0)) * 1.4;
	float ring = fract(r);
	float late = smoothstep(0.45, 0.88, ring) * (1.0 - smoothstep(0.93, 1.0, ring));
	float pn = bvn(vec2(q.x * 55.0, r * 9.0));
	float pores = smoothstep(0.7, 0.9, pn) * (1.0 - 0.7 * late);
	return vec3(late, pores, r);
}
