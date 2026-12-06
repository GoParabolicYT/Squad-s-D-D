// Tall meadow grass for campaign sites (WorldMeshes "tall_grass"): clumps of blades up to a person's height
// and more, instanced by the site builder. INSTANCE_CUSTOM.rgb is the clump's colour (sRGB); the mesh's
// COLOR.a runs 0 at the root to 1 at the tip and drives the sway and the dark-root-to-straw-tip shading.
shader_type spatial;
render_mode cull_disabled;

uniform float sway = 0.28;

varying vec3 v_col;
varying float v_h;

vec3 to_linear(vec3 c) {
	return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878);
}

void vertex() {
	v_col = to_linear(INSTANCE_CUSTOM.rgb);
	v_h = COLOR.a;
	float ph = MODEL_MATRIX[3].x * 0.31 + MODEL_MATRIX[3].z * 0.17;
	float w = sin(TIME * 1.25 + ph) * 0.6 + sin(TIME * 2.7 + ph * 1.7 + VERTEX.x * 3.0) * 0.25;
	float bend = v_h * v_h;
	VERTEX.x += w * sway * bend;
	VERTEX.z += w * sway * 0.45 * bend;
	NORMAL = normalize(mix(NORMAL, vec3(0.0, 1.0, 0.0), 0.55));
}

void fragment() {
	vec3 root = v_col * 0.32;
	vec3 tip = v_col * 1.1 + vec3(0.05, 0.045, 0.0);
	ALBEDO = mix(root, tip, smoothstep(0.0, 0.85, v_h)) * COLOR.rgb;
	ROUGHNESS = 0.82;
	SPECULAR = 0.22;
	BACKLIGHT = vec3(0.22, 0.26, 0.1) * v_h;
	AO = mix(0.45, 1.0, v_h);
}
