// Water for Medium and up (EnvWater): Gerstner waves on the wind, flow-carried normals, depth absorption,
// screen-space refraction, shore and crest foam, low roughness for SSR. See water_common.gdshaderinc.
shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_back, diffuse_burley, specular_schlick_ggx;

#define WATER_HQ
#include "res://game/env/water/water_common.gdshaderinc"
