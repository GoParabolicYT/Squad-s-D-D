// Shared by the dice shaders: procedural patterns (in die space, so the pattern rolls with the die) and the
// number glyphs from DiceGlyphs' atlas.

uniform sampler2D glyph_atlas : hint_default_transparent, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float atlas_columns = 6.0;
uniform float atlas_rows = 5.0;
uniform vec3 primary : source_color = vec3(0.92, 0.88, 0.8);
uniform vec3 secondary : source_color = vec3(0.5, 0.4, 0.3);
uniform vec3 ink : source_color = vec3(0.05);
uniform vec3 glow_color : source_color = vec3(1.0, 0.55, 0.15);
uniform int pattern = 0;       // 0 none, 1 marble, 2 galaxy, 3 speckle, 4 inclusions, 5 wood grain, 6 crackle, 7 two-tone
uniform float pattern_scale = 1.0;
uniform int number_style = 0;  // 0 painted, 1 engraved, 2 embossed, 3 glowing
uniform float glow = 0.0;      // number glow (glowing numbers) and body glow (arcane)
uniform float body_glow = 0.0;
uniform float die_radius = 11.5;
instance uniform float variation = 0.0; // per-die offset so dice in a set aren't identical
instance uniform float dim = 0.0;       // 1 for dropped dice
instance uniform float flash = 0.0;     // crit / fumble flourish

varying vec3 die_pos;

float h31(vec3 p) {
	p = fract(p * vec3(443.897, 441.423, 437.195));
	p += dot(p, p.yzx + 19.19);
	return fract((p.x + p.y) * p.z);
}

vec3 h33(vec3 p) {
	return vec3(h31(p), h31(p + 17.13), h31(p + 41.71));
}

