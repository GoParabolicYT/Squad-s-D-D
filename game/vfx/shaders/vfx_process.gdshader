// Lantern VFX particle process shader: one shader for every emitter, so one pipeline to warm up.
// Emission shape, velocity, forces, size, colour and alignment are uniforms set per use by VfxPlayer.
// CUSTOM: x = spin angle, y = age 0..1, z = per-particle random, w = lifetime fraction.
shader_type particles;

#include "res://game/vfx/shaders/vfx_common.gdshaderinc"

// 0 point, 1 sphere, 2 shell, 3 disc, 4 ring, 5 cone, 6 line, 7 column, 8 dome, 9 box (weather: x/z half
// extents, y = the height band above the emitter)
uniform int emit_shape = 1;
uniform vec3 box = vec3(1.0, 0.0, 1.0);
uniform float emit_radius = 0.5;
uniform float emit_inner = 0.0;
uniform float emit_outer = 1.0;
uniform float emit_height = 0.0;
uniform vec3 axis = vec3(0.0, 0.0, -1.0);
uniform float shape_length = 1.0;
uniform float cone_tan = 0.5;
uniform float line_width = 0.75;
uniform float emit_y = 0.0;
// 0 along direction, 1 outward, 2 inward, 3 along the axis (cone spray), 4 up, 5 swirl
uniform int vel_mode = 1;
uniform vec3 direction = vec3(0.0, 1.0, 0.0);
uniform float spread = 0.3;
uniform vec2 speed = vec2(1.0, 2.0);
uniform float up_bias = 0.0;
uniform float gravity = 0.0;
uniform float drag = 0.0;
uniform float turbulence = 0.0;
uniform float turb_scale = 1.5;
uniform float swirl = 0.0;
uniform float attract = 0.0;
uniform vec2 size = vec2(0.05, 0.1);
uniform float size_in = 0.1;
uniform float size_end = 1.0;
uniform float stretch = 0.0;
uniform float spin = 0.0;
// 0 camera billboard, 1 velocity streak, 2 flat on the ground, 3 tumbling mesh
uniform int align = 0;
uniform vec4 color_a : source_color = vec4(1.0);
uniform vec4 color_b : source_color = vec4(1.0);
uniform vec4 color_c : source_color = vec4(1.0);
uniform float color_mid = 0.4;
uniform float emission = 1.0;
uniform float alpha_scale = 1.0;
uniform float fade_in = 0.05;
uniform float fade_out = 0.4;
uniform float life_var = 0.3;
uniform float floor_y = -1000.0;
uniform float bounce = 0.3;
uniform float floor_drag = 0.6;
uniform vec3 center = vec3(0.0);
uniform bool use_center = false;
uniform float speed_scale = 1.0;
// Weather: drops that reach the floor end there (their splash is another emitter); fireflies blink (Hz, 0 = off).
uniform bool floor_kill = false;
uniform float blink = 0.0;

vec3 rand_dir(inout uint s) {
	float z = vfx_rand(s) * 2.0 - 1.0;
	float a = vfx_rand(s) * 6.2831853;
	float r = sqrt(max(0.0, 1.0 - z * z));
	return vec3(r * cos(a), z, r * sin(a));
}

