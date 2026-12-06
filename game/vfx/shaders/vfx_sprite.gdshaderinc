// Particle draw pass shared by vfx_sprite_add (unshaded, additive glow) and vfx_sprite_mix (lit smoke,
// droplets, debris). Shapes are drawn procedurally, so there are no sprite textures to load.
// Needs render_mode skip_vertex_transform: the vertex() below builds the view-space position itself.

#include "res://game/vfx/shaders/vfx_common.gdshaderinc"

// 0 glow, 1 spark, 2 flame, 3 smoke, 4 star, 5 ring, 6 droplet, 7 flake, 8 hex, 9 shard, 10 wisp,
// 11 chunk, 12 crystal, 13 bubble, 14 leaf, 15 blade (grass), 16 streak (rain)
uniform int shape = 0;
// 0 camera, 1 velocity streak, 2 ground, 3 mesh
uniform int billboard = 0;
uniform float softness = 0.15;
uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;

varying vec4 v_custom;
varying vec3 v_local;

void vertex() {
	v_custom = INSTANCE_CUSTOM;
	v_local = VERTEX;
	vec3 c = MODEL_MATRIX[3].xyz;
	float sx = length(MODEL_MATRIX[0].xyz);
	float sy = length(MODEL_MATRIX[1].xyz);
	if (billboard == 0) {
		float a = INSTANCE_CUSTOM.x;
		float cs = cos(a);
		float sn = sin(a);
		vec2 q = vec2(VERTEX.x * cs - VERTEX.y * sn, VERTEX.x * sn + VERTEX.y * cs) * sx;
		VERTEX = (VIEW_MATRIX * vec4(c, 1.0)).xyz + vec3(q, 0.0);
		NORMAL = vec3(0.0, 0.0, 1.0);
	} else if (billboard == 1) {
		vec3 ay = MODEL_MATRIX[1].xyz / max(sy, 0.00001);
		vec3 to_cam = normalize(INV_VIEW_MATRIX[3].xyz - c);
		vec3 ax = cross(ay, to_cam);
		float l = length(ax);
		ax = l > 0.0001 ? ax / l : INV_VIEW_MATRIX[0].xyz;
		vec3 w = c + ax * VERTEX.x * sx + ay * VERTEX.y * sy;
		VERTEX = (VIEW_MATRIX * vec4(w, 1.0)).xyz;
		NORMAL = normalize((VIEW_MATRIX * vec4(to_cam, 0.0)).xyz);
	} else if (billboard == 2) {
		float a = INSTANCE_CUSTOM.x;
		float cs = cos(a);
		float sn = sin(a);
		vec2 q = vec2(VERTEX.x * cs - VERTEX.y * sn, VERTEX.x * sn + VERTEX.y * cs) * sx;
		vec3 w = c + vec3(q.x, 0.0, q.y);
		VERTEX = (VIEW_MATRIX * vec4(w, 1.0)).xyz;
		NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	} else {
		vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
		VERTEX = (VIEW_MATRIX * vec4(w, 1.0)).xyz;
		NORMAL = normalize((VIEW_MATRIX * vec4(mat3(MODEL_MATRIX) * NORMAL, 0.0)).xyz);
	}
}

