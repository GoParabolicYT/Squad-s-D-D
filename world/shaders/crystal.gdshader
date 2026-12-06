// Magic crystals (Xanthe clusters, the great spire, portal rings). INSTANCE_CUSTOM.rgb (or `tint`) is the
// glow colour, .a the glow strength. Bright fresnel rims and a slow inner pulse feed the glow pass.
shader_type spatial;
render_mode specular_schlick_ggx;

uniform vec3 tint : source_color = vec3(0.62, 0.32, 1.0);
uniform bool use_instance = true;
uniform float strength = 1.0;

varying vec3 v_col;
varying float v_glow;
varying float v_phase;

// Instance colours are authored as sRGB (JSON hex, prop-kit literals): convert once per vertex.
vec3 to_linear(vec3 c) {
	return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878);
}

void vertex() {
	v_col = use_instance ? to_linear(INSTANCE_CUSTOM.rgb) : tint;
	v_glow = use_instance ? INSTANCE_CUSTOM.a : strength;
	v_phase = MODEL_MATRIX[3].x * 0.13 + MODEL_MATRIX[3].z * 0.07;
}

void fragment() {
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	float pulse = 0.7 + 0.3 * sin(TIME * 1.6 + v_phase + UV.y * 3.0);
	vec3 c = v_col;
	ALBEDO = c * 0.35;
	METALLIC = 0.2;
	ROUGHNESS = 0.12;
	SPECULAR = 0.8;
	EMISSION = c * (0.6 + fres * 2.6) * pulse * v_glow * 1.6;
}
