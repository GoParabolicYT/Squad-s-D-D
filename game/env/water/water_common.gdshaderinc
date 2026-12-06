// Shared water (EnvWater): rivers, ponds and pools on the table, and the overland's rivers. Define WATER_HQ
// for the refracting version (Medium and up); without it the water is a cheap blended surface (Low).
// Field Manual: O32 pond (vertex waves, shore foam), O33 flowing water (flow along the current), O35 caustics
// (in the ground shader, by water depth), A054 Fresnel, A055 depth absorption, A056 two normal scales,
// A057 shoreline wetness. Refraction and foam read the scene's depth (screen copy before transparents).

uniform vec4 shallow_color : source_color = vec4(0.30, 0.47, 0.42, 1.0);
uniform vec4 deep_color : source_color = vec4(0.03, 0.10, 0.12, 1.0);
uniform vec3 absorption = vec3(0.55, 0.16, 0.12);   // per metre of water, red goes first
uniform float clarity = 1.0;                         // < 1 murkier (bog), > 1 clearer (mountain stream)
uniform sampler2D normal_a : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_b : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D foam_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float normal_scale_a = 0.55;   // metres per repeat... as frequency: 1 / repeat size
uniform float normal_scale_b = 0.17;
uniform float normal_strength = 0.65;
uniform float roughness = 0.04;
// waves: four Gerstner waves around the wind direction, height scaled by wind strength
uniform float wave_height = 0.035;
uniform float wave_length = 3.2;
uniform float wave_steepness = 0.45;
// flow: rivers carry their own current in vertex colour (rg = direction * 0.5 + 0.5, b = speed / 2 m/s)
uniform bool use_vertex_flow = false;
uniform vec2 flow = vec2(0.0, 0.0);
uniform float flow_speed = 0.0;
uniform float foam_width = 0.35;      // metres of water depth that still foams at the shore
uniform float foam_amount = 0.85;
uniform float refraction = 0.06;
// pools on a flat board have no real bed under them: fake the depth from the distance to the rim
uniform bool fake_depth = false;
uniform float fake_max_depth = 0.8;
uniform bool oval = false;            // pool props: an irregular oval inside the mesh's UV square
uniform float seed = 0.0;
uniform vec4 wind = vec4(0.8, 0.6, 1.0, 1.0);

#ifdef WATER_HQ
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
#endif

varying vec3 v_world;
varying vec2 v_flow;
varying float v_crest;

vec3 gerstner(vec2 dir, float len, float steep, float amp, vec2 p, float t, inout vec3 tangent, inout vec3 binormal) {
	float k = 6.28318 / len;
	float c = sqrt(9.8 / k);
	vec2 d = normalize(dir);
	float f = k * (dot(d, p) - c * t);
	float a = min(steep / k, amp);
	float s = a * k;   // the steepness actually used, so the normals match the displacement
	tangent += vec3(-d.x * d.x * (s * sin(f)), d.x * (s * cos(f)), -d.x * d.y * (s * sin(f)));
	binormal += vec3(-d.x * d.y * (s * sin(f)), d.y * (s * cos(f)), -d.y * d.y * (s * sin(f)));
	return vec3(d.x * (a * cos(f)), a * sin(f), d.y * (a * cos(f)));
}

float h21(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float n21(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(h21(i), h21(i + vec2(1, 0)), u.x), mix(h21(i + vec2(0, 1)), h21(i + vec2(1, 1)), u.x), u.y);
}

// the rim of an oval pool, in UV (0..1): > 0 inside, distance to the rim in UV units
float pool_inside(vec2 uv) {
	vec2 q = (uv - 0.5) * 2.0;
	float ang = atan(q.y, q.x);
	float r = 0.86 + 0.06 * sin(ang * 3.0 + seed * 2.1) + 0.04 * sin(ang * 5.0 + seed * 4.3) + 0.025 * sin(ang * 9.0 + seed);
	return r - length(q);
}

void vertex() {
	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 wdir = normalize(wind.xy + vec2(0.0001, 0.0));
	float strength = clamp(wind.z, 0.0, 3.0);
	vec2 fl = use_vertex_flow ? (COLOR.rg * 2.0 - 1.0) * COLOR.b * 2.0 : flow * flow_speed;
	v_flow = fl;
	vec3 tangent = vec3(1.0, 0.0, 0.0);
	vec3 binormal = vec3(0.0, 0.0, 1.0);
	vec3 disp = vec3(0.0);
	float amp = wave_height * (0.35 + 0.65 * strength);
	// waves travel with the wind, and downstream in a river
	vec2 p = world.xz - fl * TIME * 0.5;
	float t = TIME;
	disp += gerstner(wdir, wave_length, wave_steepness * 0.5, amp, p, t, tangent, binormal);
	disp += gerstner(vec2(wdir.y, -wdir.x) * 0.6 + wdir, wave_length * 0.62, wave_steepness * 0.4, amp * 0.6, p, t, tangent, binormal);
	disp += gerstner(vec2(-wdir.y, wdir.x) * 0.7 + wdir, wave_length * 0.37, wave_steepness * 0.3, amp * 0.4, p, t * 1.1, tangent, binormal);
	disp += gerstner(wdir + vec2(0.3, 0.9), wave_length * 0.21, wave_steepness * 0.2, amp * 0.25, p, t * 1.3, tangent, binormal);
	if (oval) {
		// no waves at the rim of a pool (it would lift off the board)
		disp *= smoothstep(0.0, 0.25, pool_inside(UV));
	}
	mat3 inv = inverse(mat3(MODEL_MATRIX));
	VERTEX += inv * disp;
	NORMAL = normalize(inv * cross(binormal, tangent));
	TANGENT = normalize(inv * tangent);
	BINORMAL = normalize(inv * binormal);
	v_crest = disp.y / max(amp, 0.0001);
	v_world = world + disp;
}

