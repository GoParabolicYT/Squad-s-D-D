// One shared surface shader for every building material (game/env/buildings/building_materials.gd).
// Graphics Field Manual entries used here: A035 roughness/macro variation, A039 edge wear, A041 dirt
// toward ground contact, A047 per-piece colour jitter from vertex colour, A050 damage (char) mask,
// A051 up-facing moss/snow masks, A053 per-instance parameters instead of cloned materials,
// A097/O36 wetness, A098 snow, A143 occluding scenery cutaway, A046 triplanar (rubble/ruins only).
// Vertex data written by BuildingMesh: UV = metres in the face plane (scaled by tile_m here),
// UV2 = metres from the face's own corner, CUSTOM0.xy = face size in metres, COLOR.r = baked AO,
// COLOR.g = per-piece random, COLOR.b = exposure to the sky (moss/snow catch), COLOR.a = edge wear on/off.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

#include "res://game/env/buildings/building_surface.gdshaderinc"
