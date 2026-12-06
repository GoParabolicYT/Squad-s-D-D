// Shared body of building_surface.gdshader (one-sided) and building_surface_2s.gdshader (two-sided walls,
// so a cut-away wall shows a solid dark section). See the notes at the top of building_surface.gdshader.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D arm_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform bool has_textures = true;
uniform bool triplanar = false;
uniform vec4 base_tint : source_color = vec4(1.0);
uniform vec4 flat_color : source_color = vec4(0.55, 0.5, 0.45, 1.0);
uniform float flat_roughness = 0.85;
uniform float metallic_value = 0.0;
uniform float tile_m = 2.0;
uniform float normal_strength = 1.0;
uniform float rough_mult = 1.0;
uniform float macro_strength = 0.16;
uniform float jitter = 0.12;
uniform float edge_wear = 0.35;
uniform float wear_width = 0.05;
uniform vec4 wear_color : source_color = vec4(0.62, 0.55, 0.45, 1.0);
uniform float dirt_height = 0.8;
uniform float dirt_strength = 0.5;
uniform vec4 dirt_color : source_color = vec4(0.22, 0.19, 0.14, 1.0);
uniform float moss_amount = 0.0;
uniform vec4 moss_color : source_color = vec4(0.25, 0.31, 0.12, 1.0);
uniform float porosity = 0.6;
uniform float wetness = 0.0;
uniform float snow = 0.0;
uniform bool glass = false;
uniform vec4 glow_color : source_color = vec4(1.0, 0.6, 0.28, 1.0);
uniform float glow_energy = 2.2;
uniform vec4 cut_color : source_color = vec4(0.09, 0.07, 0.06, 1.0);

instance uniform float weather = 0.5;
instance uniform float char_amount = 0.0;
instance uniform float cut_y = 10000.0;
instance uniform float base_y = 0.0;
instance uniform float lit = 0.0;

varying vec3 wpos;
varying vec3 wnrm;
varying vec2 face_size;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	face_size = CUSTOM0.xy;
}

vec4 tri_sample(sampler2D tex, vec3 p, vec3 n) {
	vec3 w = pow(abs(n), vec3(4.0));
	w /= (w.x + w.y + w.z);
	return texture(tex, p.zy / tile_m) * w.x + texture(tex, p.xz / tile_m) * w.y + texture(tex, p.xy / tile_m) * w.z;
}

void fragment() {
	if (wpos.y > cut_y) {
		discard;
	}
	vec2 uv = UV / tile_m;
	vec3 alb;
	vec3 arm;
	vec3 nmap = vec3(0.5, 0.5, 1.0);
	if (has_textures) {
		if (triplanar) {
			alb = tri_sample(albedo_tex, wpos, wnrm).rgb;
			arm = tri_sample(arm_tex, wpos, wnrm).rgb;
		} else {
			alb = texture(albedo_tex, uv).rgb;
			arm = texture(arm_tex, uv).rgb;
			nmap = texture(normal_tex, uv).rgb;
		}
	} else {
		alb = flat_color.rgb;
		arm = vec3(1.0, flat_roughness, metallic_value);
	}
	alb *= base_tint.rgb;
	// A047: each beam, stone or shingle varies a little in brightness and warmth.
	float pr = COLOR.g - 0.5;
	alb *= 1.0 + pr * jitter * 2.0;
	alb.r *= 1.0 + pr * jitter * 0.5;
	// A035: low-frequency variation hides tiling on big walls and roofs.
	float macro = texture(noise_tex, wpos.xz * 0.045 + wpos.y * 0.03).r;
	float macro2 = texture(noise_tex, (wpos.xz + wpos.yy) * 0.21).r;
	alb *= 1.0 + (macro - 0.5) * macro_strength * 2.0;
	float rough = clamp(arm.g * rough_mult * (1.0 + (macro2 - 0.5) * 0.25), 0.04, 1.0);
	float ao = arm.r * mix(1.0, COLOR.r, 0.85);
	float wear_k = weather;
	// A039: wear along the authored edges of every box face, broken up by noise.
	vec2 fs = max(face_size, vec2(0.001));
	vec2 e = min(UV2, fs - UV2);
	float edge_d = min(e.x, e.y);
	float wn = texture(noise_tex, UV2 * 1.7 + COLOR.g * 7.0).r;
	float wear = (1.0 - smoothstep(0.0, wear_width, edge_d)) * smoothstep(0.35, 0.75, wn) * edge_wear * COLOR.a * (0.4 + wear_k);
	alb = mix(alb, wear_color.rgb * (0.85 + wn * 0.3), clamp(wear, 0.0, 1.0));
	rough = mix(rough, min(1.0, rough + 0.12), wear);
	// A041: dirt and damp toward the ground.
	float h = wpos.y - base_y;
	float dn = texture(noise_tex, wpos.xz * 0.6 + wpos.y * 0.9).r;
	float dirt = (1.0 - smoothstep(0.0, dirt_height * (0.6 + dn * 0.8), h)) * dirt_strength * (0.35 + wear_k);
	alb = mix(alb, dirt_color.rgb, clamp(dirt, 0.0, 0.85));
	// A051: moss on up-facing, sky-exposed surfaces (roofs, ledges, copings).
	float up = clamp(wnrm.y, 0.0, 1.0);
	float mn = texture(noise_tex, wpos.xz * 0.33 + wpos.y * 0.2).r;
	float moss = smoothstep(0.25, 0.75, up * COLOR.b) * smoothstep(0.55 - moss_amount * 0.4 * (0.5 + wear_k), 0.85, mn) * moss_amount;
	alb = mix(alb, moss_color.rgb * (0.7 + mn * 0.5), clamp(moss, 0.0, 0.9));
	// A050: charred timber and soot for burned buildings.
	float cn = texture(noise_tex, wpos.xz * 0.27 + wpos.yy * 0.31).r;
	float burn = smoothstep(cn * 0.9, cn * 0.9 + 0.12, char_amount * (0.6 + (1.0 - COLOR.r) * 0.8));
	alb = mix(alb, vec3(0.035, 0.03, 0.027), burn);
	rough = mix(rough, 0.97, burn);
	// A097 / O36 wetness: darker and glossier; A098 snow on up-facing surfaces.
	float wet = wetness * (0.4 + 0.6 * COLOR.b);
	alb *= 1.0 - wet * porosity * 0.45;
	rough = mix(rough, 0.12, wet * 0.75);
	float sn = smoothstep(0.45, 0.85, up) * snow * smoothstep(0.2, 0.6, mn + snow * 0.5) * COLOR.b;
	alb = mix(alb, vec3(0.9, 0.92, 0.96), sn);
	rough = mix(rough, 0.6, sn);
	if (glass) {
		rough = 0.06;
		EMISSION = glow_color.rgb * lit * glow_energy * (0.85 + 0.15 * macro2);
		alb = mix(alb, glow_color.rgb * 0.4, lit * 0.6);
	}
	if (!FRONT_FACING) {
		// The inside of a cut-away wall reads as a solid section, not a hollow shell.
		alb = cut_color.rgb;
		rough = 1.0;
		ao = 1.0;
	}
	ALBEDO = alb;
	ROUGHNESS = rough;
	METALLIC = has_textures ? arm.b * metallic_value : metallic_value;
	AO = ao;
	AO_LIGHT_AFFECT = 0.25;
	if (has_textures && !triplanar && FRONT_FACING) {
		NORMAL_MAP = nmap;
		NORMAL_MAP_DEPTH = normal_strength * (1.0 - sn * 0.7);
	}
}
