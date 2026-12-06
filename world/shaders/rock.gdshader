// Rocks, boulders and basalt (MultiMesh). INSTANCE_CUSTOM.rgb tints the stone, .a is moss (or snow when
// above 1.5) on upward faces. Object-space noise in metres gives chips and strata that don't swim.
shader_type spatial;

uniform sampler2D noise_tex : hint_default_white, repeat_enable, filter_linear_mipmap;
uniform vec3 moss_col : source_color = vec3(0.24, 0.36, 0.12);

varying vec3 v_tint;
varying float v_moss;
varying vec3 v_obj;
varying vec3 v_wn;

// Instance colours are authored as sRGB (JSON hex, prop-kit literals): convert once per vertex.
vec3 to_linear(vec3 c) {
	return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878);
}

void vertex() {
	v_tint = to_linear(INSTANCE_CUSTOM.rgb);
	v_moss = INSTANCE_CUSTOM.a;
	v_obj = VERTEX * vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	float n1 = texture(noise_tex, v_obj.xz * 0.21 + v_obj.y * 0.13).r;
	float n2 = texture(noise_tex, vec2(v_obj.x + v_obj.z, v_obj.y) * 0.9).r;
	float strata = 0.5 + 0.5 * sin(v_obj.y * 5.0 + n1 * 4.0);
	vec3 c = v_tint * (0.78 + 0.3 * n2) * (0.9 + 0.15 * strata);
	c *= mix(0.55, 1.0, COLOR.r);
	float up = smoothstep(0.35, 0.8, v_wn.y + (n1 - 0.5) * 0.4);
	if (v_moss > 1.5) {
		c = mix(c, vec3(0.9, 0.94, 1.0), up * (v_moss - 1.5) * 2.0);
	} else {
		c = mix(c, moss_col * (0.8 + 0.4 * n2), up * v_moss);
	}
	ALBEDO = c;
	ROUGHNESS = 0.92;
	SPECULAR = 0.3;
}
