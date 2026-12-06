// Lantern VFX particles, additive and unshaded: sparks, embers, flames, glints, shards. HDR colours feed bloom.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled, skip_vertex_transform;

#include "res://game/vfx/shaders/vfx_sprite.gdshaderinc"

void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	vec4 sh = vfx_shape(uv, v_custom.y, v_custom.z, NORMAL, VERTEX);
	float soft = softness > 0.0 ? vfx_soft_depth(depth_tex, SCREEN_UV, INV_PROJECTION_MATRIX, VERTEX, softness) : 1.0;
	ALBEDO = COLOR.rgb * sh.rgb;
	ALPHA = clamp(COLOR.a * sh.a * soft, 0.0, 1.0);
}
