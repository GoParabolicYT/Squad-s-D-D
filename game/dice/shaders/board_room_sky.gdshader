shader_type sky;
render_mode use_debanding;
// The dark room around the dice table (game/dice/dice_stage.gd). Seen directly only low on the horizon, far out of
// focus: near-black navy walls with a few warm glows and a cool window. Above, where cameras never look but brass,
// varnish and dice reflect it, the lamp lights the ceiling warm.
// Static (no TIME), so its reflection map is computed once.

uniform vec3 walls : source_color = vec3(0.045, 0.04, 0.07);
uniform vec3 ceiling : source_color = vec3(0.32, 0.22, 0.14);
uniform vec3 floor_col : source_color = vec3(0.05, 0.03, 0.02);
uniform vec3 lamp : source_color = vec3(1.0, 0.72, 0.42);
uniform vec3 candle : source_color = vec3(1.0, 0.6, 0.28);
uniform vec3 window : source_color = vec3(0.4, 0.5, 0.85);
uniform float lamp_energy = 6.0;
uniform float candle_energy = 1.2;
uniform float window_energy = 0.5;
uniform vec3 lamp_dir = vec3(-0.18, 0.97, 0.08);

float blob(vec3 d, vec3 at, float size) {
	float c = clamp(dot(d, normalize(at)), -1.0, 1.0);
	float ang = acos(c);
	return exp(-(ang * ang) / (size * size));
}

void sky() {
	vec3 d = normalize(EYEDIR);
	vec3 col = mix(walls, ceiling, smoothstep(0.15, 0.75, d.y));
	col = mix(col, floor_col, smoothstep(-0.02, -0.3, d.y));
	col += lamp * lamp_energy * (blob(d, lamp_dir, 0.22) + 0.2 * blob(d, lamp_dir, 0.7));
	// Far candles and the hearth, low behind the tray (-z) and off to the left.
	col += candle * candle_energy * (blob(d, vec3(-0.35, 0.04, -1.0), 0.06) + 0.8 * blob(d, vec3(0.3, 0.06, -1.0), 0.05)
			+ 0.6 * blob(d, vec3(-1.0, 0.05, -0.3), 0.07) + 0.3 * blob(d, vec3(0.1, 0.02, -1.0), 0.45));
	// A tall window, cool, to the right.
	vec2 wq = vec2(atan(d.z, d.x), d.y);
	float win = (1.0 - smoothstep(0.16, 0.2, abs(wq.x - 0.25))) * (1.0 - smoothstep(0.3, 0.34, abs(wq.y - 0.36)));
	col += window * window_energy * win;
	COLOR = col;
}
