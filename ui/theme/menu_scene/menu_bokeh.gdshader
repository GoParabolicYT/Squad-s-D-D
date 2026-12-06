// Out-of-focus lights (ui/theme/menu_scene_3d.gd): castle windows, village lamps, cottages in the
// foreground. Each is a soft disc with a brighter rim and a warmer fringe, as a wide-open lens draws a
// point of light, shaped by a six-bladed aperture; always facing the camera. One MultiMesh holds them
// all. Custom data: x = seed, y = brightness, z = how six-sided the aperture is. Additive and unlit.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform vec3 color : source_color = vec3(1.0, 0.52, 0.2);
uniform float energy = 1.6;
uniform float motion = 1.0;

varying vec4 data;

void vertex() {
	data = INSTANCE_CUSTOM;
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float a = atan(p.y, p.x) + data.x * 6.2831853;
	float hex = 0.866 / cos(mod(a, 1.0471976) - 0.5235988);
	float rn = length(p) / mix(1.0, hex, data.z);
	float disc = smoothstep(1.0, 0.84, rn);
	float rim = smoothstep(0.55, 0.93, rn) * disc;
	float t = TIME * motion;
	float f = 0.86 + 0.14 * sin(t * (1.1 + data.x * 2.6) + data.x * 50.0) * sin(t * (0.7 + data.x * 1.3) + data.x * 13.0);
	vec3 tint = mix(color, vec3(1.0, 0.78, 0.48), data.x * 0.6);
	tint = mix(tint, tint * vec3(1.15, 0.85, 0.7), rim);
	ALBEDO = tint * energy * data.y * f * (disc * 0.42 + rim * 0.5);
}
