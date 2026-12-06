// Lantern night sky: a graded night gradient, twinkling stars with a faint galactic band, the moon at the
// moon light's direction with a soft halo, and thin moonlit cloud wisps. No textures. Stars are skipped in
// the radiance pass so they never sparkle in reflections or ambient light.
shader_type sky;

uniform vec3 zenith : source_color = vec3(0.010, 0.014, 0.040);
uniform vec3 horizon : source_color = vec3(0.055, 0.055, 0.105);
uniform vec3 ground_color : source_color = vec3(0.008, 0.008, 0.014);
uniform vec3 moon_color : source_color = vec3(0.80, 0.86, 1.0);
uniform float moon_radius = 0.045;
uniform float moon_energy = 6.0;
uniform float halo_energy = 0.35;
uniform float star_energy = 2.4;
uniform float cloud_amount = 0.45;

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

float star_layer(vec3 dir, float scale, float density) {
	vec3 p = dir * scale;
	vec3 id = floor(p);
	float h = hash13(id);
	if (h > density) {
		return 0.0;
	}
	vec3 c = vec3(hash13(id + 17.1), hash13(id + 31.7), hash13(id + 47.3)) * 0.6 + 0.2;
	float d = length(fract(p) - c);
	float size = mix(0.05, 0.12, hash13(id + 5.3));
	float twinkle = 0.75 + 0.25 * sin(TIME * (1.5 + h * 40.0) + h * 100.0);
	return smoothstep(size, 0.0, d) * twinkle * (0.3 + 0.7 * hash13(id + 9.9));
}

void sky() {
	vec3 d = EYEDIR;
	float up = d.y;
	vec3 col = mix(horizon, zenith, pow(clamp(up, 0.0, 1.0), 0.5));
	col = mix(col, ground_color, smoothstep(0.0, -0.08, up));
	if (!AT_CUBEMAP_PASS) {
		float band = exp(-pow(dot(d, normalize(vec3(0.35, 0.25, 0.9))) * 3.2, 2.0));
		float neb = fbm(d * 3.0);
		float dens = 0.03 + 0.07 * band * neb;
		float s = star_layer(d, 190.0, dens) + star_layer(d, 95.0, 0.01) * 1.6;
		col += vec3(0.85, 0.9, 1.0) * s * star_energy * smoothstep(0.02, 0.2, up);
		col += vec3(0.05, 0.05, 0.09) * band * neb * 0.6 * smoothstep(0.0, 0.3, up);
	}
	float lit = 0.0;
	if (LIGHT0_ENABLED) {
		vec3 L = normalize(LIGHT0_DIRECTION);
		float ang = acos(clamp(dot(d, L), -1.0, 1.0));
		float disc = smoothstep(moon_radius, moon_radius * 0.92, ang);
		float maria = fbm(d * 60.0);
		col = mix(col, moon_color * moon_energy * (0.72 + 0.4 * maria), disc);
		col += moon_color * halo_energy * (exp(-ang * 9.0) * 0.6 + exp(-ang * 40.0));
		lit = pow(max(dot(d, L), 0.0), 5.0);
	}
	if (up > 0.0) {
		vec2 cp = d.xz / (up + 0.15);
		float cl = fbm(vec3(cp * 1.3, TIME * 0.01));
		cl = smoothstep(0.58 - cloud_amount * 0.2, 0.86, cl) * smoothstep(0.0, 0.25, up);
		vec3 ccol = mix(vec3(0.025, 0.03, 0.055), moon_color * 0.3, lit * 0.8 + 0.08);
		col = mix(col, ccol, cl * 0.75);
	}
	COLOR = col;
}
