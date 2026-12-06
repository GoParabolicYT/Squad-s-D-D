shader_type sky;
render_mode use_debanding;
// The regional sky (game/looks/looks_library.gd): a zenith-to-horizon gradient, a coloured glow on the horizon
// under the sun or moon, painted clouds whose cover goes from a few puffs to a flat storm deck, the sun or moon
// disc (the moon with its phase), stars, and an aurora for the cold north and arcane Xanthe.
// Static (no TIME): its reflection map is only recomputed when a look changes, and Sky.PROCESS_MODE_INCREMENTAL
// spreads that over a few frames while a day/night cycle blends.

uniform vec3 zenith : source_color = vec3(0.22, 0.44, 0.8);
uniform vec3 horizon : source_color = vec3(0.7, 0.8, 0.92);
uniform vec3 ground : source_color = vec3(0.3, 0.32, 0.35);
uniform vec3 glow_col : source_color = vec3(1.0, 0.95, 0.85);
uniform float glow_width = 0.25;
uniform float sky_energy = 1.0;
uniform vec3 disc_dir = vec3(0.0, 0.77, -0.64);   // toward the sun (day) or the moon (night)
uniform vec3 disc_col : source_color = vec3(1.0, 0.96, 0.9);
uniform float disc_energy = 30.0;
uniform float disc_size = 0.02;                    // angular radius, radians
uniform float disc_glow = 0.25;
uniform float is_moon = 0.0;
uniform float moon_phase = 0.5;                    // 0 new, 0.5 full, 1 new again
uniform float stars = 0.0;
uniform float aurora = 0.0;
uniform vec3 aurora_col : source_color = vec3(0.3, 1.0, 0.6);
uniform float cloud_cover = 0.35;
uniform vec3 cloud_lit : source_color = vec3(1.0, 0.98, 0.95);
uniform vec3 cloud_shade : source_color = vec3(0.6, 0.66, 0.78);
uniform float cloud_scale = 1.0;
uniform vec2 cloud_offset = vec2(0.0);
uniform float lightning = 0.0;                     // a storm flash (set briefly by the weather VFX, A029)

float h21(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float h31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h21(i), h21(i + vec2(1.0, 0.0)), f.x), mix(h21(i + vec2(0.0, 1.0)), h21(i + vec2(1.0, 1.0)), f.x), f.y);
}

float fbm(vec2 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		s += vnoise(p) * a;
		p = mat2(vec2(1.6, 1.2), vec2(-1.2, 1.6)) * p + vec2(1.7, 9.2);
		a *= 0.5;
	}
	return s;
}

