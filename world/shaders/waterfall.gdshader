// Waterfall sheets and spill-overs (prop kit "ribbon"): bright foamy streaks racing down, translucent toward
// the edges, a soft glow so falls read from afar. UV.y = 0 at the lip.
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_opaque, shadows_disabled;

uniform sampler2D noise_tex : hint_default_white, repeat_enable, filter_linear_mipmap;
uniform vec3 water : source_color = vec3(0.55, 0.82, 0.92);
uniform vec3 foam : source_color = vec3(0.95, 0.98, 1.0);
uniform float speed = 0.9;

varying vec3 v_scale;
varying float v_sky;  // INSTANCE_CUSTOM.a = 1: a fall from a floating island, fading into spray below

void vertex() {
	v_scale = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), 1.0);
	v_sky = INSTANCE_CUSTOM.a;
}

void fragment() {
	vec2 m = vec2(UV.x * v_scale.x, UV.y * v_scale.y);
	float s1 = texture(noise_tex, vec2(m.x * 0.12, m.y * 0.02 - TIME * speed * 0.35)).r;
	float s2 = texture(noise_tex, vec2(m.x * 0.31 + 0.3, m.y * 0.05 - TIME * speed * 0.8)).r;
	float streak = smoothstep(0.42, 0.75, s1 * 0.6 + s2 * 0.6);
	float edge = smoothstep(0.0, 0.12, UV.x) * smoothstep(1.0, 0.88, UV.x);
	float bottom = smoothstep(0.75, 1.0, UV.y) * (1.0 - v_sky);
	vec3 c = mix(water, foam, clamp(streak + bottom * 0.8, 0.0, 1.0));
	ALBEDO = c;
	EMISSION = c * 0.25;
	ROUGHNESS = 0.2;
	float spray = mix(1.0, 1.0 - smoothstep(0.45, 1.0, UV.y), v_sky);
	ALPHA = clamp((0.55 + streak * 0.45) * edge * spray, 0.0, 1.0);
}