void start() {
	uint s = vfx_hash_u(NUMBER * 747796405u + RANDOM_SEED * 2891336453u + 12345u);
	vec3 origin = EMISSION_TRANSFORM[3].xyz + vec3(0.0, emit_y, 0.0);
	vec3 ax = normalize(axis);
	vec3 t1 = normalize(abs(ax.y) < 0.95 ? cross(ax, vec3(0.0, 1.0, 0.0)) : cross(ax, vec3(1.0, 0.0, 0.0)));
	vec3 t2 = cross(ax, t1);
	float r1 = vfx_rand(s);
	float r2 = vfx_rand(s);
	float r3 = vfx_rand(s);
	vec3 off = vec3(0.0);
	vec3 outward = vec3(0.0, 1.0, 0.0);
	if (emit_shape == 0) {
		outward = rand_dir(s);
	} else if (emit_shape == 1 || emit_shape == 2 || emit_shape == 8) {
		vec3 d = rand_dir(s);
		if (emit_shape == 8) {
			d.y = abs(d.y);
		}
		float i3 = emit_inner * emit_inner * emit_inner;
		float o3 = emit_outer * emit_outer * emit_outer;
		float rr = emit_shape == 2 ? emit_outer : pow(mix(i3, o3, r1), 1.0 / 3.0);
		off = d * emit_radius * rr;
		outward = d;
	} else if (emit_shape == 3 || emit_shape == 4) {
		float a = r1 * 6.2831853;
		vec3 d = vec3(cos(a), 0.0, sin(a));
		float rr = emit_shape == 4 ? mix(emit_inner, emit_outer, r2) : sqrt(mix(emit_inner * emit_inner, emit_outer * emit_outer, r2));
		off = d * emit_radius * rr;
		outward = d;
	} else if (emit_shape == 5) {
		float u = mix(emit_inner, emit_outer, sqrt(r1)) * shape_length;
		float a = r2 * 6.2831853;
		vec3 side = t1 * cos(a) + t2 * sin(a);
		off = ax * u + side * u * cone_tan * sqrt(r3);
		outward = normalize(ax + side * cone_tan * sqrt(r3));
	} else if (emit_shape == 6) {
		float u = mix(emit_inner, emit_outer, r1) * shape_length;
		float w = (r2 * 2.0 - 1.0);
		vec3 flat_side = normalize(vec3(t1.x, 0.0, t1.z) + vec3(0.0001));
		off = ax * u + flat_side * w * line_width + vec3(0.0, r3 * emit_height, 0.0);
		outward = normalize(flat_side * sign(w + 0.0001) + vec3(0.0, 0.6, 0.0));
	} else if (emit_shape == 9) {
		off = vec3((r1 * 2.0 - 1.0) * box.x, r3 * box.y, (r2 * 2.0 - 1.0) * box.z);
		outward = vec3(0.0, -1.0, 0.0);
	} else {
		float a = r1 * 6.2831853;
		vec3 d = vec3(cos(a), 0.0, sin(a));
		float rr = sqrt(mix(emit_inner * emit_inner, emit_outer * emit_outer, r2));
		off = d * emit_radius * rr + vec3(0.0, r3 * emit_height, 0.0);
		outward = d;
	}
	float spd = mix(speed.x, speed.y, vfx_rand(s)) * speed_scale;
	vec3 rd = rand_dir(s);
	vec3 v = vec3(0.0);
	if (vel_mode == 0) {
		v = normalize(mix(normalize(direction), rd, spread) + vec3(0.00001)) * spd;
	} else if (vel_mode == 1) {
		v = normalize(mix(outward, rd, spread) + vec3(0.00001)) * spd;
	} else if (vel_mode == 2) {
		v = -outward * spd;
	} else if (vel_mode == 3) {
		float a = vfx_rand(s) * 6.2831853;
		vec3 side = t1 * cos(a) + t2 * sin(a);
		v = normalize(ax + side * cone_tan * sqrt(vfx_rand(s)) + rd * spread * 0.3) * spd;
	} else if (vel_mode == 4) {
		v = normalize(vec3(0.0, 1.0, 0.0) + rd * spread) * spd;
	} else {
		vec3 d = off;
		d.y = 0.0;
		float l = length(d);
		vec3 tang = l > 0.0001 ? vec3(-d.z, 0.0, d.x) / l : vec3(1.0, 0.0, 0.0);
		v = normalize(tang + rd * spread * 0.5) * spd;
	}
	v.y += up_bias * spd;
	if (RESTART_ROT_SCALE) {
		TRANSFORM[0].xyz = vec3(0.001, 0.0, 0.0);
		TRANSFORM[1].xyz = vec3(0.0, 0.001, 0.0);
		TRANSFORM[2].xyz = vec3(0.0, 0.0, 0.001);
	}
	if (RESTART_POSITION) {
		TRANSFORM[3].xyz = origin + off;
	}
	if (RESTART_VELOCITY) {
		VELOCITY = v;
	}
	CUSTOM.x = vfx_rand(s) * 6.2831853;
	CUSTOM.y = 0.0;
	CUSTOM.z = vfx_rand(s);
	CUSTOM.w = 1.0 - life_var * vfx_rand(s);
	COLOR = vec4(color_a.rgb * emission, 0.0);
}