vec2 flow_uv(vec2 uv, vec2 fl, float t, float phase_off, out float w) {
	float ph = fract(t * 0.25 + phase_off);
	w = 1.0 - abs(1.0 - 2.0 * ph);
	return uv - fl * ph * 4.0;
}

void fragment() {
	float inside = 1.0;
	if (oval) {
		inside = pool_inside(UV);
		if (inside < -0.08) {
			discard;
		}
	}
	vec2 wdir = normalize(wind.xy + vec2(0.0001, 0.0));
	float strength = clamp(wind.z, 0.0, 3.0);
	vec2 drift = wdir * (0.02 + 0.03 * strength);
	// two normal fields at contrasting scales, each carried along the flow in two phases (no stretching)
	float w0;
	float w1;
	vec2 base_uv = v_world.xz;
	vec2 fl = v_flow;
	vec2 uv0 = flow_uv(base_uv, fl, TIME, 0.0, w0);
	vec2 uv1 = flow_uv(base_uv, fl, TIME, 0.5, w1);
	vec3 na = texture(normal_a, uv0 * normal_scale_a + drift * TIME).rgb * w0 + texture(normal_a, uv1 * normal_scale_a + drift * TIME + 0.37).rgb * w1;
	vec3 nb = texture(normal_b, uv0 * normal_scale_b - drift.yx * TIME * 0.7).rgb * w0 + texture(normal_b, uv1 * normal_scale_b - drift.yx * TIME * 0.7 + 0.61).rgb * w1;
	vec3 nmix = normalize(vec3((na.xy + nb.xy) - 1.0, 1.0));
	float calm = clamp(0.45 + 0.55 * strength + length(fl) * 0.6, 0.2, 1.6);
	NORMAL_MAP = vec3(nmix.xy * 0.5 * calm + 0.5, 1.0);
	NORMAL_MAP_DEPTH = normal_strength;

	// water depth under this pixel (vertical metres) and the length of the view ray through it
	float vdepth = 1.0;
	float thick = 2.0;
	vec3 under = deep_color.rgb;
#ifdef WATER_HQ
	float raw = texture(depth_tex, SCREEN_UV).r;
	vec4 vpos = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw, 1.0);
	vpos.xyz /= vpos.w;
	vec3 wbed = (INV_VIEW_MATRIX * vec4(vpos.xyz, 1.0)).xyz;
	vdepth = max(v_world.y - wbed.y, 0.0);
	thick = max(length(vpos.xyz) - length(VERTEX), 0.0);
#endif
	if (fake_depth) {
		float k = oval ? clamp(inside / 0.55, 0.0, 1.0) : clamp(min(min(UV.x, 1.0 - UV.x), min(UV.y, 1.0 - UV.y)) * 4.0, 0.0, 1.0);
		vdepth = fake_max_depth * k * k * (3.0 - 2.0 * k);
		thick = vdepth * 1.6;
	}
	vec3 trans = exp(-absorption / max(clarity, 0.05) * thick);
#ifdef WATER_HQ
	// refraction: bend the view of the bed by the surface normal, more where the water is deeper; never
	// sample something standing in front of the water
	vec2 off = nmix.xy * refraction * clamp(thick, 0.0, 1.0);
	vec2 ruv = clamp(SCREEN_UV + off, vec2(0.001), vec2(0.999));
	float raw2 = texture(depth_tex, ruv).r;
	vec4 vpos2 = INV_PROJECTION_MATRIX * vec4(ruv * 2.0 - 1.0, raw2, 1.0);
	vpos2.xyz /= vpos2.w;
	if (length(vpos2.xyz) < length(VERTEX)) {
		ruv = SCREEN_UV;
	}
	vec3 bed = textureLod(screen_tex, ruv, 0.0).rgb;
	under = bed * trans + deep_color.rgb * (1.0 - trans) * 0.6;
#else
	under = mix(shallow_color.rgb, deep_color.rgb, 1.0 - trans.g);
#endif
	// foam at the shore and around anything standing in the water, and on wave crests in a wind
	float fnoise = texture(foam_tex, v_world.xz * 0.45 - fl * TIME * 0.6).r * 0.6 + texture(foam_tex, v_world.xz * 1.3 + drift * TIME * 2.0).r * 0.4;
	float shore = 1.0 - smoothstep(0.0, foam_width, vdepth);
	float crest = smoothstep(0.55, 1.0, v_crest) * clamp(strength - 0.8, 0.0, 1.0);
	float rapids = clamp(length(fl) - 0.9, 0.0, 1.0) * 0.5;
	float foam = clamp((shore * 1.2 + crest + rapids) * smoothstep(0.35, 0.75, fnoise + shore * 0.25), 0.0, 1.0) * foam_amount;

	vec3 tint = mix(shallow_color.rgb, deep_color.rgb, clamp(1.0 - trans.g, 0.0, 1.0));
	ALBEDO = mix(tint * 0.12, vec3(0.92, 0.95, 0.95), foam);
	ROUGHNESS = mix(roughness, 0.6, foam);
	METALLIC = 0.0;
	SPECULAR = 0.5;
#ifdef WATER_HQ
	EMISSION = under * (1.0 - foam) * (1.0 - 0.12);
	ALPHA = oval ? smoothstep(-0.08, 0.04, inside) : 1.0;
#else
	ALBEDO = mix(under, vec3(0.92, 0.95, 0.95), foam);
	ALPHA = clamp(0.55 + (1.0 - trans.g) * 0.4 + foam, 0.0, 1.0) * (oval ? smoothstep(-0.08, 0.04, inside) : 1.0);
#endif
}
