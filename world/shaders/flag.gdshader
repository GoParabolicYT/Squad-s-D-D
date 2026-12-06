// Cloth banners and pennants (party marker, settlement flags; MultiMesh-friendly). The quad hangs from its
// left edge (UV.x = 0 at the pole); it ripples on the shared wind, more toward the free edge. Colour comes
// from INSTANCE_CUSTOM.rgb on a MultiMesh, else from `cloth`; a gold border and a stripe give it heraldry.
shader_type spatial;
render_mode cull_disabled;

uniform vec3 cloth : source_color = vec3(0.12, 0.22, 0.55);
uniform vec3 trim : source_color = vec3(0.9, 0.68, 0.28);
uniform bool use_instance = false;
uniform float ripple = 0.12;

global uniform vec4 world_wind;

varying vec3 v_col;

// Instance colours are authored as sRGB (JSON hex, prop-kit literals): convert once per vertex.
vec3 to_linear(vec3 c) {
	return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878);
}

void vertex() {
	float k = UV.x;
	vec3 o = MODEL_MATRIX[3].xyz;
	float t = world_wind.w * 3.2 + o.x * 0.37 + o.z * 0.23;
	float s = world_wind.z;
	VERTEX.z += (sin(t + k * 5.0) * 0.7 + sin(t * 1.9 + k * 9.0 + UV.y * 2.0) * 0.3) * ripple * k * s;
	VERTEX.y -= k * k * 0.05;
	v_col = use_instance ? to_linear(INSTANCE_CUSTOM.rgb) : cloth;
}

void fragment() {
	vec2 uv = UV;
	float tail = 0.82 + abs(uv.y - 0.5) * 0.36;
	if (uv.x > tail) {
		discard;
	}
	float border = 1.0 - step(0.06, uv.y) * step(uv.y, 0.94) * step(0.05, uv.x) * step(uv.x, tail - 0.05);
	float stripe = step(abs(uv.y - 0.5), 0.07) * step(0.18, uv.x) * step(uv.x, tail - 0.12);
	float dot_ = step(length((uv - vec2(0.36, 0.5)) * vec2(1.0, 0.7)), 0.13);
	float g = clamp(border + stripe + dot_, 0.0, 1.0);
	float fold = 0.85 + 0.15 * sin(TIME * 2.0 + uv.x * 6.0);
	vec3 c = mix(v_col, trim, g) * fold;
	ALBEDO = c;
	ROUGHNESS = mix(0.9, 0.45, g);
	METALLIC = g * 0.6;
	BACKLIGHT = v_col * 0.5;
}
