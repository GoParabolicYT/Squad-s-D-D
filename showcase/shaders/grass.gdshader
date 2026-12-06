// Grass clumps (two crossed quads per clump, MultiMesh). Blades are cut out procedurally with alpha
// scissor, coloured root to tip (INSTANCE_CUSTOM.r = dryness, .g = seed), lit as if facing up so there
// are no dark backsides, and sway on the shared wind.
shader_type spatial;
render_mode cull_disabled;

uniform vec3 root_color : source_color = vec3(0.02, 0.035, 0.018);
uniform vec3 tip_color : source_color = vec3(0.13, 0.19, 0.065);
uniform vec3 dry_color : source_color = vec3(0.22, 0.19, 0.10);
uniform float wind_strength = 0.1;
uniform float wind_speed = 1.4;

varying float dry;
varying float seed;

float h11(float x) {
	return fract(sin(x * 91.3458) * 47453.5453);
}

void vertex() {
	vec3 o = MODEL_MATRIX[3].xyz;
	float top = 1.0 - UV.y;
	float t = TIME * wind_speed + o.x * 0.35 + o.z * 0.27;
	VERTEX.x += sin(t) * top * top * wind_strength;
	VERTEX.z += cos(t * 0.8) * top * top * wind_strength * 0.6;
	dry = INSTANCE_CUSTOM.r;
	seed = INSTANCE_CUSTOM.g * 97.0;
}

void fragment() {
	float h = 1.0 - UV.y;
	float a = 0.0;
	for (int i = 0; i < 7; i++) {
		float fi = float(i);
		float cx = 0.12 + 0.76 * h11(fi + seed);
		float len = 0.45 + 0.55 * h11(fi * 1.7 + seed + 3.0);
		float lean = (h11(fi * 2.3 + seed + 7.0) - 0.5) * 0.6;
		float x = cx + lean * h * h;
		float w = 0.04 * (1.0 - h / len);
		a = max(a, step(h, len) * smoothstep(w, w * 0.35, abs(UV.x - x)));
	}
	vec3 c = mix(root_color, mix(tip_color, dry_color, dry), smoothstep(0.0, 0.9, h));
	ALBEDO = c;
	ALPHA = a;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	ROUGHNESS = 0.85;
	SPECULAR = 0.25;
	BACKLIGHT = c * 0.5;
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
}
