// Little villagers (one MultiMesh per settlement, driven by world_life.gd). Vertex colour picks the part:
// red = tunic (INSTANCE_CUSTOM.rgb), green = skin, blue = hat / hair (a darker tunic tone). INSTANCE_CUSTOM.a
// is the walk phase: the figure bobs and sways while it walks, like a miniature being moved on the table.
shader_type spatial;

varying vec3 v_tunic;
varying float v_seed;

// Instance colours are authored as sRGB (JSON hex, prop-kit literals): convert once per vertex.
vec3 to_linear(vec3 c) {
	return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878);
}

void vertex() {
	float ph = INSTANCE_CUSTOM.a * 6.2831;
	float walking = step(0.00005, INSTANCE_CUSTOM.a);
	VERTEX.y += abs(sin(ph * 2.0)) * 0.06 * walking * step(0.3, VERTEX.y);
	VERTEX.x += sin(ph * 2.0) * 0.03 * VERTEX.y * walking;
	v_tunic = to_linear(INSTANCE_CUSTOM.rgb);
	v_seed = fract(MODEL_MATRIX[3].x * 0.71 + MODEL_MATRIX[3].z * 0.37 + INSTANCE_CUSTOM.r * 3.1);
}

void fragment() {
	vec3 skin = to_linear(mix(vec3(0.95, 0.74, 0.58), vec3(0.55, 0.36, 0.24), v_seed));
	vec3 hat = mix(v_tunic * 0.3, to_linear(vec3(0.25, 0.16, 0.08)), 0.5);
	vec3 c = v_tunic * COLOR.r + skin * COLOR.g + hat * COLOR.b;
	ALBEDO = c;
	ROUGHNESS = 0.8;
	RIM = 0.3;
	RIM_TINT = 0.5;
}
