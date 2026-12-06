// Out-of-focus lights (ui/theme/menu_scene_3d.gd): castle windows, village lamps, farms in the valley.
// Each is a soft disc with a brighter rim and a warmer fringe, as a wide-open lens draws a point of light,
// shaped by a six-bladed aperture; always facing the camera. One MultiMesh holds them all. Custom data:
// x = seed, y = brightness, z = how six-sided the aperture is. Additive and unlit.
//
// Around each disc, faint god rays: six thin spikes (the same six blades) and a soft halo in the haze,
// twinkling slowly (lantern_god_rays scales them). Seen through more air, a farther light wavers more
// (lantern_distortion scales that).
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

global uniform float lantern_distortion;
global uniform float lantern_god_rays;

uniform vec3 color : source_color = vec3(1.0, 0.52, 0.2);
uniform float energy = 1.6;
uniform float motion = 1.0;
uniform float ray_reach = 3.0;     // the card is this many disc radii across, for the rays
uniform float ray_strength = 0.22;
uniform float shimmer = 0.08;      // how far a distant disc's edge wavers, in disc radii
uniform float shimmer_near = 200.0;
uniform float shimmer_far = 1400.0;

varying vec4 data;
varying float far;

void vertex() {
	data = INSTANCE_CUSTOM;
	VERTEX.xy *= ray_reach;
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
	far = smoothstep(shimmer_near, shimmer_far, -(MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).z);
}

void fragment() {
	float t = TIME * motion;
	vec2 p = (UV * 2.0 - 1.0) * ray_reach;
	// The air between: a far light's outline wavers.
	float w = shimmer * far * lantern_distortion;
	p += w * vec2(sin(p.y * 3.1 + t * 2.3 + data.x * 40.0), sin(p.x * 2.7 + t * 1.9 + data.x * 23.0));
	float r = length(p);
	float a = atan(p.y, p.x) + data.x * 6.2831853;
	float hex = 0.866 / cos(mod(a, 1.0471976) - 0.5235988);
	float rn = r / mix(1.0, hex, data.z);
	float disc = smoothstep(1.0, 0.84, rn);
	float rim = smoothstep(0.55, 0.93, rn) * disc;
	float f = 0.86 + 0.14 * sin(t * (1.1 + data.x * 2.6) + data.x * 50.0) * sin(t * (0.7 + data.x * 1.3) + data.x * 13.0);
	vec3 tint = mix(color, vec3(1.0, 0.78, 0.48), data.x * 0.6);
	tint = mix(tint, tint * vec3(1.15, 0.85, 0.7), rim);
	// God rays: six thin spikes and six fainter ones between, fading out past the disc, and a halo.
	float spikes = pow(abs(cos(a * 3.0)), 60.0) + 0.4 * pow(abs(cos(a * 3.0 + 0.5236)), 140.0);
	float along = exp(-max(r - 0.8, 0.0) * 1.4) * smoothstep(0.6, 1.05, r);
	float twinkle = 0.7 + 0.3 * sin(t * (1.7 + data.x * 2.9) + data.x * 70.0);
	float halo = exp(-r * 1.15) * 0.12;
	float rays = (spikes * along * twinkle + halo) * ray_strength * lantern_god_rays;
	ALBEDO = tint * energy * data.y * (f * (disc * 0.42 + rim * 0.5) + rays);
}
