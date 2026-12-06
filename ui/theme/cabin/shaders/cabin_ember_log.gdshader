shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
// A log burning in the hearth (ui/theme/cabin/cabin_hearth.gd): bark (the Poly Haven set, when present) charred
// black toward the flames, with glowing cracks and embers that breathe, brightest underneath where the fire is.

#include "res://ui/theme/cabin/shaders/cabin_noise.gdshaderinc"

uniform sampler2D bark_albedo : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D bark_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform bool has_bark = false;
uniform vec2 uv_scale = vec2(1.0, 1.0);
uniform float glow = 1.0;
uniform float motion = 1.0;
uniform float seed = 0.0;
uniform float char_amount = 0.75;
uniform vec3 ember : source_color = vec3(1.0, 0.36, 0.06);

varying vec3 lpos;
varying vec3 lnorm;

void vertex() {
	lpos = VERTEX;
	lnorm = NORMAL;
}

void fragment() {
	vec2 uv = UV * uv_scale;
	vec3 bark = has_bark ? texture(bark_albedo, uv).rgb : vec3(0.2, 0.13, 0.08);
	float n = cn_fbm(uv * 6.0 + seed);
	float under = smoothstep(0.3, -0.9, lnorm.y);  // the underside faces the fire
	float charred = clamp(char_amount * (0.55 + under * 0.6) + (n - 0.5) * 0.6, 0.0, 1.0);
	vec3 col = mix(bark, vec3(0.025, 0.02, 0.018), charred);
	float t = TIME * motion;
	float cracks = smoothstep(0.62, 0.76, cn_fbm(uv * vec2(9.0, 3.0) + seed * 2.0));
	float breathe = 0.65 + 0.35 * sin(t * 1.3 + n * 9.0) * sin(t * 0.7 + seed);
	float hot = cracks * charred * (0.35 + under) * breathe * glow;
	ALBEDO = col;
	ROUGHNESS = mix(0.85, 0.95, charred);
	if (has_bark) {
		NORMAL_MAP = texture(bark_normal, uv).rgb;
	}
	EMISSION = ember * hot * 4.0;
}
