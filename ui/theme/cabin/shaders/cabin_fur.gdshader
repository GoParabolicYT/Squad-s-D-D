shader_type spatial;
render_mode cull_back, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;
// A fur rug (ui/theme/cabin/cabin_decor.gd) drawn as stacked shells: each shell is the rug lifted a little more and
// keeps only the hair strands that reach that high, so the pile has depth, soft tips and dark roots. The rug's
// outline (a pelt with a ragged edge) is cut from the UVs. `shell` is 0 for the hide, up to 1 for the hair tips.

#include "res://ui/theme/cabin/shaders/cabin_noise.gdshaderinc"

instance uniform float shell = 0.0;
uniform float length_m = 0.035;
uniform float density = 260.0;
uniform vec3 root_col : source_color = vec3(0.06, 0.04, 0.03);
uniform vec3 tip_col : source_color = vec3(0.42, 0.31, 0.2);
uniform vec3 hide_col : source_color = vec3(0.12, 0.08, 0.05);
uniform float seed = 0.0;

varying float vshell;

void vertex() {
	vshell = shell;
	VERTEX += NORMAL * shell * length_m;
	// The longest hair droops a little.
	VERTEX.x += shell * shell * length_m * 0.25;
}

float pelt(vec2 uv) {
	vec2 p = (uv - 0.5) * 2.0;
	float a = atan(p.y, p.x);
	float r = length(p * vec2(1.0, 1.35));
	float edge = 0.86 + 0.07 * sin(a * 5.0 + seed) + 0.05 * sin(a * 11.0 + seed * 2.0) + (cn_fbm(vec2(a * 3.0, seed)) - 0.5) * 0.16;
	return edge - r;
}

void fragment() {
	float inside = pelt(UV);
	float h = vshell;
	vec2 cell = UV * density;
	float strand = cn_hash21(floor(cell) + seed);
	vec2 off = cn_hash22(floor(cell) + 3.7) - 0.5;
	float d = length(fract(cell) - 0.5 - off * 0.4);
	float clump = cn_fbm(UV * 18.0 + seed);
	float reach = strand * (0.55 + 0.6 * clump) - smoothstep(0.0, -0.12, inside) * 0.6;
	if (h <= 0.0) {
		if (inside < 0.0) {
			discard;
		}
	} else if (inside < 0.0 || reach < h || d > 0.52 * (1.0 - h * 0.85)) {
		discard;
	}
	vec3 col = mix(root_col, tip_col, smoothstep(0.0, 1.0, h) * (0.7 + 0.5 * clump));
	col = mix(hide_col, col, step(0.001, h));
	ALBEDO = col * (0.8 + 0.4 * strand);
	AO = mix(0.35, 1.0, h);
	AO_LIGHT_AFFECT = 0.4;
	ROUGHNESS = 0.85;
	SPECULAR = 0.3;
}
