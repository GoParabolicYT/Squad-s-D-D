class_name DiceFx
extends RefCounted
## Dice effects (Phase 6.3): roll trails, landing puffs, crit and fumble flourishes. Particles are small GPU
## emitters with generated sprite textures; lights are short tweened flashes. All cosmetic.

const SOFT := 0
const STAR := 1
const RUNE := 2
const SMOKE := 3

static var _textures: Dictionary = {}
static var _hooked := false


## A trail emitter for a die (emits in world space; the tray turns it on while the die moves fast).
static func trail(kind: String, glow: Color, scale: float) -> GPUParticles3D:
	if kind == "none" or kind.is_empty():
		return null
	var p := GPUParticles3D.new()
	p.name = "Trail"
	p.local_coords = false
	p.emitting = false
	p.amount = 48
	p.lifetime = 0.7
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = 0.18 * scale
	m.direction = Vector3.UP
	m.spread = 180.0
	m.scale_min = 0.5
	m.scale_max = 1.0
	m.scale_curve = _fade_curve()
	var sprite := SOFT
	var col := glow
	var size := 0.07
	var additive := true
	match kind:
		"sparks":
			m.gravity = Vector3(0, -3.0, 0)
			m.initial_velocity_min = 0.4
			m.initial_velocity_max = 1.2
			col = Color(1.0, 0.78, 0.38)
			size = 0.045
			p.lifetime = 0.45
		"embers":
			m.gravity = Vector3(0, 0.9, 0)
			m.initial_velocity_min = 0.1
			m.initial_velocity_max = 0.35
			m.turbulence_enabled = true
			m.turbulence_noise_strength = 0.6
			col = Color(1.0, 0.45, 0.12)
			size = 0.06
			p.lifetime = 1.1
		"frost":
			sprite = STAR
			m.gravity = Vector3(0, -0.4, 0)
			m.initial_velocity_min = 0.1
			m.initial_velocity_max = 0.4
			m.angular_velocity_min = -90.0
			m.angular_velocity_max = 90.0
			col = Color(0.75, 0.92, 1.0)
			size = 0.08
			p.lifetime = 0.9
		"smoke":
			sprite = SMOKE
			additive = false
			m.gravity = Vector3(0, 0.35, 0)
			m.initial_velocity_min = 0.05
			m.initial_velocity_max = 0.2
			col = Color(0.55, 0.52, 0.5, 0.35)
			size = 0.28
			p.amount = 24
			p.lifetime = 1.4
		"runes":
			sprite = RUNE
			m.gravity = Vector3(0, 0.5, 0)
			m.initial_velocity_min = 0.05
			m.initial_velocity_max = 0.25
			m.angle_min = -30.0
			m.angle_max = 30.0
			size = 0.12
			p.amount = 20
			p.lifetime = 1.0
	m.color = col
	p.process_material = m
	p.draw_pass_1 = _quad(size * scale, sprite, additive)
	return p


## A one-shot burst at a point: landing puffs and flourishes. Frees itself when done.
static func burst(parent: Node, at: Vector3, kind: String, color: Color, strength: float = 1.0) -> void:
	if kind == "none" or kind.is_empty() or parent == null:
		return
	var p := GPUParticles3D.new()
	p.one_shot = true
	p.explosiveness = 0.92
	p.local_coords = false
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = 0.12
	m.direction = Vector3.UP
	m.scale_curve = _fade_curve()
	m.scale_min = 0.6
	m.scale_max = 1.2
	var sprite := SOFT
	var additive := true
	var size := 0.08
	p.amount = int(40 * strength)
	p.lifetime = 0.8
	match kind:
		"dust", "smoke":
			sprite = SMOKE
			additive = false
			m.spread = 80.0
			m.initial_velocity_min = 0.3
			m.initial_velocity_max = 0.9
			m.gravity = Vector3(0, 0.3, 0)
			m.damping_min = 2.0
			m.damping_max = 3.0
			size = 0.35 if kind == "smoke" else 0.22
			p.amount = int((18 if kind == "smoke" else 10) * strength)
			p.lifetime = 1.6 if kind == "smoke" else 0.9
			color = Color(0.75, 0.7, 0.62, 0.35) if kind == "dust" else Color(0.32, 0.3, 0.33, 0.55)
		"sparks", "golden_burst", "fireworks":
			m.spread = 75.0
			m.initial_velocity_min = 1.5 * strength
			m.initial_velocity_max = 4.0 * strength
			m.gravity = Vector3(0, -5.0, 0)
			size = 0.06
			p.lifetime = 0.9
			if kind == "fireworks":
				m.hue_variation_min = -0.5
				m.hue_variation_max = 0.5
				p.amount = int(90 * strength)
		"arcane_nova", "runes":
			sprite = RUNE
			m.spread = 180.0
			m.initial_velocity_min = 0.6 * strength
			m.initial_velocity_max = 1.6 * strength
			m.gravity = Vector3(0, 0.8, 0)
			m.damping_min = 1.0
			m.damping_max = 2.0
			m.angular_velocity_min = -120.0
			m.angular_velocity_max = 120.0
			size = 0.14
			p.amount = int(28 * strength)
			p.lifetime = 1.3
		"inferno", "embers":
			m.spread = 40.0
			m.initial_velocity_min = 1.0 * strength
			m.initial_velocity_max = 2.6 * strength
			m.gravity = Vector3(0, 1.2, 0)
			m.turbulence_enabled = true
			m.turbulence_noise_strength = 1.2
			size = 0.1
			p.amount = int(70 * strength)
			p.lifetime = 1.2
		"crack":
			sprite = STAR
			m.spread = 20.0
			m.initial_velocity_min = 0.2
			m.initial_velocity_max = 0.6
			m.gravity = Vector3(0, -1.0, 0)
			size = 0.12
			p.amount = 10
			color = Color(0.7, 0.1, 0.12)
		"fizzle":
			m.spread = 60.0
			m.initial_velocity_min = 0.3
			m.initial_velocity_max = 0.9
			m.gravity = Vector3(0, -6.0, 0)
			size = 0.04
			p.amount = 12
			p.lifetime = 0.6
			color = Color(0.6, 0.6, 0.7)
		"ripple", "flash":
			m.spread = 180.0
			m.initial_velocity_min = 0.8
			m.initial_velocity_max = 1.2
			m.gravity = Vector3.ZERO
			m.damping_min = 2.0
			m.damping_max = 2.5
			size = 0.05
			p.amount = 24
			p.lifetime = 0.6
	m.color = color
	p.process_material = m
	p.draw_pass_1 = _quad(size, sprite, additive)
	parent.add_child(p)
	p.global_position = at
	p.emitting = true
	p.finished.connect(p.queue_free)


