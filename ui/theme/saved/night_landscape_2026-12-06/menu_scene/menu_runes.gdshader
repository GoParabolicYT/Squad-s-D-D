// The giant arcane circle in the menu's sky (ui/theme/menu_scene_3d.gd), drawn like the painted one
// (Ornaments.rune_circle): an outer ring with a second just inside it, tick marks between them (every
// sixth one long), a band of small angular runes, an inner ring and a star joining it. Turns slowly.
// Additive and unlit. fog_disabled: with blend_add, the fog colour would show the quad's square.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform vec3 color : source_color = vec3(0.79, 0.64, 0.37);
uniform float energy = 1.0;
uniform float spin = 0.004; // turns per second
uniform float phase = 0.0;
uniform float motion = 1.0;
uniform float ticks = 72.0;
uniform float long_every = 6.0;
uniform float glyph_count = 12.0;
uniform float star_points = 7.0; // 7: a seven-pointed star; 6: a hexagram; 0: none
uniform float line = 0.0045; // line half-width, as a fraction of the radius
uniform float seed = 1.0;

float ring(float r, float c, float w) { return smoothstep(w, w * 0.25, abs(r - c)); }
float hash(float x) { return fract(sin(x * 12.9898 + seed * 78.233) * 43758.5453); }

float seg(vec2 p, vec2 a, vec2 b) {
	vec2 pa = p - a;
	vec2 ba = b - a;
	float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
	return length(pa - ba * h);
}

// A rune from a few strokes in a 0..1 box: a stave and some of its branches, picked by the cell.
float glyph(vec2 q, float id) {
	float d = seg(q, vec2(0.5, 0.0), vec2(0.5, 1.0));
	float h = hash(id);
	float shape = mod(id, 4.0);
	if (shape < 0.5) {
		d = min(d, min(seg(q, vec2(0.5, 1.0), vec2(0.15, 0.25)), seg(q, vec2(0.5, 1.0), vec2(0.85, 0.25))));
	} else if (shape < 1.5) {
		d = min(d, seg(q, vec2(0.5, 1.0), vec2(0.9, 0.6)));
	} else if (shape < 2.5) {
		d = min(d, min(seg(q, vec2(0.15, 0.0), vec2(0.85, 0.5)), seg(q, vec2(0.85, 0.5), vec2(0.15, 1.0))));
	} else {
		d = min(d, seg(q, vec2(0.25, 0.0), vec2(0.25, 1.0)));
		d = min(d, seg(q, vec2(0.25, 1.0), vec2(0.8, 0.55)));
	}
	if (h > 0.6) {
		d = min(d, seg(q, vec2(0.5, 0.35), vec2(0.85, 0.1)));
	}
	return d;
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	if (r > 1.0) {
		discard;
	}
	float turn = (TIME * motion * spin + phase) * 6.2831853;
	float base = atan(p.y, p.x);
	float a = base - turn;
	float aa = max(fwidth(r), 0.0006);
	float w = line + aa;
	float v = ring(r, 0.985, w) + ring(r, 0.92, w * 0.8) * 0.7 + ring(r, 0.62, w * 0.8) * 0.8;
	// Ticks between the outer rings; every `long_every`th reaches further in.
	float s = fract(a / 6.2831853) * ticks;
	float idx = mod(round(s), ticks);
	float is_long = 1.0 - step(0.5, mod(idx, long_every));
	float da = abs(s - round(s)) * 6.2831853 / ticks * r;
	v += smoothstep(w, w * 0.25, da) * step(mix(0.945, 0.92, is_long), r) * step(r, 0.99);
	// Runes, turning the other way a little slower (as painted).
	float gs = fract((base + turn * 0.6) / 6.2831853) * glyph_count;
	float arc = (fract(gs) - 0.5) * 6.2831853 / glyph_count * r;
	vec2 q = vec2(arc, r - 0.77) / 0.1 + 0.5;
	if (q.x > -0.2 && q.x < 1.2 && q.y > -0.2 && q.y < 1.2) {
		v += smoothstep(w / 0.1, w / 0.1 * 0.25, glyph(q, floor(gs))) * 0.95;
	}
	// A star joining the inner ring: {7/3} or a hexagram.
	if (star_points > 2.5) {
		float k = star_points > 6.5 ? 3.0 : 2.0;
		float best = 10.0;
		for (int i = 0; i < 8; i++) {
			if (float(i) >= star_points) {
				break;
			}
			float a0 = turn * 0.5 + float(i) * 6.2831853 / star_points - 1.5707963;
			float a1 = a0 + k * 6.2831853 / star_points;
			best = min(best, seg(p, vec2(cos(a0), sin(a0)) * 0.62, vec2(cos(a1), sin(a1)) * 0.62));
		}
		v += smoothstep(w, w * 0.25, best) * 0.55;
	}
	float glow = exp(-r * 3.0) * 0.04 + smoothstep(0.62, 0.0, r) * 0.015;
	ALBEDO = color * energy * (clamp(v, 0.0, 1.4) + glow);
}
