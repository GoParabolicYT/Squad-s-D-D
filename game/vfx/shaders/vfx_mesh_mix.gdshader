// Lantern VFX meshes, alpha-blended and lit: ground marks (scorch, acid splat, frost, stains, cracks) and
// necrotic ink tendrils. Glowing parts (embers in a scorch, veins in a stain) go through EMISSION.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, shadows_disabled, diffuse_lambert_wrap;

#include "res://game/vfx/shaders/vfx_common.gdshaderinc"

// 0 ground mark, 1 tendril
uniform int mode = 0;
uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D cell_tex : hint_default_white, filter_linear_mipmap, repeat_enable;

instance uniform vec4 fx_color : source_color = vec4(0.1, 0.1, 0.1, 1.0);
instance uniform vec4 fx_color2 : source_color = vec4(1.0, 0.5, 0.1, 1.0);
instance uniform vec4 fx_a = vec4(0.0, 1.0, 0.1, 0.0);  // progress, glow, width, seed
instance uniform vec4 fx_b = vec4(1.0, 0.0, 0.0, 0.0);  // alpha, pattern, -, -

varying vec3 v_local;

void vertex() {
	v_local = VERTEX;
}

void fragment() {
	float seed = fx_a.w;
	float p = fx_a.x;
	float glow = fx_a.y;
	float alpha = fx_b.x;
	vec3 albedo = fx_color.rgb;
	vec3 emit = vec3(0.0);
	float a = 0.0;
	float rough = 0.9;
	float spec = 0.2;
	if (mode == 0) {
		vec2 uv = v_local.xz * 2.0;
		float r = length(uv);
		vec2 nuv = uv * 0.45 + vec2(seed * 1.7, seed * 0.9);
		float n = texture(noise_tex, nuv).r;
		float n2 = texture(noise_tex, nuv * 2.6 + vec2(0.31, 0.77)).r;
		float cell = texture(cell_tex, uv * 0.6 + vec2(seed)).r;
		int pattern = int(fx_b.y + 0.5);
		float edge_r = r + (n - 0.5) * 0.55 + (n2 - 0.5) * 0.2;
		float disc = 1.0 - smoothstep(0.55, 0.95, edge_r);
		if (pattern == 0) {
			float rim = smoothstep(0.35, 0.75, edge_r) * disc;
			float embers = pow(n2, 3.0) * rim * (1.0 - p) * (0.7 + 0.3 * sin(TIME * 7.0 + n * 20.0));
			albedo = mix(fx_color.rgb, fx_color.rgb * 0.5, n);
			emit = fx_color2.rgb * embers * glow * 3.0;
			a = disc * (0.65 + 0.3 * n2);
		} else if (pattern == 1) {
			float blob = 1.0 - smoothstep(0.45, 0.8, r + (n - 0.5) * 0.9);
			float drops = 0.0;
			for (int i = 0; i < 6; i++) {
				float ang = float(i) * 1.047 + seed * 3.0;
				vec2 c = vec2(cos(ang), sin(ang)) * (0.72 + 0.18 * fract(seed * 7.0 + float(i) * 0.37));
				drops = max(drops, 1.0 - smoothstep(0.06, 0.12, length(uv - c)));
			}
			float m = max(blob, drops);
			float bubbles = smoothstep(0.75, 0.9, texture(cell_tex, uv * 1.4 + vec2(TIME * 0.05, seed)).r) * blob;
			albedo = mix(fx_color.rgb * 0.6, fx_color.rgb, n2);
			emit = fx_color2.rgb * (bubbles * 1.5 + m * 0.25) * glow;
			a = m * 0.85;
			rough = 0.15;
			spec = 0.7;
		} else if (pattern == 2) {
			float veins = 1.0 - smoothstep(0.02, 0.09, abs(cell - 0.5) * (0.6 + n));
			float crystal = smoothstep(0.55, 0.9, n2) * 0.5 + veins;
			float frost = (1.0 - smoothstep(0.5, 1.0, edge_r)) * (0.35 + crystal);
			albedo = mix(fx_color.rgb, vec3(1.0), crystal * 0.5);
			emit = fx_color2.rgb * veins * glow * 0.6 * (1.0 - p * 0.6);
			a = clamp(frost, 0.0, 1.0) * 0.9;
			rough = 0.25;
			spec = 0.6;
		} else if (pattern == 3) {
			float veins = 1.0 - smoothstep(0.0, 0.07, abs(cell - 0.5) + (r * 0.1));
			albedo = fx_color.rgb;
			emit = fx_color2.rgb * veins * disc * glow * (0.6 + 0.4 * sin(TIME * 3.0 + n * 9.0)) * (1.0 - p * 0.7);
			a = disc * (0.7 + 0.3 * n);
		} else {
			float ang = atan(uv.y, uv.x) + seed;
			float rays = pow(abs(cos(ang * 3.5 + n * 2.0)), 40.0) * (1.0 - smoothstep(0.2, 0.95, r));
			float crack = clamp(rays * 1.6 + (1.0 - smoothstep(0.0, 0.25, r)) * 0.5, 0.0, 1.0);
			albedo = fx_color.rgb;
			a = crack * 0.85;
		}
		a *= 1.0 - smoothstep(0.92, 1.0, r);
	} else {
		float along = UV.x;
		float across = UV.y * 2.0 - 1.0;
		float n = texture(noise_tex, vec2(along * 1.5 - TIME * 0.8 + seed, across * 0.3)).r;
		float width = (1.0 - along * 0.85);
		float body = 1.0 - smoothstep(0.25, 0.9, abs(across) / max(width, 0.05) + (n - 0.5) * 0.8);
		float edge = smoothstep(0.35, 0.85, abs(across) / max(width, 0.05)) * body;
		albedo = fx_color.rgb;
		emit = fx_color2.rgb * edge * glow * 1.6;
		a = body * (1.0 - smoothstep(0.85, 1.0, along));
	}
	ALBEDO = albedo;
	EMISSION = emit;
	ROUGHNESS = rough;
	SPECULAR = spec;
	ALPHA = clamp(a * alpha, 0.0, 1.0);
}
