shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_burley, specular_schlick_ggx;
// Old window glass on a cold night (ui/theme/cabin/cabin_room.gd): nearly clear, a faint wave in the pane, and a
// breath of condensation and frost feathering in from the bottom corners. Each pane gets its own `seed`.

#include "res://ui/theme/cabin/shaders/cabin_noise.gdshaderinc"

uniform float seed = 0.0;
uniform float frost = 1.0;
uniform vec3 frost_col : source_color = vec3(0.78, 0.84, 0.95);

void fragment() {
	vec2 uv = UV;
	float edge = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));
	float bottom = 1.0 - uv.y;
	float n = cn_fbm(uv * vec2(6.0, 5.0) + seed);
	float crystals = 1.0 - smoothstep(0.0, 0.5, cn_cells(uv * 26.0 + seed * 3.0));
	float reach = 0.1 + 0.16 * n;
	float corner = smoothstep(reach, 0.0, edge) * (0.45 + 0.55 * smoothstep(0.55, 1.0, bottom + n * 0.3));
	float mist = smoothstep(0.65, 1.0, bottom * 0.7 + n * 0.5) * 0.35;
	float f = clamp((corner * (0.55 + 0.6 * crystals) + mist) * frost, 0.0, 1.0);
	ALBEDO = mix(vec3(0.6, 0.66, 0.72), frost_col, f);
	ALPHA = clamp(0.035 + f * 0.42, 0.0, 1.0);
	ROUGHNESS = mix(0.04, 0.55, f);
	SPECULAR = 0.55;
	// A faint wave in old cylinder glass bends the reflections.
	float w = cn_value(vec2(uv.x * 3.0, uv.y * 14.0 + seed));
	NORMAL_MAP = normalize(vec3((w - 0.5) * 0.18, 0.0, 1.0)) * 0.5 + 0.5;
}
