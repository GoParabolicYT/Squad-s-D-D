shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;
// The tray lining (game/dice/dice_board.gd): felt, velvet, leather or bare wood. All procedural, in world space,
// so there are no seams or stretching.
// Felt and velvet are lit as cloth: wrapped diffuse (light creeps past the terminator through the fibres) and a
// "Charlie" sheen lobe (Estevez & Kulla 2017) that makes the nap glow at grazing angles. On top: matted fibres,
// stray bright fibres, pilling, a darker flattened middle where dice land most, dust and shade along the walls,
// and a brief soft dent where a die just landed (DiceBoard.mark_landing feeds `landings`).

#include "res://game/dice/shaders/board_noise.gdshaderinc"

uniform vec3 base_color : source_color = vec3(0.11, 0.23, 0.17);
uniform int surface = 0;          // 0 felt, 1 velvet, 2 leather, 3 wood
uniform float scale = 1.0;
uniform float sheen = 0.55;       // sheen strength
uniform float fibre_detail = 1.0; // 0 on Low: no micro-normals or stray fibres
uniform vec2 tray_half = vec2(3.6, 2.3);  // inner half size: for the walls' shade and the worn middle
uniform float wear = 0.55;
uniform float dust = 0.5;
uniform vec4 landings[8];         // xy = where (x, z), z = strength (already faded), w = radius
uniform vec2 nap = vec2(0.94, 0.34);  // the direction the nap is brushed (x, z)
uniform float fibre_glint = 0.55;     // Kajiya-Kay highlight along the fibres (the pile's look where there's no pile)

varying vec3 wpos;
varying vec3 fibre_t;
varying float glint_mask;   // which fibres glint: the stray ones, and a faint sheen streak everywhere

