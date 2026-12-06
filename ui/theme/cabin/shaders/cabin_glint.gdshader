shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back, shadows_disabled, fog_disabled;
// The circle's glow caught in the old window glass (ui/theme/cabin/cabin_outside.gd): a card on the room side of
// each pane adds a soft warm halo around wherever the circle is seen through it, smeared a little along the
// glass's horizontal waves and stronger where the frost scatters it. `glint` follows the circle's flicker.

#include "res://ui/theme/cabin/shaders/cabin_noise.gdshaderinc"

uniform vec3 glint_dir = vec3(0.0, 0.0, -1.0);   // world direction from the room toward the circle
uniform vec3 glint_col : source_color = vec3(1.0, 0.6, 0.3);
uniform float glint = 1.0;
uniform float strength = 0.16;
uniform float seed = 0.0;

void fragment() {
	vec3 ray = normalize((INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz);
	vec3 g = normalize(glint_dir);
	// The wavy glass smears the halo sideways: bend the ray a touch with the waves before comparing.
	float wave = cn_value(vec2(UV.x * 3.0, UV.y * 14.0 + seed)) - 0.5;
	float c = clamp(dot(normalize(ray + vec3(wave * 0.012, 0.0, 0.0)), g), 0.0, 1.0);
	float core = pow(c, 1400.0);
	float wide = pow(c, 110.0);
	float edge = min(min(UV.x, 1.0 - UV.x), min(UV.y, 1.0 - UV.y));
	float frosty = smoothstep(0.22, 0.0, edge) * (0.5 + 0.5 * cn_fbm(UV * vec2(6.0, 5.0) + seed));
	float scatter = 0.35 + 1.2 * frosty;
	ALBEDO = glint_col * glint * strength * (core * 1.4 + wide * 0.45) * scatter;
}
