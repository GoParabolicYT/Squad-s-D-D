class_name Backdrop
extends Control
## The main menu's backdrop, drawn in code: night sky, a warm lantern glow that flickers slightly,
## embers drifting up, and the faint rings of a round table. With reduced motion it holds still.
## Purely decorative: it never takes the mouse.

var glow_center := Vector2(0.72, 0.62)  # where the lantern sits, as a fraction of the size
var _glow: GradientTexture2D
var _vignette: GradientTexture2D
var _noise := FastNoiseLite.new()
var _time := 0.0
var _flicker := 1.0
var _embers: CPUParticles2D


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_glow = _radial(PackedColorArray([Color(UiTokens.ACCENT, 0.30), Color(0.85, 0.45, 0.18, 0.10), Color(0, 0, 0, 0)]), PackedFloat32Array([0.0, 0.45, 1.0]))
	_vignette = _radial(PackedColorArray([Color(0, 0, 0, 0), Color(0, 0, 0, 0.15), Color(0, 0, 0, 0.7)]), PackedFloat32Array([0.0, 0.6, 1.0]))
	_noise.frequency = 0.9
	_embers = _make_embers()
	add_child(_embers)
	resized.connect(_layout)


func _ready() -> void:
	_apply_motion()
	Settings.changed.connect(_on_setting_changed)
	_layout()


func _process(delta: float) -> void:
	_time += delta
	_flicker = 0.9 + 0.1 * _noise.get_noise_1d(_time * 3.0)
	queue_redraw()


func _draw() -> void:
	var s := size
	# Sky: a gentle vertical gradient.
	var top := UiTokens.NIGHT
	var bottom := UiTokens.BG.lerp(Color("1d1622"), 0.6)
	draw_polygon(PackedVector2Array([Vector2.ZERO, Vector2(s.x, 0), s, Vector2(0, s.y)]), PackedColorArray([top, top, bottom, bottom]))
	# The lantern's light.
	var c := Vector2(s.x * glow_center.x, s.y * glow_center.y)
	var r := maxf(s.x, s.y) * 0.62 * (0.97 + 0.03 * _flicker)
	draw_texture_rect(_glow, Rect2(c - Vector2(r, r), Vector2(r, r) * 2.0), false, Color(1, 1, 1, _flicker))
	# The table: faint concentric rings around the light, like the edge of a round table seen from above.
	var ring := Color(UiTokens.ACCENT, 0.07)
	for i in range(5):
		var radius := s.y * (0.22 + 0.13 * i)
		draw_arc(c, radius, PI * 0.9, PI * 2.1, 96, Color(ring, ring.a * (1.0 - i * 0.16)), 1.5, true)
	# Darker edges keep the eye in the middle.
	draw_texture_rect(_vignette, Rect2(Vector2(-s.x * 0.15, -s.y * 0.15), s * 1.3), false)


func _layout() -> void:
	if _embers == null:
		return
	_embers.position = Vector2(size.x * glow_center.x, size.y * 1.02)
	_embers.emission_rect_extents = Vector2(size.x * 0.45, 8)
	queue_redraw()


func _on_setting_changed(key: String, _value: Variant) -> void:
	if key == "access/reduce_motion":
		_apply_motion()


func _apply_motion() -> void:
	var still := UiTokens.reduce_motion()
	set_process(not still)
	_embers.emitting = not still
	_embers.visible = not still
	_flicker = 1.0
	queue_redraw()


func _make_embers() -> CPUParticles2D:
	var p := CPUParticles2D.new()
	p.amount = 46
	p.lifetime = 9.0
	p.preprocess = 9.0
	p.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	p.direction = Vector2(0, -1)
	p.spread = 18.0
	p.gravity = Vector2(0, -6)
	p.initial_velocity_min = 22.0
	p.initial_velocity_max = 55.0
	p.angular_velocity_min = -40.0
	p.angular_velocity_max = 40.0
	p.scale_amount_min = 1.2
	p.scale_amount_max = 3.2
	p.color = Color(1.0, 0.72, 0.38)
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 0.8, 0.5, 0.0))
	fade.set_color(1, Color(1, 0.5, 0.2, 0.0))
	fade.add_point(0.15, Color(1, 0.78, 0.45, 0.75))
	fade.add_point(0.7, Color(1, 0.55, 0.25, 0.35))
	p.color_ramp = fade
	p.local_coords = false
	return p


static func _radial(colors: PackedColorArray, offsets: PackedFloat32Array) -> GradientTexture2D:
	var g := Gradient.new()
	g.colors = colors
	g.offsets = offsets
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	t.width = 256
	t.height = 256
	return t
