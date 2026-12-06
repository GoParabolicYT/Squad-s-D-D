shader_type canvas_item;
uniform float strength = 0.5;
uniform vec3 tint : source_color = vec3(0.03, 0.015, 0.05);
void fragment() {
	vec2 uv = (UV - 0.5) * vec2(1.0, 0.85);
	float v = smoothstep(0.32, 0.78, length(uv));
	COLOR = vec4(tint, v * strength);
}
