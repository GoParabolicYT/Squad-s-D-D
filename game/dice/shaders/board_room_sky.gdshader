shader_type sky;
render_mode use_debanding;
// The dark room around the dice table (game/dice/dice_stage.gd). Seen low on the horizon, out of focus: dark navy
// walls with warm glows behind the tray and a cool window. Above, where cameras never look but brass, varnish and
// dice reflect it (and the reflection probe captures it), the lamp lights the ceiling warm.
// Every value comes from dice_board.json "lighting.sky" (locked to the reference shot); the defaults here match it.
// Static (no TIME), so its reflection map is computed once.

uniform vec3 walls : source_color = vec3(0.045, 0.04, 0.07);
uniform vec3 ceiling : source_color = vec3(0.32, 0.22, 0.14);
uniform vec3 floor_col : source_color = vec3(0.05, 0.03, 0.02);
uniform vec2 ceiling_band = vec2(0.15, 0.75);   // d.y where walls turn into ceiling
uniform vec2 floor_band = vec2(-0.02, -0.3);    // d.y where walls turn into floor
uniform vec3 lamp : source_color = vec3(1.0, 0.72, 0.42);
uniform float lamp_energy = 6.0;
uniform vec3 lamp_dir = vec3(-0.18, 0.97, 0.08);
uniform float lamp_size = 0.22;
uniform vec2 lamp_halo = vec2(0.2, 0.7);         // weight, size
uniform vec3 candle : source_color = vec3(1.0, 0.6, 0.28);
uniform float candle_energy = 1.2;
uniform vec4 glow_0 = vec4(-0.35, 0.04, -1.0, 0.06);   // far glows: xyz direction, w size
uniform vec4 glow_1 = vec4(0.3, 0.06, -1.0, 0.05);
uniform vec4 glow_2 = vec4(-1.0, 0.05, -0.3, 0.07);
uniform vec4 glow_3 = vec4(0.1, 0.02, -1.0, 0.45);     // the hearth: wide and faint
uniform vec4 glow_weights = vec4(1.0, 0.8, 0.6, 0.3);
uniform vec3 window : source_color = vec3(0.4, 0.5, 0.85);
uniform float window_energy = 0.5;
uniform vec4 window_rect = vec4(0.25, 0.36, 0.16, 0.3);   // azimuth, elevation, half width, half height
uniform float window_soft = 0.04;

float blob(vec3 d, vec3 at, float size) {
	float c = clamp(dot(d, normalize(at)), -1.0, 1.0);
	float ang = acos(c);
	return exp(-(ang * ang) / (size * size));
}

void sky() {
	vec3 d = normalize(EYEDIR);
	vec3 col = mix(walls, ceiling, smoothstep(ceiling_band.x, ceiling_band.y, d.y));
	col = mix(col, floor_col, smoothstep(floor_band.x, floor_band.y, d.y));
	col += lamp * lamp_energy * (blob(d, lamp_dir, lamp_size) + lamp_halo.x * blob(d, lamp_dir, lamp_halo.y));
	// Far candles and the hearth, low behind the tray (-z) and off to the left.
	float glows = glow_weights.x * blob(d, glow_0.xyz, glow_0.w) + glow_weights.y * blob(d, glow_1.xyz, glow_1.w)
			+ glow_weights.z * blob(d, glow_2.xyz, glow_2.w) + glow_weights.w * blob(d, glow_3.xyz, glow_3.w);
	col += candle * candle_energy * glows;
	// A tall window, cool, to the right.
	vec2 wq = vec2(atan(d.z, d.x), d.y);
	float win = (1.0 - smoothstep(window_rect.z, window_rect.z + window_soft, abs(wq.x - window_rect.x)))
			* (1.0 - smoothstep(window_rect.w, window_rect.w + window_soft, abs(wq.y - window_rect.y)));
	col += window * window_energy * win;
	COLOR = col;
}
