// Lantern VFX meshes, additive and unshaded: impact rings, rune circles, energy shells and shields, beams,
// god-ray shafts, slash arcs, flashes, lightning, ribbon trails and spell orbs. One material per mode;
// everything that changes per use comes in as instance uniforms, so the pool never clones materials.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

#include "res://game/vfx/shaders/vfx_common.gdshaderinc"

// 0 ring, 1 shell, 2 beam, 3 slash arc, 4 shaft, 5 flash, 6 bolt, 7 trail, 8 orb
uniform int mode = 0;
uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;

instance uniform vec4 fx_color : source_color = vec4(1.0);
instance uniform vec4 fx_color2 : source_color = vec4(1.0);
instance uniform vec4 fx_a = vec4(0.0, 1.0, 0.1, 0.0);  // progress (or ring radius), intensity, width, seed
instance uniform vec4 fx_b = vec4(1.0, 0.0, 0.0, 0.0);  // alpha, pattern, dissolve, camera-facing

varying vec3 v_local;

void vertex() {
	v_local = VERTEX;
	if (mode == 5 || mode == 8 || (mode == 0 && fx_b.w > 0.5)) {
		MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
		MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	}
}

vec2 plane_uv(vec2 uv01, vec3 local) {
	// Quads (camera rings, flashes, orbs) are XY; ground planes are XZ.
	if (mode == 0 && fx_b.w < 0.5) {
		return local.xz * 2.0;
	}
	return uv01 * 2.0 - 1.0;
}