// rgb multiplier (applied to the particle colour) and alpha, for uv in -1..1.
vec4 vfx_shape(vec2 uv, float t, float v, vec3 n, vec3 view) {
	float r = length(uv);
	if (shape == 0) {
		float a = pow(clamp(1.0 - r, 0.0, 1.0), 2.2);
		float core = pow(clamp(1.0 - r * 2.6, 0.0, 1.0), 2.0);
		return vec4(vec3(0.8 + core * 2.2), a);
	} else if (shape == 1) {
		float w = exp(-uv.x * uv.x * 9.0);
		float l = 1.0 - smoothstep(0.15, 1.0, abs(uv.y));
		float core = exp(-uv.x * uv.x * 50.0) * (1.0 - smoothstep(0.0, 0.8, abs(uv.y)));
		return vec4(vec3(0.9 + core * 2.5), w * l);
	} else if (shape == 2) {
		vec2 nuv = uv * vec2(0.32, 0.26) + vec2(v * 5.31, -TIME * 0.9 - t * 0.6 + v * 2.0);
		float n1 = texture(noise_tex, nuv).r;
		float n2 = texture(noise_tex, nuv * 2.3 + vec2(0.37, -TIME * 0.6)).r;
		float d = length(uv * vec2(1.05, 0.8) + vec2(0.0, 0.18 - uv.y * 0.12));
		float edge = d + (n1 * 0.55 + n2 * 0.35 - 0.45) * (0.65 + t * 0.9);
		float body = (1.0 - smoothstep(0.35, 0.95, edge)) * (1.0 - smoothstep(0.8, 1.0, r));
		float heat = clamp(1.0 - edge * 1.35, 0.0, 1.0);
		return vec4(vec3(0.6 + 1.5 * heat * heat), body);
	} else if (shape == 3) {
		vec2 nuv = uv * 0.36 + vec2(v * 3.7, v * 1.9) + vec2(TIME * 0.02, -TIME * 0.035);
		float n1 = texture(noise_tex, nuv).r;
		float n2 = texture(noise_tex, nuv * 2.7 + vec2(0.21, 0.43)).r;
		float body = (1.0 - smoothstep(0.25, 1.0, r + (n1 * 0.6 + n2 * 0.4 - 0.5) * 0.7 + t * 0.15)) * (1.0 - smoothstep(0.78, 1.0, r));
		float shade = mix(0.75, 1.15, clamp(0.5 - uv.y * 0.35 + (n1 - 0.5) * 0.6, 0.0, 1.0));
		return vec4(vec3(shade), body * body);
	} else if (shape == 4) {
		float rays = max(exp(-abs(uv.x) * 18.0) * (1.0 - abs(uv.y)), exp(-abs(uv.y) * 18.0) * (1.0 - abs(uv.x)));
		float g = pow(clamp(1.0 - r, 0.0, 1.0), 3.0);
		float a = clamp(rays * 0.9 + g, 0.0, 1.0);
		return vec4(vec3(0.9 + g * 2.0 + rays), a);
	} else if (shape == 5) {
		float ring = exp(-pow((r - 0.78) * 9.0, 2.0));
		return vec4(vec3(1.0 + ring), ring * (r < 1.0 ? 1.0 : 0.0));
	} else if (shape == 6) {
		float body = 1.0 - smoothstep(0.78, 0.95, r);
		float hl = exp(-dot(uv - vec2(-0.32, 0.36), uv - vec2(-0.32, 0.36)) * 18.0);
		float rim = smoothstep(0.45, 0.9, r);
		return vec4(vec3(0.7 + rim * 0.4 + hl * 3.0), body * (0.82 + hl * 0.18));
	} else if (shape == 7) {
		float ang = atan(uv.y, uv.x);
		float spokes = pow(abs(cos(ang * 3.0)), 24.0);
		float arm = spokes * (1.0 - smoothstep(0.1, 0.95, r));
		float branch = pow(abs(cos(ang * 9.0)), 30.0) * smoothstep(0.3, 0.45, r) * (1.0 - smoothstep(0.5, 0.75, r));
		float core = 1.0 - smoothstep(0.0, 0.18, r);
		float a = clamp(arm + branch * 0.7 + core, 0.0, 1.0);
		return vec4(vec3(1.0 + core), a);
	} else if (shape == 8) {
		vec2 q = abs(uv);
		float hx = max(q.x * 0.866025 + q.y * 0.5, q.y);
		float outline = exp(-pow((hx - 0.72) * 14.0, 2.0));
		float fill = (1.0 - smoothstep(0.6, 0.75, hx)) * 0.25;
		return vec4(vec3(1.0 + outline), clamp(outline + fill, 0.0, 1.0));
	} else if (shape == 9) {
		float f = pow(1.0 - abs(dot(normalize(n), normalize(-view))), 2.0);
		return vec4(vec3(0.45 + 2.2 * f), 0.4 + 0.6 * f);
	} else if (shape == 10) {
		vec2 nuv = vec2(uv.x * 0.25 + v * 3.1, uv.y * 0.12 - TIME * 0.3 + v);
		float n1 = texture(noise_tex, nuv).r;
		float w = 1.0 - smoothstep(0.15, 0.85, abs(uv.x) + (n1 - 0.5) * 0.9);
		float l = 1.0 - smoothstep(0.35, 1.0, abs(uv.y));
		return vec4(vec3(0.9 + (1.0 - abs(uv.x)) * 0.3), w * l);
	} else if (shape == 13) {
		float shell = smoothstep(0.55, 0.9, r) * (1.0 - smoothstep(0.92, 1.0, r));
		float hl = exp(-dot(uv - vec2(-0.35, 0.38), uv - vec2(-0.35, 0.38)) * 30.0);
		float pop = smoothstep(0.85, 1.0, t);
		return vec4(vec3(0.9 + hl * 3.0), clamp(shell * 0.9 + hl + 0.12 * (1.0 - smoothstep(0.85, 0.95, r)), 0.0, 1.0) * (1.0 - pop));
	} else if (shape == 14) {
		// A leaf: a pointed oval with a midrib and veins, darker at the edge.
		float w = 0.62 * (1.0 - uv.y * uv.y);
		float body = 1.0 - smoothstep(w - 0.06, w + 0.02, abs(uv.x));
		body *= 1.0 - smoothstep(0.92, 1.0, abs(uv.y));
		float rib = exp(-uv.x * uv.x * 900.0) * (1.0 - smoothstep(0.7, 0.95, abs(uv.y)));
		float veins = pow(abs(sin((uv.y - abs(uv.x) * 0.8) * 14.0)), 16.0) * 0.35;
		float shade = mix(1.05, 0.7, smoothstep(0.0, w + 0.001, abs(uv.x)));
		return vec4(vec3(shade - rib * 0.25 - veins * 0.2 + v * 0.15), body);
	} else if (shape == 15) {
		// A blade of grass: a thin tapering curved strip.
		float x = uv.x - (uv.y + 1.0) * (uv.y + 1.0) * 0.12;
		float w = 0.16 * (1.0 - smoothstep(-1.0, 1.0, uv.y)) + 0.015;
		float body = (1.0 - smoothstep(w * 0.6, w, abs(x))) * (1.0 - smoothstep(0.9, 1.0, abs(uv.y)));
		return vec4(vec3(0.8 + (uv.y + 1.0) * 0.2), body);
	} else if (shape == 16) {
		// A rain streak: a thin line, brightest in the middle, soft at both ends.
		float w = exp(-uv.x * uv.x * 60.0);
		float l = 1.0 - smoothstep(0.2, 1.0, abs(uv.y));
		return vec4(vec3(1.0), w * l);
	}
	// 11 chunk, 12 crystal: solid meshes
	return vec4(1.0, 1.0, 1.0, 1.0);
}
