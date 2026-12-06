// Iknoxia's ground: one shared material for every node of the chunked-LOD quadtree (world_terrain.gd).
//
// HEIGHT: the vertex shader is the exact twin of WorldData.height_at(): a cubic B-spline over 16 base texels
// (texelFetch + manual weights; hardware bilinear has 1/256 weight precision) plus four octaves of a tiling
// detail noise scaled by ruggedness, calm and coast. Only the small octaves fade with distance from the
// party camera (`world_view`, the same in the shadow pass), so props near the camera sit on the drawn ground.
//
// LOOK: far away it is the painted map (iknoxia_albedo). Up close it becomes stylised painted-miniature
// ground whose hue comes from the mip-blurred map: meadow grass with flower specks, rock with strata on
// slopes, snow with sparkle, sand by the sea, forest floor, patchwork farms, rivers, and region accents
// (lava cracks, crystal glints, ash and embers, autumn litter, marsh puddles, frost).
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;

#include "res://world/shaders/terrain_height.gdshaderinc"

uniform sampler2D detail_smooth : filter_linear_mipmap, repeat_enable;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D ground_smooth : filter_linear_mipmap, repeat_disable;
uniform sampler2D shape_smooth : filter_linear_mipmap, repeat_disable;
uniform sampler2D accent_a_tex : filter_linear_mipmap, repeat_disable;
uniform sampler2D accent_b_tex : filter_linear_mipmap, repeat_disable;
uniform sampler2D tint_tex : source_color, filter_linear_mipmap, repeat_disable;

uniform float near_start = 1800.0;
uniform float near_end = 14000.0;
uniform float flower_amount = 1.0;

global uniform vec4 world_wind;  // xy direction, z strength, w gust phase

instance uniform vec4 node_a;  // node origin in height texels: integer x, integer z, fraction x, fraction z
instance uniform vec4 node_b;  // detail-tile origin x, z (metres, fmod 8192), node size (m), skirt depth (m)

varying vec2 v_dpos;  // metres relative to the detail tile: precise near the camera
varying vec2 v_muv;  // 0..1 over the map
varying vec4 v_base;  // base gradient x, z (rise per metre), normalised base height, terrain height (m)
varying vec4 v_k;  // ruggedness, calm * coast, distance to the party camera, skirt flag

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

void vertex() {
	float size = node_b.z;
	// the root nodes reach past the map: fold those vertices onto its edge
	vec2 local = min(VERTEX.xz * size, (hsize - node_a.xy - node_a.zw) * h_texel);
	float skirt = VERTEX.y;
	vec3 wp = (MODEL_MATRIX * vec4(local.x, 0.0, local.y, 1.0)).xyz;
	vec4 base;
	vec2 rk;
	float dist;
	float hm = th_height(node_a.xy, node_a.zw, node_b.xy, local, wp.xz, base, rk, dist);
	VERTEX = vec3(local.x, hm - skirt * node_b.w, local.y);
	// the base slope as the geometric normal, so shadow normal-bias pushes along the real surface
	NORMAL = normalize(vec3(-base.x, 1.0, -base.y));
	v_dpos = node_b.xy + local;
	v_muv = (node_a.xy + node_a.zw + local / h_texel) / hsize;
	v_base = vec4(base.xy, base.z, hm);
	v_k = vec4(rk.x, rk.y, dist, skirt);
}

// Smooth tile noise (-1..1) at a period in metres that divides 8192, so it never seams.
float tn(vec2 p, float period) {
	return texture(detail_smooth, p / period).r;
}

float tr(vec2 p, float period) {
	return texture(detail_smooth, p / period).g;
}

