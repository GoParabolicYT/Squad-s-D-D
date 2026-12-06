shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
// The board game on the cabin table (ui/theme/cabin/cabin_table.gd): the public Iknoxia atlas printed on a folding
// game board. Satin print with a fine paper grain, the folds where the board opens out, and corners worn pale.

#include "res://ui/theme/cabin/shaders/cabin_noise.gdshaderinc"

uniform sampler2D map_tex : source_color, filter_linear_mipmap_anisotropic;
uniform vec2 folds = vec2(2.0, 2.0);
uniform float grain = 1.0;

void fragment() {
	vec2 uv = UV;
	vec3 col = texture(map_tex, uv).rgb;
	float g = cn_value(uv * vec2(1400.0, 950.0)) * 0.6 + cn_value(uv * vec2(380.0, 260.0)) * 0.4;
	col *= 0.94 + 0.08 * g * grain;
	// Folds: a thin dark seam with a little shine either side.
	vec2 f = abs(fract(uv * folds + 0.5) - 0.5) / folds;
	float seam = 1.0 - smoothstep(0.0, 0.0022, min(f.x, f.y));
	col *= 1.0 - 0.45 * seam;
	// Worn edges and corners.
	float edge = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));
	float wear = (1.0 - smoothstep(0.0, 0.025, edge)) * smoothstep(0.45, 0.8, cn_fbm(uv * 40.0));
	col = mix(col, vec3(0.78, 0.7, 0.56), wear * 0.5);
	ALBEDO = col;
	ROUGHNESS = 0.52 + 0.12 * g + seam * 0.2;
	SPECULAR = 0.45;
	float e = 0.0015;
	float hx = cn_value((uv + vec2(e, 0.0)) * vec2(1400.0, 950.0)) - cn_value((uv - vec2(e, 0.0)) * vec2(1400.0, 950.0));
	float hy = cn_value((uv + vec2(0.0, e)) * vec2(1400.0, 950.0)) - cn_value((uv - vec2(0.0, e)) * vec2(1400.0, 950.0));
	NORMAL_MAP = normalize(vec3(-hx * 0.15 * grain, -hy * 0.15 * grain - seam * 0.3, 1.0)) * 0.5 + 0.5;
}
