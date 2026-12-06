// Forest floor around the board: dark earth, moss and grass patches, leaf litter, and a trodden ring
// around the dais plus a dirt path leading off to the front (+Z).
shader_type spatial;

uniform sampler2D noise_tex : hint_default_white, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D noise_nrm : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 earth : source_color = vec3(0.07, 0.055, 0.042);
uniform vec3 moss : source_color = vec3(0.045, 0.07, 0.028);
uniform vec3 grass : source_color = vec3(0.085, 0.115, 0.045);
uniform vec3 litter : source_color = vec3(0.15, 0.095, 0.05);
uniform vec3 path_color : source_color = vec3(0.12, 0.10, 0.08);

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = wpos.xz;
	float big = texture(noise_tex, p * 0.03).r;
	float mid = texture(noise_tex, p * 0.15 + 0.3).r;
	float fine = texture(noise_tex, p * 0.9).r;
	vec3 c = mix(earth, moss, smoothstep(0.4, 0.6, big));
	c = mix(c, grass, smoothstep(0.5, 0.7, mid) * smoothstep(0.35, 0.6, big));
	float leaf = smoothstep(0.72, 0.78, texture(noise_tex, p * 3.1 + 0.7).r);
	c = mix(c, litter * (0.7 + fine * 0.6), leaf * 0.7);
	c *= 0.8 + fine * 0.4;
	float r = length(p);
	float ring = smoothstep(8.6, 7.0, r);
	float path = smoothstep(1.8, 1.0, abs(p.x + sin(p.y * 0.25) * 0.6)) * smoothstep(6.0, 7.0, p.y);
	float trod = max(ring, path) * smoothstep(0.25, 0.5, mid + 0.2);
	c = mix(c, path_color * (0.8 + fine * 0.4), trod * 0.85);
	vec3 dn = texture(noise_nrm, p * 0.5).rgb * 2.0 - 1.0;
	vec3 n = normalize(vec3(dn.x * 0.6, 1.0, dn.y * 0.6));
	ALBEDO = c;
	ROUGHNESS = mix(0.95, 0.86, trod);
	SPECULAR = 0.3;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