void process() {
	float lf = max(CUSTOM.w, 0.05);
	float life_s = max(LIFETIME * lf, 0.001);
	CUSTOM.y += DELTA / life_s;
	float t = clamp(CUSTOM.y, 0.0, 1.0);
	if (CUSTOM.y >= 1.0) {
		ACTIVE = false;
	}
	uint s = uint(CUSTOM.z * 16777215.0) + 977u;
	float rs = vfx_rand(s);
	float rspin = vfx_rand(s) * 2.0 - 1.0;
	vec3 tumble_axis = normalize(vec3(vfx_rand(s), vfx_rand(s), vfx_rand(s)) - 0.5 + vec3(0.0001));
	vec3 pos = TRANSFORM[3].xyz;
	vec3 c = use_center ? center : EMISSION_TRANSFORM[3].xyz;
	VELOCITY.y += gravity * DELTA;
	if (turbulence > 0.0) {
		vec3 q = pos * turb_scale + vec3(TIME * 0.61, TIME * 0.47, TIME * 0.53) + CUSTOM.z * 7.0;
		vec3 n = vec3(sin(q.y * 1.7 + cos(q.z * 1.3)), sin(q.z * 1.5 + cos(q.x * 1.1)), sin(q.x * 1.3 + cos(q.y * 1.7)));
		VELOCITY += n * turbulence * DELTA;
	}
	if (swirl != 0.0) {
		vec3 d = pos - c;
		d.y = 0.0;
		float l = length(d);
		if (l > 0.001) {
			VELOCITY += vec3(-d.z, 0.0, d.x) / l * swirl * DELTA * 3.0;
		}
	}
	if (attract != 0.0) {
		vec3 d = c - pos;
		d.y = 0.0;
		float l = length(d);
		if (l > 0.001) {
			VELOCITY += d / l * attract * DELTA * 3.0;
		}
	}
	VELOCITY *= max(0.0, 1.0 - drag * DELTA);
	if (floor_kill && pos.y < floor_y) {
		ACTIVE = false;
	}
	if (pos.y < floor_y && VELOCITY.y < 0.0) {
		VELOCITY.y = -VELOCITY.y * bounce;
		VELOCITY.xz *= floor_drag;
		TRANSFORM[3].y = floor_y;
	}
	float sz = mix(size.x, size.y, rs);
	float grow = size_in > 0.0 ? smoothstep(0.0, size_in, t) : 1.0;
	sz *= grow * mix(1.0, size_end, t);
	sz = max(sz, 0.0001);
	if (align == 1) {
		vec3 v = VELOCITY;
		float sp = length(v);
		vec3 ay = sp > 0.0001 ? v / sp : vec3(0.0, 1.0, 0.0);
		vec3 axx = normalize(abs(ay.y) < 0.99 ? cross(ay, vec3(0.0, 1.0, 0.0)) : cross(ay, vec3(1.0, 0.0, 0.0)));
		vec3 az = cross(axx, ay);
		float len = sz * (1.0 + stretch * sp / max(sz, 0.0001));
		TRANSFORM[0].xyz = axx * sz;
		TRANSFORM[1].xyz = ay * len;
		TRANSFORM[2].xyz = az * sz;
	} else if (align == 3) {
		float ang = CUSTOM.x + spin * rspin * CUSTOM.y * life_s;
		float cs = cos(ang);
		float sn = sin(ang);
		vec3 k = tumble_axis;
		mat3 K = mat3(vec3(0.0, k.z, -k.y), vec3(-k.z, 0.0, k.x), vec3(k.y, -k.x, 0.0));
		mat3 R = mat3(1.0) + sn * K + (1.0 - cs) * (K * K);
		TRANSFORM[0].xyz = R[0] * sz;
		TRANSFORM[1].xyz = R[1] * sz;
		TRANSFORM[2].xyz = R[2] * sz;
	} else {
		CUSTOM.x += spin * rspin * DELTA;
		TRANSFORM[0].xyz = vec3(sz, 0.0, 0.0);
		TRANSFORM[1].xyz = vec3(0.0, sz, 0.0);
		TRANSFORM[2].xyz = vec3(0.0, 0.0, sz);
	}
	vec4 col = t < color_mid ? mix(color_a, color_b, t / max(color_mid, 0.001)) : mix(color_b, color_c, (t - color_mid) / max(1.0 - color_mid, 0.001));
	float a = (fade_in > 0.0 ? smoothstep(0.0, fade_in, t) : 1.0) * (fade_out > 0.0 ? 1.0 - smoothstep(1.0 - fade_out, 1.0, t) : 1.0);
	if (blink > 0.0) {
		a *= pow(0.5 + 0.5 * sin(TIME * blink * 6.2831853 + CUSTOM.z * 31.4), 4.0);
	}
	COLOR = vec4(col.rgb * emission, clamp(col.a * a * alpha_scale, 0.0, 1.0));
}