float vnoise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(h31(i), h31(i + vec3(1, 0, 0)), f.x), mix(h31(i + vec3(0, 1, 0)), h31(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(h31(i + vec3(0, 0, 1)), h31(i + vec3(1, 0, 1)), f.x), mix(h31(i + vec3(0, 1, 1)), h31(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float fbm(vec3 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		s += a * vnoise(p);
		p = p * 2.03 + vec3(1.7, 9.2, 3.1);
		a *= 0.5;
	}
	return s;
}

// x: distance to the nearest feature point, y: second nearest, z: hash of the nearest cell.
vec3 voronoi(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	float d1 = 8.0;
	float d2 = 8.0;
	float id = 0.0;
	for (int x = -1; x <= 1; x++)
	for (int y = -1; y <= 1; y++)
	for (int z = -1; z <= 1; z++) {
		vec3 g = vec3(float(x), float(y), float(z));
		vec3 o = h33(i + g);
		float d = length(g + o - f);
		if (d < d1) { d2 = d1; d1 = d; id = h31(i + g + 3.7); }
		else if (d < d2) { d2 = d; }
	}
	return vec3(d1, d2, id);
}

// Base colour of the die body. extra.x = metallic boost (flakes, gold veins), extra.y = roughness change,
// extra.z = emission (stars, sparkle).
vec3 body_color(vec3 q, vec3 view_dir, vec3 nrm, out vec3 extra) {
	extra = vec3(0.0);
	vec3 p = q * pattern_scale + variation * 7.31;
	vec3 col = primary;
	if (pattern == 1) {
		float w = fbm(p * 1.6);
		float v = sin((p.x * 1.3 + p.y * 0.7 + p.z * 0.4) * 3.2 + w * 7.0);
		float vein = pow(1.0 - abs(v), 5.0);
		float cloud = fbm(p * 3.1 + 4.0);
		col = mix(primary, mix(primary, secondary, 0.35), cloud * 0.6);
		col = mix(col, secondary, vein * 0.85);
	} else if (pattern == 2) {
		float n1 = fbm(p * 1.4 + vec3(0.0, 2.0, 5.0));
		float n2 = fbm(p * 2.8 + n1 * 2.0);
		float neb = smoothstep(0.42, 0.78, n2);
		col = mix(primary, secondary, neb * 0.9);
		col = mix(col, glow_color, smoothstep(0.7, 0.9, n2) * 0.5);
		vec3 st = voronoi(p * 9.0);
		float star = smoothstep(0.12, 0.0, st.x) * step(0.72, st.z);
		col = mix(col, vec3(1.0), star);
		extra.z = star * 2.5 + neb * 0.15;
	} else if (pattern == 3) {
		col = mix(primary, primary * 1.15, fbm(p * 2.0));
		vec3 fl = voronoi(p * 14.0);
		float flake = smoothstep(0.32, 0.2, fl.x) * step(0.55, fl.z);
		vec3 fn = normalize(h33(vec3(fl.z * 91.0)) - 0.5);
		float glint = pow(max(dot(reflect(-view_dir, nrm), fn), 0.0), 6.0);
		col = mix(col, secondary, flake);
		extra.x = flake * 0.8;
		extra.y = -flake * 0.3;
		extra.z = flake * glint * 3.0;
	} else if (pattern == 4) {
		// Suspended flecks and fine bubbles, soft-edged, so they read as inside the material, not holes in it.
		vec3 big = voronoi(p * 3.0 + fbm(p * 2.0) * 0.8);
		float fleck = smoothstep(0.3, 0.1, big.x) * step(0.72, big.z);
		vec3 small = voronoi(p * 9.0);
		float bubble = smoothstep(0.12, 0.04, small.x) * step(0.86, small.z);
		float cloud = fbm(p * 1.6);
		col = mix(primary, mix(primary, secondary, 0.5), smoothstep(0.45, 0.75, cloud) * 0.5);
		col = mix(col, mix(primary, secondary, 0.6), fleck * 0.55);
		col = mix(col, primary * 1.35 + 0.08, bubble * 0.35);
	} else if (pattern == 5) {
		vec3 w = p * vec3(1.0, 1.0, 0.25);
		float r = length(w.xy + vec2(fbm(p * 1.5) * 0.9, fbm(p * 1.3 + 3.0) * 0.9)) * 5.5;
		float ring = smoothstep(0.0, 0.55, abs(fract(r) - 0.5));
		float grain = fbm(vec3(p.x * 2.0, p.y * 2.0, p.z * 28.0));
		col = mix(secondary, primary, ring * 0.75 + grain * 0.35);
		extra.y = grain * 0.1;
	} else if (pattern == 6) {
		vec3 c = voronoi(p * 2.6 + fbm(p * 3.0) * 0.6);
		float crack = smoothstep(0.06, 0.015, c.y - c.x);
		col = mix(primary * (0.85 + 0.3 * c.z), secondary, crack);
		extra.x = crack;
		extra.y = -crack * 0.2;
		extra.z = crack * 0.25;
	} else if (pattern == 7) {
		float t = dot(normalize(vec3(0.6, 1.0, 0.3)), q) + (fbm(p * 1.7) - 0.5) * 0.9;
		col = mix(primary, secondary, smoothstep(-0.35, 0.35, t));
	}
	return col;
}

// The glyph's smooth field (0.5 on the edge) at glyph coordinates uv in atlas cell `cell`; -1 cell: no number.
// Sampled with explicit gradients and no branches: a texture read inside an `if` has undefined screen-space
// derivatives, so its mip level went random and numbers seen at an angle broke into speckle.
float glyph_field(vec2 uv, float cell) {
	vec2 scale = 1.0 / vec2(atlas_columns, atlas_rows);
	float c = max(cell, 0.0);
	vec2 origin = vec2(mod(c, atlas_columns), floor(c / atlas_columns));
	vec2 a = (origin + clamp(uv, vec2(0.0), vec2(1.0))) * scale;
	vec2 gx = dFdx(uv) * scale;
	vec2 gy = dFdy(uv) * scale;
	float inside = step(-0.5, cell) * step(0.0, uv.x) * step(0.0, uv.y) * step(uv.x, 1.0) * step(uv.y, 1.0);
	return textureGrad(glyph_atlas, a, gx, gy).a * inside;
}

// Glyph coverage with a razor-sharp edge at any distance: the field thresholded at 0.5, anti-aliased over
// one screen pixel (the SDF-font trick).
float glyph_at(vec2 uv, float cell) {
	float d = glyph_field(uv, cell);
	float w = clamp(fwidth(d) * 0.7, 0.004, 0.25);
	return smoothstep(0.5 - w, 0.5 + w, d);
}

// Height-field normal of the glyph for engraved / embossed numbers, in tangent space (from the smooth field,
// so the bevel is soft while the ink edge stays sharp).
vec3 glyph_normal(vec2 uv, float cell, float depth) {
	float e = 0.01;
	float hx = glyph_field(uv + vec2(e, 0.0), cell) - glyph_field(uv - vec2(e, 0.0), cell);
	float hy = glyph_field(uv + vec2(0.0, e), cell) - glyph_field(uv - vec2(0.0, e), cell);
	return normalize(vec3(-hx * depth, hy * depth, 1.0));
}
