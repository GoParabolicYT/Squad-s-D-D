// The menu's night sky (ui/theme/menu_scene_3d.gd), in focus while the ground below is soft: deep night
// overhead fading to a plum haze at the horizon, a milky band of stars with violet and teal dust and dark
// lanes through it, stars of different colours twinkling, thin cloud wisps lit gold where they pass the
// arcane circle and cool elsewhere, the circle's warm glow on the air around it, and now and then a
// shooting star. No textures. Stars, clouds and meteors are skipped in the radiance pass so they never
// light the scene.
shader_type sky;

uniform vec3 zenith : source_color = vec3(0.012, 0.012, 0.03);
uniform vec3 mid : source_color = vec3(0.04, 0.032, 0.07);
uniform vec3 horizon : source_color = vec3(0.165, 0.10, 0.18);
uniform vec3 warm : source_color = vec3(0.95, 0.6, 0.27);
uniform vec3 glow_dir = vec3(0.25, 0.05, -0.97); // toward the arcane circle
uniform float glow_energy = 1.0;
uniform float star_energy = 3.2;
uniform float cloud_amount = 0.35;
uniform float motion = 1.0; // 0 holds everything still (reduced motion)
uniform float meteor_every = 9.0;

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float vnoise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(hash13(i), hash13(i + vec3(1.0, 0.0, 0.0)), f.x);
	float b = mix(hash13(i + vec3(0.0, 1.0, 0.0)), hash13(i + vec3(1.0, 1.0, 0.0)), f.x);
	float c = mix(hash13(i + vec3(0.0, 0.0, 1.0)), hash13(i + vec3(1.0, 0.0, 1.0)), f.x);
	float d = mix(hash13(i + vec3(0.0, 1.0, 1.0)), hash13(i + vec3(1.0, 1.0, 1.0)), f.x);
	return mix(mix(a, b, f.y), mix(c, d, f.y), f.z);
}

float fbm(vec3 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		s += a * vnoise(p);
		p = p * 2.03 + 0.17;
		a *= 0.5;
	}
	return s;
}

// Stars on a grid over the sky's azimuth and elevation (the view never reaches the poles): one star at
// most per cell, at a random spot, so every star that exists is seen whole.
vec3 star_layer(vec2 sky, float scale, float density, float size, float t) {
	vec2 p = sky * scale;
	vec2 id = floor(p);
	float h = hash13(vec3(id, scale));
	if (h > density) {
		return vec3(0.0);
	}
	vec2 c = vec2(hash13(vec3(id, 17.1)), hash13(vec3(id, 31.7))) * 0.6 + 0.2;
	vec2 off = (fract(p) - c) * vec2(cos(sky.y), 1.0);
	float d = length(off);
	float s = size * mix(0.6, 1.2, hash13(vec3(id, 5.3)));
	float twinkle = 0.65 + 0.35 * sin(t * (1.0 + h * 25.0) + h * 100.0);
	float temp = hash13(vec3(id, 71.3));
	vec3 tint = temp < 0.2 ? vec3(1.0, 0.8, 0.62) : (temp > 0.75 ? vec3(0.72, 0.83, 1.0) : vec3(0.95, 0.95, 1.0));
	float core = smoothstep(s, 0.0, d);
	float halo = smoothstep(s * 3.5, 0.0, d) * 0.15;
	return tint * (core + halo) * twinkle * (0.3 + 0.7 * hash13(vec3(id, 9.9)));
}

