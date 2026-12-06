// The glowing player-colour ring on a token's base, and a pulse when it's selected or hovered.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform vec4 color : source_color = vec4(1.0, 0.8, 0.4, 1.0);
uniform float energy = 1.6;
uniform float pulse = 0.0;
uniform float inner = 0.84;     // 0..1 of the quad's radius
uniform float outer = 0.98;

void fragment() {
	vec2 c = UV * 2.0 - 1.0;
	float r = length(c);
	float band = smoothstep(inner - 0.03, inner + 0.01, r) * (1.0 - smoothstep(outer - 0.02, outer + 0.01, r));
	float halo = (1.0 - smoothstep(outer, 1.0, r)) * smoothstep(inner - 0.25, inner, r) * 0.25 * (0.5 + pulse);
	float beat = 1.0 + pulse * (0.35 + 0.35 * sin(TIME * 5.0));
	ALBEDO = color.rgb * (band + halo) * energy * beat;
	ALPHA = clamp(band + halo, 0.0, 1.0);
}
