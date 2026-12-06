shader_type canvas_item;
render_mode unshaded;
// The dice stage's vignette (game/dice/dice_stage.gd, Field Manual O09): a soft radial falloff in display space,
// anchored to the view's centre and kept round on wide screens. Drawn over the 3D view only.

uniform float strength = 0.3;
uniform float inner = 0.4;    // radius where it starts (0 centre .. 1 the corner)
uniform float outer = 0.95;   // radius where it reaches full strength
uniform vec3 tint : source_color = vec3(0.02, 0.012, 0.04);

void fragment() {
	// Round, not stretched: x in units of the height (ultrawide capped at 2:1), so the corner sits at sqrt(a^2 + 1).
	vec2 px = 1.0 / max(SCREEN_PIXEL_SIZE, vec2(1e-6));
	float a = clamp(px.x / max(px.y, 1.0), 0.5, 2.0);
	vec2 q = (SCREEN_UV - 0.5) * 2.0 * vec2(a, 1.0);
	float r = length(q) / sqrt(a * a + 1.0);
	float v = smoothstep(inner, outer, r);
	COLOR = vec4(tint, v * v * strength);
}
