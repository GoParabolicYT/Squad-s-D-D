// Fog of war as a full-screen pass: every pixel's world position is rebuilt from depth and looked up in the
// vision mask (R = visible now, G = explored before). Visible stays clear, explored is dimmed and cooled,
// unexplored becomes a soft navy murk that drifts. Applies to the floor, walls and props alike.
// It blends over the scene (no screen copy), so rings, flames and other see-through things drawn before it
// are fogged too, and nameplates/overlays drawn after it (higher render priority) stay readable.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_disabled, fog_disabled, shadows_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D mask : filter_linear, repeat_disable;
uniform vec2 mask_origin = vec2(0.0);   // world xz of the mask's corner
uniform vec2 mask_size = vec2(10.0);    // world size the mask covers
uniform float enabled = 1.0;
uniform vec4 murk : source_color = vec4(0.025, 0.022, 0.05, 1.0);
uniform float explored_dim = 0.42;
uniform float edge_soft = 1.0;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	float depth = textureLod(depth_tex, SCREEN_UV, 0.0).r;
	vec4 ndc = vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vec4 world = INV_VIEW_MATRIX * INV_PROJECTION_MATRIX * ndc;
	world.xyz /= world.w;
	vec2 uv = (world.xz - mask_origin) / mask_size;
	vec3 col = murk.rgb;
	float a = 0.0;
	if (enabled > 0.5 && depth > 0.0 && uv.x >= 0.0 && uv.y >= 0.0 && uv.x <= 1.0 && uv.y <= 1.0 && world.y < 6.0) {
		vec2 px = 1.0 / vec2(textureSize(mask, 0));
		vec4 m = texture(mask, uv) * 0.4 + (texture(mask, uv + vec2(px.x, 0)) + texture(mask, uv - vec2(px.x, 0)) + texture(mask, uv + vec2(0, px.y)) + texture(mask, uv - vec2(0, px.y))) * 0.15;
		float vis = smoothstep(0.15, 0.85, m.r);
		float seen = max(smoothstep(0.1, 0.6, m.g), vis);
		float t = TIME * 0.03;
		float drift = vnoise(world.xz * 0.35 + vec2(t, -t * 0.7)) * 0.6 + vnoise(world.xz * 1.1 - vec2(t * 1.3, t)) * 0.4;
		vec3 murk_col = murk.rgb * (0.7 + drift * 0.6);
		// explored: scene * explored_dim plus a cool navy veil; unexplored: the murk alone
		float veil = 1.0 - explored_dim;
		vec3 remembered = murk.rgb * vec3(0.9, 0.95, 1.4) * 0.5 / max(veil, 0.05);
		col = mix(murk_col, remembered, seen);
		a = mix(1.0, veil, seen) * (1.0 - vis);
	}
	ALBEDO = col;
	ALPHA = a;
}
