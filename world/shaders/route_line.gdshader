// Story routes seen from the air (world_routes.gd): thin dashed lines drawn over the terrain, DM view only
// (and revealed routes for players). UV.x is the distance along the route in metres; the dash length grows
// with the camera's altitude so the pattern reads the same from any height.
shader_type spatial;
render_mode unshaded, depth_test_disabled, cull_disabled, blend_mix, fog_disabled, shadows_disabled;

uniform float alpha = 1.0;
uniform float dash_m = 400.0;

varying float v_d;

void vertex() {
	v_d = UV.x;
}

void fragment() {
	if (fract(v_d / dash_m) > 0.62) {
		discard;
	}
	ALBEDO = COLOR.rgb;
	ALPHA = alpha * COLOR.a;
}
