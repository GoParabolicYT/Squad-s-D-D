// A character figure's material with the player's look on top: a colour tint (luminance-keeping) and a
// hue shift for clothing. Built from the model's own StandardMaterial3D (textures copied over).
shader_type spatial;
render_mode cull_disabled;

uniform sampler2D albedo_tex : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D rough_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec4 rough_channel = vec4(0.0, 1.0, 0.0, 0.0);
uniform float roughness : hint_range(0.0, 1.0) = 1.0;
uniform sampler2D metal_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec4 metal_channel = vec4(0.0, 0.0, 1.0, 0.0);
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform vec4 tint : source_color = vec4(1.0);
uniform float tint_strength : hint_range(0.0, 1.0) = 0.0;
uniform float hue_shift : hint_range(-0.5, 0.5) = 0.0;

vec3 rgb2hsv(vec3 c) {
	vec4 K = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
	vec4 p = mix(vec4(c.bg, K.wz), vec4(c.gb, K.xy), step(c.b, c.g));
	vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
	float d = q.x - min(q.w, q.y);
	float e = 1.0e-10;
	return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + e)), d / (q.x + e), q.x);
}

vec3 hsv2rgb(vec3 c) {
	vec4 K = vec4(1.0, 2.0 / 3.0, 1.0 / 3.0, 3.0);
	vec3 p = abs(fract(c.xxx + K.xyz) * 6.0 - K.www);
	return c.z * mix(K.xxx, clamp(p - K.xxx, 0.0, 1.0), c.y);
}

void fragment() {
	vec3 c = (texture(albedo_tex, UV) * albedo_color).rgb;
	if (abs(hue_shift) > 0.001) {
		vec3 h = rgb2hsv(c);
		h.x = fract(h.x + hue_shift);
		c = hsv2rgb(h);
	}
	float lum = dot(c, vec3(0.299, 0.587, 0.114));
	c = mix(c, clamp(tint.rgb * lum * 1.6, 0.0, 1.0), tint_strength);
	ALBEDO = c;
	ROUGHNESS = roughness * dot(texture(rough_tex, UV), rough_channel);
	METALLIC = metallic * dot(texture(metal_tex, UV), metal_channel);
	NORMAL_MAP = texture(normal_tex, UV).rgb;
}