void fragment() {
	float intensity = fx_a.y;
	float alpha = fx_b.x;
	float seed = fx_a.w;
	vec3 col = fx_color.rgb;
	vec3 col2 = fx_color2.rgb;
	vec3 N = normalize(NORMAL);
	vec3 V = normalize(-VERTEX);
	float facing = abs(dot(N, V));
	float f = 1.0 - facing;
	vec3 out_rgb = vec3(0.0);
	float out_a = 0.0;
	if (mode == 0) {
		vec2 uv = plane_uv(UV, v_local);
		float r = length(uv);
		float rr = fx_a.x;
		float w = max(fx_a.z, 0.005);
		float ang = atan(uv.y, uv.x);
		float n = texture(noise_tex, vec2(ang * 0.477 + seed, r * 0.6 - TIME * 0.2)).r;
		int pattern = int(fx_b.y + 0.5);
		float ring = exp(-pow((r - rr) / w, 2.0));
		float mask = 0.0;
		float hot = 0.0;
		if (pattern == 0) {
			mask = ring * (0.55 + 0.45 * n) + (1.0 - smoothstep(0.0, rr + 0.001, r)) * smoothstep(rr - w * 4.0, rr, r) * 0.25;
			hot = ring * ring;
		} else if (pattern == 1) {
			float he = vfx_hex_edge(uv * 5.0 + vec2(seed * 3.0));
			float lines = exp(-pow(he * 22.0, 2.0));
			float band = smoothstep(rr - w * 3.0, rr, r) * (1.0 - smoothstep(rr, rr + w * 0.6, r));
			mask = band * (lines * 0.9 + 0.12) + ring * 0.8;
			hot = ring * lines;
		} else if (pattern == 2) {
			float c1 = exp(-pow((r - rr) / (w * 0.35), 2.0));
			float c2 = exp(-pow((r - rr * 0.8) / (w * 0.3), 2.0));
			float spin = ang + TIME * 0.6 + seed;
			float dash = step(0.45, fract(spin * 12.0 / 6.2831853)) * smoothstep(rr * 0.82, rr * 0.86, r) * (1.0 - smoothstep(rr * 0.95, rr * 0.98, r));
			float ticks = pow(abs(cos(ang * 8.0 - TIME * 0.3)), 60.0) * smoothstep(rr * 0.45, rr * 0.5, r) * (1.0 - smoothstep(rr * 0.76, rr * 0.8, r));
			float tri = 0.0;
			for (int i = 0; i < 3; i++) {
				float a = -TIME * 0.25 + float(i) * 2.0943951 + seed;
				vec2 nrm = vec2(cos(a), sin(a));
				tri = max(tri, exp(-pow((dot(uv, nrm) - rr * 0.4) / (w * 0.18), 2.0)) * (1.0 - smoothstep(rr * 0.78, rr * 0.8, r)));
				nrm = -nrm;
				tri = max(tri, exp(-pow((dot(uv, nrm) - rr * 0.4) / (w * 0.18), 2.0)) * (1.0 - smoothstep(rr * 0.78, rr * 0.8, r)));
			}
			mask = c1 + c2 * 0.8 + dash * 0.7 + ticks * 0.8 + tri * 0.6 + (1.0 - smoothstep(0.0, rr, r)) * 0.08;
			hot = c1;
		} else {
			float fill = smoothstep(0.0, rr, r) * (1.0 - smoothstep(rr, rr + w, r));
			mask = fill * fill * (0.6 + 0.4 * n) + ring * 0.6;
			hot = ring * 0.5;
		}
		out_rgb = mix(col2, col, clamp(hot + 0.3, 0.0, 1.0)) * intensity + vec3(hot * intensity * 0.6);
		out_a = clamp(mask, 0.0, 1.0) * alpha * (1.0 - smoothstep(0.96, 1.0, r));
	} else if (mode == 1) {
		int pattern = int(fx_b.y + 0.5);
		vec2 fuv = UV * vec2(3.0, 2.0) + vec2(seed, -TIME * 0.55);
		float n = texture(noise_tex, fuv).r;
		float n2 = texture(noise_tex, UV * vec2(6.0, 4.0) + vec2(-TIME * 0.2, -TIME * 0.9 + seed)).r;
		float rim = pow(f, 2.2);
		float body = 0.0;
		float hot = 0.0;
		if (pattern == 0) {
			body = (0.3 + 0.7 * n * n2 * 1.6) * (0.45 + 0.55 * facing) + rim * 0.3;
			hot = pow(facing, 3.0) * n;
		} else if (pattern == 1) {
			float he = vfx_hex_edge(UV * vec2(14.0, 7.0));
			float lines = exp(-pow(he * 16.0, 2.0));
			body = rim * 0.9 + lines * (0.25 + rim * 0.75) + n * 0.06;
			hot = rim * rim;
		} else if (pattern == 2) {
			body = rim * (0.7 + 0.3 * n);
			hot = rim * rim;
		} else {
			body = (rim * 0.7 + n * n2 * 0.9) * (0.5 + 0.5 * n);
			hot = rim * n2;
		}
		float d = fx_b.z;
		float dn = texture(noise_tex, UV * vec2(2.0, 1.5) + vec2(seed * 0.7, 0.0)).r;
		float keep = smoothstep(d, d + 0.06, dn);
		float edge = (d > 0.001) ? (1.0 - smoothstep(0.0, 0.08, abs(dn - d))) : 0.0;
		float soft = vfx_soft_depth(depth_tex, SCREEN_UV, INV_PROJECTION_MATRIX, VERTEX, 0.25);
		out_rgb = (mix(col2, col, clamp(hot, 0.0, 1.0)) + vec3(hot * 0.8)) * intensity + col * edge * intensity * 2.0;
		out_a = clamp(body * keep + edge, 0.0, 1.0) * alpha * soft;
	} else if (mode == 2) {
		float along = v_local.y + 0.5;
		float core = pow(facing, 2.5);
		float n = texture(noise_tex, vec2(UV.x * 2.0 + seed, along * fx_a.z - TIME * 3.5)).r;
		float n2 = texture(noise_tex, vec2(UV.x * 3.0 - TIME * 0.4, along * fx_a.z * 1.7 - TIME * 5.0 + seed)).r;
		float ends = smoothstep(0.0, 0.04, along) * (1.0 - smoothstep(0.96, 1.0, along));
		float soft = vfx_soft_depth(depth_tex, SCREEN_UV, INV_PROJECTION_MATRIX, VERTEX, 0.12);
		float hot = pow(core, 10.0);
		out_rgb = (mix(col2, col, hot) * (0.7 + n) + vec3(hot * 0.6)) * intensity;
		out_a = clamp(core * (0.55 + 0.6 * n * n2 * 2.0), 0.0, 1.0) * ends * alpha * soft;
	} else if (mode == 3) {
		float head = fx_a.x * 1.3;
		float along = UV.x;
		float trail = smoothstep(head - 0.7, head, along) * (1.0 - smoothstep(head, head + 0.03, along));
		float edge = exp(-pow((UV.y - 0.85) * 9.0, 2.0));
		float body = smoothstep(0.0, 0.85, UV.y) * (1.0 - smoothstep(0.92, 1.0, UV.y));
		float n = texture(noise_tex, vec2(along * 3.0 - TIME * 2.0 + seed, UV.y * 0.8)).r;
		out_rgb = (mix(col2, col, edge) * (0.6 + 0.6 * n) + vec3(edge * trail * 1.6)) * intensity;
		out_a = clamp(trail * (body * 0.45 * n + edge), 0.0, 1.0) * alpha;
	} else if (mode == 4) {
		float h = v_local.y + 0.5;
		float core = pow(facing, 1.8);
		float n = texture(noise_tex, vec2(UV.x * 2.0 + seed, h * 1.5 + TIME * 0.25)).r;
		float vert = smoothstep(0.0, 0.06, h) * pow(1.0 - h, 1.4);
		float soft = vfx_soft_depth(depth_tex, SCREEN_UV, INV_PROJECTION_MATRIX, VERTEX, 0.4);
		out_rgb = (mix(col2, col, core) + vec3(core * core * 0.6)) * intensity;
		out_a = clamp(core * vert * (0.55 + 0.6 * n), 0.0, 1.0) * alpha * soft;
	} else if (mode == 5) {
		vec2 uv = UV * 2.0 - 1.0;
		float r = length(uv);
		float ang = atan(uv.y, uv.x) + seed;
		float g = pow(clamp(1.0 - r, 0.0, 1.0), 2.6);
		float core = pow(clamp(1.0 - r * 2.2, 0.0, 1.0), 2.0);
		float nrays = fx_b.y;
		float rays = nrays > 0.5 ? pow(abs(cos(ang * nrays * 0.5)), 30.0) * pow(clamp(1.0 - r, 0.0, 1.0), 1.2) : 0.0;
		out_rgb = (mix(col2, col, g) * (g + rays) + vec3(core * 2.0)) * intensity;
		out_a = clamp(g + rays * 0.8 + core, 0.0, 1.0) * alpha;
	} else if (mode == 6) {
		float across = UV.y * 2.0 - 1.0;
		float core = exp(-across * across * 5.0);
		float hot = exp(-across * across * 40.0);
		float flick = 0.65 + 0.35 * sin(TIME * fx_a.z + seed * 17.0) * sin(TIME * fx_a.z * 1.73 + seed * 5.0);
		out_rgb = (col * core + vec3(hot * 2.2)) * intensity * flick;
		out_a = clamp(core, 0.0, 1.0) * alpha;
	} else if (mode == 7) {
		float across = UV.y * 2.0 - 1.0;
		float tail = clamp(1.0 - UV.x, 0.0, 1.0);
		float core = exp(-across * across * 2.6);
		float hot = exp(-across * across * 18.0);
		float n = texture(noise_tex, vec2(UV.x * 2.0 - TIME * 1.5 + seed, UV.y * 0.5)).r;
		out_rgb = (mix(col2, col, tail) * (0.7 + 0.5 * n) + vec3(hot * tail * tail * 0.9)) * intensity;
		out_a = clamp(core * pow(tail, 1.6) * (0.6 + 0.4 * n), 0.0, 1.0) * alpha;
	} else {
		vec2 uv = UV * 2.0 - 1.0;
		float r = length(uv);
		float ang = atan(uv.y, uv.x);
		float n = texture(noise_tex, vec2(ang * 0.318 + TIME * 0.6 + seed, r * 0.7 - TIME * 1.8)).r;
		float corona = 1.0 - smoothstep(0.2, 1.0, r + (n - 0.5) * 0.6);
		float core = pow(clamp(1.0 - r * 2.6, 0.0, 1.0), 1.5);
		out_rgb = (mix(col2, col, corona) * corona * 1.3 + vec3(core * 1.8)) * intensity;
		out_a = clamp(corona * 0.85 + core, 0.0, 1.0) * alpha;
	}
	ALBEDO = out_rgb;
	ALPHA = clamp(out_a, 0.0, 1.0);
}
