// An arcane circle on the ground: rings, a hexagram and a band of glyph marks. Additive and unlit.
shader_type spatial;
// fog_disabled: with blend_add, Godot's fog colour would be added over the whole quad (visible squares).
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform vec3 color : source_color = vec3(0.35, 0.65, 1.0);
uniform float energy = 3.0;
uniform float spin = 0.0;

float ring(float r, float c, float w) { return smoothstep(w, 0.0, abs(r - c)); }
float hash(float x) { return fract(sin(x * 12.9898) * 43758.5453); }

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x) + spin;
	float m = ring(r, 0.94, 0.012) + ring(r, 0.80, 0.008) + ring(r, 0.42, 0.006) * 0.8;
	float seg = a / 6.2831853 * 72.0;
	float glyph = step(0.83, r) * step(r, 0.91) * step(0.3, fract(seg)) * step(fract(seg), 0.75)
		* step(0.45, hash(floor(seg))) * (0.6 + 0.4 * step(0.5, fract(r * 40.0 + hash(floor(seg)))));
	float star = 0.0;
	for (int i = 0; i < 6; i++) {
		float ang = float(i) * 1.0471976 + spin;
		vec2 d = vec2(cos(ang), sin(ang));
		star += smoothstep(0.009, 0.0, abs(dot(p, d) - 0.4)) * step(r, 0.80);
	}
	float v = clamp(m + glyph * 0.9 + star * 0.6, 0.0, 1.6);
	float fade = smoothstep(1.0, 0.96, r);
	float core = smoothstep(0.42, 0.0, r) * 0.08;
	ALBEDO = color * energy * (v * fade + core);
}
