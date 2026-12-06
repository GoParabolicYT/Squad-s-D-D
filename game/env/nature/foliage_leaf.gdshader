// Leaves, needles, grass blades and petals (EnvLibrary): two-sided, alpha-cut, flutter, backlight.
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;

#define LEAF
#include "res://game/env/nature/foliage_common.gdshaderinc"
