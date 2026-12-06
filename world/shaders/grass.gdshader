// Grass, wildflowers and reeds near the camera, placed on the GPU (world_grass.gd). A MultiMesh of crossed
// quads on a 1 m grid follows the camera; each clump finds its own ground with the terrain's height function
// (terrain_height.gdshaderinc), jitters by a world-space hash and decides from the maps whether it is grass,
// a flower clump, a reed tuft or nothing (sea, rivers, snow, rock, sand, streets). Blades are cut out with
// alpha scissor and lit as if facing up (no dark backsides).
shader_type spatial;
render_mode cull_disabled;

#include "res://world/shaders/terrain_height.gdshaderinc"

uniform sampler2D ground_smooth : filter_linear_mipmap, repeat_disable;
uniform sampler2D shape_smooth : filter_linear_mipmap, repeat_disable;
uniform sampler2D accent_a_tex : filter_linear_mipmap, repeat_disable;
uniform sampler2D accent_b_tex : filter_linear_mipmap, repeat_disable;
uniform sampler2D tint_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float radius = 90.0;
uniform float sway = 0.12;

global uniform vec4 world_origin_tex;  // floating origin in height texels: int x, int z, frac x, frac z
global uniform vec4 world_origin_detail;  // floating origin fmod 8192 m
global uniform vec4 world_wind;

varying vec3 v_tip;
varying vec3 v_root;
varying float v_kind;  // 0 grass, 1 flowers, 2 reeds
varying float v_seed;
varying vec3 v_flower;

vec2 g_hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

