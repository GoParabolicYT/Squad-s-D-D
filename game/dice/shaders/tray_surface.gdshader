shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
// The dice tray: felt, velvet or leather lining, and the wooden frame (game/dice/dice_tray.gd).

uniform vec3 base_color : source_color = vec3(0.11, 0.23, 0.17);
uniform int surface = 0;  // 0 felt, 1 velvet, 2 leather, 3 wood
uniform float scale = 1.0;
uniform float sheen = 0.5;
varying vec3 wpos;

float h21(vec2 p) {
	p = fract(p * vec2(234.34, 435.345));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

float vn(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h21(i), h21(i + vec2(1, 0)), f.x), mix(h21(i + vec2(0, 1)), h21(i + vec2(1, 1)), f.x), f.y);
}

float fbm2(vec2 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		s += a * vn(p);
		p = p * 2.07 + 3.1;
		a *= 0.5;
	}
	return s;
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = wpos.xz * scale;
	vec3 col = base_color;
	float rough = 1.0;
	float spec = 0.2;
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.0);
	if (surface == 0 || surface == 1) {
		float fibres = fbm2(p * 60.0) * 0.6 + fbm2(p * 9.0) * 0.4;
		float mottle = fbm2(p * 1.3);
		col *= 0.82 + 0.3 * fibres + 0.12 * (mottle - 0.5);
		col += base_color * fres * sheen * (surface == 1 ? 1.6 : 0.8);
		rough = 1.0;
		spec = 0.15;
	} else if (surface == 2) {
		vec2 g = p * 18.0;
		float cell = vn(g) * 0.5 + vn(g * 2.3) * 0.5;
		float crease = smoothstep(0.35, 0.5, abs(cell - 0.5));
		col *= 0.78 + 0.28 * cell - 0.15 * crease;
		rough = 0.55 + 0.2 * cell;
		spec = 0.4;
	} else {
		float warp = fbm2(p * vec2(0.6, 3.0)) * 2.0;
		float ring = fract((p.y + warp) * 7.0);
		float grain = fbm2(vec2(p.x * 40.0, p.y * 2.0));
		float lines = smoothstep(0.0, 0.35, ring) * smoothstep(1.0, 0.6, ring);
		col *= 0.62 + 0.3 * lines + 0.3 * grain;
		rough = 0.42 + 0.2 * grain;
		spec = 0.45;
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = spec;
}
