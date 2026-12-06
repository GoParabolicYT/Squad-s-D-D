shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
// A character sheet's corner peeking out from under the tray: aged paper, inked boxes and handwriting.

#include "res://game/dice/shaders/board_noise.gdshaderinc"

uniform vec3 paper : source_color = vec3(0.72, 0.6, 0.42);
uniform vec3 ink : source_color = vec3(0.16, 0.1, 0.07);
uniform vec2 sheet_size = vec2(2.1, 2.8);

void fragment() {
	vec2 uv = UV * sheet_size;
	float fibres = bfbm(uv * 30.0);
	float stain = bfbm(uv * 1.3 + 4.0);
	vec3 col = paper * (0.88 + 0.16 * fibres) * (0.9 + 0.12 * stain);
	// Edges darken and yellow with age.
	vec2 edge = min(UV, 1.0 - UV) * sheet_size;
	float e = min(edge.x, edge.y);
	col *= mix(0.55, 1.0, smoothstep(0.0, 0.18 + 0.1 * stain, e));
	// A ruled header box and stat boxes, then rows of handwriting.
	float line_w = 0.008;
	vec2 m = uv - vec2(0.18, 0.18);
	float boxes = 0.0;
	boxes += step(abs(m.y - 0.0), line_w) * step(0.0, m.x) * step(m.x, sheet_size.x - 0.36);
	boxes += step(abs(m.y - 0.32), line_w) * step(0.0, m.x) * step(m.x, sheet_size.x - 0.36);
	for (int i = 0; i < 6; i++) {
		vec2 c = vec2(0.32 + float(i) * 0.3, 0.62);
		vec2 d = abs(uv - c) - vec2(0.11, 0.13);
		boxes += step(abs(max(d.x, d.y)), line_w * 0.8);
	}
	float row = fract((uv.y - 0.95) / 0.13);
	float in_rows = step(0.95, uv.y) * step(uv.y, sheet_size.y - 0.2) * step(0.18, uv.x) * step(uv.x, sheet_size.x - 0.2);
	float word = step(0.35, bvn(vec2(uv.x * 9.0, floor((uv.y - 0.95) / 0.13) * 7.0)));
	float stroke = smoothstep(0.55, 0.62, bvn(vec2(uv.x * 140.0, uv.y * 40.0))) * smoothstep(0.18, 0.3, row) * smoothstep(0.62, 0.5, row);
	float writing = in_rows * word * stroke;
	float inked = clamp(boxes + writing * 0.8, 0.0, 1.0);
	col = mix(col, ink, inked * 0.85);
	ALBEDO = col;
	ROUGHNESS = 0.85;
	SPECULAR = 0.25;
	NORMAL_MAP = normalize(vec3((bvn(uv * 40.0) - 0.5) * 0.15, (bvn(uv * 40.0 + 9.0) - 0.5) * 0.15, 1.0)) * 0.5 + 0.5;
}
