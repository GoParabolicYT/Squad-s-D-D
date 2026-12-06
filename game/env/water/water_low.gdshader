// Water for the Low tier (EnvWater): the same waves, flow and normals, but no screen or depth reads (no
// refraction, no screen copy): a blended surface tinted by its authored depth. Really cheaper, not hidden.
shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_back, diffuse_burley, specular_schlick_ggx;

#include "res://game/env/water/water_common.gdshaderinc"
