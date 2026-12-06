// A painted daytime sky for the overland world: warm horizon, clear blue zenith, a soft sun with a halo,
// and storybook clouds (two layers of value noise). Cheap: no raymarching, and static, so the sky's
// radiance map is filtered once instead of every frame (`cloud_offset` moves the clouds if ever needed).
shader_type sky;

uniform vec3 zenith : source_color = vec3(0.24, 0.45, 0.78);
uniform vec3 horizon : source_color = vec3(0.72, 0.82, 0.92);
uniform vec3 haze : source_color = vec3(0.95, 0.88, 0.78);
uniform vec3 ground_col : source_color = vec3(0.32, 0.36, 0.42);
uniform vec3 cloud_lit : source_color = vec3(1.0, 0.97, 0.92);
uniform vec3 cloud_shade : source_color = vec3(0.62, 0.68, 0.82);
uniform float cloud_cover = 0.5;
uniform float sun_size = 0.9996;
uniform vec2 cloud_offset = vec2(0.0);
uniform float night = 0.0;  // WorldAtmosphere.set_night: 1 shows the stars

float hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}

float fbm(vec2 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		s += vnoise(p) * a;
		p = p * 2.03 + vec2(1.7, 9.2);
		a *= 0.5;
	}
	return s;
}

void sky() {
	vec3 d = EYEDIR;
	float up = d.y;
	vec3 col = mix(horizon, zenith, pow(clamp(up, 0.0, 1.0), 0.55));
	vec3 sun = LIGHT0_DIRECTION;
	float sd = max(dot(d, sun), 0.0);
	col = mix(col, haze, pow(sd, 6.0) * 0.45 * (1.0 - clamp(up, 0.0, 1.0)));
	col += LIGHT0_COLOR * pow(sd, 400.0) * 0.6;
	if (!AT_CUBEMAP_PASS) {
		col += LIGHT0_COLOR * smoothstep(sun_size, sun_size + 0.0003, sd) * 6.0;
	}
	if (up > 0.0 && night > 0.0) {
		vec2 sp = floor(d.xz / (up + 0.35) * 420.0);
		float star = step(0.9975, hash(sp)) * (0.5 + 0.5 * hash(sp + 7.3));
		col += vec3(0.85, 0.9, 1.0) * star * night * smoothstep(0.02, 0.2, up) * 1.6;
	}
	if (up > 0.0) {
		vec2 cp = d.xz / (up + 0.12) * 1.6 + cloud_offset;
		float c = fbm(cp);
		float c2 = fbm(cp * 2.3 + 4.0);
		float cover = smoothstep(1.0 - cloud_cover, 1.05 - cloud_cover * 0.55, c * 0.75 + c2 * 0.35);
		float light = clamp(0.55 + (c - fbm(cp + sun.xz * 0.08)) * 3.0, 0.0, 1.0);
		vec3 cc = mix(cloud_shade, cloud_lit, light);
		col = mix(col, cc, cover * smoothstep(0.0, 0.12, up) * 0.9);
	} else {
		col = mix(horizon, ground_col, clamp(-up * 3.0, 0.0, 1.0));
	}
	COLOR = col;
}
