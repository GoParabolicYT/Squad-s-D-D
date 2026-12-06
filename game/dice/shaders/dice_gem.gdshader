shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_back, diffuse_burley, specular_schlick_ggx;
// See-through dice: gems and glass. The table behind is refracted through the die and tinted, with a soft
// inner glow; numbers are painted on the surface (game/dice/dice_style.gd).

#include "res://game/dice/shaders/dice_common.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float roughness_amount : hint_range(0.0, 1.0) = 0.05;
uniform float refraction = 0.06;
uniform float clarity : hint_range(0.0, 1.0) = 0.7;
uniform float inner_glow = 0.35;
uniform float rim_glow = 0.5;

void vertex() {
	die_pos = VERTEX / die_radius;
}

void fragment() {
	vec3 extra;
	vec3 tint = body_color(die_pos, VIEW, NORMAL, extra);
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fres = pow(1.0 - facing, 3.0);
	vec2 bend = NORMAL.xy * refraction * (0.6 + 0.4 * facing);
	vec3 behind = textureLod(screen_tex, SCREEN_UV - bend, 1.0 + roughness_amount * 4.0).rgb;
	float depth_shade = mix(0.55, 1.0, facing);
	vec3 through = behind * tint * 1.6 * clarity * depth_shade;
	vec3 core = tint * inner_glow * (0.5 + 0.5 * fbm(die_pos * 2.0 + variation)) * pow(facing, 1.5);
	vec3 emit = through + core + glow_color * rim_glow * fres * 0.5 + tint * extra.z * 0.5;
	vec3 albedo = tint * 0.08;
	float rough = roughness_amount;
	float g = glyph_at(UV, UV2.x);
	if (g > 0.001) {
		float cover = smoothstep(0.2, 0.75, g);
		albedo = mix(albedo, ink, cover);
		emit *= 1.0 - cover;
		rough = mix(rough, 0.45, cover);
		if (number_style == 3 || glow > 0.0) {
			emit += ink * max(glow, number_style == 3 ? 1.5 : 0.0) * cover;
		}
	}
	albedo *= 1.0 - 0.6 * dim;
	emit *= 1.0 - 0.7 * dim;
	emit += glow_color * flash * (0.4 + fres);
	ALBEDO = albedo;
	METALLIC = 0.0;
	ROUGHNESS = rough;
	SPECULAR = 0.7;
	CLEARCOAT = 1.0 - g;
	CLEARCOAT_ROUGHNESS = 0.03;
	EMISSION = emit;
	ALPHA = 1.0;
}
