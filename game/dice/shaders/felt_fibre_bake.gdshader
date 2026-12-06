shader_type canvas_item;
render_mode blend_disabled, unshaded;
// Bakes the felt's fibre map once per run (DiceBoard, Field Manual A034 detail normals / A044 fabric sheen): a
// seamless tile of fibres for the pile shells (felt_pile.gdshader). Drawn piece by piece (`offset`, one piece a
// frame) into a small SubViewport, read back into one `size`-texel image and mipmapped, so the shells read one
// texture instead of evaluating noise a dozen times per pixel.
//
// Heights are in pile heights (0 at the cloth, 1 at the tallest tip). Per texel:
//   R = top of the highest fibre here, G = its bottom (a fibre is a thin band of height, not a wall down to the
//   cloth, so the pile is airy and fibres show as strands from the side), B = that fibre's shade (one value per
//   fibre; the pile shader hashes a second random from it), A = the felted floor's height under everything.
// Wool fibres are crimped (they wave), so every fibre here is a wavy strand, never a straight blade. Four kinds,
// all wrapped at the tile edge so the tile repeats without a seam:
//   the mat: fibres lying flat every which way, felted together;
//   loops: fibres arching up out of the mat;
//   fuzz: short hairs standing up, leaning a little along the nap, each a slanted strand through the shells;
//   strays: a few long hairs standing proud of the rest, which catch the light.
// Clumps (a slow noise) make some patches fuller than others, which is what remains at a distance (in the mips).
// Cost: every fibre reaches at most half a cell from its cell's middle, so each texel looks at 2 x 2 cells, and
// one hash gives a fibre four random numbers.

uniform float size = 4096.0;            // texels across the whole map
uniform vec2 offset = vec2(0.0);        // this piece's corner in the map (texels)
uniform float piece = 1024.0;           // texels across this piece
uniform vec2 nap = vec2(0.94, 0.34);

// Four random numbers from four integers (Jarzynski & Olano's pcg4d).
vec4 h4(uvec4 v) {
	v = v * 1664525u + 1013904223u;
	v.x += v.y * v.w;
	v.y += v.z * v.x;
	v.z += v.x * v.y;
	v.w += v.y * v.z;
	v ^= v >> 16u;
	v.x += v.y * v.w;
	v.y += v.z * v.x;
	v.z += v.x * v.y;
	v.w += v.y * v.z;
	return vec4(v) * (1.0 / 4294967295.0);
}

// The cell's randoms for fibre k of a layer, the cell wrapped so the map repeats.
vec4 cell_rand(ivec2 c, int n, uint layer, uint k) {
	ivec2 w = ((c % n) + n) % n;
	return h4(uvec4(uint(w.x), uint(w.y), layer, k));
}

