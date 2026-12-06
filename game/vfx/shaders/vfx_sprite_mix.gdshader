// Lantern VFX particles, alpha-blended and lit by the scene (and by the effects' own lights): smoke, mist,
// dust, ink, droplets, bubbles, ice crystals and rock debris.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, shadows_disabled, diffuse_lambert_wrap, skip_vertex_transform;

#include "res://game/vfx/shaders/vfx_sprite.gdshaderinc"

uniform float self_glow = 0.0;
uniform float backlight = 0.35;

void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	vec4 sh = vfx_shape(uv, v_custom.y, v_custom.z, NORMAL, VERTEX);
	float soft = softness > 0.0 ? vfx_soft_depth(depth_tex, SCREEN_UV, INV_PROJECTION_MATRIX, VERTEX, softness) : 1.0;
	vec3 base = COLOR.rgb;
	float lum = max(max(base.r, base.g), base.b);
	vec3 albedo = lum > 1.0 ? base / lum : base;
	ALBEDO = albedo * sh.rgb;
	ALPHA = clamp(COLOR.a * sh.a * soft, 0.0, 1.0);
	if (billboard == 3) {
		ROUGHNESS = shape == 12 ? 0.12 : 0.85;
		SPECULAR = shape == 12 ? 0.8 : 0.3;
		METALLIC = 0.0;
		ALPHA = clamp(COLOR.a * soft * (shape == 12 ? 0.92 : 1.0), 0.0, 1.0);
		EMISSION = albedo * self_glow * (shape == 12 ? 0.6 : 0.0);
	} else {
		float r2 = clamp(dot(uv, uv), 0.0, 1.0);
		NORMAL = normalize(vec3(uv.x * 0.75, uv.y * 0.75, sqrt(1.0 - r2) + 0.4));
		ROUGHNESS = (shape == 6 || shape == 13) ? 0.18 : 1.0;
		SPECULAR = (shape == 6 || shape == 13) ? 0.7 : 0.0;
		BACKLIGHT = albedo * backlight;
		EMISSION = albedo * sh.rgb * self_glow * sh.a;
	}
}
