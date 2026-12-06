// Inverted-hull outline for the selected token only (ART_DIRECTION: outline on selection, never on all).
// The hull grows with distance so the line stays a few pixels wide at any zoom, and it is pushed a little
// away from the camera so it shows round the silhouette, not as lines across the figure's own arms.
shader_type spatial;
render_mode unshaded, cull_front, depth_draw_opaque, shadows_disabled, fog_disabled;

uniform vec4 color : source_color = vec4(1.0, 0.82, 0.45, 1.0);
uniform float width = 0.0016;     // metres of outline per metre from the camera
uniform float model_scale = 1.0;  // the model's own scale (its units per metre are 1 / model_scale)
uniform float push = 0.08;        // metres behind the figure
uniform float energy = 1.8;

void vertex() {
	float dist = max(-(MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).z, 0.1);
	vec3 grown = VERTEX + NORMAL * (width * dist / max(model_scale, 1e-4));
	vec4 view = MODELVIEW_MATRIX * vec4(grown, 1.0);
	view.xyz += normalize(view.xyz) * push;
	POSITION = PROJECTION_MATRIX * view;
}

void fragment() {
	ALBEDO = color.rgb * energy;
}
