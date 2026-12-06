// Shared helpers for Lantern's VFX shaders (game/vfx). Presentation only.

uint vfx_hash_u(uint x) {
	x = ((x >> 16u) ^ x) * 73244475u;
	x = ((x >> 16u) ^ x) * 73244475u;
	x = (x >> 16u) ^ x;
	return x;
}

float vfx_rand(inout uint s) {
	s = vfx_hash_u(s + 1013904223u);
	return float(s & 16777215u) / 16777215.0;
}

float vfx_hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vfx_luma(vec3 c) {
	return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

// 0..1: how far this fragment sits in front of the opaque scene, over `softness` metres (soft particles).
float vfx_soft_depth(sampler2D depth_tex, vec2 screen_uv, mat4 inv_proj, vec3 vertex, float softness) {
	float d = texture(depth_tex, screen_uv).r;
	vec4 v = inv_proj * vec4(screen_uv * 2.0 - 1.0, d, 1.0);
	float scene_z = -v.z / v.w;
	return clamp((scene_z + vertex.z) / max(softness, 0.0001), 0.0, 1.0);
}

// Pseudo-hexagonal cell edges: distance to the nearest hex edge in a hex grid of unit spacing.
float vfx_hex_edge(vec2 p) {
	vec2 r = vec2(1.0, 1.7320508);
	vec2 h = r * 0.5;
	vec2 a = mod(p, r) - h;
	vec2 b = mod(p - h, r) - h;
	vec2 g = dot(a, a) < dot(b, b) ? a : b;
	vec2 q = abs(g);
	float d = max(dot(q, normalize(vec2(1.0, 1.7320508))), q.x);
	return 0.5 - d;
}
