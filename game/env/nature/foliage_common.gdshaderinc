// Shared body of the foliage shaders (EnvLibrary.foliage_material): the imported model's own PBR textures,
// swaying on the shared wind (EnvLibrary.set_wind). Define LEAF before including for leaves, needles and
// grass: two-sided, alpha scissor with alpha to coverage, flutter and backlight.
// Field Manual: O37/O38 (sway weighted root to tip, trunk kept rooted), A072 (gusts roll across the ground),
// A081 (per-instance tint), A020/A076 (backlit, translucent leaves).

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform bool has_albedo = true;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool has_normal = false;
uniform float normal_depth = 1.0;
uniform sampler2D rough_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool has_rough = false;
uniform vec4 rough_channel = vec4(0.0, 1.0, 0.0, 0.0);
uniform float roughness = 0.85;
uniform sampler2D ao_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform bool has_ao = false;
uniform vec4 ao_channel = vec4(1.0, 0.0, 0.0, 0.0);
uniform bool use_alpha = false;
uniform float alpha_cut = 0.5;
uniform bool multimesh_tint = false;
uniform vec3 uv_scale = vec3(1.0);    // the imported material's UV transform (glTF KHR_texture_transform)
uniform vec3 uv_offset = vec3(0.0);
// x, z direction; strength (0 calm, 1 breeze, 3 storm); gust amount. Set by EnvLibrary.set_wind().
uniform vec4 wind = vec4(0.8, 0.6, 1.0, 1.0);
uniform float sway = 0.045;        // top bend per unit of wind, as a share of the model's height
uniform float flutter = 0.018;     // leaf flutter in metres at a breeze
uniform float translucency = 0.6;  // light through leaves (backlight)
uniform float crown_shade = 0.32;  // darker low in the crown / at grass roots

// A143: foliage between the camera and a token fades out in a dither (EnvLibrary.set_reveal), so a
// tree's crown never hides a hero standing under it
uniform vec4 reveal[8];
uniform int reveal_count = 0;

// object-space height band of the mesh (y min, height), for the root-to-tip weight
instance uniform vec2 sway_range = vec2(0.0, 1.0);
instance uniform vec4 env_tint = vec4(1.0);

const float BAYER[16] = float[16](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);

varying vec3 v_tint;
varying float v_h;

void vertex() {
	UV = UV * uv_scale.xy + uv_offset.xy;
	float h = clamp((VERTEX.y - sway_range.x) / max(sway_range.y, 0.001), 0.0, 1.0);
	v_h = h;
	mat3 m = mat3(MODEL_MATRIX);
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec2 dir = normalize(wind.xy + vec2(0.0001, 0.0));
	float strength = wind.z;
	// a gust is a slow swell travelling with the wind across the ground, so neighbours lean in sequence
	float along = dot(origin.xz, dir);
	float across = dot(origin.xz, vec2(-dir.y, dir.x));
	float g = 0.5 + 0.5 * sin(along * 0.09 - TIME * 1.25) * (0.6 + 0.4 * sin(across * 0.05 + TIME * 0.21));
	float gust = mix(1.0, 0.35 + 1.3 * g, clamp(wind.w, 0.0, 1.0));
	float phase = dot(origin.xz, vec2(0.48, 0.71));
	float osc = sin(TIME * 1.05 + phase) * 0.3 + sin(TIME * 2.35 + phase * 1.7) * 0.12;
	float scale_y = length(m[1]);
	float height_world = sway_range.y * scale_y;
	float bend = (0.55 + osc) * strength * gust * sway * h * h;
	vec3 wdisp = vec3(dir.x, 0.0, dir.y) * bend * height_world;
	wdisp.y -= abs(bend) * height_world * 0.25 * h;   // bending shortens: the tip dips, the root stays
#ifdef LEAF
	vec3 wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wn = normalize(m * NORMAL);
	float f = sin(TIME * 6.3 + dot(wpos, vec3(3.1, 2.3, 2.7))) * sin(TIME * 3.7 + wpos.y * 4.0);
	wdisp += wn * f * flutter * strength * gust * (0.3 + 0.7 * h);
#endif
	// world displacement back to the mesh's own space (rotation and uniform scale)
	VERTEX += (transpose(m) * wdisp) / max(dot(m[0], m[0]), 0.000001);
	if (multimesh_tint) {
		v_tint = INSTANCE_CUSTOM.a > 0.0 ? INSTANCE_CUSTOM.rgb : vec3(1.0);
	} else {
		v_tint = env_tint.rgb;
	}
}

void fragment() {
	vec4 a = has_albedo ? texture(albedo_tex, UV) : vec4(1.0);
	vec3 base = a.rgb * albedo_color.rgb * v_tint;
#ifdef LEAF
	if (reveal_count > 0) {
		vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
		vec3 eye = INV_VIEW_MATRIX[3].xyz;
		float keep = 1.0;
		for (int i = 0; i < 8; i++) {
			if (i >= reveal_count) {
				break;
			}
			vec3 target = reveal[i].xyz + vec3(0.0, 0.8, 0.0);
			vec3 ab = target - eye;
			float t = clamp(dot(wp - eye, ab) / max(dot(ab, ab), 0.0001), 0.0, 1.0);
			float d = length(wp - eye - ab * t);
			float r = reveal[i].w;
			if (t < 0.98 && wp.y > reveal[i].y + 0.5) {
				keep = min(keep, smoothstep(r * 0.55, r, d));
			}
		}
		// 4x4 ordered dither: the crown thins to a lace instead of vanishing
		int fx = int(FRAGCOORD.x) % 4;
		int fy = int(FRAGCOORD.y) % 4;
		float bayer = BAYER[fy * 4 + fx] / 16.0;
		if (keep < 0.999 && keep * 0.85 + 0.08 < bayer) {
			discard;
		}
	}
	base *= mix(1.0 - crown_shade, 1.0, smoothstep(0.0, 0.85, v_h));
	// keep coverage as the alpha is mipmapped away at distance (no thinning canopy), then let MSAA's
	// alpha to coverage smooth the cut edge
	vec2 tex_size = vec2(textureSize(albedo_tex, 0));
	vec2 dx = dFdx(UV * tex_size);
	vec2 dy = dFdy(UV * tex_size);
	float mip = max(0.0, 0.5 * log2(max(dot(dx, dx), dot(dy, dy))));
	float alpha = use_alpha ? a.a * albedo_color.a * (1.0 + mip * 0.25) : 1.0;
	ALPHA = alpha;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	ALPHA_ANTIALIASING_EDGE = 0.25;
	ALPHA_TEXTURE_COORDINATE = UV * tex_size;
	BACKLIGHT = base * translucency;
	SPECULAR = 0.35;
#else
	SPECULAR = 0.3;
#endif
	ALBEDO = base;
	NORMAL_MAP = has_normal ? texture(normal_tex, UV).rgb : vec3(0.5, 0.5, 1.0);
	NORMAL_MAP_DEPTH = normal_depth;
	ROUGHNESS = has_rough ? dot(texture(rough_tex, UV), rough_channel) : roughness;
	AO = has_ao ? dot(texture(ao_tex, UV), ao_channel) : 1.0;
	AO_LIGHT_AFFECT = 0.25;
}
