shader_type sky;
render_mode use_debanding;
// The cabin's sky (ui/theme/cabin/cabin_scene.gd). Seen through the big window: the night landscape (MenuScene3D, drawn
// in its own SubViewport) looked up by direction, so the far mountains, the castle and the arcane circle stay put
// when the camera turns and drift only a little when it moves, like anything very far away. Angles away from the
// window's middle are stretched by `zoom`, which fits the painted layout (circle above, ridges and castle below)
// into the window frame.
// For reflections and ambient light (the radiance pass) it is instead the dark room around the dice table, with the
// values the dice board uses (game/dice/data/dice_board.json lighting.sky), so brass and dice glint the same way.

uniform sampler2D outside : filter_linear, repeat_disable;
uniform mat3 to_outside = mat3(1.0);
uniform vec3 axis = vec3(0.0, 0.0, -1.0);
uniform float zoom = 2.0;
uniform vec2 tan_half = vec2(0.8, 0.45);
uniform float energy = 1.0;
uniform vec3 night : source_color = vec3(0.02, 0.025, 0.05);

uniform vec3 walls : source_color = vec3(0.045, 0.04, 0.07);
uniform vec3 ceiling : source_color = vec3(0.32, 0.22, 0.14);
uniform vec3 floor_col : source_color = vec3(0.05, 0.03, 0.02);
uniform vec2 ceiling_band = vec2(0.15, 0.75);
uniform vec2 floor_band = vec2(-0.02, -0.3);
uniform vec3 lamp : source_color = vec3(1.0, 0.72, 0.42);
uniform float lamp_energy = 6.0;
uniform vec3 lamp_dir = vec3(-0.18, 0.97, 0.08);
uniform float lamp_size = 0.22;
uniform vec2 lamp_halo = vec2(0.2, 0.7);
uniform vec3 hearth : source_color = vec3(1.0, 0.55, 0.22);
uniform vec3 hearth_dir = vec3(1.0, 0.0, 0.0);
uniform float hearth_energy = 1.0;
uniform vec3 window : source_color = vec3(0.4, 0.5, 0.85);
uniform vec3 window_dir = vec3(0.0, 0.1, -1.0);
uniform float window_energy = 0.5;

float blob(vec3 d, vec3 at, float size) {
	float c = clamp(dot(d, normalize(at)), -1.0, 1.0);
	float ang = acos(c);
	return exp(-(ang * ang) / (size * size));
}

vec3 room(vec3 d) {
	vec3 col = mix(walls, ceiling, smoothstep(ceiling_band.x, ceiling_band.y, d.y));
	col = mix(col, floor_col, smoothstep(floor_band.x, floor_band.y, d.y));
	col += lamp * lamp_energy * (blob(d, lamp_dir, lamp_size) + lamp_halo.x * blob(d, lamp_dir, lamp_halo.y));
	col += hearth * hearth_energy * blob(d, hearth_dir, 0.45);
	col += window * window_energy * blob(d, window_dir, 0.35);
	return col;
}

void sky() {
	vec3 d = normalize(EYEDIR);
	if (AT_CUBEMAP_PASS) {
		COLOR = room(d);
	} else {
		float c = clamp(dot(d, axis), -1.0, 1.0);
		vec3 perp = d - axis * c;
		float pl = length(perp);
		vec3 dz = axis;
		if (pl > 1e-5) {
			float a2 = min(acos(c) * zoom, 1.45);
			dz = axis * cos(a2) + perp / pl * sin(a2);
		}
		vec3 q = to_outside * dz;
		vec2 p = q.xy / max(-q.z, 1e-3);
		vec2 uv = vec2(0.5 + p.x / (2.0 * tan_half.x), 0.5 - p.y / (2.0 * tan_half.y));
		vec3 col = texture(outside, uv).rgb * energy;
		// Past the edge of the picture (never in the window frame): the plain night.
		float inside = step(0.0, uv.x) * step(uv.x, 1.0) * step(0.0, uv.y) * step(uv.y, 1.0) * step(q.z, 0.0);
		COLOR = mix(night, col, inside);
	}
}
