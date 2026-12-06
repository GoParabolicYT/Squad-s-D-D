shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_back, diffuse_burley, specular_schlick_ggx;
// See-through dice: gems and glass (DiceStyle builds the material, DiceSet style.material "gem" / "glass").
//
// The die is a lens. Each pixel follows the view ray into the die (Snell, IOR about 1.5), across the body and
// out the back, and samples the screen behind at that point, so the felt bends, flips and shrinks through
// the die. The three colour channels bend a little differently (dispersion). Light inside is absorbed by
// the body colour, more along the thick middle than at the thin edges (Beer-Lambert), and the surface
// reflects strongly (Fresnel, clearcoat). Numbers come from the shared glyph atlas (glyph_at).
//
// Glow belongs to the DM's dice alone: inner glow, rim glow, glowing numbers, sparkle and the flourish flash
// only show where the instance uniform allow_glow is 1. Light that passes through the die is not glow: it is
// the scene behind, never brighter than it was.

#include "res://game/dice/shaders/dice_common.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float roughness_amount : hint_range(0.0, 1.0) = 0.05;
uniform float refraction = 0.06;     // lens strength: 0.06 is plain physics, more bends harder (DiceStyle)
uniform float clarity : hint_range(0.0, 1.0) = 0.7;  // 1 clear glass, lower is cloudier
uniform float inner_glow = 0.35;     // DM dice only
uniform float rim_glow = 0.5;        // DM dice only
uniform float ior = 1.5;
uniform float absorption = 1.8;      // how deeply the body colour tints light across one die width
uniform float dispersion = 0.018;    // IOR spread between red and blue
uniform float specular_amount : hint_range(0.0, 1.0) = 0.8;
uniform float facet_sparkle = 0.35;  // inner facet reflections (not emission)
instance uniform float allow_glow = 0.0;

void vertex() {
	die_pos = VERTEX / die_radius;
}

// Screen position of where the refracted view ray leaves the die (plus a little beyond, for the second bend).
vec2 exit_uv(vec3 pos, vec3 nrm, vec3 view, float eta, float r_world, float lens, mat4 proj) {
	vec3 dir = refract(-view, nrm, eta);
	if (dot(dir, dir) < 1e-5) {
		dir = reflect(-view, nrm);
	}
	float cos_t = clamp(dot(dir, -nrm), 0.05, 1.0);
	float path = 2.0 * r_world * cos_t * lens;
	vec4 c = proj * vec4(pos + dir * path, 1.0);
	return c.xy / c.w * 0.5 + 0.5;
}

void fragment() {
	vec3 extra;
	vec3 tint = clamp(body_color(die_pos, VIEW, NORMAL, extra), vec3(0.0), vec3(1.0));
	vec3 nrm = normalize(NORMAL);
	float facing = clamp(dot(nrm, VIEW), 0.0, 1.0);
	float r_world = die_radius * length(MODEL_MATRIX[0].xyz);
	float lens = 1.0 + max(refraction - 0.04, 0.0) * 12.0;
	vec4 c0 = PROJECTION_MATRIX * vec4(VERTEX, 1.0);
	vec2 entry = c0.xy / c0.w * 0.5 + 0.5;
	vec2 uv_r = SCREEN_UV + exit_uv(VERTEX, nrm, VIEW, 1.0 / (ior - dispersion), r_world, lens, PROJECTION_MATRIX) - entry;
	vec2 uv_g = SCREEN_UV + exit_uv(VERTEX, nrm, VIEW, 1.0 / ior, r_world, lens, PROJECTION_MATRIX) - entry;
	vec2 uv_b = SCREEN_UV + exit_uv(VERTEX, nrm, VIEW, 1.0 / (ior + dispersion), r_world, lens, PROJECTION_MATRIX) - entry;
	float blur = roughness_amount * 6.0 + (1.0 - clarity) * 2.5;
	vec3 behind = vec3(
		textureLod(screen_tex, clamp(uv_r, vec2(0.001), vec2(0.999)), blur).r,
		textureLod(screen_tex, clamp(uv_g, vec2(0.001), vec2(0.999)), blur).g,
		textureLod(screen_tex, clamp(uv_b, vec2(0.001), vec2(0.999)), blur).b);
	// Beer-Lambert: thick in the middle, thin at the silhouette.
	float sin_t2 = (1.0 - facing * facing) / (ior * ior);
	float thickness = sqrt(max(1.0 - sin_t2, 0.0));
	vec3 sigma = (vec3(1.0) - tint) * absorption;
	vec3 absorb = exp(-sigma * (0.35 + 1.3 * thickness));
	float f0 = pow((ior - 1.0) / (ior + 1.0), 2.0);
	float fres = f0 + (1.0 - f0) * pow(1.0 - facing, 5.0);
	vec3 through = behind * absorb * clarity * (1.0 - fres);
	// Cloudy gems scatter some light in the body (lit like a surface, so it shades with the scene).
	vec3 albedo = tint * (1.0 - clarity) * 0.55 + tint * 0.04;
	// Inner facets: tilted planes inside the body catch the light as the die turns. Albedo, so never a glow.
	vec3 cell = voronoi(die_pos * 2.6 + variation * 5.0);
	vec3 facet_n = normalize(h33(vec3(cell.z * 91.0)) - 0.5);
	float facets = pow(max(dot(reflect(-VIEW, nrm), facet_n), 0.0), 10.0) * smoothstep(0.55, 0.1, cell.x);
	albedo += mix(tint, vec3(1.0), 0.5) * facets * facet_sparkle;
	float glow_ok = clamp(allow_glow, 0.0, 1.0);
	vec3 emit = through;
	emit += glow_ok * (tint * inner_glow * (0.5 + 0.5 * fbm(die_pos * 2.0 + variation)) * pow(facing, 1.5)
		+ glow_color * rim_glow * pow(1.0 - facing, 3.0) * 0.5 + tint * extra.z * 0.5);
	albedo += (1.0 - glow_ok) * tint * min(extra.z, 1.0) * 0.25;
	float rough = roughness_amount;
	float g = glyph_at(UV, UV2.x);
	float cover = clamp(g, 0.0, 1.0);
	if (cover > 0.001) {
		albedo = mix(albedo, ink, cover);
		emit *= 1.0 - cover;
		rough = mix(rough, 0.45, cover);
		if (number_style == 3 || glow > 0.0) {
			emit += glow_ok * ink * max(glow, number_style == 3 ? 1.5 : 0.0) * cover;
		}
	}
	albedo *= 1.0 - 0.6 * dim;
	emit *= 1.0 - 0.7 * dim;
	emit += glow_ok * glow_color * flash * (0.4 + pow(1.0 - facing, 3.0));
	ALBEDO = clamp(albedo, vec3(0.0), vec3(1.0));
	METALLIC = 0.0;
	ROUGHNESS = rough;
	SPECULAR = specular_amount;
	CLEARCOAT = 1.0 - cover;
	CLEARCOAT_ROUGHNESS = 0.02;
	EMISSION = emit;
	ALPHA = 1.0;
}