void sky() {
	vec3 d = normalize(EYEDIR);
	vec3 sd = normalize(disc_dir);
	float h = d.y;
	// Gradient: horizon to zenith, the ground below.
	vec3 col = mix(horizon, zenith, pow(smoothstep(0.0, 1.0, max(h, 0.0)), 0.55));
	col = mix(col, ground, smoothstep(0.0, -0.12, h));
	// The coloured band on the horizon under the sun or moon (dawn, dusk, forge glow, moonlit haze).
	vec2 az_d = normalize(d.xz + vec2(1e-5));
	vec2 az_s = normalize(sd.xz + vec2(1e-5));
	float toward = dot(az_d, az_s) * 0.5 + 0.5;
	float band = exp(-max(h, 0.0) / max(glow_width * 0.35, 0.02)) * smoothstep(-0.2, 0.0, h);
	col = mix(col, glow_col, clamp(band * (0.25 + 0.75 * pow(toward, 2.5)) * clamp(glow_width * 1.6, 0.0, 1.0), 0.0, 1.0));
	// Clouds: a flat layer seen in perspective; cover 0 is a clear sky, 1 a closed deck.
	float density = 0.0;
	if (cloud_cover > 0.001) {
		vec2 uv = d.xz / (max(h, 0.0) + 0.12) * 0.9 * cloud_scale + cloud_offset;
		float n = fbm(uv * 1.3);
		float lo = mix(0.78, -0.25, cloud_cover);
		density = smoothstep(lo, lo + 0.3, n) * smoothstep(-0.02, 0.12, h);
		float lit = clamp(0.3 + 0.7 * (1.0 - smoothstep(lo, lo + 0.6, n)) + 0.45 * pow(max(dot(d, sd), 0.0), 6.0), 0.0, 1.0);
		vec3 ccol = mix(cloud_shade, cloud_lit, lit);
		// The deck near the horizon takes the horizon's colour (aerial haze).
		ccol = mix(ccol, horizon, (1.0 - smoothstep(0.0, 0.25, h)) * 0.5);
		col = mix(col, ccol, density * 0.96);
	}
	float clear_sky = 1.0 - density;
	// Stars: one hashed point per cell of a fine grid on the sphere.
	if (stars > 0.001 && h > -0.05) {
		vec3 p = d * 260.0;
		vec3 cell = floor(p);
		float r = h31(cell);
		vec3 f = fract(p) - 0.5;
		float star = step(0.9965, r) * (1.0 - smoothstep(0.08, 0.32, length(f)));
		float tint = h31(cell + 7.0);
		vec3 scol = mix(vec3(0.75, 0.82, 1.0), vec3(1.0, 0.9, 0.78), tint);
		col += scol * star * (2.0 + 4.0 * fract(r * 977.0)) * stars * clear_sky * smoothstep(-0.05, 0.12, h);
		// The faint band of the galaxy.
		float band_g = exp(-pow(dot(d, normalize(vec3(0.35, 0.55, -0.75))), 2.0) * 18.0);
		col += vec3(0.05, 0.055, 0.08) * band_g * fbm(d.xz * 6.0 + d.y * 3.0) * stars * clear_sky;
	}
	// Aurora: soft curtains low in the north (-Z).
	if (aurora > 0.001 && h > 0.0) {
		float north = smoothstep(-0.2, 0.6, -d.z);
		float wave = d.x * 3.0 + fbm(vec2(d.x * 2.0, 1.3)) * 2.5;
		float curtain = pow(0.5 + 0.5 * sin(wave * 2.6), 6.0) * fbm(vec2(d.x * 9.0, h * 3.0));
		float height = exp(-pow((h - 0.28) / 0.16, 2.0));
		col += aurora_col * curtain * height * north * aurora * 1.6 * clear_sky;
	}
	// The sun or moon: a disc with a soft halo; the moon shows its phase and its seas.
	float ang = acos(clamp(dot(d, sd), -1.0, 1.0));
	float disc = 1.0 - smoothstep(disc_size * 0.82, disc_size, ang);
	if (is_moon > 0.5 && disc > 0.0) {
		vec3 t = normalize(cross(sd, vec3(0.0, 1.0, 0.001)));
		vec3 b = cross(t, sd);
		vec2 q = vec2(dot(d - sd, t), dot(d - sd, b)) / disc_size;
		float off = 2.0 * (1.0 - abs(1.0 - 2.0 * moon_phase)) * (moon_phase < 0.5 ? -1.0 : 1.0);
		float shadow = 1.0 - smoothstep(0.9, 1.05, length(q - vec2(off, 0.0)));
		float seas = 0.75 + 0.25 * smoothstep(0.35, 0.7, fbm(q * 2.2 + 4.0));
		disc *= (1.0 - shadow * 0.96) * seas;
	}
	col += disc_col * disc * disc_energy * clear_sky;
	float halo = exp(-ang / max(disc_size * (is_moon > 0.5 ? 4.0 : 6.0), 0.001)) + 0.25 * exp(-ang * 3.0);
	col += disc_col * halo * disc_glow * min(disc_energy, 6.0) * 0.2 * mix(1.0, 0.35, density) * smoothstep(-0.1, 0.05, h);
	col *= sky_energy;
	col += lightning * vec3(0.55, 0.6, 0.8) * smoothstep(-0.1, 0.4, h);
	COLOR = col;
}
