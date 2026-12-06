class_name MenuBackdrop
extends Control
## The main menu's night scene, drawn in code: a starry sky, a keep on a far ridge with a lit window,
## layered hills, drifting mist, a slowly turning arcane circle behind a lantern's glow, and embers
## rising. With reduced motion everything holds still. Purely decorative: it never takes the mouse.

const STAR_COUNT := 170
const SEED := 1974  # the year of the first edition; any constant works, it just keeps the sky the same

var glow_center := Vector2(0.7, 0.58)  # the lantern, as a fraction of the size
var _stars: Array[Vector4] = []  # x, y (fractions), size, twinkle phase
var _ridge_far := PackedFloat32Array()
var _ridge_near := PackedFloat32Array()
var _glow: GradientTexture2D
var _mist: GradientTexture2D
var _vignette: GradientTexture2D
var _noise := FastNoiseLite.new()
var _time := 0.0
var _flicker := 1.0
var _embers: GPUParticles2D


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	for i in range(STAR_COUNT):
		var y := pow(rng.randf(), 1.6) * 0.72  # denser toward the top
		_stars.append(Vector4(rng.randf(), y, rng.randf_range(0.6, 1.9) * (1.6 if rng.randf() < 0.05 else 1.0), rng.randf() * TAU))
	_noise.seed = SEED
	_noise.frequency = 0.9
	_ridge_far = _ridge(rng, 64, 0.68, 0.06)
	_ridge_near = _ridge(rng, 48, 0.8, 0.07)
	_glow = _radial(PackedColorArray([Color(UiTokens.ACCENT, 0.34), Color(0.85, 0.45, 0.18, 0.1), Color(0, 0, 0, 0)]), PackedFloat32Array([0.0, 0.42, 1.0]))
	_mist = _radial(PackedColorArray([Color(0.55, 0.5, 0.7, 0.13), Color(0.5, 0.45, 0.65, 0.05), Color(0, 0, 0, 0)]), PackedFloat32Array([0.0, 0.5, 1.0]))
	_vignette = _radial(PackedColorArray([Color(0, 0, 0, 0), Color(0, 0, 0, 0.18), Color(0, 0, 0, 0.75)]), PackedFloat32Array([0.0, 0.62, 1.0]))
	_embers = _make_embers()
	add_child(_embers)
	resized.connect(_layout)


func _ready() -> void:
	_apply_motion()
	Settings.changed.connect(_on_setting_changed)
	_layout()


func _process(delta: float) -> void:
	_time += delta
	_flicker = 0.88 + 0.12 * _noise.get_noise_1d(_time * 3.0)
	queue_redraw()


func _draw() -> void:
	var s := size
	if s.x <= 0.0 or s.y <= 0.0:
		return
	# Sky: deep night at the top, a plum haze near the horizon.
	var top := Color("07070d")
	var horizon := Color("2a1a2e")
	draw_polygon(PackedVector2Array([Vector2.ZERO, Vector2(s.x, 0), s, Vector2(0, s.y)]), PackedColorArray([top, top, horizon, horizon]))
	# Stars, twinkling.
	for st in _stars:
		var tw := 0.55 + 0.45 * sin(_time * (0.8 + st.z) + st.w)
		draw_circle(Vector2(st.x * s.x, st.y * s.y), st.z * 0.75, Color(0.95, 0.92, 1.0, 0.25 + 0.6 * tw), true, -1.0, true)
	# The lantern's glow and the arcane circle behind it.
	var c := Vector2(s.x * glow_center.x, s.y * glow_center.y)
	var r := maxf(s.x, s.y) * 0.6 * (0.97 + 0.03 * _flicker)
	draw_texture_rect(_glow, Rect2(c - Vector2(r, r), Vector2(r, r) * 2.0), false, Color(1, 1, 1, _flicker))
	Ornaments.rune_circle(self, c, s.y * 0.36, Color(UiTokens.GOLD, 0.13), _time * 0.025)
	Ornaments.rune_circle(self, c, s.y * 0.2, Color(UiTokens.GOLD, 0.08), -_time * 0.04)
	# The far ridge with a keep on it, then the near hills.
	_draw_ridge(_ridge_far, Color("1a1222"), s)
	_draw_keep(Vector2(s.x * 0.86, s.y * _ridge_at(_ridge_far, 0.86) + s.y * 0.01), s.y * 0.0002, s)
	_draw_mist(s, 0.74, 0.0)
	_draw_ridge(_ridge_near, Color("110c16"), s)
	_draw_mist(s, 0.9, 0.5)
	draw_texture_rect(_vignette, Rect2(Vector2(-s.x * 0.15, -s.y * 0.15), s * 1.3), false)


## The ridge's height (fraction of the screen) at `x_frac` across, so the keep stands on the hill.
static func _ridge_at(heights: PackedFloat32Array, x_frac: float) -> float:
	var f := x_frac * (heights.size() - 1)
	var i := clampi(int(f), 0, heights.size() - 2)
	return minf(heights[i], heights[i + 1])


