class_name SheetBackdrop
extends ColorRect
## The sheets' backdrop: dark tooled leather, warmed from above as if by a candle on the table, darker at the
## edges (vignette), with a faint paper grain so the flat colour never looks digital. One small shader, no
## textures, crisp at any resolution. The candle breathes very slowly; reduced motion holds it still, and
## high contrast turns the whole thing into a plain dark ground.

const SHADER := """
shader_type canvas_item;
uniform vec4 top_color : source_color = vec4(0.11, 0.08, 0.10, 1.0);
uniform vec4 bottom_color : source_color = vec4(0.06, 0.05, 0.07, 1.0);
uniform vec4 glow_color : source_color = vec4(0.95, 0.62, 0.30, 1.0);
uniform float glow_strength = 0.13;
uniform vec2 glow_center = vec2(0.5, -0.08);
uniform float glow_radius = 0.95;
uniform float vignette = 0.5;
uniform float grain = 0.03;
uniform float fibre = 0.025;
uniform float flicker = 0.0;
uniform vec2 px_size = vec2(1600.0, 900.0);

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash(i);
	float b = hash(i + vec2(1.0, 0.0));
	float c = hash(i + vec2(0.0, 1.0));
	float d = hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

void fragment() {
	vec2 uv = UV;
	float aspect = px_size.x / max(px_size.y, 1.0);
	vec3 col = mix(top_color.rgb, bottom_color.rgb, smoothstep(0.0, 1.0, uv.y));
	vec2 d = (uv - glow_center) * vec2(aspect * 0.75, 1.0);
	float g = clamp(1.0 - length(d) / glow_radius, 0.0, 1.0);
	col += glow_color.rgb * glow_strength * g * g * (1.0 + flicker);
	vec2 v = (uv - 0.5) * vec2(aspect * 0.62, 1.0);
	float vig = smoothstep(0.32, 1.0, length(v));
	col *= 1.0 - vignette * vig;
	vec2 px = uv * px_size;
	// Paper: long soft fibres (stretched value noise) and a fine grain, both static.
	float fib = vnoise(px * vec2(0.012, 0.09)) * 0.6 + vnoise(px * vec2(0.05, 0.3)) * 0.4;
	col += (fib - 0.5) * fibre;
	col += (hash(floor(px)) - 0.5) * grain;
	COLOR = vec4(max(col, vec3(0.0)), 1.0);
}
"""

var _mat: ShaderMaterial
var _t := 0.0


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	color = Color.WHITE
	var shader := Shader.new()
	shader.code = SHADER
	_mat = ShaderMaterial.new()
	_mat.shader = shader
	resized.connect(_on_resized)
	apply_settings()


func _ready() -> void:
	if Settings.has_signal(&"changed") and not Settings.changed.is_connected(_on_setting):
		Settings.changed.connect(_on_setting)


func _exit_tree() -> void:
	if Settings.changed.is_connected(_on_setting):
		Settings.changed.disconnect(_on_setting)


func _on_setting(key: String, _value: Variant) -> void:
	if key.begins_with("access/"):
		apply_settings()


## High contrast: a flat, very dark ground (no glow, grain or vignette). Otherwise the shader.
func apply_settings() -> void:
	if SheetStyle.high_contrast():
		material = null
		color = UiTokens.palette(true)["bg"]
		set_process(false)
		return
	color = Color.WHITE
	material = _mat
	_mat.set_shader_parameter(&"flicker", 0.0)
	set_process(not SheetFx.reduced())


func _on_resized() -> void:
	_mat.set_shader_parameter(&"px_size", size)


## The candle: a slow, irregular swell of a few percent.
func _process(delta: float) -> void:
	if SheetFx.reduced():
		_mat.set_shader_parameter(&"flicker", 0.0)
		set_process(false)
		return
	_t += delta
	var f := sin(_t * 0.9) * 0.05 + sin(_t * 2.3 + 1.7) * 0.025 + sin(_t * 5.1) * 0.012
	_mat.set_shader_parameter(&"flicker", f)
