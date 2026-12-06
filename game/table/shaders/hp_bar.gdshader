// A token's HP bar, billboarded above its head and kept the same size on screen (like the nameplate): the
// quad's size is its size one metre from the camera.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform float fill = 1.0;
uniform float temp = 0.0;

void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	float sc = -MODELVIEW_MATRIX[3].z;
	MODELVIEW_MATRIX[0] *= sc;
	MODELVIEW_MATRIX[1] *= sc;
	MODELVIEW_MATRIX[2] *= sc;
}

void fragment() {
	vec2 uv = UV;
	float border = step(0.06, uv.y) * step(uv.y, 0.94) * step(0.015, uv.x) * step(uv.x, 0.985);
	vec3 good = vec3(0.35, 0.85, 0.4);
	vec3 bad = vec3(0.95, 0.25, 0.2);
	vec3 bar = mix(bad, good, smoothstep(0.2, 0.7, fill));
	vec3 col = uv.x < fill ? bar : vec3(0.08, 0.07, 0.09);
	if (uv.x >= fill && uv.x < fill + temp) col = vec3(0.45, 0.7, 1.0);
	col = mix(vec3(0.02), col, border);
	ALBEDO = col * 1.3;
	ALPHA = 0.92;
}
