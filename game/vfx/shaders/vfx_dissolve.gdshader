// Lantern VFX dissolve: a material_overlay put on a token's meshes for a death or a summoning. A glowing,
// noise-broken band sweeps up the figure in world space. Dissolving out, everything below the band turns
// to char; materialising in, everything above it is still made of light. The VfxPlayer fades the meshes'
// own transparency alongside, so it works on any token material without replacing it.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled;

uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;

instance uniform vec4 fx_dissolve = vec4(0.0, 0.0, 2.0, 0.0);  // progress, y_min, y_max, mode (0 out, 1 in)
instance uniform vec4 fx_edge : source_color = vec4(1.0, 0.6, 0.2, 1.0);
instance uniform vec4 fx_char : source_color = vec4(0.05, 0.04, 0.04, 1.0);

varying vec3 v_world;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float p = fx_dissolve.x;
	float h = (v_world.y - fx_dissolve.y) / max(fx_dissolve.z - fx_dissolve.y, 0.01);
	float n = texture(noise_tex, v_world.xz * 0.9 + vec2(v_world.y * 0.6, 0.0)).r;
	float n2 = texture(noise_tex, v_world.xy * 1.7 + vec2(0.0, v_world.z * 0.8)).r;
	float cut = mix(-0.15, 1.15, p);
	float d = h + (n * 0.6 + n2 * 0.4 - 0.5) * 0.3 - cut;
	float edge = 1.0 - smoothstep(0.0, 0.05, abs(d));
	vec3 col;
	float a;
	if (fx_dissolve.w < 0.5) {
		if (d > 0.05) {
			discard;
		}
		col = mix(fx_char.rgb * (0.6 + 0.6 * n), fx_edge.rgb * 6.0, edge);
		a = 1.0;
	} else {
		if (d < -0.05) {
			discard;
		}
		float light = d > 0.0 ? 0.85 : 0.0;
		col = mix(fx_edge.rgb * 1.6 * (0.7 + 0.5 * n), fx_edge.rgb * 6.0, edge);
		a = max(light, edge);
	}
	ALBEDO = col;
	ALPHA = a;
}
