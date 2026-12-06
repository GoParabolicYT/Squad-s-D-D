// Heat haze over a light (services/graphics_service.gd attaches one to every lamp, torch and fire): the
// air above it shimmers. A card facing the camera redraws what lies behind it with a small offset that
// climbs and wobbles, so walls, floors and sky seen through the warm air bend a little. Farther lights
// shimmer more, as there is more air between.
//
// It reads the opaque scene (hint_screen_texture) and is drawn before the other see-through effects (its
// material has a low render priority), so flames, sparks and glows stay crisp on top of the shimmer.
// Depth-aware: something nearer than the light is never pulled into it. Warm lights shimmer most; a cold
// magical light only a little. Graphics sets lantern_distortion (0 with post-processing Off or with
// Reduce motion on).
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

global uniform float lantern_distortion;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform float amount = 0.0032;   // the largest offset, as a fraction of the view
uniform float rise = 1.4;        // how fast the shimmer climbs
uniform float far_gain = 0.9;    // extra shimmer for distant lights...
uniform float far_at = 40.0;     // ...reached at this distance (m)

instance uniform float warmth = 1.0;  // 0..1: how much this light is fire
instance uniform float seed = 0.0;

varying float card_depth;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x), u.y);
}

void vertex() {
	// Faces the camera, keeping the card's size.
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
	card_depth = -(MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).z;
}

void fragment() {
	float k = lantern_distortion * mix(0.3, 1.0, warmth);
	// The warm air: widest just above the light, thinning as it climbs and toward the sides.
	vec2 q = (UV - vec2(0.5, 0.6)) / vec2(0.42, 0.52);
	float mask = smoothstep(1.0, 0.2, length(q));
	if (k * mask <= 0.0005) {
		discard;
	}
	float t = TIME;
	vec2 p = UV * vec2(4.2, 3.0) + vec2(seed * 3.1, seed * 1.7);
	vec2 n = vec2(noise(p + vec2(0.0, t * rise)), noise(p * 1.3 + vec2(17.3, t * rise * 1.27))) - 0.5;
	n += (vec2(noise(p * 2.7 + vec2(3.1, t * rise * 2.1)), noise(p * 2.3 + vec2(9.4, t * rise * 1.8))) - 0.5) * 0.5;
	float far = 1.0 + far_gain * smoothstep(0.0, far_at, card_depth);
	vec2 offs = n * amount * k * mask * far;
	offs.x *= VIEWPORT_SIZE.y / VIEWPORT_SIZE.x;
	vec2 uv = clamp(SCREEN_UV + offs, vec2(0.0), vec2(1.0));
	// Only bend what is behind the light: if the shifted spot is nearer than the card, stay put.
	float d = texture(depth_tex, uv).r;
	vec4 view = INV_PROJECTION_MATRIX * vec4(uv * 2.0 - 1.0, d, 1.0);
	float behind = step(card_depth - 0.05, -view.z / view.w);
	uv = mix(SCREEN_UV, uv, behind);
	ALBEDO = texture(screen_tex, uv).rgb;
	ALPHA = smoothstep(0.0, 0.12, mask);
}
