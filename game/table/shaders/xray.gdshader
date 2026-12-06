// A token seen through a wall: where the figure is hidden behind something solid by more than `gap` metres,
// a soft silhouette in its player colour shows through (rim-lit), so minis in corridors stay findable.
// Used as the figure's overlay pass. Occluders inside the token's own cylinder (its arms, cloak, base) are
// ignored, so a figure never ghosts through itself.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_back, shadows_disabled, fog_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform vec4 color : source_color = vec4(0.9, 0.7, 0.4, 1.0);
uniform float gap = 0.15;
uniform float strength = 0.55;
uniform vec3 self_center = vec3(0.0);   // the token's base centre (world)
uniform float self_radius = 0.8;
uniform float self_top = 2.2;

void fragment() {
	float d = textureLod(depth_tex, SCREEN_UV, 0.0).r;
	vec4 ndc = vec4(SCREEN_UV * 2.0 - 1.0, d, 1.0);
	vec4 v = INV_PROJECTION_MATRIX * ndc;
	float scene_dist = -v.z / v.w;
	float frag_dist = -VERTEX.z;
	if (frag_dist - scene_dist < gap) {
		discard;
	}
	vec3 occ = (INV_VIEW_MATRIX * vec4(v.xyz / v.w, 1.0)).xyz;
	vec3 rel = occ - self_center;
	if (length(rel.xz) < self_radius && rel.y > -0.1 && rel.y < self_top) {
		discard;
	}
	float rim = 1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	ALBEDO = color.rgb * (0.6 + rim * 1.2);
	ALPHA = strength * (0.35 + rim * 0.65);
}