// A shooting star every `meteor_every` seconds, somewhere in the upper sky, lasting under a second.
float meteor(vec3 d, float t) {
	float slot = floor(t / meteor_every);
	float k = fract(t / meteor_every) * meteor_every / 0.8;
	if (k > 1.0 || slot < 1.0) {
		return 0.0;
	}
	vec2 start = vec2(mix(-0.5, 0.6, hash13(vec3(slot, 3.7, 1.3))), mix(0.28, 0.5, hash13(vec3(slot, 9.1, 2.2))));
	float side = hash13(vec3(slot, 1.1, 7.7)) < 0.5 ? -1.0 : 1.0;
	vec2 dir = normalize(vec2(side, -0.4));
	vec2 p = vec2(atan(d.x, -d.z), asin(clamp(d.y, -1.0, 1.0)));
	vec2 head = start + dir * 0.3 * k;
	vec2 rel = p - head;
	float behind = dot(rel, -dir);
	float across = abs(rel.x * dir.y - rel.y * dir.x);
	float tail = 0.11 * (0.4 + 0.6 * sin(k * 3.14159));
	float m = smoothstep(0.0018, 0.0, across) * step(0.0, behind) * smoothstep(tail, 0.0, behind) * (1.0 - behind / tail * 0.6);
	m += smoothstep(0.0035, 0.0, length(rel)) * 0.9;
	return m * sin(k * 3.14159);
}

void sky() {
	vec3 d = EYEDIR;
	float up = d.y;
	float t = TIME * motion;
	vec3 col = mix(horizon, mid, smoothstep(-0.06, 0.16, up));
	col = mix(col, zenith, smoothstep(0.12, 0.6, up));
	vec3 g = normalize(glow_dir);
	float near_glow = max(dot(d, g), 0.0);
	// The circle's light on the air: a wide warm wash low in the sky, hotter close to it.
	float low = 1.0 - smoothstep(-0.1, 0.35, up);
	col += warm * glow_energy * (pow(near_glow, 10.0) * 0.05 * (0.4 + 0.6 * low) + pow(near_glow, 40.0) * 0.1);
	if (!AT_CUBEMAP_PASS) {
		// The milky band: dust in violet and teal, dark lanes, and many more stars inside it.
		vec3 band_n = normalize(vec3(0.35, -0.835, -0.425)); // arcs from low on the left over the top of the view
		float band = exp(-pow(dot(d, band_n) * 3.4, 2.0));
		float neb = fbm(d * 3.0 + vec3(0.0, 0.0, 1.7));
		float lanes = smoothstep(0.48, 0.7, fbm(d * 7.0 + 3.1));
		vec3 dust = mix(vec3(0.09, 0.05, 0.14), vec3(0.03, 0.08, 0.1), smoothstep(0.35, 0.65, fbm(d * 2.0 + 9.0)));
		float sky_up = smoothstep(0.0, 0.3, up);
		col += dust * band * neb * 1.7 * sky_up * (1.0 - lanes * 0.7);
		float dens = 0.03 + 0.12 * band * neb * (1.0 - lanes * 0.6);
		vec2 sky = vec2(atan(d.x, -d.z), asin(clamp(d.y, -1.0, 1.0)));
		vec3 stars = star_layer(sky, 260.0, dens * 1.4 + 0.22 * band * neb, 0.13, t) * 0.55
			+ star_layer(sky, 120.0, 0.05 + 0.05 * band, 0.11, t)
			+ star_layer(sky, 50.0, 0.03, 0.07, t) * 1.8;
		col += stars * star_energy * smoothstep(0.02, 0.2, up) * (1.0 - pow(near_glow, 30.0) * 0.8);
		// Cloud wisps, gold-lined near the circle, moonlit grey elsewhere.
		if (up > 0.0) {
			vec2 cp = d.xz / (up + 0.12);
			float cl = fbm(vec3(cp * 1.1 + vec2(t * 0.004, 0.0), t * 0.006));
			cl = smoothstep(0.6 - cloud_amount * 0.18, 0.88, cl) * smoothstep(0.0, 0.2, up) * (1.0 - smoothstep(0.45, 0.8, up));
			vec3 ccol = mix(vec3(0.045, 0.04, 0.075), warm * 0.5, pow(near_glow, 16.0) * glow_energy);
			col = mix(col, ccol, cl * 0.7);
		}
		col += vec3(1.0, 0.93, 0.82) * meteor(d, t) * 3.0 * motion;
	}
	COLOR = col;
}
