// Lantern VFX screen-space distortion: thunder/force shockwave refraction, fire heat haze, psychic
// prismatic ripples (chromatic split) and the necrotic desaturating pulse. Medium tier and up only.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

#include "res://game/vfx/shaders/vfx_common.gdshaderinc"

// 0 shock on the ground, 1 shock facing the camera, 2 heat haze, 3 prism ripple, 4 desaturate
uniform int mode = 0;
uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;

instance uniform vec4 fx_color : source_color = vec4(1.0);
instance uniform vec4 fx_a = vec4(0.5, 0.03, 0.12, 0.0);  // radius 0..1, strength, ring width, seed
instance uniform vec4 fx_b = vec4(1.0, 0.0, 0.0, 0.0);    // alpha, blast floor for the distortion scale
// Graphics keeps this current (0 with reduced motion or post-processing off). Blasts keep a floor (fx_b.y)
// so a shockwave still reads gently.
global uniform float lantern_distortion;

varying vec3 v_local;
varying vec2 v_right;
varying vec2 v_fwd;

void vertex() {
	v_local = VERTEX;
	if (mode != 0) {
		if (mode == 2) {
			// Cylindrical billboard: stays upright, turns to the camera.
			vec3 cam = INV_VIEW_MATRIX[3].xyz;
			vec3 c = MODEL_MATRIX[3].xyz;
			vec3 to_cam = cam - c;
			to_cam.y = 0.0;
			to_cam = normalize(to_cam + vec3(0.0001));
			vec3 right = normalize(cross(vec3(0.0, 1.0, 0.0), to_cam));
			float sx = length(MODEL_MATRIX[0].xyz);
			float sy = length(MODEL_MATRIX[1].xyz);
			vec3 w = c + right * VERTEX.x * sx + vec3(0.0, 1.0, 0.0) * VERTEX.y * sy;
			MODELVIEW_MATRIX = VIEW_MATRIX;
			VERTEX = w;
		} else {
			MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
			MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
		}
	} else {
		v_right = (MODELVIEW_MATRIX * vec4(1.0, 0.0, 0.0, 0.0)).xy;
		v_fwd = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 1.0, 0.0)).xy;
	}
}

void fragment() {
	float rr = fx_a.x;
	float strength = fx_a.y;
	float w = max(fx_a.z, 0.01);
	float seed = fx_a.w;
	float alpha = fx_b.x;
	vec2 uv = UV * 2.0 - 1.0;
	vec3 outc = vec3(0.0);
	float mask = 0.0;
	float dscale = max(lantern_distortion, fx_b.y);
	if (mode == 0 || mode == 1) {
		vec2 p = mode == 0 ? v_local.xz * 2.0 : uv;
		float r = length(p);
		float ring = exp(-pow((r - rr) / w, 2.0));
		// The leading edge: a sharper band just outside the ring's centre line.
		float lead = exp(-pow((r - rr - w * 0.55) / (w * 0.45), 2.0));
		float n = texture(noise_tex, vec2(atan(p.y, p.x) * 0.5 + seed, r)).r;
		vec2 dir = r > 0.0001 ? p / r : vec2(0.0);
		vec2 sdir = mode == 0 ? (v_right * dir.x + v_fwd * dir.y) : dir;
		sdir = vec2(sdir.x, -sdir.y);
		float l = length(sdir);
		sdir = l > 0.0001 ? sdir / l : vec2(0.0);
		float falloff = pow(clamp(1.0 - rr, 0.0, 1.0), 1.5) * 0.8 + 0.2;
		vec2 off = sdir * ring * strength * (0.7 + 0.6 * n) * alpha * falloff * dscale;
		vec2 split = sdir * lead * strength * 0.22 * alpha * falloff * dscale;
		float cr = textureLod(screen_tex, SCREEN_UV - off - split, 0.0).r;
		float cg = textureLod(screen_tex, SCREEN_UV - off, 0.0).g;
		float cb = textureLod(screen_tex, SCREEN_UV - off + split, 0.0).b;
		outc = vec3(cr, cg, cb);
		outc += fx_color.rgb * (lead * 0.35 + ring * ring * 0.08) * alpha * falloff;
		mask = clamp(max(ring, lead) * 1.6, 0.0, 1.0) * (1.0 - smoothstep(0.92, 1.0, r));
	} else if (mode == 2) {
		float h = UV.y;
		vec2 nuv = vec2(UV.x * 1.2 + seed, UV.y * 1.6 + TIME * 0.9);
		vec2 n = vec2(texture(noise_tex, nuv).r, texture(noise_tex, nuv + vec2(0.37, 0.11)).r) - 0.5;
		float m = (1.0 - smoothstep(0.55, 1.0, abs(uv.x))) * smoothstep(0.0, 0.25, 1.0 - h) * (1.0 - smoothstep(0.75, 1.0, 1.0 - h));
		vec2 off = n * strength * m * alpha * dscale;
		outc = textureLod(screen_tex, SCREEN_UV + off, 0.0).rgb;
		mask = clamp(m * 1.5, 0.0, 1.0) * alpha;
	} else if (mode == 3) {
		float r = length(uv);
		float rings = 0.0;
		for (int i = 0; i < 3; i++) {
			float ri = rr - float(i) * 0.22;
			rings += exp(-pow((r - ri) / w, 2.0)) * step(0.0, ri);
		}
		vec2 dir = r > 0.0001 ? vec2(uv.x, -uv.y) / r : vec2(0.0);
		vec2 off = dir * rings * strength * alpha * dscale;
		float cr = textureLod(screen_tex, SCREEN_UV - off * 1.6, 0.0).r;
		float cg = textureLod(screen_tex, SCREEN_UV - off * 0.6, 0.0).g;
		float cb = textureLod(screen_tex, SCREEN_UV + off * 0.8, 0.0).b;
		float hue = fract(r * 1.7 - TIME * 0.6 + seed);
		vec3 prism = clamp(abs(fract(vec3(hue) + vec3(0.0, 0.333, 0.667)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
		outc = vec3(cr, cg, cb) + (prism * 0.6 + fx_color.rgb * 0.4) * rings * 0.35 * alpha;
		mask = clamp(rings * 1.5, 0.0, 1.0) * (1.0 - smoothstep(0.9, 1.0, r));
	} else {
		float r = length(uv);
		float n = texture(noise_tex, uv * 0.5 + vec2(seed, TIME * 0.05)).r;
		float inside = 1.0 - smoothstep(rr - 0.15, rr + 0.05, r + (n - 0.5) * 0.25);
		float edge = exp(-pow((r - rr) / w, 2.0));
		vec3 c = textureLod(screen_tex, SCREEN_UV, 0.0).rgb;
		float l = vfx_luma(c);
		vec3 grey = vec3(l) * vec3(0.78, 0.74, 0.9) * 0.75;
		outc = mix(c, grey, strength) + fx_color.rgb * edge * 0.25;
		mask = clamp(inside + edge * 0.5, 0.0, 1.0) * alpha * (1.0 - smoothstep(0.9, 1.0, r));
	}
	ALBEDO = outc;
	ALPHA = clamp(mask, 0.0, 1.0);
}
