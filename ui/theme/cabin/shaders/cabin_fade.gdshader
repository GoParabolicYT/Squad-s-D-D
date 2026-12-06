shader_type spatial;
render_mode unshaded, blend_mix, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// A full-screen fade to the night's darkest colour (ui/theme/cabin/cabin_scene.gd): the cut under Reduce motion, and
// the first moment while the cabin loads. Drawn on a unit quad straight into clip space.

uniform float amount = 0.0;
uniform vec3 color : source_color = vec3(0.012, 0.01, 0.02);

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 0.0, 1.0);
}

void fragment() {
	ALBEDO = color;
	ALPHA = amount;
}
