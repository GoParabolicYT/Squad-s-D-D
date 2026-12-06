shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
// Opaque dice: resin, metal, wood, bone, stone, obsidian, glowing arcane (game/dice/dice_style.gd).

#include "res://game/dice/shaders/dice_common.gdshaderinc"

uniform float pattern_glow = 0.0;  // 1 on the DM's dice (owner's rule: only the DM's dice glow)
uniform float metallic_amount : hint_range(0.0, 1.0) = 0.0;
uniform float roughness_amount : hint_range(0.0, 1.0) = 0.25;
uniform float clearcoat_amount : hint_range(0.0, 1.0) = 0.5;
uniform float subsurface : hint_range(0.0, 1.0) = 0.0;
uniform float rim_glow = 0.0;

void vertex() {
	die_pos = VERTEX / die_radius;
}

void fragment() {
	vec3 extra;
	vec3 col = body_color(die_pos, VIEW, NORMAL, extra);
	float metal = clamp(metallic_amount + extra.x, 0.0, 1.0);
	float rough = clamp(roughness_amount + extra.y, 0.02, 1.0);
	vec3 emit = col * extra.z * 0.6 * pattern_glow;  // glowing veins and sparkles: the DM's dice only
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	// Arcane dice glow from inside: brighter toward the middle of each face, swirling.
	if (body_glow > 0.0) {
		float swirl = fbm(die_pos * 2.5 * pattern_scale + vec3(TIME * 0.15));
		emit += glow_color * body_glow * (0.15 + 0.5 * smoothstep(0.35, 0.8, swirl)) * (1.0 - fres * 0.6);
	}
	emit += glow_color * rim_glow * fres * 0.6;
	float g = glyph_at(UV, UV2.x);
	// Outside every branch: texture reads need well-defined derivatives (see glyph_field).
	vec3 gn = glyph_normal(UV, UV2.x, number_style == 2 ? -2.2 : 2.2);
	vec3 n_map = vec3(0.5, 0.5, 1.0);
	if (g > 0.001) {
		if (number_style == 1) {
			n_map = gn * 0.5 + 0.5;
			col = mix(col, ink, g);
			rough = mix(rough, 0.65, g);
			metal = mix(metal, metallic_amount > 0.5 ? 1.0 : 0.0, g);
		} else if (number_style == 2) {
			n_map = gn * 0.5 + 0.5;
			col = mix(col, ink, g);
			rough = mix(rough, 0.3, g);
		} else if (number_style == 3 && glow > 0.0) {
			col = mix(col, ink * 0.5, g);
			emit += ink * min(glow, 3.0) * g;
			rough = mix(rough, 0.2, g);
		} else {
			col = mix(col, ink, g);
			rough = mix(rough, 0.55, g);
			metal = mix(metal, 0.0, g);
		}
		if (glow > 0.0 && number_style != 3) {
			emit += ink * glow * 0.6 * g;
		}
	}
	col *= 1.0 - 0.6 * dim;
	emit *= 1.0 - 0.8 * dim;
	emit += glow_color * flash * (0.4 + fres);
	ALBEDO = col;
	METALLIC = metal;
	ROUGHNESS = rough;
	SPECULAR = 0.5;
	CLEARCOAT = clearcoat_amount * (1.0 - g);
	CLEARCOAT_ROUGHNESS = 0.08;
	SSS_STRENGTH = subsurface;
	NORMAL_MAP = n_map;
	EMISSION = emit;
}
