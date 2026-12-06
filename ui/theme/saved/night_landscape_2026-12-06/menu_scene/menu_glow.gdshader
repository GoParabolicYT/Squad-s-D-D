// A soft glow that always faces the camera (ui/theme/menu_scene_3d.gd): the Lantern's halo, the
// beacon's light on the keep. Additive and unlit; `flicker` makes it breathe like a flame.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform vec3 color : source_color = vec3(1.0, 0.7, 0.35);
uniform float energy = 1.0;
uniform float falloff = 2.5;
uniform float flicker = 0.0;
uniform float motion = 1.0;

void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

void fragment() {
	float r = length(UV * 2.0 - 1.0);
	float t = TIME * motion;
	float breathe = 1.0 + flicker * (0.6 * sin(t * 2.3) * sin(t * 1.7 + 1.3) + 0.4 * sin(t * 7.1));
	ALBEDO = color * energy * pow(clamp(1.0 - r, 0.0, 1.0), falloff) * breathe;
}
