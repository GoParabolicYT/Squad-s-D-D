// Ground overlays (path previews, ruler, templates, drawings): flat, slightly glowing, drawn over the board.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform vec4 color : source_color = vec4(1.0, 0.8, 0.4, 0.6);
uniform float energy = 1.4;
uniform float dash = 0.0;       // > 0: dashed along UV.x every `dash` units
uniform float edge_fade = 0.0;  // > 0: fade toward UV.y = 0 and 1 (soft strips)

void fragment() {
	float a = color.a;
	if (dash > 0.0) {
		a *= step(0.45, fract(UV.x / dash - TIME * 0.6));
	}
	if (edge_fade > 0.0) {
		a *= smoothstep(0.0, edge_fade, UV.y) * smoothstep(1.0, 1.0 - edge_fade, UV.y);
	}
	ALBEDO = color.rgb * energy;
	ALPHA = a;
}
