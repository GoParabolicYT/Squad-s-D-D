// God rays over the night scene (ui/theme/menu_backdrop.gd puts this on the scene's view): the circle's
// light, and every bright lamp near its path, streams outward through the haze, and the dark ridges cut
// shadows into it. Screen-space light scattering on the finished picture: each pixel gathers the bright
// light lying between it and the circle, nearer samples weighing more. Dithered per pixel, so few samples
// leave no banding. lantern_god_rays scales it (Graphics: post-processing).
shader_type canvas_item;

global uniform float lantern_god_rays;

uniform vec2 center = vec2(0.7, 0.58);  // the circle, in the view (0..1 from the top left)
uniform float aspect = 1.7778;
uniform float threshold = 0.55;          // only light brighter than this streams
uniform float strength = 0.5;
uniform float decay = 0.955;             // each sample farther along weighs this much less
uniform float reach = 0.5;               // how much of the way toward the circle a pixel gathers
uniform int samples = 28;

void fragment() {
	vec4 base = texture(TEXTURE, UV);
	float k = lantern_god_rays * strength;
	if (k > 0.001 && samples > 0) {
		vec2 step_uv = (UV - center) * reach / float(samples);
		float dither = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
		vec2 uv = UV - step_uv * dither;
		vec3 light = vec3(0.0);
		float weight = 1.0;
		float total = 0.0;
		for (int i = 0; i < samples; i++) {
			uv -= step_uv;
			vec3 c = texture(TEXTURE, uv).rgb;
			float l = max(c.r, max(c.g, c.b));
			light += c * (max(l - threshold, 0.0) / max(l, 0.0001)) * weight;
			total += weight;
			weight *= decay;
		}
		light /= total;
		float d = length((UV - center) * vec2(aspect, 1.0));
		base.rgb += light * k / (1.0 + d * d * 2.5);
	}
	COLOR = base;
}
