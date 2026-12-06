// Outdoor map ground (EnvGround): up to six Poly Haven 4K PBR layers (grass, meadow, forest floor, path,
// road, mud, gravel, riverbed...) painted by two splat maps, height-blended at their borders, with macro
// variation against tiling, wet banks, river beds carved under the water with caustics on them, and the
// table's crisp analytic grid on top (same look as the board shader).
// Field Manual: A082 terrain blending (height + noise + painted control), A035 low-frequency variation,
// A057 shoreline wetness, O35 caustics (in the ground, by water depth), O15 contact (AO from the sets).
shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D splat_a : hint_default_black, filter_linear, repeat_disable;   // weights of layers 0-3
uniform sampler2D splat_b : hint_default_black, filter_linear, repeat_disable;   // 4-5, carve depth, wetness
uniform vec2 rect_origin = vec2(0.0);
uniform vec2 rect_size = vec2(10.0);
uniform int layer_count = 1;
uniform sampler2D l0_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D l0_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D l0_arm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D l1_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D l1_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D l1_arm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D l2_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D l2_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D l2_arm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D l3_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D l3_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D l3_arm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D l4_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D l4_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D l4_arm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D l5_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D l5_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D l5_arm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 tiles_a = vec4(2.0);     // metres per texture repeat, layers 0-3
uniform vec2 tiles_b = vec2(2.0);     // layers 4-5
uniform vec4 tints_a = vec4(1.0);     // brightness per layer (sets differ in exposure)
uniform vec2 tints_b = vec2(1.0);
uniform float carve_max = 1.4;        // metres the deepest water bed lies below the board
uniform float caustics = 1.0;
uniform float macro_strength = 0.14;
uniform float height_blend = 0.3;
uniform float border_warp = 0.55;     // metres the borders wander
uniform bool anti_tile = true;
// the table's grid (same as game/table/shaders/board.gdshader)
uniform vec2 grid_origin = vec2(0.0);
uniform float cell_m = 1.524;
uniform int grid_type = 0;            // 0 square, 1 hex, 2 none
uniform vec4 grid_color : source_color = vec4(0.05, 0.04, 0.06, 0.38);
uniform float grid_px = 1.15;

varying vec3 wpos;
varying float v_carve;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 uv = (w.xz - rect_origin) / rect_size;
	vec2 px = 1.0 / vec2(textureSize(splat_b, 0));
	float c = textureLod(splat_b, uv, 0.0).b * carve_max;
	float cx = (textureLod(splat_b, uv + vec2(px.x, 0.0), 0.0).b - textureLod(splat_b, uv - vec2(px.x, 0.0), 0.0).b) * carve_max / (2.0 * px.x * rect_size.x);
	float cz = (textureLod(splat_b, uv + vec2(0.0, px.y), 0.0).b - textureLod(splat_b, uv - vec2(0.0, px.y), 0.0).b) * carve_max / (2.0 * px.y * rect_size.y);
	VERTEX.y -= c;
	NORMAL = normalize(vec3(cx, 1.0, cz));
	v_carve = c;
	wpos = w - vec3(0.0, c, 0.0);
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

// one layer at this point: two samples at different scale and rotation blended by slow noise, so the 4K set
// never shows its repeat (A035); out: albedo (rgb) + height proxy (a), normal map, arm
vec4 layer(sampler2D alb, sampler2D nrm, sampler2D arm, float tile, vec2 p, float n, out vec3 nm, out vec3 orm) {
	vec2 uv = p / tile;
	vec4 a = texture(alb, uv);
	nm = texture(nrm, uv).rgb;
	orm = texture(arm, uv).rgb;
	if (anti_tile) {
		vec2 uv2 = mat2(vec2(0.766, 0.643), vec2(-0.643, 0.766)) * uv * 0.61 + vec2(0.37, 0.71);
		float k = smoothstep(0.3, 0.7, n);
		a = mix(a, texture(alb, uv2), k);
		nm = mix(nm, texture(nrm, uv2).rgb, k);
		orm = mix(orm, texture(arm, uv2).rgb, k);
	}
	float h = orm.r * 0.6 + dot(a.rgb, vec3(0.3, 0.5, 0.2)) * 0.8;
	return vec4(a.rgb, h);
}

// caustics: light focused by the waves onto the bed (cheap iterated pattern, drifting)
float caustic(vec2 p, float t) {
	vec2 i = p;
	float c = 1.0;
	float inten = 0.005;
	for (int n = 0; n < 4; n++) {
		float tt = t * (1.0 - (3.5 / float(n + 1)));
		i = p + vec2(cos(tt - i.x) + sin(tt + i.y), sin(tt - i.y) + cos(tt + i.x));
		c += 1.0 / length(vec2(p.x / (sin(i.x + tt) / inten), p.y / (cos(i.y + tt) / inten)));
	}
	c /= 4.0;
	c = 1.17 - pow(c, 1.4);
	return clamp(pow(abs(c), 8.0), 0.0, 2.0);
}

