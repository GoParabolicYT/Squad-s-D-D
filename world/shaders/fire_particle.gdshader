// Soft round additive particle (fire, embers, sparks, motes). Billboards to the camera and keeps the
// particle's scale. COLOR comes from the particle's colour ramp; energy > 1 feeds the glow.
shader_type spatial;
// fog_disabled: with blend_add, Godot's fog colour would be added over the whole quad (visible squares).
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform float energy = 3.0;
uniform float softness = 1.0;

void vertex() {
	mat4 bb = mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	bb = bb * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0),
		vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_MATRIX = VIEW_MATRIX * bb;
}

void fragment() {
	float d = length(UV - 0.5) * 2.0;
	float a = pow(clamp(1.0 - d, 0.0, 1.0), 1.5 * softness);
	ALBEDO = COLOR.rgb * energy * a * COLOR.a;
}
