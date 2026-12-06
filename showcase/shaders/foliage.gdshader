// Stylised pine needles for the forest ring (MultiMesh). INSTANCE_CUSTOM tints each tree, vertex colour is
// baked occlusion (dark near the trunk, light at each tier's rim), tips sway on a shared wind, and
// BACKLIGHT lets the moon glow through the silhouette.
shader_type spatial;
render_mode cull_disabled;

uniform sampler2D noise_tex : hint_default_white, repeat_enable, filter_linear_mipmap;
uniform sampler2D noise_nrm : hint_normal, repeat_enable, filter_linear_mipmap;
uniform vec3 needle_dark : source_color = vec3(0.035, 0.07, 0.055);
uniform vec3 needle_light : source_color = vec3(0.11, 0.18, 0.12);
uniform float wind_strength = 0.02;
uniform float wind_speed = 1.1;

varying vec3 wpos;
varying vec3 tint;

void vertex() {
	vec3 o = MODEL_MATRIX[3].xyz;
	float k = clamp(VERTEX.y, 0.0, 1.2);
	float t = TIME * wind_speed + o.x * 0.21 + o.z * 0.17;
	VERTEX.x += sin(t) * k * k * wind_strength;
	VERTEX.z += sin(t * 0.73 + 1.7) * k * k * wind_strength * 0.7;
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	tint = INSTANCE_CUSTOM.rgb;
}

void fragment() {
	float n1 = texture(noise_tex, wpos.xz * 0.9 + wpos.y * 0.6).r;
	float n2 = texture(noise_tex, vec2(wpos.x + wpos.z, wpos.y) * 4.0).r;
	vec3 c = mix(needle_dark, needle_light, clamp(n1 * 0.8 + n2 * 0.4 - 0.1, 0.0, 1.0)) * tint;
	c *= mix(0.5, 1.0, COLOR.r);
	ALBEDO = c;
	ROUGHNESS = 0.88;
	SPECULAR = 0.2;
	BACKLIGHT = c * 0.7;
	NORMAL_MAP = texture(noise_nrm, vec2(wpos.x + wpos.z, wpos.y) * 2.5).rgb;
	NORMAL_MAP_DEPTH = 0.8;
}
