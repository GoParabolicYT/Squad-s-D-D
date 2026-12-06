shader_type canvas_item;
render_mode blend_disabled, unshaded;
// Bakes the felt's fibre map once per run (DiceBoard, Field Manual A034 detail normals / A044 fabric sheen): a
// seamless tile of fibres for the pile shells (felt_pile.gdshader). Drawn into a SubViewport `size` texels square,
// read back and mipmapped, so the shells read one texture instead of evaluating noise 12 times per pixel.
//
// Heights are in pile heights (0 at the cloth, 1 at the tallest tip). Per texel:
//   R = top of the fibres here, G = bottom (fibres standing clear of the mat start above the cloth),
//   B = the fibre's shade (one value per fibre), A = a second random per fibre (hue and glint).
// Wool fibres are crimped (they wave), so every fibre here is a wavy strand, never a straight blade. Four kinds,
// all wrapped at the tile edge so the tile repeats without a seam:
//   the mat: fibres lying flat every which way, felted together;
//   loops: fibres arching up out of the mat;
//   fuzz: short hairs standing up, leaning a little along the nap, each a slanted strand through the shells;
//   strays: a few long hairs standing proud of the rest, which catch the light.
// Clumps (a slow noise) make some patches fuller than others, which is what remains at a distance (in the mips).

uniform float size = 4096.0;
uniform vec2 nap = vec2(0.94, 0.34);

uint pcg(uint v) {
	uint state = v * 747796405u + 2891336453u;
	uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
	return (word >> 22u) ^ word;
}

float rnd(inout uint s) {
	s = pcg(s);
	return float(s) * (1.0 / 4294967295.0);
}

uint cell_seed(ivec2 c, int n, uint layer) {
	ivec2 w = ((c % n) + n) % n;
	return pcg(uint(w.x) + pcg(uint(w.y) * 7919u + pcg(layer)));
}

// Value noise with a lattice of `n` cells across the tile, wrapped.
float wnoise(vec2 t, int n, uint layer) {
	vec2 p = t * float(n);
	vec2 i = floor(p);
	vec2 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	ivec2 c = ivec2(i);
	uint s00 = cell_seed(c, n, layer);
	uint s10 = cell_seed(c + ivec2(1, 0), n, layer);
	uint s01 = cell_seed(c + ivec2(0, 1), n, layer);
	uint s11 = cell_seed(c + ivec2(1, 1), n, layer);
	float a = rnd(s00);
	float b = rnd(s10);
	float d = rnd(s01);
	float e = rnd(s11);
	return mix(mix(a, b, f.x), mix(d, e, f.x), f.y);
}

// Distance from p to the segment a-b (x) and how far along it the nearest point is (y, 0..1).
vec2 seg(vec2 p, vec2 a, vec2 b) {
	vec2 pa = p - a;
	vec2 ba = b - a;
	float t = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-6), 0.0, 1.0);
	return vec2(length(pa - ba * t), t);
}

vec2 turn(vec2 v, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec2(c * v.x - s * v.y, s * v.x + c * v.y);
}

// A crimped fibre centred on c, running along `dir` for `hl` either side, waving sideways by `amp` with `waves`
// crests. x = distance from p to the fibre, y = how far along it p is (0..1).
vec2 crimp(vec2 p, vec2 c, vec2 dir, float hl, float amp, float waves, float phase) {
	vec2 q = p - c;
	float along = dot(q, dir);
	float t = clamp(along / (2.0 * hl) + 0.5, 0.0, 1.0);
	float side = dot(q, vec2(-dir.y, dir.x));
	float k = waves * TAU;
	float wave = amp * sin(t * k + phase);
	float slope = amp * k / (2.0 * hl) * cos(t * k + phase);
	float ends = max(abs(along) - hl, 0.0);
	return vec2(length(vec2(ends, (side - wave) / sqrt(1.0 + slope * slope))), t);
}

