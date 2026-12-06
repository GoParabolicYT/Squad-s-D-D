// A column of carved glyphs that glow faintly (obelisks, keystone). Each glyph is a few strokes picked by
// hash on a 3x3 grid. Additive and unlit; a slow pulse runs up the column.
shader_type spatial;
// fog_disabled: with blend_add, Godot's fog colour would be added over the whole quad (visible squares).
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform vec3 color : source_color = vec3(0.35, 0.7, 1.0);
uniform float energy = 2.0;
uniform float rows = 7.0;

float h(float x) {
	return fract(sin(x * 78.233) * 43758.5453);
}

void fragment() {
	float y = UV.y * rows;
	float id = floor(y);
	vec2 pp = (vec2(UV.x, fract(y)) - 0.2) / 0.6;
	float g = 0.0;
	for (int k = 0; k < 4; k++) {
		float hk = h(id * 7.0 + float(k));
		float hk2 = h(id * 13.0 + float(k) + 0.5);
		vec2 a = vec2(floor(hk * 3.0), floor(fract(hk * 7.3) * 3.0)) / 2.0;
		vec2 b = vec2(floor(hk2 * 3.0), floor(fract(hk2 * 5.1) * 3.0)) / 2.0;
		vec2 pa = pp - a;
		vec2 ba = b - a;
		float t = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-4), 0.0, 1.0);
		g = max(g, smoothstep(0.1, 0.035, length(pa - ba * t)));
	}
	float pulse = 0.65 + 0.35 * sin(TIME * 1.3 - UV.y * 5.0);
	ALBEDO = color * energy * g * pulse;
}