float g_hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void vertex() {
	vec3 inst = MODEL_MATRIX[3].xyz;
	vec2 cellw = floor(world_origin_detail.xy + inst.xz + 0.5);
	vec2 r = g_hash22(cellw + 0.37);
	vec2 r2 = g_hash22(cellw + 11.1);
	vec2 wxz = inst.xz + (r - 0.5) * 0.95;
	vec4 base;
	vec2 rk;
	float dist;
	float h = th_height(world_origin_tex.xy, world_origin_tex.zw, world_origin_detail.xy, wxz, wxz, base, rk, dist);
	vec2 muv = (world_origin_tex.xy + world_origin_tex.zw + wxz / h_texel) / hsize;
	vec4 gr = textureLod(ground_smooth, muv, 0.0);
	vec4 shp = textureLod(shape_smooth, muv, 0.0);
	vec4 aa = textureLod(accent_a_tex, muv, 0.0);
	vec4 ab = textureLod(accent_b_tex, muv, 0.0);
	vec4 tint = textureLod(tint_tex, muv, 0.0);
	float slope = length(base.xy);
	float snow = smoothstep(0.45, 0.7, gr.b * 1.3 + smoothstep(0.42, 0.7, base.z) * (1.0 - max(aa.r, ab.r)));
	float dens = 1.0;
	dens *= 1.0 - smoothstep(0.45, 0.58, gr.g);  // rivers
	dens *= 1.0 - snow;
	dens *= 1.0 - smoothstep(0.42, 0.62, slope);  // rock
	dens *= 1.0 - 0.8 * smoothstep(0.4, 0.8, rk.x);  // rugged mountainsides (their detail slopes are steep)
	dens *= smoothstep(4.0, 12.0, h);  // sand by the sea
	dens *= smoothstep(0.12, 0.4, shp.a);  // streets and yards
	dens *= 1.0 - 0.45 * smoothstep(0.3, 0.8, gr.a);  // forest floor
	dens *= 1.0 - 0.7 * ab.r - 0.75 * aa.r;  // ash, lava
	dens *= 1.0 - 0.6 * smoothstep(0.35, 0.6, ab.g);  // crop fields
	float fade = 1.0 - smoothstep(radius * 0.65, radius, length(wxz - world_view.xz));
	float keep = step(r2.x, dens) * fade;
	float flower_p = tint.a * 2.0 * (0.25 + shp.g) * 0.16 * (1.0 - gr.a);
	float reed_p = aa.a * 0.5 + gr.g * 0.6 * step(gr.g, 0.5);
	v_kind = r2.y < flower_p ? 1.0 : (r2.y > 1.0 - reed_p ? 2.0 : 0.0);
	v_seed = g_hash12(cellw + 5.3);
	float ht = mix(0.38, 0.85, g_hash12(cellw + 2.9)) * (v_kind == 2.0 ? 2.4 : 1.0) * (1.0 - 0.4 * ab.r);
	float wd = mix(0.6, 1.0, r.y) * (v_kind == 1.0 ? 0.7 : 1.0);
	float yaw = v_seed * 6.2831;
	vec3 v = VERTEX;
	v = vec3(v.x * cos(yaw) - v.z * sin(yaw), v.y, v.x * sin(yaw) + v.z * cos(yaw));
	v *= vec3(wd, ht, wd) * keep;
	float top = UV.y < 0.5 ? 1.0 : 0.0;
	float t = world_wind.w * 1.6 + wxz.x * 0.35 + wxz.y * 0.27;
	v.xz += world_wind.xy * world_wind.z * (sin(t) * 0.7 + 0.3) * top * sway * ht;
	VERTEX = vec3(wxz.x - inst.x, h - 0.06, wxz.y - inst.z) + v;
	vec3 grass = tint.rgb * mix(0.85, 1.15, r.x);
	grass = mix(grass, grass * vec3(1.2, 1.08, 0.7), smoothstep(0.3, 0.9, g_hash12(floor(cellw / 9.0))) * 0.5);
	grass = mix(grass, vec3(0.62, 0.45, 0.2), aa.b * 0.65);  // autumn
	grass = mix(grass, vec3(0.7, 0.78, 0.78), ab.b * 0.5);  // frost
	grass = mix(grass, vec3(0.35, 0.3, 0.22), ab.r * 0.8 + aa.r * 0.8);  // burnt
	v_tip = v_kind == 2.0 ? vec3(0.45, 0.42, 0.22) : grass;
	v_root = v_tip * 0.35;
	float fc = g_hash12(cellw + 8.8);
	v_flower = fc < 0.3 ? vec3(1.0, 0.9, 0.3) : (fc < 0.55 ? vec3(1.0, 1.0, 0.97) : (fc < 0.8 ? vec3(1.0, 0.5, 0.7) : vec3(0.62, 0.66, 1.0)));
	v_flower = mix(v_flower, fc < 0.5 ? vec3(0.42, 0.18, 0.9) : vec3(0.22, 0.38, 0.95), step(0.2, aa.g));  // Xanthe: violet and blue bells
}

float h11(float x) {
	return fract(sin(x * 91.3458) * 47453.5453);
}

void fragment() {
	float h = 1.0 - UV.y;
	float a = 0.0;
	float head = 0.0;
	int blades = v_kind == 1.0 ? 4 : 7;
	for (int i = 0; i < blades; i++) {
		float fi = float(i);
		float cx = 0.12 + 0.76 * h11(fi + v_seed * 97.0);
		float len = 0.45 + 0.55 * h11(fi * 1.7 + v_seed * 97.0 + 3.0);
		float lean = (h11(fi * 2.3 + v_seed * 97.0 + 7.0) - 0.5) * 0.6;
		float x = cx + lean * h * h;
		float w = (v_kind == 2.0 ? 0.03 : 0.045) * (1.0 - h / len);
		if (v_kind == 1.0) {
			w = 0.018;
			float hd = length(vec2((UV.x - (cx + lean * len * len)) * 1.0, (h - len) * 0.9));
			head = max(head, 1.0 - smoothstep(0.07, 0.1, hd));
		}
		a = max(a, step(h, len) * smoothstep(w, w * 0.35, abs(UV.x - x)));
	}
	vec3 c = mix(v_root, v_tip, smoothstep(0.0, 0.9, h));
	c = mix(c, v_flower, head);
	ALBEDO = c;
	ALPHA = max(a, head);
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	ROUGHNESS = 0.85;
	SPECULAR = 0.2;
	BACKLIGHT = c * 0.4;
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
}
