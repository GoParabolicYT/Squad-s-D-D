shader_type spatial;
// Tall grass blades (GrassView): vertex colour from root to tip, swaying in a slow wind that rolls across
// the field. The sway grows with height, so the roots stay planted in the ground.
render_mode cull_disabled, depth_draw_opaque;

uniform vec3 root_color : source_color = vec3(0.16, 0.2, 0.08);
uniform vec3 tip_color : source_color = vec3(0.62, 0.6, 0.32);
uniform float sway = 0.18;
uniform float speed = 1.3;
uniform float gust = 0.12;

varying float h;

void vertex() {
	h = clamp(VERTEX.y, 0.0, 1.0);
	vec3 world = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float wave = sin(TIME * speed + world.x * 0.35 + world.z * 0.22);
	float roll = sin(TIME * speed * 0.37 + world.x * 0.07 - world.z * 0.05);
	float bend = (wave * sway + roll * gust) * h * h;
	VERTEX.x += bend;
	VERTEX.z += bend * 0.4;
	VERTEX.y -= abs(bend) * 0.25;
}

void fragment() {
	vec3 c = mix(root_color, tip_color, smoothstep(0.0, 1.0, h)) * COLOR.rgb;
	ALBEDO = c;
	ROUGHNESS = 0.85;
	SPECULAR = 0.2;
	BACKLIGHT = c * 0.35;
}
