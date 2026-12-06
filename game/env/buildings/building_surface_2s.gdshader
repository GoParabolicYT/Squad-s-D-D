// Two-sided variant of building_surface.gdshader for walls (A143 cutaway shows a solid section).
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

#include "res://game/env/buildings/building_surface.gdshaderinc"
