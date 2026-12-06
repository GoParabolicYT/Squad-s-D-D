// Stylised sea at y = 0 around the camera (world_ocean in world_streamer.gd): turquoise shallows to navy
// deep (depth from the scene depth near the camera, from the height map far away), shoreline foam, gentle
// waves near the camera and a fresnel sheen. Wave periods divide 8192 m, so they don't jump on a rebase.
shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_disabled, specular_schlick_ggx;

uniform sampler2D height_smooth : filter_linear, repeat_disable;
uniform sampler2D detail_smooth : filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform vec2 world_size_m = vec2(1629500.0, 1086330.0);
uniform float height_scale = 3600.0;
uniform vec4 origin;  // floating origin: world x, z (approximate) and fmod(x, 8192), fmod(z, 8192)
uniform float mesh_scale = 1.0;
uniform vec3 deep : source_color = vec3(0.03, 0.09, 0.22);
uniform vec3 mid : source_color = vec3(0.05, 0.28, 0.42);
uniform vec3 shallow : source_color = vec3(0.2, 0.68, 0.66);
uniform vec3 foam_col : source_color = vec3(0.93, 0.97, 1.0);
uniform vec3 sky_tint : source_color = vec3(0.62, 0.76, 0.92);

global uniform vec4 world_view;

varying vec2 v_wp;
varying vec2 v_tp;
varying float v_dist;

const float TAU_ = 6.28318530718;

float waves(vec2 p, float t) {
	return sin(p.x * TAU_ / 64.0 + t * 1.1) * 0.22
		+ sin(p.y * TAU_ / 32.0 - t * 0.9 + p.x * TAU_ / 128.0) * 0.14
		+ sin((p.x + p.y) * TAU_ / 16.0 + t * 1.7) * 0.05;
}

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_tp = origin.zw + w.xz;
	v_wp = origin.xy + w.xz;
	float d = length(w - world_view.xyz);
	v_dist = d;
	float near = 1.0 - smoothstep(150.0, 1200.0, d);
	VERTEX.y = waves(v_tp, TIME) * near / mesh_scale;
}

void fragment() {
	vec2 p = v_tp;
	float dist = v_dist;
	// depth: screen-space near the camera (exact shoreline), the height map farther out
	float zd = texture(depth_tex, SCREEN_UV).r;
	vec4 vpos = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, zd, 1.0);
	vpos.xyz /= vpos.w;
	float thick = max(0.0, -vpos.z + VERTEX.z);
	vec3 view_w = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	float depth_screen = thick * clamp(abs(view_w.y), 0.05, 1.0);
	vec2 uv = v_wp / world_size_m;
	float base = texture(height_smooth, uv).r;
	float depth_map = max(0.0, -base * height_scale);
	bool outside = uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0;
	if (outside) {
		depth_map = 600.0;
	}
	float use_map = smoothstep(1500.0, 6000.0, dist);
	float depth = mix(depth_screen, depth_map, use_map);
	vec3 col = mix(shallow, mid, smoothstep(0.5, 22.0, depth));
	col = mix(col, deep, smoothstep(22.0, 320.0, depth));
	// normals: two scrolling layers of the tile noise, fading with distance
	float nfade = 1.0 - smoothstep(400.0, 9000.0, dist);
	vec2 q1 = p / 64.0 + vec2(TIME * 0.012, TIME * 0.007);
	vec2 q2 = p / 16.0 - vec2(TIME * 0.02, -TIME * 0.016);
	float e = 1.0 / 512.0;
	vec2 g1 = vec2(texture(detail_smooth, q1 + vec2(e, 0.0)).r - texture(detail_smooth, q1 - vec2(e, 0.0)).r,
		texture(detail_smooth, q1 + vec2(0.0, e)).r - texture(detail_smooth, q1 - vec2(0.0, e)).r);
	vec2 g2 = vec2(texture(detail_smooth, q2 + vec2(e, 0.0)).r - texture(detail_smooth, q2 - vec2(e, 0.0)).r,
		texture(detail_smooth, q2 + vec2(0.0, e)).r - texture(detail_smooth, q2 - vec2(0.0, e)).r);
	vec2 g = (g1 * 6.0 + g2 * 3.0) * nfade;
	vec3 nw = normalize(vec3(-g.x, 1.0, -g.y));
	// foam: a soft band on the shore, broken up and drifting
	float fn = texture(detail_smooth, p / 32.0 + vec2(TIME * 0.01, 0.0)).r * 0.5 + 0.5;
	float band = 1.0 - smoothstep(0.0, 1.2 + fn * 1.6, depth_screen);
	float ripple = 0.5 + 0.5 * sin(depth_screen * 4.0 - TIME * 1.6 + fn * 5.0);
	float foam = band * smoothstep(0.35, 0.6, fn * 0.6 + ripple * 0.5) * (1.0 - use_map);
	foam = max(foam, (1.0 - smoothstep(0.0, 0.35, depth_screen)) * (1.0 - use_map));
	// fresnel sheen toward the sky colour
	float fres = pow(1.0 - clamp(dot(normalize(VIEW), normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz)), 0.0, 1.0), 4.0);
	col = mix(col, sky_tint, fres * 0.45);
	col = mix(col, foam_col, foam * 0.9);
	ALBEDO = col;
	ROUGHNESS = mix(0.06, 0.5, foam);
	SPECULAR = 0.5;
	METALLIC = 0.0;
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
	float a = mix(0.45, 0.97, smoothstep(0.3, 7.0, depth));
	ALPHA = max(clamp(a, 0.0, 1.0), foam);
}
