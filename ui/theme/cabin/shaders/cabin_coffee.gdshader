shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
// Creamy coffee in a cup (ui/theme/cabin/cabin_table.gd): a latte-brown body with a slow swirl of milk, a lighter
// crema ring with fine bubbles against the cup wall, a meniscus that catches the light, a gentle wobble on the
// surface, and soft glossy highlights from the fire and the candles. Drawn on a disc of radius `radius` (metres).

#include "res://ui/theme/cabin/shaders/cabin_noise.gdshaderinc"

uniform float radius = 0.04;
uniform vec3 coffee : source_color = vec3(0.16, 0.075, 0.035);
uniform vec3 latte : source_color = vec3(0.52, 0.32, 0.17);
uniform vec3 crema : source_color = vec3(0.8, 0.6, 0.39);
uniform float milk = 0.65;
uniform float seed = 0.0;
uniform float motion = 1.0;

varying vec2 lp;

float ripple(vec2 p, float t) {
	float r = length(p);
	return sin(r * 16.0 - t * 1.6 + seed) * 0.45 + sin(p.x * 9.0 + t * 0.9 + seed * 2.0) * 0.3 + sin(p.y * 11.0 - t * 0.7) * 0.25;
}

void vertex() {
	lp = VERTEX.xz / radius;
	float r = clamp(length(lp), 0.0, 1.0);
	VERTEX.y += ripple(lp, TIME * motion) * radius * 0.006 * (1.0 - r * r);
}

void fragment() {
	float r = length(lp);
	float a = atan(lp.y, lp.x);
	float t = TIME * motion * 0.04;
	float swirl = cn_fbm(vec2(a * 0.8 + r * 3.2 - t * 2.0, r * 2.5 + seed));
	float spiral = sin(a * 2.0 + r * 8.0 - t * 5.0 + swirl * 4.0) * 0.5 + 0.5;
	vec3 body = mix(coffee, latte, milk * (0.72 + 0.28 * swirl));
	body = mix(body, crema, milk * smoothstep(0.6, 0.98, spiral) * 0.4 * (1.0 - smoothstep(0.2, 0.85, r)));
	float ring = smoothstep(0.66, 0.95, r + (swirl - 0.5) * 0.12);
	float bubbles = smoothstep(0.15, 0.55, cn_cells(lp * 34.0 + seed));
	vec3 foam = crema * (0.86 + 0.18 * bubbles);
	body = mix(body, foam, ring * (0.45 + 0.4 * milk));
	// The meniscus: a thin bright lip where the coffee climbs the wall, then the dark seam into the cup.
	float lip = smoothstep(0.9, 0.975, r) * (1.0 - smoothstep(0.975, 1.0, r));
	body = mix(body, crema * 1.15, lip * 0.5);
	body *= mix(1.0, 0.5, smoothstep(0.985, 1.0, r));
	ALBEDO = body;
	// Ripples bend the highlights a little.
	float e = 0.02;
	float tt = TIME * motion;
	float hx = ripple(lp + vec2(e, 0.0), tt) - ripple(lp - vec2(e, 0.0), tt);
	float hy = ripple(lp + vec2(0.0, e), tt) - ripple(lp - vec2(0.0, e), tt);
	NORMAL_MAP = normalize(vec3(-hx * 0.35, -hy * 0.35, 1.0)) * 0.5 + 0.5;
	ROUGHNESS = mix(0.08, 0.42, max(ring * (0.6 + 0.4 * bubbles), 0.0));
	SPECULAR = 0.6;
	RIM = 0.35;
	RIM_TINT = 0.6;
	SSS_STRENGTH = 0.25 * milk;
}