// Matted fibres: short strokes in three directions, as a height value (about 0..1).
float fibres(vec2 p) {
	float s = 0.0;
	s += bvn(p * vec2(1.0, 7.0)) * 0.35;
	s += bvn(mat2(vec2(0.7, 0.7), vec2(-0.7, 0.7)) * p * vec2(1.3, 9.0)) * 0.35;
	s += bvn(mat2(vec2(0.2, 0.98), vec2(-0.98, 0.2)) * p * vec2(1.7, 11.0)) * 0.3;
	return s;
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = wpos.xz * scale;
	// How big a pixel is on the cloth: fine detail fades out before it can shimmer.
	float px = length(fwidth(p));
	float fine_vis = 1.0 - smoothstep(0.002, 0.006, px);
	float mid_vis = 1.0 - smoothstep(0.006, 0.02, px);
	vec3 col = base_color;
	float rough = 1.0;
	float spec = 0.2;
	vec3 nmap = vec3(0.5, 0.5, 1.0);
	float ao = 1.0;
	fibre_t = vec3(0.0, 1.0, 0.0);
	glint_mask = 0.0;
	if (surface == 0 || surface == 1) {
		float fine = mix(0.5, fibres(p * 150.0), fine_vis);
		float fuzz = mix(0.5, fibres(p * 48.0 + 13.0), mid_vis);
		float tuft = bfbm(p * 14.0);
		float mottle = bfbm(p * 1.4);
		col *= 0.72 + 0.55 * (fine - 0.5) + 0.28 + 0.8 * (fuzz - 0.5) + 0.55 * (tuft - 0.5) + 0.35 * (mottle - 0.5);
		// Stray fibres catching the light, and little pills of fluff.
		float stray = smoothstep(0.8, 0.93, fibres(mat2(vec2(0.6, 0.8), vec2(-0.8, 0.6)) * p * 70.0 + 5.0)) * mid_vis * fibre_detail;
		float pill = smoothstep(0.78, 0.9, bvn(p * 30.0)) * mid_vis;
		col = mix(col, base_color * 1.7 + 0.025, stray * 0.35);
		glint_mask = 0.06 + 0.8 * stray;
		col *= 1.0 - 0.12 * pill;
		// Worn middle: the nap is flattened where dice land most, a little darker.
		vec2 rel = wpos.xz / max(tray_half, vec2(0.1));
		float middle = 1.0 - smoothstep(0.15, 0.85, length(rel * vec2(0.9, 1.1)));
		float worn = middle * smoothstep(0.35, 0.7, bfbm(p * 0.9 + 7.0)) * wear;
		col *= 1.0 - 0.14 * worn;
		// Along the walls: shade, and a little grey lint in the corners.
		vec2 edge = tray_half - abs(wpos.xz);
		float near_wall = 1.0 - smoothstep(0.0, 0.3, min(edge.x, edge.y));
		float corner = (1.0 - smoothstep(0.0, 0.6, edge.x)) * (1.0 - smoothstep(0.0, 0.6, edge.y));
		float lint = clamp(corner * 0.8 + near_wall * 0.2, 0.0, 1.0) * dust * smoothstep(0.45, 0.8, bfbm(p * 5.0));
		col = mix(col, vec3(dot(col, vec3(0.33))) * 1.25 + 0.015, lint * 0.4);
		ao = 1.0 - 0.45 * near_wall - 0.2 * corner;
		// Fresh landings: a soft dent, the nap pressed dark in the middle and pushed up a little round the edge.
		float dent = 0.0;
		float lip = 0.0;
		for (int i = 0; i < 8; i++) {
			vec4 l = landings[i];
			if (l.z > 0.001) {
				float d = length(wpos.xz - l.xy) / max(l.w, 0.01);
				dent = max(dent, l.z * exp(-d * d * 2.6));
				lip = max(lip, l.z * exp(-(d - 1.05) * (d - 1.05) * 9.0));
			}
		}
		col *= 1.0 - 0.5 * dent;
		col *= 1.0 + 0.25 * lip * (1.0 - dent);
		// Micro-normals from the fibre height, gentler where it's worn or dented.
		float e = 0.004;
		float hx = fibres((p + vec2(e, 0.0)) * 150.0) - fibres((p - vec2(e, 0.0)) * 150.0);
		float hy = fibres((p + vec2(0.0, e)) * 150.0) - fibres((p - vec2(0.0, e)) * 150.0);
		float strength = 0.6 * fibre_detail * fine_vis * (1.0 - 0.5 * worn) * (1.0 - dent);
		// The nap lies a little differently patch to patch: broad soft changes in how the sheen catches.
		vec2 lie = vec2(bfbm(p * 2.2 + 3.0), bfbm(p * 2.2 + 17.0)) - 0.5;
		nmap = normalize(vec3(-hx * strength + lie.x * 0.5, -hy * strength + lie.y * 0.5, 1.0)) * 0.5 + 0.5;
		vec2 napd = normalize(nap);
		// The fibres' run, for the anisotropic highlight: along the nap, swirling a little patch to patch.
		float swirl = (bvn(p * 0.7 + 3.0) - 0.5) * 1.6 + (fine - 0.5) * 1.2 * fibre_detail;
		vec2 run = vec2(cos(swirl) * napd.x - sin(swirl) * napd.y, sin(swirl) * napd.x + cos(swirl) * napd.y);
		fibre_t = normalize((VIEW_MATRIX * vec4(run.x, 0.35, run.y, 0.0)).xyz);
		rough = 1.0;
		spec = 0.1;
	} else if (surface == 2) {
		vec2 g = p * 14.0;
		float cell = bvn(g) * 0.5 + bvn(g * 2.3) * 0.5;
		float crease = smoothstep(0.38, 0.5, abs(cell - 0.5));
		float scuff = bfbm(p * 3.0);
		col *= 0.74 + 0.3 * cell - 0.14 * crease + 0.12 * (scuff - 0.5);
		rough = 0.5 + 0.25 * cell;
		spec = 0.4;
		float e = 0.01;
		float hx = bvn((p + vec2(e, 0.0)) * 14.0) - bvn((p - vec2(e, 0.0)) * 14.0);
		float hy = bvn((p + vec2(0.0, e)) * 14.0) - bvn((p - vec2(0.0, e)) * 14.0);
		nmap = normalize(vec3(-hx * 0.8 * fibre_detail, -hy * 0.8 * fibre_detail, 1.0)) * 0.5 + 0.5;
	} else {
		vec3 w = wood_rings(vec3(wpos.x, wpos.z * 0.4, -0.05), 0.4, 20.0);
		float figure = bfbm(vec2(wpos.x * 0.8, w.z * 0.1));
		col *= 0.75 + 0.3 * (figure - 0.5) - 0.3 * w.x;
		col *= 1.0 - 0.35 * w.y;
		rough = 0.42 + 0.2 * w.y;
		spec = 0.45;
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = spec;
	NORMAL_MAP = nmap;
	AO = ao;
	AO_LIGHT_AFFECT = 0.35;
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float nl = clamp(ndl, 0.0, 1.0);
	float nv = clamp(dot(NORMAL, VIEW), 1e-3, 1.0);
	vec3 h = normalize(LIGHT + VIEW);
	float nh = clamp(dot(NORMAL, h), 0.0, 1.0);
	vec3 light_in = LIGHT_COLOR * ATTENUATION;
	if (surface <= 1) {
		float velvet = surface == 1 ? 1.0 : 0.0;
		// Wrapped diffuse: fibres carry light a little past the terminator.
		float wrap = mix(0.3, 0.45, velvet);
		float diff = clamp((ndl + wrap) / (1.0 + wrap), 0.0, 1.0);
		DIFFUSE_LIGHT += light_in * diff / PI;
		// Charlie sheen: the fuzz lights up when the light skims across it.
		float r = mix(0.55, 0.32, velvet);
		float inv = 1.0 / r;
		float sin2 = max(1.0 - nh * nh, 0.0078125);
		float dist = (2.0 + inv) * pow(sin2, inv * 0.5) / (2.0 * PI);
		float vis = 1.0 / (4.0 * (nl + nv - nl * nv) + 1e-4);
		vec3 sheen_col = mix(base_color, vec3(dot(base_color, vec3(0.33))), 0.25) * 2.2 + 0.02;
		SPECULAR_LIGHT += light_in * nl * dist * vis * sheen * mix(1.0, 1.6, velvet) * sheen_col;
		// Kajiya-Kay: the fibres glint where the half vector is square to them (anisotropic, along the nap).
		float th = dot(fibre_t, h);
		float kk = pow(max(1.0 - th * th, 0.0), 24.0) * smoothstep(-0.1, 0.3, ndl);
		SPECULAR_LIGHT += light_in * kk * fibre_glint * glint_mask * (sheen_col * 0.5 + 0.03);
	} else {
		DIFFUSE_LIGHT += light_in * nl / PI;
		// GGX for leather and bare wood.
		float a = max(ROUGHNESS * ROUGHNESS, 0.02);
		float a2 = a * a;
		float dd = nh * nh * (a2 - 1.0) + 1.0;
		float dist = a2 / (PI * dd * dd);
		float k = a * 0.5;
		float vis = 0.25 / ((nl * (1.0 - k) + k) * (nv * (1.0 - k) + k));
		float f = 0.04 + 0.96 * pow(1.0 - clamp(dot(LIGHT, h), 0.0, 1.0), 5.0);
		SPECULAR_LIGHT += light_in * nl * dist * vis * f * SPECULAR_AMOUNT * 2.0;
	}
}
