// Tree crowns, bushes and willow curtains (MultiMesh). INSTANCE_CUSTOM.rgb tints each plant, .a is snow on
// its upper faces; vertex colour red is baked occlusion (dark inside and underneath). Tips sway on the shared
// wind; BACKLIGHT lets the sun glow through the leaves. Painterly: soft normals, two-tone leaf clumps.
shader_type spatial;
render_mode cull_back;

uniform sampler2D noise_tex : hint_default_white, repeat_enable, filter_linear_mipmap;
uniform float sway = 0.035;

global uniform vec4 world_wind;

varying vec3 v_tint;
varying float v_snow;
varying vec3 v_obj;
varying vec3 v_wn;

// Instance colours are authored as sRGB (JSON hex, prop-kit literals): convert once per vertex.
vec3 to_linear(vec3 c) {
	return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878);
}

void vertex() {
	vec3 o = MODEL_MATRIX[3].xyz;
	float h = length(MODEL_MATRIX[1].xyz);
	float k = clamp(VERTEX.y, 0.0, 1.2);
	float t = world_wind.w * 1.3 + o.x * 0.21 + o.z * 0.17;
	vec2 dir = world_wind.xy * world_wind.z;
	float s = (sin(t) * 0.7 + sin(t * 2.3 + o.x) * 0.3) * k * k * sway;
	VERTEX.x += s * dir.x;
	VERTEX.z += s * dir.y;
	v_tint = to_linear(INSTANCE_CUSTOM.rgb);
	v_snow = INSTANCE_CUSTOM.a;
	v_obj = VERTEX * vec3(length(MODEL_MATRIX[0].xyz), h, length(MODEL_MATRIX[2].xyz));
	v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	float n1 = texture(noise_tex, v_obj.xz * 0.11 + v_obj.y * 0.07).r;
	float n2 = texture(noise_tex, vec2(v_obj.x + v_obj.z, v_obj.y) * 0.45).r;
	float clump = smoothstep(0.35, 0.65, n1 * 0.7 + n2 * 0.5);
	vec3 c = v_tint * mix(0.72, 1.12, clump);
	c = mix(c, c * vec3(1.08, 1.06, 0.8), smoothstep(0.4, 0.9, v_wn.y) * 0.5);  // sunlit tops warmer
	c *= mix(0.42, 1.0, COLOR.r);
	float snow = v_snow * smoothstep(0.15, 0.6, v_wn.y + (n2 - 0.5) * 0.5);
	c = mix(c, vec3(0.9, 0.94, 1.0), snow);
	ALBEDO = c;
	ROUGHNESS = mix(0.85, 0.6, snow);
	SPECULAR = 0.25;
	BACKLIGHT = v_tint * 0.45 * (1.0 - snow);
}
