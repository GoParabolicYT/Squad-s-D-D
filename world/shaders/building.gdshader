// Every building piece and prop-kit part (MultiMesh of unit primitives). INSTANCE_CUSTOM.rgb is the colour,
// INSTANCE_CUSTOM.a picks the surface (x 10, rounded): 0 plaster, 1 stone blocks, 2 roof tiles, 3 wood
// planks, 4 warm glow (windows, fires), 5 gold / metal, 6 rough rubble, 7 thatch, 8 dark glass, 9 cloth.
// Patterns are in object-space metres (vertex x instance scale), so they never swim or stretch and survive
// floating-origin shifts. A darker skirt grounds every piece where it meets the earth.
shader_type spatial;
render_mode cull_disabled;

uniform sampler2D noise_tex : hint_default_white, repeat_enable, filter_linear_mipmap;
uniform bool double_sided_cloth = false;

varying vec3 v_col;
varying float v_mat;
varying vec3 v_obj;
varying vec3 v_on;
varying float v_wy;
varying float v_seed;

// Instance colours are authored as sRGB (JSON hex, prop-kit literals): convert once per vertex.
vec3 to_linear(vec3 c) {
	return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878);
}

float hb(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void vertex() {
	vec3 sc = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	v_obj = VERTEX * sc;
	v_on = NORMAL;
	v_col = to_linear(INSTANCE_CUSTOM.rgb);
	v_mat = floor(INSTANCE_CUSTOM.a * 10.0 + 0.5);
	v_wy = VERTEX.y * sc.y;
	v_seed = fract(MODEL_MATRIX[3].x * 0.137 + MODEL_MATRIX[3].z * 0.311);
}

void fragment() {
	vec3 an = abs(v_on);
	// the face's own 2D coordinates in metres (dominant axis)
	vec2 uv = an.x > an.y && an.x > an.z ? v_obj.zy : (an.z > an.y ? v_obj.xy : v_obj.xz);
	float n = texture(noise_tex, uv * 0.35 + v_seed).r;
	float n2 = texture(noise_tex, uv * 1.7 + v_seed * 3.0).r;
	vec3 c = v_col;
	float rough = 0.85;
	float metal = 0.0;
	vec3 emit = vec3(0.0);
	if (v_mat < 0.5) {
		// plaster: soft blotches, a little grime toward the bottom
		c *= 0.9 + 0.18 * n + 0.06 * n2;
	} else if (v_mat < 1.5) {
		// stone blocks: staggered courses, mortar lines, per-block tone
		vec2 b = uv / vec2(0.9, 0.42);
		float row = floor(b.y);
		b.x += mod(row, 2.0) * 0.5;
		vec2 id = floor(b);
		vec2 f = fract(b);
		float mortar = 1.0 - smoothstep(0.0, 0.06, min(min(f.x, 1.0 - f.x) * 0.9, min(f.y, 1.0 - f.y) * 0.42) * 6.0);
		if (an.y > 0.7) {
			mortar *= 0.4;
		}
		c *= (0.82 + 0.26 * hb(id + v_seed * 31.0)) * (0.9 + 0.15 * n2);
		c = mix(c, c * 0.55, mortar);
		rough = 0.92;
	} else if (v_mat < 2.5) {
		// roof tiles: rows down the slope, scalloped, each tile a slightly different tone
		vec2 t = vec2(uv.x / 0.34, v_obj.y / 0.26);
		float row = floor(t.y);
		t.x += mod(row, 2.0) * 0.5;
		vec2 id = floor(t);
		vec2 f = fract(t);
		float scallop = smoothstep(0.0, 0.25, f.y - 0.18 * (1.0 - pow(abs(f.x * 2.0 - 1.0), 2.0)));
		c *= (0.8 + 0.3 * hb(id + v_seed * 17.0)) * mix(0.62, 1.0, scallop);
		rough = 0.7;
	} else if (v_mat < 3.5) {
		// wood planks: vertical boards with grain
		float board = fract(uv.x / 0.24);
		float seam = smoothstep(0.0, 0.06, board) * smoothstep(1.0, 0.94, board);
		float grain = texture(noise_tex, vec2(uv.x * 3.0, uv.y * 0.25) + v_seed).r;
		c *= mix(0.6, 1.0, seam) * (0.8 + 0.3 * grain) * (0.85 + 0.3 * hb(vec2(floor(uv.x / 0.24), v_seed * 9.0)));
		rough = 0.88;
	} else if (v_mat < 4.5) {
		// warm glow: lit windows and embers
		float flick = 0.85 + 0.15 * sin(TIME * 7.0 + v_seed * 40.0) * sin(TIME * 3.1 + v_seed * 13.0);
		emit = v_col * 2.2 * flick;
		c = v_col * 0.4;
	} else if (v_mat < 5.5) {
		// gold, bronze, iron
		c *= 0.85 + 0.25 * n2;
		metal = 0.9;
		rough = 0.32;
	} else if (v_mat < 6.5) {
		// rough rubble stone
		c *= (0.7 + 0.45 * n) * (0.85 + 0.25 * n2);
		rough = 0.97;
	} else if (v_mat < 7.5) {
		// thatch: straw streaks down the slope
		float s = texture(noise_tex, vec2(uv.x * 6.0, v_obj.y * 0.6) + v_seed).r;
		c *= 0.7 + 0.5 * s;
		rough = 0.95;
	} else if (v_mat < 8.5) {
		// dark glass with a faint warm glow
		c = v_col * 0.25;
		emit = vec3(1.0, 0.72, 0.4) * 0.35 * (0.6 + 0.4 * n);
		rough = 0.15;
	} else {
		// cloth
		c *= 0.85 + 0.2 * n2;
		rough = 0.9;
	}
	// ground contact: a little darker near the foot of each piece
	c *= mix(0.72, 1.0, smoothstep(0.0, 1.2, v_wy));
	ALBEDO = c;
	ROUGHNESS = rough;
	METALLIC = metal;
	EMISSION = emit;
	if (v_mat > 8.5 || double_sided_cloth) {
		BACKLIGHT = c * 0.4;
	}
}
