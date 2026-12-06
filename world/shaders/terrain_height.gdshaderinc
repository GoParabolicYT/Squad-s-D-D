// The terrain height, shared by every shader that must sit exactly on the ground (terrain, GPU grass).
// It is the twin of WorldData.height_at(): a cubic B-spline over 16 base texels (texelFetch + manual weights)
// plus four octaves of the tiling detail noise, scaled by ruggedness, calm and the coast. Only the small
// octaves fade with the distance to the party camera (`world_view`), so the shadow pass draws the same
// surface as the main pass.

uniform highp sampler2D height_tex : filter_nearest, repeat_disable;
uniform highp sampler2D shape_tex : filter_nearest, repeat_disable;
uniform highp sampler2D detail_tex : filter_nearest, repeat_enable;
uniform float h_texel = 530.435;
uniform float height_scale = 3600.0;
uniform vec2 hsize = vec2(3072.0, 2048.0);
uniform vec2 map_size = vec2(1536.0, 1024.0);
uniform vec4 periods = vec4(8192.0, 1024.0, 128.0, 16.0);
uniform vec4 offs_x;
uniform vec4 offs_z;
uniform vec4 amp_flat;
uniform vec4 amp_rug;
uniform vec4 ridge_mix;
uniform vec4 fade0 = vec4(9e4, 9e3, 900.0, 140.0);
uniform vec4 fade1 = vec4(1.6e5, 1.8e4, 1900.0, 280.0);
uniform vec2 coast = vec2(0.0, 0.02);

global uniform vec4 world_view;  // party camera position (floating-origin space), altitude above ground in w

vec4 th_bs_w(float t) {
	float u = 1.0 - t;
	return vec4(u * u * u, 3.0 * t * t * t - 6.0 * t * t + 4.0, -3.0 * t * t * t + 3.0 * t * t + 3.0 * t + 1.0, t * t * t) / 6.0;
}

vec4 th_bs_d(float t) {
	float u = 1.0 - t;
	return vec4(-0.5 * u * u, 0.5 * (3.0 * t * t - 4.0 * t), 0.5 * (-3.0 * t * t + 2.0 * t + 1.0), 0.5 * t * t);
}

// t_int, t_frac: a reference point in height texels (integer part, fraction); d_org: the same point in
// detail-tile metres (fmod 8192); local: metres from that point; wxz: the point in floating-origin space.
// Returns the height in metres. base_out = (dh/dx, dh/dz of the base, normalised base, -); rk = (rugged, k).
float th_height(vec2 t_int, vec2 t_frac, vec2 d_org, vec2 local, vec2 wxz, out vec4 base_out, out vec2 rk, out float dist) {
	vec2 t = t_frac + local / h_texel - 0.5;
	vec2 fl = floor(t);
	vec2 f = t - fl;
	ivec2 i0 = ivec2(t_int + fl);
	vec4 wx = th_bs_w(f.x);
	vec4 wz = th_bs_w(f.y);
	vec4 dx = th_bs_d(f.x);
	vec4 dz = th_bs_d(f.y);
	ivec2 hmax = ivec2(hsize) - 1;
	float h = 0.0;
	float gx = 0.0;
	float gz = 0.0;
	for (int j = 0; j < 4; j++) {
		for (int i = 0; i < 4; i++) {
			float v = texelFetch(height_tex, clamp(i0 + ivec2(i - 1, j - 1), ivec2(0), hmax), 0).r;
			h += wx[i] * wz[j] * v;
			gx += dx[i] * wz[j] * v;
			gz += wx[i] * dz[j] * v;
		}
	}
	vec2 mt = (t_int + t_frac + local / h_texel) * 0.5 - 0.5;
	vec2 mfl = floor(mt);
	vec2 mf = mt - mfl;
	ivec2 m0 = ivec2(mfl);
	ivec2 mmax = ivec2(map_size) - 1;
	vec4 s00 = texelFetch(shape_tex, clamp(m0, ivec2(0), mmax), 0);
	vec4 s10 = texelFetch(shape_tex, clamp(m0 + ivec2(1, 0), ivec2(0), mmax), 0);
	vec4 s01 = texelFetch(shape_tex, clamp(m0 + ivec2(0, 1), ivec2(0), mmax), 0);
	vec4 s11 = texelFetch(shape_tex, clamp(m0 + ivec2(1, 1), ivec2(0), mmax), 0);
	vec4 sh = mix(mix(s00, s10, mf.x), mix(s01, s11, mf.x), mf.y);
	float rug = sh.b;
	float k = smoothstep(coast.x, coast.y, h) * sh.a;
	dist = length(vec3(wxz.x - world_view.x, h * height_scale - world_view.y, wxz.y - world_view.z));
	float sum = 0.0;
	if (k > 0.0) {
		for (int o = 0; o < 4; o++) {
			float fade = 1.0 - smoothstep(fade0[o], fade1[o], dist);
			if (fade <= 0.0) {
				continue;
			}
			vec2 s = ((d_org + local) / periods[o] + vec2(offs_x[o], offs_z[o])) * 512.0;
			vec2 sf = floor(s);
			vec2 fs = s - sf;
			ivec2 si = ivec2(sf);
			vec2 a = texelFetch(detail_tex, si & ivec2(511), 0).rg;
			vec2 b = texelFetch(detail_tex, (si + ivec2(1, 0)) & ivec2(511), 0).rg;
			vec2 c = texelFetch(detail_tex, (si + ivec2(0, 1)) & ivec2(511), 0).rg;
			vec2 d = texelFetch(detail_tex, (si + ivec2(1, 1)) & ivec2(511), 0).rg;
			vec2 n2 = mix(mix(a, b, fs.x), mix(c, d, fs.x), fs.y);
			float n = mix(n2.x, n2.y, ridge_mix[o] * rug);
			sum += n * mix(amp_flat[o], amp_rug[o], rug) * fade;
		}
	}
	base_out = vec4(gx * height_scale / h_texel, gz * height_scale / h_texel, h, 0.0);
	rk = vec2(rug, k);
	return h * height_scale + sum * k;
}