void fragment() {
	vec2 px = UV * size;                 // texel position in the tile
	float clump = wnoise(UV, 12, 91u) * 0.6 + wnoise(UV, 40, 92u) * 0.4;
	// The mat's floor: the cloth is never bare.
	float hi = 0.14 + 0.1 * clump;
	float lo = 0.0;
	float shade = 0.4 + 0.2 * wnoise(UV, 128, 93u);
	float id = 0.5;
	float top_of = -1.0;                 // the highest fibre so far owns the shade

	// The mat: cells of 64 texels, crimped fibres lying flat in every direction.
	{
		float cs = 64.0;
		int n = int(size / cs);
		ivec2 c0 = ivec2(floor(px / cs));
		for (int j = -1; j <= 1; j++) {
			for (int i = -1; i <= 1; i++) {
				ivec2 c = c0 + ivec2(i, j);
				uint s = cell_seed(c, n, 1u);
				for (int k = 0; k < 16; k++) {
					vec2 centre = (vec2(c) + vec2(rnd(s), rnd(s))) * cs;
					vec2 dir = turn(nap, (rnd(s) - 0.5) * 5.6);
					float hl = mix(16.0, 54.0, rnd(s));
					float amp = mix(1.0, 4.5, rnd(s));
					float waves = mix(0.8, 3.2, rnd(s));
					float phase = rnd(s) * TAU;
					float width = mix(0.75, 1.5, rnd(s));
					float level = mix(0.2, 0.55, rnd(s)) * (0.8 + 0.4 * clump);
					float sh = rnd(s);
					float idv = rnd(s);
					vec2 d = crimp(px, centre, dir, hl, amp, waves, phase);
					if (d.x < width) {
						float across = sqrt(max(1.0 - (d.x * d.x) / (width * width), 0.0));
						// Felted: fibres dip into the mat and come up again along their length.
						float h = level * (0.8 + 0.2 * sin(d.y * 7.0 + phase)) * (0.8 + 0.2 * across);
						if (h > top_of) {
							top_of = h;
							shade = sh * (0.8 + 0.2 * across);
							id = idv;
						}
						hi = max(hi, h);
					}
				}
			}
		}
	}

	// Loops: cells of 48 texels, crimped fibres arching up out of the mat.
	{
		float cs = 48.0;
		int n = int(size / cs);
		ivec2 c0 = ivec2(floor(px / cs));
		for (int j = -1; j <= 1; j++) {
			for (int i = -1; i <= 1; i++) {
				ivec2 c = c0 + ivec2(i, j);
				uint s = cell_seed(c, n, 2u);
				for (int k = 0; k < 3; k++) {
					vec2 centre = (vec2(c) + vec2(rnd(s), rnd(s))) * cs;
					vec2 dir = turn(nap, (rnd(s) - 0.5) * 6.0);
					float hl = mix(8.0, 36.0, rnd(s));
					float amp = mix(1.0, 3.5, rnd(s));
					float waves = mix(0.5, 2.0, rnd(s));
					float phase = rnd(s) * TAU;
					float width = mix(0.7, 1.3, rnd(s));
					float peak = mix(0.45, 0.8, rnd(s)) * (0.7 + 0.5 * clump);
					float sh = rnd(s);
					float idv = rnd(s);
					vec2 d = crimp(px, centre, dir, hl, amp, waves, phase);
					if (d.x < width) {
						float h = mix(0.25, peak, sin(d.y * PI)) + 0.05;
						hi = max(hi, h);
						if (h > top_of) {
							top_of = h;
							shade = sh;
							id = idv;
						}
					}
				}
			}
		}
	}

	float mat_hi = hi;
	// Fuzz and strays: hairs standing up out of the mat, leaning (mostly along the nap). Along the strand the hair
	// rises from its root to its tip, so the shells slice it into a slanted line, as a hair seen from the side.
	for (int layer = 0; layer < 2; layer++) {
		float cs = layer == 0 ? 16.0 : 96.0;
		int n = int(size / cs);
		ivec2 c0 = ivec2(floor(px / cs));
		for (int j = -1; j <= 1; j++) {
			for (int i = -1; i <= 1; i++) {
				ivec2 c = c0 + ivec2(i, j);
				uint s = cell_seed(c, n, 3u + uint(layer));
				for (int k = 0; k < 2; k++) {
					vec2 root = (vec2(c) + vec2(rnd(s), rnd(s))) * cs;
					vec2 dir = turn(nap, (rnd(s) - 0.5) * (layer == 0 ? 2.6 : 3.2));
					float len = layer == 0 ? mix(3.0, 12.0, rnd(s)) : mix(24.0, 80.0, rnd(s));
					float amp = layer == 0 ? 0.6 : mix(1.5, 5.0, rnd(s));
					float waves = mix(0.4, 1.6, rnd(s));
					float phase = rnd(s) * TAU;
					float width = layer == 0 ? mix(0.6, 1.0, rnd(s)) : mix(0.6, 0.9, rnd(s));
					float base = mix(0.25, 0.45, rnd(s));
					float tip = layer == 0 ? mix(0.6, 0.95, rnd(s)) * (0.8 + 0.3 * clump) : mix(0.88, 1.0, rnd(s));
					float sh = rnd(s);
					float idv = rnd(s);
					float keep = rnd(s);
					bool kept = layer == 0 ? keep < 0.4 + 0.45 * clump : (k == 0 && keep < 0.6);
					if (kept) {
						vec2 d = crimp(px, root + dir * len * 0.5, dir, len * 0.5, amp, waves, phase);
						if (d.x < width) {
							float h = mix(base, tip, d.y);
							float slab = layer == 0 ? 0.13 : 0.1;
							hi = max(hi, h + slab);
							if (h + slab > top_of) {
								// Clear of the mat: air under the hair (the shells below it stay open here).
								lo = h - slab > mat_hi + 0.12 ? h - slab : 0.0;
								top_of = h + slab;
								shade = mix(sh, 1.0, (layer == 0 ? 0.25 : 0.5) * d.y);   // tips catch more light
								id = layer == 0 ? idv : 0.9 + 0.1 * idv;                   // strays glint
							}
						}
					}
				}
			}
		}
	}
	COLOR = vec4(clamp(hi, 0.0, 1.0), clamp(lo, 0.0, 1.0), clamp(shade, 0.0, 1.0), id);
}