void fragment() {
	vec2 p = wpos.xz;
	vec2 uv = (p - rect_origin) / rect_size;
	vec2 warp = (vec2(vnoise(p * 0.9), vnoise(p * 0.9 + 17.3)) - 0.5) * border_warp
		+ (vec2(vnoise(p * 3.1 + 5.1), vnoise(p * 3.1 + 9.7)) - 0.5) * border_warp * 0.35;
	vec4 sa = texture(splat_a, uv + warp / rect_size);
	vec4 sb = texture(splat_b, uv + warp / rect_size);
	vec4 sb0 = texture(splat_b, uv);
	float n_tile = vnoise(p * 0.11);
	float w0 = sa.r; float w1 = layer_count > 1 ? sa.g : 0.0; float w2 = layer_count > 2 ? sa.b : 0.0;
	float w3 = layer_count > 3 ? sa.a : 0.0; float w4 = layer_count > 4 ? sb.r : 0.0; float w5 = layer_count > 5 ? sb.g : 0.0;
	float total = max(w0 + w1 + w2 + w3 + w4 + w5, 0.0001);
	w0 /= total; w1 /= total; w2 /= total; w3 /= total; w4 /= total; w5 /= total;
	vec4 c0 = vec4(0.0); vec4 c1 = vec4(0.0); vec4 c2 = vec4(0.0); vec4 c3 = vec4(0.0); vec4 c4 = vec4(0.0); vec4 c5 = vec4(0.0);
	vec3 n0 = vec3(0.5, 0.5, 1.0); vec3 n1 = n0; vec3 n2 = n0; vec3 n3 = n0; vec3 n4 = n0; vec3 n5 = n0;
	vec3 r0 = vec3(1.0, 0.9, 0.0); vec3 r1 = r0; vec3 r2 = r0; vec3 r3 = r0; vec3 r4 = r0; vec3 r5 = r0;
	// only layers present at this pixel are sampled
	if (w0 > 0.003) { c0 = layer(l0_albedo, l0_normal, l0_arm, tiles_a.x, p, n_tile, n0, r0); c0.rgb *= tints_a.x; }
	if (w1 > 0.003) { c1 = layer(l1_albedo, l1_normal, l1_arm, tiles_a.y, p, n_tile, n1, r1); c1.rgb *= tints_a.y; }
	if (w2 > 0.003) { c2 = layer(l2_albedo, l2_normal, l2_arm, tiles_a.z, p, n_tile, n2, r2); c2.rgb *= tints_a.z; }
	if (w3 > 0.003) { c3 = layer(l3_albedo, l3_normal, l3_arm, tiles_a.w, p, n_tile, n3, r3); c3.rgb *= tints_a.w; }
	if (w4 > 0.003) { c4 = layer(l4_albedo, l4_normal, l4_arm, tiles_b.x, p, n_tile, n4, r4); c4.rgb *= tints_b.x; }
	if (w5 > 0.003) { c5 = layer(l5_albedo, l5_normal, l5_arm, tiles_b.y, p, n_tile, n5, r5); c5.rgb *= tints_b.y; }
	// height blend (A082): at a border the layer whose stones or tufts stand higher shows through
	float d = height_blend;
	float m = max(max(max(w0 + c0.a * d, w1 + c1.a * d), max(w2 + c2.a * d, w3 + c3.a * d)), max(w4 + c4.a * d, w5 + c5.a * d)) - d * 0.5;
	float b0 = w0 > 0.003 ? max(w0 + c0.a * d - m, 0.0) : 0.0;
	float b1 = w1 > 0.003 ? max(w1 + c1.a * d - m, 0.0) : 0.0;
	float b2 = w2 > 0.003 ? max(w2 + c2.a * d - m, 0.0) : 0.0;
	float b3 = w3 > 0.003 ? max(w3 + c3.a * d - m, 0.0) : 0.0;
	float b4 = w4 > 0.003 ? max(w4 + c4.a * d - m, 0.0) : 0.0;
	float b5 = w5 > 0.003 ? max(w5 + c5.a * d - m, 0.0) : 0.0;
	float bt = max(b0 + b1 + b2 + b3 + b4 + b5, 0.0001);
	vec3 col = (c0.rgb * b0 + c1.rgb * b1 + c2.rgb * b2 + c3.rgb * b3 + c4.rgb * b4 + c5.rgb * b5) / bt;
	vec3 nm = (n0 * b0 + n1 * b1 + n2 * b2 + n3 * b3 + n4 * b4 + n5 * b5) / bt;
	vec3 orm = (r0 * b0 + r1 * b1 + r2 * b2 + r3 * b3 + r4 * b4 + r5 * b5) / bt;
	// macro variation (A035): broad light and dry patches across the whole map
	float mac = vnoise(p * 0.045) * 0.6 + vnoise(p * 0.013 + 3.7) * 0.4;
	col *= mix(1.0 - macro_strength, 1.0 + macro_strength, mac);
	float dry = smoothstep(0.58, 0.85, vnoise(p * 0.03 + 11.0));
	col = mix(col, col * vec3(1.08, 1.02, 0.8), dry * 0.4);
	// wet banks (A057) and the river bed: darker, glossier, with caustics where the water is deep enough
	float wet = sb0.a;
	float depth = v_carve;
	float under = smoothstep(0.02, 0.12, depth);
	col *= mix(1.0, 0.58, max(wet, under));
	float rough = mix(orm.g, 0.22, max(wet * 0.8, under));
	if (caustics > 0.0 && under > 0.0) {
		float cz = caustic(p * 0.9 + vec2(TIME * 0.05, TIME * 0.03), TIME * 0.45);
		col *= 1.0 + cz * caustics * under * exp(-depth * 1.1) * 0.9;
	}
	// a soft darkening toward the map's edge, like the board
	vec2 e = min(uv, 1.0 - uv) * rect_size / cell_m;
	col *= mix(0.62, 1.0, smoothstep(0.0, 1.4, min(e.x, e.y)));
	vec2 gc = (p - grid_origin) / cell_m;
	col = mix(col, grid_color.rgb, grid_line(gc) * grid_color.a * (1.0 - under * 0.6));
	ALBEDO = col;
	NORMAL_MAP = nm;
	ROUGHNESS = rough;
	AO = orm.r;
	AO_LIGHT_AFFECT = 0.35;
	SPECULAR = 0.45;
}