// Value noise with a lattice of `n` cells across the map, wrapped.
float wnoise(vec2 t, int n, uint layer) {
	vec2 p = t * float(n);
	vec2 i = floor(p);
	vec2 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	ivec2 c = ivec2(i);
	float a = cell_rand(c, n, layer, 0u).x;
	float b = cell_rand(c + ivec2(1, 0), n, layer, 0u).x;
	float d = cell_rand(c + ivec2(0, 1), n, layer, 0u).x;
	float e = cell_rand(c + ivec2(1, 1), n, layer, 0u).x;
	return mix(mix(a, b, f.x), mix(d, e, f.x), f.y);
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
	vec2 px = offset + UV * piece;          // texel position in the map
	vec2 uv = px / size;
	float clump = wnoise(uv, 12, 91u) * 0.6 + wnoise(uv, 40, 92u) * 0.4;
	// The mat's floor: the cloth is never bare.
	float floor_h = 0.12 + 0.1 * clump;
	float hi = floor_h;
	float lo = 0.0;
	float shade = 0.4 + 0.2 * wnoise(uv, 128, 93u);
	float top_of = -1.0;                    // the highest fibre so far owns the shade

	// The mat: cells of 64 texels, 14 crimped fibres each lying flat in every direction.
	{
		float cs = 64.0;
		int n = int(size / cs);
		ivec2 c0 = ivec2(floor(px / cs - 0.5));
		for (int j = 0; j <= 1; j++) {
			for (int i = 0; i <= 1; i++) {
				ivec2 c = c0 + ivec2(i, j);
				for (int k = 0; k < 14; k++) {
					vec4 r1 = cell_rand(c, n, 1u, uint(k) * 2u);
					vec4 r2 = cell_rand(c, n, 1u, uint(k) * 2u + 1u);
					vec2 centre = (vec2(c) + r1.xy) * cs;
					vec2 dir = turn(nap, (r1.z - 0.5) * 5.6);
					float amp = mix(1.0, 3.0, r2.x);
					float hl = mix(12.0, 28.0, r1.w) - amp;
					float waves = mix(0.6, 2.4, r2.y);
					float phase = r2.z * TAU;
					float width = mix(0.75, 1.5, fract(r2.w * 7.0));
					vec2 d = crimp(px, centre, dir, hl, amp, waves, phase);
					if (d.x < width) {
						float level = mix(0.2, 0.55, r2.w) * (0.8 + 0.4 * clump);
						float across = sqrt(max(1.0 - (d.x * d.x) / (width * width), 0.0));
						// Felted: fibres dip into the mat and come up again along their length.
						float h = level * (0.8 + 0.2 * sin(d.y * 7.0 + phase)) * (0.8 + 0.2 * across);
						if (h > top_of) {
							top_of = h;
							lo = max(h - 0.09 * (0.6 + 0.4 * across), 0.0);
							shade = fract(r1.x * 13.0 + r2.y * 7.0) * (0.8 + 0.2 * across);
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
		ivec2 c0 = ivec2(floor(px / cs - 0.5));
		for (int j = 0; j <= 1; j++) {
			for (int i = 0; i <= 1; i++) {
				ivec2 c = c0 + ivec2(i, j);
				for (int k = 0; k < 3; k++) {
					vec4 r1 = cell_rand(c, n, 2u, uint(k) * 2u);
					vec4 r2 = cell_rand(c, n, 2u, uint(k) * 2u + 1u);
					vec2 centre = (vec2(c) + r1.xy) * cs;
					vec2 dir = turn(nap, (r1.z - 0.5) * 6.0);
					float amp = mix(1.0, 3.0, r2.x);
					float hl = mix(8.0, 21.0, r1.w) - amp;
					float width = mix(0.7, 1.3, fract(r2.w * 7.0));
					vec2 d = crimp(px, centre, dir, hl, amp, mix(0.5, 2.0, r2.y), r2.z * TAU);
					if (d.x < width) {
						float peak = mix(0.45, 0.8, r2.w) * (0.7 + 0.5 * clump);
						float h = mix(0.25, peak, sin(d.y * PI)) + 0.05;
						hi = max(hi, h);
						if (h > top_of) {
							top_of = h;
							lo = max(h - 0.1, 0.0);
							shade = fract(r1.x * 11.0 + r2.z * 3.0);
						}
					}
				}
			}
		}
	}

	// Fuzz and strays: hairs standing up out of the mat, leaning (mostly along the nap). Along the strand the hair
	// rises from its root to its tip, so the shells slice it into a slanted line, as a hair seen from the side.
	for (int layer = 0; layer < 2; layer++) {
		float cs = layer == 0 ? 16.0 : 96.0;
		int n = int(size / cs);
		ivec2 c0 = ivec2(floor(px / cs - 0.5));
		int count = layer == 0 ? 2 : 1;
		for (int j = 0; j <= 1; j++) {
			for (int i = 0; i <= 1; i++) {
				ivec2 c = c0 + ivec2(i, j);
				for (int k = 0; k < count; k++) {
					vec4 r1 = cell_rand(c, n, 3u + uint(layer), uint(k) * 2u);
					vec4 r2 = cell_rand(c, n, 3u + uint(layer), uint(k) * 2u + 1u);
					bool kept = layer == 0 ? r2.w < 0.4 + 0.45 * clump : r2.w < 0.6;
					if (!kept) {
						continue;
					}
					vec2 centre = (vec2(c) + r1.xy) * cs;
					vec2 dir = turn(nap, (r1.z - 0.5) * (layer == 0 ? 2.6 : 3.2));
					float amp = layer == 0 ? 0.6 : mix(1.5, 4.0, r2.x);
					float half_len = layer == 0 ? mix(1.5, 7.0, r1.w) - amp : mix(14.0, 44.0, r1.w) - amp;
					float width = layer == 0 ? mix(0.6, 1.0, r2.x) : mix(0.6, 0.9, r2.y);
					vec2 d = crimp(px, centre, dir, max(half_len, 1.0), amp, mix(0.4, 1.6, r2.y), r2.z * TAU);
					if (d.x < width) {
						float base = mix(0.25, 0.45, fract(r1.x * 5.0));
						float tip = layer == 0 ? mix(0.6, 0.95, fract(r1.y * 7.0)) * (0.8 + 0.3 * clump) : mix(0.88, 1.0, fract(r1.y * 7.0));
						float h = mix(base, tip, d.y);
						float slab = layer == 0 ? 0.13 : 0.1;
						hi = max(hi, h + slab);
						if (h + slab > top_of) {
							lo = max(h - slab, 0.0);
							top_of = h + slab;
							shade = mix(fract(r1.z * 9.0 + r2.z * 3.0), 1.0, (layer == 0 ? 0.25 : 0.5) * d.y);   // tips catch more light
						}
					}
				}
			}
		}
	}
	COLOR = vec4(clamp(hi, 0.0, 1.0), clamp(lo, 0.0, 1.0), clamp(shade, 0.0, 1.0), clamp(floor_h, 0.0, 1.0));
}
