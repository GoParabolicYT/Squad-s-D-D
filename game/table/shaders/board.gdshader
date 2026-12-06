// The battle map on the board: the map image, a crisp analytic grid (square or hex) that never blurs or
// shimmers at any zoom, and a soft frame darkening toward the board's edge. Positions are world metres;
// one grid cell is `cell_m` wide, cell (0,0)'s corner at world xz = grid_origin.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D map_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool has_map = false;
uniform vec2 map_origin = vec2(0.0);      // world xz of the image's top-left corner
uniform vec2 map_size = vec2(10.0);       // world size of the image
uniform vec2 grid_origin = vec2(0.0);
uniform float cell_m = 1.524;
uniform int grid_type = 0;                // 0 square, 1 hex, 2 none
uniform vec4 grid_color : source_color = vec4(0.05, 0.04, 0.06, 0.38);
uniform float grid_px = 1.15;             // line width in screen pixels
uniform vec4 blank_color : source_color = vec4(0.42, 0.38, 0.32, 1.0);
uniform float paper_grain = 0.06;
// an interior's floor (game/interiors/data/interior_surfaces.json): a 4K PBR set tiled in world metres,
// used when the map has no image of its own
uniform bool has_floor = false;
uniform sampler2D floor_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D floor_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D floor_arm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float floor_tile_m = 2.0;

varying vec3 wpos;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float grid_line(vec2 c) {
	if (grid_type == 0) {
		vec2 w = fwidth(c);
		vec2 g = abs(fract(c - 0.5) - 0.5) / max(w, vec2(1e-5));
		float d = min(g.x, g.y);
		float fade = clamp(1.6 - max(w.x, w.y) * 7.0, 0.0, 1.0);
		return (1.0 - smoothstep(grid_px * 0.5 - 0.5, grid_px * 0.5 + 0.5, d)) * fade;
	} else if (grid_type == 1) {
		vec2 s = vec2(1.0, 1.7320508);
		vec2 a = mod(c, s) - s * 0.5;
		vec2 b = mod(c - s * 0.5, s) - s * 0.5;
		vec2 gv = dot(a, a) < dot(b, b) ? a : b;
		float edge = 0.5 - max(abs(gv.x), dot(abs(gv), vec2(0.5, 0.8660254)));
		float w = length(fwidth(c));
		float fade = clamp(1.6 - w * 7.0, 0.0, 1.0);
		return (1.0 - smoothstep(grid_px * 0.5 * w - 0.5 * w, grid_px * 0.5 * w + 0.5 * w, edge)) * fade;
	}
	return 0.0;
}

void fragment() {
	vec2 uv = (wpos.xz - map_origin) / map_size;
	vec3 col = blank_color.rgb;
	float rough = 0.86;
	float ao = 1.0;
	bool pbr = has_floor && !has_map;
	if (has_map) {
		col = texture(map_tex, uv).rgb;
	} else if (pbr) {
		vec2 fuv = wpos.xz / max(floor_tile_m, 0.05);
		col = texture(floor_albedo, fuv).rgb;
		vec3 arm = texture(floor_arm, fuv).rgb;
		ao = arm.r;
		rough = arm.g;
		NORMAL_MAP = texture(floor_normal, fuv).rgb;
	}
	// printed-paper grain and a soft darkening toward the edge of the map, like ink soaking into card
	float grain = vnoise(wpos.xz * 9.0) * 0.6 + vnoise(wpos.xz * 37.0) * 0.4;
	if (!pbr) {
		col *= 1.0 - paper_grain + grain * paper_grain * 1.4;
		rough = 0.86 - grain * 0.08;
	}
	vec2 e = min(uv, 1.0 - uv) * map_size / cell_m;
	float edge = smoothstep(0.0, 1.4, min(e.x, e.y));
	col *= mix(0.62, 1.0, edge);
	vec2 c = (wpos.xz - grid_origin) / cell_m;
	float g = grid_line(c) * grid_color.a;
	col = mix(col, grid_color.rgb, g);
	ALBEDO = col;
	ROUGHNESS = rough;
	AO = ao;
	SPECULAR = pbr ? 0.5 : 0.3;
}
