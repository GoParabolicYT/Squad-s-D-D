shader_type spatial;
render_mode unshaded, blend_mul, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// A soft contact shadow under a die (DiceFeel). It multiplies the felt: dark and neutral under opaque dice,
// light and tinted by the body colour under gem and glass dice, which let most light through.

uniform vec3 tint : source_color = vec3(0.1, 0.09, 0.12);
uniform float strength = 0.5;
uniform float softness = 1.6;

void fragment() {
	float d = length((UV - 0.5) * 2.0);
	float a = pow(clamp(1.0 - d, 0.0, 1.0), softness) * clamp(strength, 0.0, 1.0);
	ALBEDO = mix(vec3(1.0), tint, a);
}
