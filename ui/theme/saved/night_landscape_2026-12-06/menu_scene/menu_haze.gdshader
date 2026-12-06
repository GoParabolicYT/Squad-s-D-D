// The air between here and the far hills (ui/theme/menu_scene_3d.gd): the land, the castle and the valley
// waver a little, more the farther they are, as there is more air in between; the sky stays still. A card
// filling the view redraws the opaque scene with a shimmer scaled by depth. It is drawn before every other
// see-through effect (the lowest render priority), so the circle, the lights and the mist stay crisp on
// top. Silhouettes waver both ways: a sky pixel next to the land may take the land's colour, and back.
// lantern_distortion scales it (0 with post-processing Off or Reduce motion on).
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_disabled, shadows_disabled, fog_disabled;

global uniform float lantern_distortion;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform float amount = 0.0017;    // the largest offset, at the far end, as a fraction of the view's height
uniform float near_at = 120.0;    // nearer than this, still air
uniform float far_at = 1500.0;    // full shimmer from here on
uniform float sky_at = 4000.0;    // beyond this it is sky
uniform float motion = 1.0;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x), u.y);
}

float air(vec2 uv, mat4 inv_projection) {
	float d = texture(depth_tex, uv).r;
	vec4 v = inv_projection * vec4(uv * 2.0 - 1.0, d, 1.0);
	float z = -v.z / v.w;
	return smoothstep(near_at, far_at, z) * step(z, sky_at);
}

void vertex() {
	// Fills the view whatever the camera does: drawn straight in clip space (the QuadMesh is 2 x 2).
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	float k = lantern_distortion;
	if (k <= 0.0005) {
		discard;
	}
	float t = TIME * motion;
	vec2 p = SCREEN_UV * vec2(VIEWPORT_SIZE.x / VIEWPORT_SIZE.y, 1.0);
	// Hot air over land: thin horizontal bands drifting up, bending mostly up and down.
	vec2 n = vec2(noise(p * vec2(9.0, 70.0) + vec2(t * 0.35, t * 1.7)), noise(p * vec2(6.0, 55.0) + vec2(-t * 0.25, t * 1.3) + 11.0)) - 0.5;
	n += (vec2(noise(p * vec2(20.0, 140.0) + vec2(t * 0.6, t * 2.9) + 5.0), noise(p * vec2(16.0, 120.0) + vec2(t * 0.5, -t * 2.2) + 29.0)) - 0.5) * 0.5;
	vec2 offs = vec2(n.x * 0.35 * VIEWPORT_SIZE.y / VIEWPORT_SIZE.x, n.y) * amount * k;
	float here = air(SCREEN_UV, INV_PROJECTION_MATRIX);
	float there = air(clamp(SCREEN_UV + offs, vec2(0.0), vec2(1.0)), INV_PROJECTION_MATRIX);
	float f = max(here, there);
	if (f <= 0.001) {
		discard;
	}
	ALBEDO = texture(screen_tex, clamp(SCREEN_UV + offs * f, vec2(0.0), vec2(1.0))).rgb;
	ALPHA = 1.0;
}