// Value noise (0..1) at a period in metres that divides 8192, worked out in the shader: no texture, so no mip
// level, and its shapes stay put at any render resolution, FSR step or tier mip bias. Tiles like tn().
float vn(vec2 p, float period) {
	vec2 q = p / period;
	vec2 i = floor(q);
	vec2 f = q - i;
	vec2 u = f * f * (3.0 - 2.0 * f);
	float n = 8192.0 / period;
	vec2 i0 = mod(i, n);
	vec2 i1 = mod(i + 1.0, n);
	float a = hash22(i0).x;
	float b = hash22(vec2(i1.x, i0.y)).x;
	float c = hash22(vec2(i0.x, i1.y)).x;
	float d = hash22(i1).x;
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// Detail-noise gradient of one octave (rise per metre of the unit noise), by central differences.
vec2 octave_grad(vec2 p, int o, float rug) {
	float e = 1.0 / 512.0;
	vec2 uv = p / periods[o] + vec2(offs_x[o], offs_z[o]) + 0.5 / 512.0;
	vec2 ax = texture(detail_smooth, uv + vec2(e, 0.0)).rg - texture(detail_smooth, uv - vec2(e, 0.0)).rg;
	vec2 az = texture(detail_smooth, uv + vec2(0.0, e)).rg - texture(detail_smooth, uv - vec2(0.0, e)).rg;
	float m = ridge_mix[o] * rug;
	float scale = 512.0 / (2.0 * periods[o]);
	return vec2(mix(ax.x, ax.y, m), mix(az.x, az.y, m)) * scale;
}

vec3 saturate_col(vec3 c, float s) {
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	return max(mix(vec3(l), c, s), vec3(0.0));
}

// Round specks on a grid of `cell` metres: returns (mask, random id).
vec2 specks(vec2 p, float cell, float density, float radius) {
	vec2 c = floor(p / cell);
	vec2 r = hash22(c);
	if (r.x > density) {
		return vec2(0.0);
	}
	vec2 centre = (c + 0.25 + 0.5 * hash22(c + 17.0)) * cell;
	float d = length(p - centre) / (cell * radius);
	return vec2(1.0 - smoothstep(0.6, 1.0, d), r.y);
}

void fragment() {
	vec2 p = v_dpos;
	float dist = v_k.z;
	float rug = v_k.x;
	float k = v_k.y;
	float hnorm = v_base.z;
	float hm = v_base.w;
	// --- normal: base B-spline gradient + detail octaves (faded like the geometry, plus a little further)
	vec2 grad = v_base.xy;
	if (k > 0.0) {
		for (int o = 0; o < 4; o++) {
			float fade = 1.0 - smoothstep(fade0[o] * 1.4, fade1[o] * 1.6, dist);
			if (fade > 0.0) {
				grad += octave_grad(p, o, rug) * mix(amp_flat[o], amp_rug[o], rug) * fade * k;
			}
		}
	}
	// micro relief for the look only (not geometry): pebbles and clods under the camera
	float micro = 1.0 - smoothstep(30.0, 90.0, dist);
	if (micro > 0.0) {
		vec2 mg = vec2(tn(p + vec2(0.37, 0.0), 2.0) - tn(p - vec2(0.37, 0.0), 2.0), tn(p + vec2(0.0, 0.37), 2.0) - tn(p - vec2(0.0, 0.37), 2.0));
		grad += mg * 0.18 * micro;
	}
	vec3 nw = normalize(vec3(-grad.x, 1.0, -grad.y));
	float slope = length(grad);
	float facing_up = nw.y;

	// --- maps
	vec3 painted = texture(albedo_tex, v_muv).rgb;
	vec3 hue = textureLod(albedo_tex, v_muv, 3.6).rgb;
	vec4 gr = texture(ground_smooth, v_muv);  // sea, river, snow, forest
	vec4 shp = texture(shape_smooth, v_muv);  // mountain, fields, rugged, calm
	vec4 acc_a = texture(accent_a_tex, v_muv);  // lava, crystal, autumn, wet
	vec4 acc_b = texture(accent_b_tex, v_muv);  // ash, farm, frost, sand

	// --- near: stylised materials, tinted by the blurred painted hue
	float near = 1.0 - smoothstep(near_start, near_end, dist);
	vec3 col = painted;
	float rough = 0.92;
	float spec = 0.3;
	vec3 emit = vec3(0.0);
	if (near > 0.0) {
		float n_big = tn(p, 512.0);
		float n_mid = tn(p, 64.0);
		float n_small = tn(p, 8.0);
		float n_tiny = tn(p, 2.0);
		// grass: the region's palette (region_styles.json) warmed by the painted hue, in painterly patches
		vec4 tint = texture(tint_tex, v_muv);
		// the painted hue lends only its colour, never its brightness (pale map areas stayed chalky)
		vec3 lum = vec3(0.299, 0.587, 0.114);
		vec3 hue_c = saturate_col(hue, 1.3) * (dot(tint.rgb, lum) / max(dot(hue, lum), 0.02));
		vec3 base = mix(tint.rgb, min(hue_c, vec3(1.0)), 0.3);
		// painterly meadow patches: sun-dried straw-gold swathes and lush deep-green hollows
		float dry = smoothstep(0.05, 0.55, n_big * 0.8 + n_mid * 0.35);
		float lush = smoothstep(0.1, 0.6, -n_mid * 0.8 - n_big * 0.3);
		base = mix(base, base * vec3(1.35, 1.18, 0.55), dry * 0.75);
		base = mix(base, base * vec3(0.62, 0.9, 0.72), lush * 0.7);
		base *= 0.88 + 0.22 * (n_small * 0.5 + 0.5);
		base *= 0.92 + 0.16 * (n_tiny * 0.5 + 0.5);
		vec3 g = base;
		// meadow flowers: tiny specks in open fields, near the camera
		float fl_amt = flower_amount * tint.a * 2.0 * (0.35 + shp.g) * (1.0 - gr.a) * (1.0 - acc_b.r) * (1.0 - acc_a.r);
		float fl_near = smoothstep(5.0, 12.0, dist) * (1.0 - smoothstep(25.0, 70.0, dist));
		if (fl_amt > 0.05 && fl_near > 0.0) {
			vec2 sp = specks(p, 0.35, 0.07 * fl_amt * smoothstep(-0.3, 0.4, n_mid), 0.22);
			vec3 fc = sp.y < 0.3 ? vec3(1.0, 0.93, 0.45) : (sp.y < 0.55 ? vec3(0.98, 0.97, 0.95) : (sp.y < 0.8 ? vec3(0.95, 0.55, 0.75) : vec3(0.6, 0.68, 1.0)));
			fc = mix(fc, sp.y < 0.5 ? vec3(0.42, 0.18, 0.9) : vec3(0.22, 0.38, 0.95), step(0.2, acc_a.g));  // Xanthe bells
			g = mix(g, fc, sp.x * fl_near);
		}
		// forest floor: darker, browner, with litter
		float forest = smoothstep(0.25, 0.75, gr.a);
		vec3 floor_c = saturate_col(hue, 0.9) * vec3(0.62, 0.55, 0.42) * (0.85 + 0.3 * (n_small * 0.5 + 0.5));
		g = mix(g, floor_c, forest * 0.75);
		// farm patchwork: Voronoi fields (~110 m) with crop rows and hedge lines
		float farm = smoothstep(0.3, 0.6, acc_b.g) * (1.0 - smoothstep(0.35, 0.6, slope));
		if (farm > 0.0) {
			vec2 warp = vec2(tn(p, 256.0), tn(p + 91.0, 256.0)) * 8.0;
			vec2 q = (p + warp) / 128.0;
			vec2 qc = floor(q);
			float d1 = 9.0;
			float d2 = 9.0;
			vec2 best = vec2(0.0);
			for (int j = -1; j <= 1; j++) {
				for (int i = -1; i <= 1; i++) {
					vec2 c = qc + vec2(float(i), float(j));
					vec2 pt = c + 0.15 + 0.7 * hash22(c);
					float d = length(q - pt);
					if (d < d1) {
						d2 = d1;
						d1 = d;
						best = c;
					} else if (d < d2) {
						d2 = d;
					}
				}
			}
			float r = hash12(best + 3.1);
			// wheat, young green crop, ploughed soil, barley, pasture (linear colours)
			vec3 crop = r < 0.3 ? vec3(0.6, 0.38, 0.07) : (r < 0.5 ? vec3(0.2, 0.34, 0.06) : (r < 0.62 ? vec3(0.17, 0.09, 0.04) : (r < 0.85 ? vec3(0.68, 0.5, 0.15) : vec3(0.14, 0.3, 0.07))));
			float rows_dir = hash12(best + 9.7);
			vec2 pp = p + warp;
			float rc = rows_dir < 0.33 ? pp.x : (rows_dir < 0.66 ? pp.y : (pp.x + pp.y));
			// crop rows (2.5 m), faded out before they shrink below a pixel or two (no moire)
			float rows = 0.5 + 0.5 * sin(rc * 2.513);
			float row_vis = 1.0 - smoothstep(0.08, 0.22, fwidth(rc * 0.4));
			crop *= mix(1.0, mix(0.74, 1.1, rows), row_vis * step(r, 0.85));
			crop *= 0.9 + 0.2 * (n_small * 0.5 + 0.5);
			float edge = (d2 - d1) * 128.0;
			float hedge = 1.0 - smoothstep(1.0, 2.4, edge);
			vec3 fc = mix(crop, vec3(0.05, 0.12, 0.03), hedge);
			g = mix(g, fc, farm * 0.95);
		}
		// region accents on the soil
		vec3 ash_c = vec3(0.22, 0.21, 0.2) * (0.8 + 0.4 * (n_small * 0.5 + 0.5));
		g = mix(g, ash_c, acc_b.r * 0.85);
		vec3 lava_soil = vec3(0.12, 0.085, 0.075) * (0.8 + 0.4 * (n_small * 0.5 + 0.5));
		g = mix(g, lava_soil, acc_a.r * 0.8);
		float leaves = acc_a.b * smoothstep(-0.4, 0.3, n_mid);
		vec3 leaf_c = mix(vec3(0.75, 0.32, 0.08), vec3(0.85, 0.6, 0.15), n_tiny * 0.5 + 0.5);
		g = mix(g, leaf_c, leaves * 0.7);
		g = mix(g, g * vec3(0.9, 0.85, 1.1) + vec3(0.01, 0.0, 0.025), acc_a.g * 0.4);  // violet tinge in Xanthe
		g = mix(g, g * 0.72 * vec3(0.85, 0.95, 0.9), acc_a.a * 0.7);  // dark marsh soil
		g = mix(g, mix(g, vec3(0.78, 0.84, 0.86), 0.35), acc_b.b);  // frosty grass
		// sand by the sea (and on the Sunreach coast)
		float sand = (1.0 - smoothstep(3.0, 14.0 + 30.0 * acc_b.a, hm)) * step(-30.0, hm);
		vec3 sand_c = vec3(0.86, 0.78, 0.58) * (0.9 + 0.15 * (n_small * 0.5 + 0.5));
		g = mix(g, sand_c, sand);
		// rock on slopes: warm grey from the hue, strata bands following the height
		float rock_t = mix(0.62, 0.42, smoothstep(0.2, 0.8, shp.r));
		float rock = smoothstep(rock_t, rock_t + 0.18, slope + n_mid * 0.08);
		vec3 rock_c = mix(vec3(0.21, 0.2, 0.18), saturate_col(hue, 0.4) * 0.6, 0.35);
		float strata = sin((hm + n_mid * 6.0 + n_small * 1.5) * 0.9) * 0.5 + 0.5;
		rock_c *= 0.75 + 0.35 * strata;
		rock_c *= 0.85 + 0.25 * (tn(p, 16.0) * 0.5 + 0.5);
		rock_c = mix(rock_c, vec3(0.075, 0.068, 0.072) * (0.8 + 0.5 * strata), smoothstep(0.1, 0.6, acc_a.r));  // black basalt in Drakonia
		rock_c = mix(rock_c, rock_c * vec3(0.5, 0.48, 0.46), acc_b.r * 0.8);  // sooty rock in Zephyrcliff
		g = mix(g, rock_c, rock);
		// snow: painted snow mask, altitude and flatness
		// (no altitude snow on the hot lava and ash lands)
		float snow_raw = gr.b * 1.3 + (smoothstep(0.42, 0.7, hnorm) + acc_b.b * smoothstep(0.12, 0.3, hnorm) * 0.6) * (1.0 - max(acc_a.r, acc_b.r));
		float snow = smoothstep(0.45, 0.7, snow_raw + n_mid * 0.15 + n_small * 0.05) * smoothstep(0.95, 0.55, slope);
		vec3 snow_c = vec3(0.92, 0.95, 1.0) * (0.92 + 0.08 * (n_small * 0.5 + 0.5));
		g = mix(g, snow_c, snow);
		// rivers: glossy flowing water from the river mask
		float river = smoothstep(0.5, 0.62, gr.g + n_mid * 0.04) * (1.0 - snow * 0.6) * (1.0 - smoothstep(0.25, 0.5, slope));
		vec3 water_c = mix(vec3(0.05, 0.2, 0.26), vec3(0.12, 0.38, 0.42), n_mid * 0.5 + 0.5);
		g = mix(g, water_c, river);
		// marsh puddles
		// (shader-made noise, not the mipmapped detail texture: the puddles keep their shape at any resolution;
		// fwidth only softens the edge, which stays where it is)
		float pn = -(vn(p, 32.0) * 2.0 - 1.0) * 0.8 - (vn(p, 16.0) * 2.0 - 1.0) * 0.2 + (vn(p, 4.0) * 2.0 - 1.0) * 0.1;
		float pw = max(0.05, fwidth(pn));
		float puddle = acc_a.a * smoothstep(0.27 - pw, 0.27 + pw, pn) * (1.0 - rock);
		g = mix(g, vec3(0.05, 0.1, 0.1), puddle);
		rough = mix(rough, 0.12, max(river, puddle));
		spec = mix(spec, 0.6, max(river, puddle));
		rough = mix(rough, 0.55, snow);
		rough = mix(rough, 0.97, rock);
		// lava cracks: the ridges of a ridged noise, glowing
		if (acc_a.r > 0.05) {
			float crack = smoothstep(0.8, 0.9, tr(p, 128.0)) * smoothstep(-0.2, 0.3, tn(p, 1024.0));
			float big = smoothstep(0.9, 0.96, tr(p, 1024.0)) * smoothstep(0.0, 0.4, tn(p, 4096.0) + 0.2);
			float c = max(crack, big) * smoothstep(0.3, 0.7, acc_a.r) * (1.0 - snow);
			float glow_edge = max(smoothstep(0.68, 0.84, tr(p, 128.0)), smoothstep(0.82, 0.92, tr(p, 1024.0))) * smoothstep(0.3, 0.7, acc_a.r) * (1.0 - snow);
			float pulse = 0.75 + 0.25 * sin(TIME * 1.3 + tn(p, 64.0) * 6.0);
			g = mix(g, g * vec3(0.7, 0.45, 0.4), glow_edge);
			g = mix(g, vec3(0.35, 0.07, 0.01), c);
			emit += vec3(1.0, 0.3, 0.05) * c * 5.0 * pulse + vec3(0.6, 0.12, 0.02) * glow_edge * 0.6;
		}
		// crystal glints in Xanthe
		if (acc_a.g > 0.05) {
			vec2 sp = specks(p, 1.7, 0.18 * acc_a.g, 0.22);
			float tw = 0.6 + 0.4 * sin(TIME * 2.0 + sp.y * 40.0);
			emit += vec3(0.6, 0.3, 1.0) * sp.x * tw * 2.5 * (1.0 - smoothstep(60.0, 300.0, dist));
			g = mix(g, vec3(0.55, 0.35, 0.85), sp.x * 0.8);
		}
		// faint embers in the ash of Zephyrcliff
		if (acc_b.r > 0.05) {
			vec2 sp = specks(p, 2.3, 0.05 * acc_b.r, 0.18);
			float tw = max(0.0, sin(TIME * 1.7 + sp.y * 31.0));
			emit += vec3(1.0, 0.35, 0.08) * sp.x * tw * 2.0 * (1.0 - smoothstep(40.0, 160.0, dist));
		}
		// snow sparkle
		if (snow > 0.2) {
			vec2 sp = specks(p, 0.21, 0.08, 0.2);
			float tw = step(0.75, fract(sp.y * 13.0 + dot(normalize(VIEW), vec3(3.1, 1.7, 2.3))));
			emit += vec3(0.8, 0.9, 1.0) * sp.x * tw * snow * 1.2 * (1.0 - smoothstep(15.0, 50.0, dist));
		}
		// the near layer fades into the painted map with distance
		col = mix(painted, g, near);
		emit *= near;
	} else {
		// far: the painted map, a touch richer; snow and sea read crisper from the air
		col = painted;
	}
	// skirts take the colour of the edge above them but go darker (they're only seen in LOD seams)
	col *= 1.0 - 0.3 * v_k.w;
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = spec;
	EMISSION = emit;
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
}
