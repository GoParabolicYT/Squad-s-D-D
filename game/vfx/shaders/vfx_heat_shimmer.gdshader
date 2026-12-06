// Heat shimmer over a warm light (game/vfx/vfx_heat_shimmer.gd): a plume of hot air that bends whatever
// lies behind it. The card stands upright (leaning toward the camera only when it looks straight down), so
// the plume climbs in the world rather than toward the lens. The offset rolls upward in wobbling cells,
// mostly sideways like real heat haze, strongest just above the flame and thinning as it rises.
//
// It reads the opaque scene (hint_screen_texture) and draws before the other see-through effects (its
// material has a low render priority), so flames, sparks and glows stay crisp on top. Depth-aware per pixel:
// anything nearer than the plume is never pulled into it. The offset is capped by the plume's size on
// screen, so a far candle barely trembles while a bonfire rolls. lantern_distortion is 0 with Reduce motion
// on or post-processing Off; the node hides itself then (and on the Low tier), so it costs nothing there.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled, skip_vertex_transform;

global uniform float lantern_distortion;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform float amount = 0.0055;      // largest offset as a fraction of the view height
uniform float size_cap = 0.07;      // ...but never more than this fraction of the plume's own screen height
uniform float rise = 0.9;           // plume heights per second the cells climb

instance uniform float strength = 1.0;  // per light: 0..2
instance uniform float warmth = 1.0;    // 0..1: fire is 1, a cold magical light 0
instance uniform float seed = 0.0;

varying float plume_h;    // plume height on screen, as a fraction of the view height
varying float aspect;     // plume width / height

vec2 hash2(vec2 p) {
	p = vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)));
	return fract(sin(p) * 43758.5453) * 2.0 - 1.0;
}

// Gradient noise, -1..1.
float gnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float a = dot(hash2(i), f);
	float b = dot(hash2(i + vec2(1.0, 0.0)), f - vec2(1.0, 0.0));
	float c = dot(hash2(i + vec2(0.0, 1.0)), f - vec2(0.0, 1.0));
	float d = dot(hash2(i + vec2(1.0, 1.0)), f - vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y) * 1.6;
}

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec2 size = vec2(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz));
	aspect = size.x / max(size.y, 0.0001);
	// Upright card: up is the world's up, tipped toward the camera's up as the view steepens.
	vec3 cam_fwd = -INV_VIEW_MATRIX[2].xyz;
	vec3 cam_right = INV_VIEW_MATRIX[0].xyz;
	float steep = smoothstep(0.55, 0.95, abs(cam_fwd.y));
	vec3 up = normalize(mix(vec3(0.0, 1.0, 0.0), INV_VIEW_MATRIX[1].xyz, steep));
	vec3 right = normalize(cam_right - up * dot(cam_right, up));
	vec3 world = origin + right * VERTEX.x * size.x + up * VERTEX.y * size.y;
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	NORMAL = vec3(0.0, 0.0, 1.0);
	float depth = max(-(VIEW_MATRIX * vec4(origin, 1.0)).z, 0.05);
	plume_h = size.y * PROJECTION_MATRIX[1][1] * 0.5 / depth;
}

void fragment() {
	float k = lantern_distortion * strength * mix(0.3, 1.0, warmth);
	// y: 0 at the bottom of the plume, 1 at the top. x: -1..1 across.
	float y = 1.0 - UV.y;
	float x = UV.x * 2.0 - 1.0;
	float width = mix(0.45, 0.95, smoothstep(0.0, 0.8, y));          // narrow over the flame, spreading
	float across = 1.0 - smoothstep(0.35, 1.0, abs(x) / width);
	float along = smoothstep(0.0, 0.14, y) * (1.0 - smoothstep(0.45, 1.0, y));
	float mask = across * along * (1.0 - 0.35 * y);
	if (k * mask <= 0.0004) {
		discard;
	}
	float t = TIME * rise + seed * 7.3;
	// Cells a little taller than wide, rolling upward; a second, finer layer climbs faster.
	vec2 p = vec2(x * aspect * 2.4, y * 3.2) + vec2(seed * 3.1, seed * 1.7);
	float sway = sin(TIME * 0.7 + seed * 5.0) * 0.25 * y;
	vec2 n;
	n.x = gnoise(p + vec2(sway, -t * 3.2)) + 0.5 * gnoise(p * 2.3 + vec2(4.7, -t * 5.9));
	n.y = 0.4 * gnoise(p * 1.3 + vec2(13.1, -t * 3.6)) + 0.2 * gnoise(p * 2.9 + vec2(2.3, -t * 6.4));
	float amp = min(amount, plume_h * size_cap) * k * mask;
	vec2 offs = n * amp;
	offs.x *= VIEWPORT_SIZE.y / VIEWPORT_SIZE.x;
	vec2 uv = clamp(SCREEN_UV + offs, vec2(0.0), vec2(1.0));
	// Only bend what lies behind this pixel of the plume.
	float d = texture(depth_tex, uv).r;
	vec4 view = INV_PROJECTION_MATRIX * vec4(uv * 2.0 - 1.0, d, 1.0);
	float behind = step(-VERTEX.z - 0.05, -view.z / view.w);
	uv = mix(SCREEN_UV, uv, behind);
	ALBEDO = texture(screen_tex, uv).rgb;
	ALPHA = smoothstep(0.0, 0.08, mask);
}
