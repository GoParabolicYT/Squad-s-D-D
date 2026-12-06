shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, alpha_to_coverage;
// The felt's pile (game/dice/dice_board.gd): shell texturing. The board stacks 4 (Medium) to 16 (Ultra) thin
// layers over the cloth, each with its height in COLOR.r (0 at the cloth .. 1 at the tips); each layer keeps the
// texels where a fibre of the baked fibre map (felt_fibre_bake.gdshader) reaches that height. Fibres lean along
// the nap, roots sit in the shade of the fibres above them, and the light is cloth light: wrapped diffuse, a
// "Charlie" sheen (Field Manual A044 fabric sheen) and a Kajiya-Kay highlight along each fibre.
//
// Stable while dice roll: the fibre map is mipmapped (far away the pile becomes a soft, clumpy nap instead of
// sub-pixel fibres), each layer's edge is antialiased over one pixel (alpha to coverage with MSAA, the
// upscaler's temporal filter otherwise), and the pile never casts shadows (the board turns that off).
// A die landing presses the pile flat for a moment (DiceBoard.mark_landing feeds `landings`; A083).

#include "res://game/dice/shaders/board_noise.gdshaderinc"

uniform sampler2D fibres : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float tile = 1.6;          // world units per repeat of the fibre map
uniform float map_size = 4096.0;   // texels across the fibre map
uniform float pile = 0.024;        // pile height, world units (the shell mesh spans it)
uniform vec3 base_color : source_color = vec3(0.11, 0.23, 0.17);
uniform float velvet = 0.0;        // 1: velvet (short dense pile, stronger sheen)
uniform float sheen = 0.8;
uniform float fibre_glint = 0.55;  // Kajiya-Kay highlight strength
uniform float brightness = 1.0;    // matches the pile to the cloth under it
uniform vec2 nap = vec2(0.94, 0.34);
uniform float lean = 0.3;          // how far the top of the pile shifts along the nap, in pile heights
uniform vec2 tray_half = vec2(3.6, 2.3);
uniform float wear = 0.55;
uniform float dust = 0.5;
uniform vec4 landings[8];          // as tray_surface.gdshader: xy where, z strength (faded), w radius
uniform int landing_count = 0;     // how many of `landings` are live (the loop runs for those only)
uniform float layer_gap = 0.08;    // pile height between two layers (1 / layers): thin fibres never fall between them

varying vec3 wpos;
varying float shell;
varying vec3 fibre_t;              // the fibre's direction (view space), for the light
varying float glint;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	shell = COLOR.r;
}

