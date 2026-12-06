// Hanging cloth banner: navy with a gold border, a swallowtail hem and the Lantern sigil (a lantern in a
// rayed ring). Sways on the wind, more toward the hem, and lets light through (BACKLIGHT).
shader_type spatial;
render_mode cull_disabled;

uniform vec3 cloth : source_color = vec3(0.05, 0.07, 0.20);
uniform vec3 gold : source_color = vec3(0.85, 0.63, 0.26);
uniform vec2 size_m = vec2(1.1, 3.2);
uniform float sway = 0.07;
uniform float phase = 0.0;

void vertex() {
	float k = UV.y;
	float t = TIME * 1.5 + phase;
	VERTEX.z += (sin(t + k * 3.5 + UV.x * 2.0) * 0.6 + sin(t * 1.7 + k * 7.0) * 0.25) * sway * k;
	VERTEX.x += sin(t * 0.6 + k * 2.0) * sway * 0.3 * k;
}

void fragment() {
	vec2 uv = UV;
	float hem = 0.86 + abs(uv.x - 0.5) * 0.28;
	if (uv.y > hem) {
		discard;
	}
	float inner = step(0.07, uv.x) * step(uv.x, 0.93) * step(0.04, uv.y) * step(uv.y, hem - 0.045);
	float border = 1.0 - inner;
	float pin = inner * step(0.09, uv.x) * step(uv.x, 0.91) * step(0.055, uv.y) * step(uv.y, hem - 0.06);
	border += (inner - pin) * 0.0;
	vec2 q = vec2((uv.x - 0.5) * size_m.x, (uv.y - 0.36) * size_m.y);
	float r = length(q);
	float ring = smoothstep(0.024, 0.012, abs(r - 0.34));
	float ang = atan(q.y, q.x);
	float fr = fract(ang / 6.2831853 * 12.0);
	float rays = step(0.40, r) * step(r, 0.47 + 0.03 * step(0.5, fract(ang / 6.2831853 * 6.0))) * step(abs(fr - 0.5), 0.09);
	// the lantern: hexagonal body outline, cap, ring handle and a flame
	float yb = q.y - 0.03;
	float half_w = 0.12 - abs(yb) * 0.22;
	float body = step(abs(q.x), half_w) * step(abs(yb), 0.15);
	float body_in = step(abs(q.x), half_w - 0.025) * step(abs(yb), 0.125);
	float frame = body - body_in;
	float cap = step(-0.24, q.y) * step(q.y, -0.12) * step(abs(q.x), (q.y + 0.24) * 1.1);
	float handle = smoothstep(0.012, 0.004, abs(length(q - vec2(0.0, -0.28)) - 0.045));
	float flame = step(length((q - vec2(0.0, 0.05)) * vec2(1.0, 0.62)), 0.05) * body_in;
	float sigil = clamp(ring + rays + frame + cap + handle, 0.0, 1.0);
	float weave = 0.9 + 0.1 * sin(uv.x * 700.0) * sin(uv.y * 1900.0);
	float fold = 0.82 + 0.18 * sin(TIME * 1.5 + phase + uv.y * 3.5 + uv.x * 2.0);
	vec3 c = cloth * weave * fold;
	float g = clamp(border + sigil, 0.0, 1.0);
	c = mix(c, gold * fold, g);
	c = mix(c, vec3(1.0, 0.8, 0.45), flame);
	ALBEDO = c;
	METALLIC = g * 0.75;
	ROUGHNESS = mix(0.92, 0.42, g);
	BACKLIGHT = cloth * 0.6 * (1.0 - g);
	EMISSION = vec3(1.0, 0.7, 0.35) * flame * 0.6;
}