## A short light flash (crit glow, landing flash). Frees itself.
static func flash_light(parent: Node, at: Vector3, color: Color, energy: float, seconds: float, radius: float = 3.0) -> void:
	if parent == null:
		return
	var l := OmniLight3D.new()
	l.light_color = color
	l.omni_range = radius
	l.light_energy = 0.0
	l.shadow_enabled = false
	parent.add_child(l)
	l.global_position = at
	var t := l.create_tween()
	t.tween_property(l, "light_energy", energy, seconds * 0.15).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.tween_property(l, "light_energy", 0.0, seconds * 0.85).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	t.tween_callback(l.queue_free)


## A ring of light spreading over the felt.
static func ripple(parent: Node, at: Vector3, color: Color, size: float) -> void:
	if parent == null:
		return
	var mi := MeshInstance3D.new()
	var q := PlaneMesh.new()
	q.size = Vector2.ONE
	mi.mesh = q
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.albedo_texture = _texture(STAR + 10)
	m.albedo_color = color
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	mi.global_position = at + Vector3(0, 0.01, 0)
	mi.scale = Vector3.ONE * size * 0.2
	var t := mi.create_tween().set_parallel(true)
	t.tween_property(mi, "scale", Vector3.ONE * size * 2.2, 0.7).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.tween_property(m, "albedo_color:a", 0.0, 0.7)
	t.chain().tween_callback(mi.queue_free)


static func _quad(size: float, sprite: int, additive: bool) -> QuadMesh:
	var q := QuadMesh.new()
	q.size = Vector2.ONE * size
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if additive else BaseMaterial3D.BLEND_MODE_MIX
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = _texture(sprite)
	m.disable_receive_shadows = true
	q.material = m
	return q


static func _fade_curve() -> CurveTexture:
	var c := Curve.new()
	c.add_point(Vector2(0.0, 0.3))
	c.add_point(Vector2(0.15, 1.0))
	c.add_point(Vector2(1.0, 0.0))
	var t := CurveTexture.new()
	t.curve = c
	return t


## Sprite textures drawn once: a soft dot, a four-point star, rune marks, a smoke puff, a ring.
static func _texture(which: int) -> Texture2D:
	if _textures.has(which):
		return _textures[which]
	var n := 64
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var strokes: Array[PackedVector2Array] = []
	if which == RUNE:
		for s in range(3):
			var a := Vector2(rng.randf_range(0.25, 0.75), rng.randf_range(0.15, 0.3))
			var b := Vector2(rng.randf_range(0.25, 0.75), rng.randf_range(0.7, 0.85))
			strokes.append(PackedVector2Array([a, b]))
		strokes.append(PackedVector2Array([Vector2(0.3, 0.5), Vector2(0.7, 0.4)]))
	for y in range(n):
		for x in range(n):
			var p := (Vector2(x, y) + Vector2(0.5, 0.5)) / n
			var d := p.distance_to(Vector2(0.5, 0.5)) * 2.0
			var a := 0.0
			match which:
				SOFT:
					a = pow(clampf(1.0 - d, 0.0, 1.0), 2.2)
				STAR:
					var q := (p - Vector2(0.5, 0.5)).abs() * 2.0
					a = clampf(1.0 - d, 0.0, 1.0) * (pow(clampf(1.0 - q.x * 6.0, 0.0, 1.0), 1.0) + pow(clampf(1.0 - q.y * 6.0, 0.0, 1.0), 1.0)) + pow(clampf(1.0 - d * 2.5, 0.0, 1.0), 2.0)
				SMOKE:
					a = pow(clampf(1.0 - d, 0.0, 1.0), 1.5) * 0.8
				RUNE:
					for s: PackedVector2Array in strokes:
						var ab := s[1] - s[0]
						var t := clampf((p - s[0]).dot(ab) / ab.length_squared(), 0.0, 1.0)
						var dist := p.distance_to(s[0] + ab * t)
						a = maxf(a, clampf(1.0 - dist * 22.0, 0.0, 1.0))
					a = maxf(a, pow(clampf(1.0 - d, 0.0, 1.0), 3.0) * 0.35)
				_:
					a = clampf(1.0 - absf(d - 0.8) * 8.0, 0.0, 1.0) * float(d < 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, clampf(a, 0.0, 1.0)))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_textures[which] = tex
	if not _hooked:
		var tree := Engine.get_main_loop() as SceneTree
		if tree != null and tree.root != null:
			_hooked = true
			tree.root.tree_exiting.connect(func() -> void:
				_textures.clear()
				_hooked = false)
	return tex