void fragment() {
	vec2 p = wpos.xz;
	float h = shell;
	// The nap wanders slowly across the cloth (brushed in patches), and the tips lean along it. (Cheap waves, not
	// noise: this runs once per layer per pixel in the depth prepass.)
	float wander = sin(p.x * 0.9 + sin(p.y * 0.7) * 1.3) * sin(p.y * 0.8 + 1.7) * 0.8;
	float cw = cos(wander);
	float sw = sin(wander);
	vec2 dir = vec2(cw * nap.x - sw * nap.y, sw * nap.x + cw * nap.y);
	vec2 uv = (p + dir * (lean * pile * h * h)) / tile;
	vec4 f = texture(fibres, uv);
	// Pressed nap: a fresh landing (with a little ring pushed up round it), the worn middle, the edges.
	float dent = 0.0;
	float lip = 0.0;
	for (int i = 0; i < landing_count; i++) {
		vec4 l = landings[i];
		if (l.z > 0.001) {
			float d = length(p - l.xy) / max(l.w, 0.01);
			dent = max(dent, l.z * exp(-d * d * 2.6));
			lip = max(lip, l.z * exp(-(d - 1.05) * (d - 1.05) * 9.0));
		}
	}
	vec2 rel = p / max(tray_half, vec2(0.1));
	float middle = 1.0 - smoothstep(0.15, 0.85, length(rel * vec2(0.9, 1.1)));
	float worn = middle * smoothstep(0.35, 0.7, 0.5 + 0.5 * sin(p.x * 1.1 + 2.0 + sin(p.y * 0.9) * 1.7) * sin(p.y * 1.3 + 0.6)) * wear;
	float squash = (1.0 - 0.85 * dent) * (1.0 - 0.3 * worn) * (1.0 + 0.15 * lip) * mix(1.0, 0.6, velvet);
	float hi = f.r * squash;
	float lo = f.g * squash;
	float floor_h = f.a * squash;
	// Inside the top fibre's band (widened to the layer spacing, so no fibre falls between two layers) or down in
	// the felted floor: antialiased over about a pixel.
	float pad = max(0.0, layer_gap * 0.5 - (hi - lo) * 0.5);
	float d = max(min(hi + pad - h, h - lo + pad), floor_h - h);
	ALPHA = clamp(0.5 + d / max(fwidth(d) * 1.2, 0.004), 0.0, 1.0);
	// Kept in the opaque pass (depth prepass: each pixel is lit once, for the layer on top); with MSAA the ramp
	// becomes partial coverage, so fibre edges are smooth.
	ALPHA_SCISSOR_THRESHOLD = 0.25;

	// Colour: the cloth's colour, fibre by fibre a little lighter or darker, a few paler or warmer strays.
	float shade = f.b;
	float idv = fract(f.b * 157.31 + 0.37);   // a second random per fibre, from its shade
	vec3 col = base_color * (0.74 + 0.5 * shade);
	col = mix(col, col * vec3(1.3, 1.22, 1.0), smoothstep(0.86, 1.0, idv) * 0.7);
	col = mix(col, vec3(dot(col, vec3(0.3, 0.59, 0.11))) * 1.15, smoothstep(0.06, 0.0, idv) * 0.3);
	float mottle = bfbm(p * 1.4);
	col *= 0.86 + 0.32 * (mottle - 0.5);
	col *= 1.0 - 0.12 * worn;
	// Along the walls: shade, and grey lint in the corners.
	vec2 edge = tray_half - abs(p);
	float near_wall = 1.0 - smoothstep(0.0, 0.3, min(edge.x, edge.y));
	float corner = (1.0 - smoothstep(0.0, 0.6, edge.x)) * (1.0 - smoothstep(0.0, 0.6, edge.y));
	float lint = clamp(corner * 0.8 + near_wall * 0.2, 0.0, 1.0) * dust * smoothstep(0.45, 0.8, bvn(p * 5.0));
	col = mix(col, vec3(dot(col, vec3(0.33))) * 1.25 + 0.015, lint * 0.4);
	col *= 1.0 - 0.45 * dent;
	// Deep in the pile the fibres above shade the roots.
	float depth = smoothstep(0.0, 0.85, h);
	col *= mix(0.66, 1.0, depth);
	ALBEDO = col * brightness;
	AO = mix(0.7, 1.0, depth) * (1.0 - 0.4 * near_wall - 0.2 * corner);
	AO_LIGHT_AFFECT = 0.3;
	ROUGHNESS = 1.0;
	SPECULAR = 0.1;
	// The surface leans with the fibre heights around this texel; fibres run across the height gradient.
	float e = 1.5 / map_size;
	float hx = texture(fibres, uv + vec2(e, 0.0)).r - f.r;
	float hz = texture(fibres, uv + vec2(0.0, e)).r - f.r;
	vec3 n_world = normalize(vec3(-hx * 2.2, 1.0, -hz * 2.2));
	vec2 grad = vec2(hx, hz);
	vec2 along = length(grad) > 1e-4 ? normalize(vec2(-grad.y, grad.x)) : dir;
	along *= sign(dot(along, dir) + 1e-4);
	vec3 t_world = normalize(vec3(mix(dir, along, 0.6).x, 0.35 + 0.5 * h, mix(dir, along, 0.6).y));
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);
	fibre_t = normalize((VIEW_MATRIX * vec4(t_world, 0.0)).xyz);
	// Only some fibres glint (the paler strays most): a broad glint on every fibre would just brighten the cloth.
	glint = (0.06 + 0.94 * smoothstep(0.7, 0.97, idv)) * depth * (1.0 - dent);
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float nl = clamp(ndl, 0.0, 1.0);
	float nv = clamp(dot(NORMAL, VIEW), 1e-3, 1.0);
	vec3 hv = normalize(LIGHT + VIEW);
	float nh = clamp(dot(NORMAL, hv), 0.0, 1.0);
	vec3 light_in = LIGHT_COLOR * ATTENUATION;
	// Wrapped diffuse: light creeps through the fibres past the terminator.
	float wrap = mix(0.35, 0.5, velvet);
	DIFFUSE_LIGHT += light_in * clamp((ndl + wrap) / (1.0 + wrap), 0.0, 1.0) / PI;
	// Charlie sheen: the fuzz lights up when the light skims across it.
	float r = mix(0.55, 0.32, velvet);
	float inv = 1.0 / r;
	float sin2 = max(1.0 - nh * nh, 0.0078125);
	float dist = (2.0 + inv) * pow(sin2, inv * 0.5) / (2.0 * PI);
	float vis = 1.0 / (4.0 * (nl + nv - nl * nv) + 1e-4);
	vec3 sheen_col = mix(ALBEDO, vec3(dot(ALBEDO, vec3(0.33))), 0.25) * 2.2 + 0.02;
	SPECULAR_LIGHT += light_in * nl * dist * vis * sheen * mix(1.0, 1.6, velvet) * sheen_col;
	// Kajiya-Kay: each fibre is a thin cylinder that glints where the half vector is square to it.
	float th = dot(fibre_t, hv);
	float kk = pow(max(1.0 - th * th, 0.0), 24.0) * smoothstep(-0.1, 0.3, ndl);
	SPECULAR_LIGHT += light_in * kk * fibre_glint * glint * (sheen_col * 0.5 + 0.03);
}