func _draw_ridge(heights: PackedFloat32Array, color: Color, s: Vector2) -> void:
	var pts := PackedVector2Array()
	pts.append(Vector2(0, s.y))
	for i in range(heights.size()):
		pts.append(Vector2(s.x * i / float(heights.size() - 1), s.y * heights[i]))
	pts.append(s)
	draw_colored_polygon(pts, color)


## A small keep on the far ridge: a tower, a hall and crenellations, one window lit by the same flicker.
func _draw_keep(base: Vector2, k: float, _s: Vector2) -> void:
	var u := 100.0 * k  # one unit of the drawing, in pixels
	var dark := Color("1a1222")
	var hall := Rect2(base + Vector2(-1.6 * u, -1.4 * u), Vector2(3.2 * u, 1.6 * u))
	var tower := Rect2(base + Vector2(-0.5 * u, -3.4 * u), Vector2(1.0 * u, 3.4 * u))
	var turret := Rect2(base + Vector2(1.2 * u, -2.2 * u), Vector2(0.6 * u, 2.2 * u))
	for rect: Rect2 in [hall, tower, turret]:
		draw_rect(rect, dark)
		var teeth := maxi(2, int(rect.size.x / (0.25 * u)))
		var w := rect.size.x / (teeth * 2 - 1)
		for i in range(teeth):
			draw_rect(Rect2(rect.position + Vector2(i * 2 * w, -0.22 * u), Vector2(w, 0.23 * u)), dark)
	# A pennant on the tower.
	var pole := tower.position + Vector2(tower.size.x * 0.5, -0.22 * u)
	draw_line(pole, pole + Vector2(0, -0.9 * u), dark, maxf(1.0, 0.06 * u))
	var wave := 0.08 * u * sin(_time * 2.4)
	draw_colored_polygon(PackedVector2Array([pole + Vector2(0, -0.9 * u), pole + Vector2(0.7 * u, -0.75 * u + wave), pole + Vector2(0, -0.6 * u)]), dark)
	# Lit windows.
	var lit := Color(1.0, 0.72, 0.36, 0.55 + 0.35 * _flicker)
	draw_rect(Rect2(tower.position + Vector2(0.38 * u, 0.9 * u), Vector2(0.24 * u, 0.36 * u)), lit)
	draw_rect(Rect2(hall.position + Vector2(2.3 * u, 0.6 * u), Vector2(0.2 * u, 0.28 * u)), Color(lit, lit.a * 0.7))


func _draw_mist(s: Vector2, y_frac: float, phase: float) -> void:
	for i in range(3):
		var drift := fmod(_time * 0.012 + phase + i * 0.37, 1.4) - 0.2
		var w := s.x * 0.7
		var h := s.y * 0.16
		var at := Vector2(drift * s.x - w * 0.5, s.y * y_frac - h * 0.5 + i * s.y * 0.02)
		draw_texture_rect(_mist, Rect2(at, Vector2(w, h)), false)


func _layout() -> void:
	if _embers == null:
		return
	_embers.position = Vector2(size.x * glow_center.x, size.y * 1.02)
	(_embers.process_material as ParticleProcessMaterial).emission_box_extents = Vector3(size.x * 0.4, 8, 0)
	# GPU particles are culled by this rect (local to the emitter): it must cover the whole screen they rise through.
	_embers.visibility_rect = Rect2(-size.x, -size.y * 1.1, size.x * 2.0, size.y * 1.2)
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


static func _ridge(rng: RandomNumberGenerator, points: int, base: float, roughness: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var n := FastNoiseLite.new()
	n.seed = rng.randi()
	n.frequency = 0.08
	n.fractal_octaves = 4
	for i in range(points):
		out.append(base + n.get_noise_1d(float(i)) * roughness * 2.0)
	return out


## GPU particles, not CPUParticles2D: in Godot 4.7.2 a CPUParticles2D (a 2D MultiMesh) stops drawing, with
## a "uniform_set is null" error every frame, as soon as any viewport uses FSR 2 or TAA. GPUParticles2D is
## unaffected, and Graphics scales its amount with base quality like every other particle effect.
func _make_embers() -> GPUParticles2D:
	var m := ParticleProcessMaterial.new()
	m.particle_flag_disable_z = true
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	m.emission_box_extents = Vector3(200, 8, 0)
	m.direction = Vector3(0, -1, 0)
	m.spread = 18.0
	m.gravity = Vector3(0, -6, 0)
	m.initial_velocity_min = 22.0
	m.initial_velocity_max = 55.0
	m.angular_velocity_min = -40.0
	m.angular_velocity_max = 40.0
	m.scale_min = 1.2
	m.scale_max = 3.2
	m.color = Color(1.0, 0.72, 0.38)
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 0.8, 0.5, 0.0))
	fade.set_color(1, Color(1, 0.5, 0.2, 0.0))
	fade.add_point(0.15, Color(1, 0.78, 0.45, 0.75))
	fade.add_point(0.7, Color(1, 0.55, 0.25, 0.35))
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	m.color_ramp = ramp
	var p := GPUParticles2D.new()
	p.process_material = m
	p.amount = 54
	p.lifetime = 9.0
	p.preprocess = 9.0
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
