class_name DiceFx
extends RefCounted
## Dice effect pieces (Phase 6.3): trails, embers, bursts, light flashes, rings, cracks and contact shadows.
## DiceFeel decides when to use them; this class only builds them. All cosmetic.
##
## Particles are small GPU emitters with generated sprite textures (soft dot, star, rune, smoke, crack, ring,
## blob shadow). One-shots free themselves when done. `particle_scale` scales every emitter's particle count
## (DiceFeel sets it from the quality tier), and emitters opt out of the Graphics service's own particle
## scaling (metadata "gfx_ignore") so counts aren't cut twice.

const SOFT := 0
const STAR := 1
const RUNE := 2
const SMOKE := 3
const RING := 4
const CRACK := 5
const BLOB := 6

## Multiplies every particle count (quality tier). 0.25 on Low, 1.0 on Ultra.
static var particle_scale := 1.0

static var _textures: Dictionary = {}
static var _materials: Dictionary = {}
static var _hooked := false


## A trail emitter for a die (world space; the caller turns `emitting` on while the die moves fast).
## kind: sparks, embers, frost, smoke, runes ("none" or "" gives null). scale: die size relative to a d20.
static func trail(kind: String, glow: Color, scale: float) -> GPUParticles3D:
	if kind == "none" or kind.is_empty():
		return null
	var p := _emitter(48, 0.7)
	p.name = "Trail"
	p.emitting = false
	var m := _make_process(0.16 * scale)
	m.direction = Vector3.UP
	m.spread = 180.0
	var sprite := SOFT
	var col := glow
	var size := 0.07
	var additive := true
	match kind:
		"sparks":
			m.gravity = Vector3(0, -3.0, 0)
			m.initial_velocity_min = 0.3
			m.initial_velocity_max = 1.0
			col = Color(2.2, 1.5, 0.7)
			size = 0.04
			p.lifetime = 0.45
		"embers":
			m.gravity = Vector3(0, 0.9, 0)
			m.initial_velocity_min = 0.1
			m.initial_velocity_max = 0.35
			m.turbulence_enabled = true
			m.turbulence_noise_strength = 0.6
			col = Color(2.4, 0.9, 0.25)
			size = 0.055
			p.lifetime = 1.0
		"frost":
			sprite = STAR
			m.gravity = Vector3(0, -0.4, 0)
			m.initial_velocity_min = 0.1
			m.initial_velocity_max = 0.4
			m.angular_velocity_min = -90.0
			m.angular_velocity_max = 90.0
			col = Color(1.3, 1.7, 2.0)
			size = 0.075
			p.lifetime = 0.9
		"smoke":
			sprite = SMOKE
			additive = false
			m.gravity = Vector3(0, 0.35, 0)
			m.initial_velocity_min = 0.05
			m.initial_velocity_max = 0.2
			col = Color(0.55, 0.52, 0.5, 0.28)
			size = 0.26
			p.amount = 20
			p.lifetime = 1.3
		"runes":
			sprite = RUNE
			m.gravity = Vector3(0, 0.5, 0)
			m.initial_velocity_min = 0.05
			m.initial_velocity_max = 0.25
			m.angle_min = -30.0
			m.angle_max = 30.0
			col = Color(glow.r * 1.8, glow.g * 1.8, glow.b * 1.8, 1.0)
			size = 0.11
			p.amount = 18
			p.lifetime = 1.0
	m.color = col
	p.amount = _count(p.amount)
	p.process_material = m
	p.draw_pass_1 = _quad(size * scale, sprite, additive)
	return p


## A slow drift of embers that keeps going while the die rests (the DM's fire dice).
static func embers(glow: Color, scale: float, amount: int = 10, lifetime: float = 1.8) -> GPUParticles3D:
	var p := _emitter(amount, lifetime)
	p.name = "Embers"
	p.emitting = true
	p.preprocess = lifetime
	var m := _make_process(0.2 * scale)
	m.direction = Vector3.UP
	m.spread = 25.0
	m.gravity = Vector3(0, 0.55, 0)
	m.initial_velocity_min = 0.08
	m.initial_velocity_max = 0.22
	m.turbulence_enabled = true
	m.turbulence_noise_strength = 0.4
	m.turbulence_noise_scale = 3.0
	m.color = Color(glow.r * 2.6, glow.g * 2.0, glow.b * 1.6, 1.0)
	m.color_ramp = _ramp([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 0.6, 0.4, 0.6), Color(0.6, 0.2, 0.1, 0)])
	p.process_material = m
	p.draw_pass_1 = _quad(0.045 * scale, SOFT, true)
	return p


## A one-shot burst at a point: landing puffs and flourishes. Frees itself when done. Returns it (or null
## when `kind` is "none" / empty or `parent` is null).
static func burst(parent: Node, at: Vector3, kind: String, color: Color, strength: float = 1.0) -> GPUParticles3D:
	if kind == "none" or kind.is_empty() or parent == null:
		return null
	var p := _emitter(40, 0.8)
	p.one_shot = true
	p.explosiveness = 0.9
	var m := _make_process(0.1)
	m.direction = Vector3.UP
	var sprite := SOFT
	var additive := true
	var size := 0.07
	var amount := int(40 * strength)
	match kind:
		"dust", "smoke":
			sprite = SMOKE
			additive = false
			m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
			m.emission_ring_axis = Vector3.UP
			m.emission_ring_radius = 0.12 * maxf(strength, 0.4)
			m.emission_ring_inner_radius = 0.05
			m.emission_ring_height = 0.01
			m.spread = 85.0
			m.flatness = 0.6
			m.initial_velocity_min = 0.25
			m.initial_velocity_max = 0.7
			m.gravity = Vector3(0, 0.25, 0)
			m.damping_min = 2.0
			m.damping_max = 3.0
			size = 0.34 if kind == "smoke" else 0.2
			amount = int((16 if kind == "smoke" else 9) * maxf(strength, 0.5))
			p.lifetime = 1.6 if kind == "smoke" else 0.85
			color = Color(0.78, 0.72, 0.62, 0.3) if kind == "dust" else Color(0.3, 0.28, 0.32, 0.5)
		"sparks", "golden_burst", "fireworks":
			m.spread = 55.0 if kind != "sparks" else 75.0
			m.initial_velocity_min = 1.6 * strength
			m.initial_velocity_max = 4.2 * strength
			m.gravity = Vector3(0, -5.5, 0)
			m.damping_min = 0.4
			m.damping_max = 1.0
			size = 0.05
			p.lifetime = 1.0
			color = Color(color.r * 2.4, color.g * 2.2, color.b * 1.8, 1.0)
			if kind == "fireworks":
				m.hue_variation_min = -0.5
				m.hue_variation_max = 0.5
				amount = int(80 * strength)
			elif kind == "golden_burst":
				amount = int(70 * strength)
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
			size = 0.13
			amount = int(26 * strength)
			p.lifetime = 1.3
			color = Color(color.r * 1.8, color.g * 1.8, color.b * 2.0, 1.0)
		"inferno", "embers":
			m.spread = 35.0
			m.initial_velocity_min = 1.0 * strength
			m.initial_velocity_max = 2.4 * strength
			m.gravity = Vector3(0, 1.2, 0)
			m.turbulence_enabled = true
			m.turbulence_noise_strength = 1.1
			size = 0.09
			amount = int(64 * strength)
			p.lifetime = 1.3
			color = Color(2.6, 1.0, 0.3, 1.0)
			m.color_ramp = _ramp([Color(1, 1, 0.8, 1), Color(1, 0.7, 0.4, 1), Color(0.7, 0.2, 0.1, 0)])
		"crack":
			sprite = STAR
			m.spread = 25.0
			m.initial_velocity_min = 0.3
			m.initial_velocity_max = 0.8
			m.gravity = Vector3(0, -2.0, 0)
			size = 0.1
			amount = 10
			color = Color(1.1, 0.15, 0.12, 1.0)
		"fizzle":
			m.spread = 60.0
			m.initial_velocity_min = 0.3
			m.initial_velocity_max = 0.9
			m.gravity = Vector3(0, -6.0, 0)
			size = 0.035
			amount = 14
			p.lifetime = 0.55
			color = Color(0.9, 0.9, 1.1, 1.0)
		"ripple", "flash":
			m.spread = 180.0
			m.flatness = 0.85
			m.initial_velocity_min = 0.7
			m.initial_velocity_max = 1.1
			m.gravity = Vector3.ZERO
			m.damping_min = 2.0
			m.damping_max = 2.5
			size = 0.045
			amount = 22
			p.lifetime = 0.6
			color = Color(color.r * 1.8, color.g * 1.8, color.b * 1.8, 1.0)
	if m.color_ramp == null:
		m.color_ramp = _ramp([Color(1, 1, 1, 1), Color(1, 1, 1, 0.8), Color(1, 1, 1, 0)])
	m.color = color
	p.amount = _count(maxi(amount, 1))
	p.process_material = m
	p.draw_pass_1 = _quad(size, sprite, additive)
	parent.add_child(p, true)
	p.global_position = at
	p.emitting = true
	_free_after(p, p.lifetime * 1.3 + 0.2)
	return p


## A short light flash (crit glow, landing flash). Frees itself.
static func flash_light(parent: Node, at: Vector3, color: Color, energy: float, seconds: float, radius: float = 3.0) -> OmniLight3D:
	if parent == null:
		return null
	var l := OmniLight3D.new()
	l.name = "Flash"
	l.light_color = color
	l.omni_range = radius
	l.omni_attenuation = 1.6
	l.light_energy = 0.0
	l.shadow_enabled = false
	parent.add_child(l, true)
	l.global_position = at
	var t := l.create_tween()
	t.tween_property(l, "light_energy", energy, seconds * 0.12).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.tween_property(l, "light_energy", 0.0, seconds * 0.88).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	t.tween_callback(l.queue_free)
	return l


## A ring of light spreading over the felt. Frees itself.
static func ripple(parent: Node, at: Vector3, color: Color, size: float, seconds: float = 0.7) -> MeshInstance3D:
	if parent == null:
		return null
	var mi := _flat_quad(RING, Color(color.r * 1.3, color.g * 1.3, color.b * 1.3, 0.75), true)
	mi.name = "Ripple"
	parent.add_child(mi, true)
	mi.global_position = at + Vector3(0, 0.006, 0)
	mi.scale = Vector3.ONE * size * 0.35
	var mat := mi.material_override as StandardMaterial3D
	var t := mi.create_tween().set_parallel(true)
	t.tween_property(mi, "scale", Vector3.ONE * size * 2.0, seconds).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.tween_property(mat, "albedo_color:a", 0.0, seconds).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.chain().tween_callback(mi.queue_free)
	return mi


## A dark crack mark on the felt that fades (a natural 1). Frees itself.
static func crack(parent: Node, at: Vector3, size: float, seconds: float = 2.2) -> MeshInstance3D:
	if parent == null:
		return null
	var mi := _flat_quad(CRACK, Color(0.12, 0.02, 0.03, 0.0), false)
	mi.name = "Crack"
	parent.add_child(mi, true)
	mi.global_position = at + Vector3(0, 0.005, 0)
	mi.rotation.y = randf() * TAU
	mi.scale = Vector3.ONE * size
	var mat := mi.material_override as StandardMaterial3D
	var t := mi.create_tween()
	t.tween_property(mat, "albedo_color:a", 0.85, 0.12)
	t.tween_interval(seconds * 0.5)
	t.tween_property(mat, "albedo_color:a", 0.0, seconds * 0.5)
	t.tween_callback(mi.queue_free)
	return mi


## A soft blob shadow lying on the felt (the caller moves it under its die and sets its alpha).
static func contact_shadow() -> MeshInstance3D:
	var mi := _flat_quad(BLOB, Color(0.05, 0.04, 0.08, 0.5), false)
	mi.name = "ContactShadow"
	return mi


## How many particles an emitter gets at the current quality.
static func scaled(amount: int) -> int:
	return _count(amount)


static func _count(amount: int) -> int:
	return maxi(1, int(round(amount * clampf(particle_scale, 0.05, 1.0))))


static func _emitter(amount: int, lifetime: float) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.set_meta(&"gfx_ignore", true)
	p.local_coords = false
	p.amount = maxi(amount, 1)
	p.lifetime = lifetime
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-3, -1, -3), Vector3(6, 5, 6))
	return p


static func _make_process(radius: float) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = maxf(radius, 0.01)
	m.scale_min = 0.6
	m.scale_max = 1.2
	m.scale_curve = _fade_curve()
	return m


static func _free_after(n: Node, seconds: float) -> void:
	var t := n.create_tween()
	t.tween_interval(seconds)
	t.tween_callback(n.queue_free)


static func _quad(size: float, sprite: int, additive: bool) -> QuadMesh:
	var q := QuadMesh.new()
	q.size = Vector2.ONE * maxf(size, 0.005)
	q.material = _sprite_material(sprite, additive)
	return q


## Shared billboard materials, one per sprite and blend.
static func _sprite_material(sprite: int, additive: bool) -> StandardMaterial3D:
	var key := "%d_%s" % [sprite, additive]
	if _materials.has(key):
		return _materials[key]
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if additive else BaseMaterial3D.BLEND_MODE_MIX
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = _texture(sprite)
	m.disable_receive_shadows = true
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_materials[key] = m
	_hook_exit()
	return m


## A flat quad lying on the floor (rings, cracks, shadows) with its own material (its alpha gets tweened).
static func _flat_quad(sprite: int, color: Color, additive: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE
	mi.mesh = plane
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if additive else BaseMaterial3D.BLEND_MODE_MIX
	m.albedo_texture = _texture(sprite)
	m.albedo_color = color
	m.disable_receive_shadows = true
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	m.render_priority = -1
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


static func _fade_curve() -> CurveTexture:
	var c := Curve.new()
	c.add_point(Vector2(0.0, 0.3))
	c.add_point(Vector2(0.15, 1.0))
	c.add_point(Vector2(1.0, 0.0))
	var t := CurveTexture.new()
	t.curve = c
	return t


static func _ramp(colors: Array[Color]) -> GradientTexture1D:
	var g := Gradient.new()
	var offsets := PackedFloat32Array()
	var cols := PackedColorArray()
	for i in range(colors.size()):
		offsets.append(float(i) / maxf(colors.size() - 1, 1))
		cols.append(colors[i])
	g.offsets = offsets
	g.colors = cols
	var t := GradientTexture1D.new()
	t.gradient = g
	return t


## Sprite textures drawn once: soft dot, four-point star, rune marks, smoke puff, ring, crack, blob shadow.
static func _texture(which: int) -> Texture2D:
	if _textures.has(which):
		return _textures[which]
	var n := 128 if which == CRACK or which == RING else 64
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7 + which
	var strokes: Array[PackedVector2Array] = []
	if which == RUNE:
		# A stave with two rising branches, like an old runic letter.
		strokes.append(PackedVector2Array([Vector2(0.42, 0.16), Vector2(0.42, 0.86)]))
		strokes.append(PackedVector2Array([Vector2(0.42, 0.36), Vector2(0.68, 0.18)]))
		strokes.append(PackedVector2Array([Vector2(0.42, 0.56), Vector2(0.68, 0.38)]))
	elif which == CRACK:
		for arm in range(7):
			var ang := TAU * arm / 7.0 + rng.randf_range(-0.3, 0.3)
			var p := Vector2(0.5, 0.5)
			var length := rng.randf_range(0.25, 0.45)
			var steps := 5
			for s in range(steps):
				ang += rng.randf_range(-0.5, 0.5)
				var q := p + Vector2(cos(ang), sin(ang)) * length / steps
				strokes.append(PackedVector2Array([p, q]))
				p = q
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
					a = clampf(1.0 - d, 0.0, 1.0) * (clampf(1.0 - q.x * 6.0, 0.0, 1.0) + clampf(1.0 - q.y * 6.0, 0.0, 1.0)) + pow(clampf(1.0 - d * 2.5, 0.0, 1.0), 2.0)
				SMOKE:
					a = pow(clampf(1.0 - d, 0.0, 1.0), 1.5) * 0.8
				RUNE, CRACK:
					var width := 22.0 if which == RUNE else 70.0
					for s: PackedVector2Array in strokes:
						var ab := s[1] - s[0]
						var t := clampf((p - s[0]).dot(ab) / maxf(ab.length_squared(), 1e-6), 0.0, 1.0)
						var dist := p.distance_to(s[0] + ab * t)
						var taper := 1.0 if which == RUNE else clampf(1.2 - p.distance_to(Vector2(0.5, 0.5)) * 2.2, 0.15, 1.0)
						a = maxf(a, clampf(1.0 - dist * width / taper, 0.0, 1.0))
					if which == RUNE:
						a = maxf(a, pow(clampf(1.0 - d, 0.0, 1.0), 3.0) * 0.35)
				RING:
					# A crisp rim with a faint glow inside it.
					a = clampf(1.0 - absf(d - 0.82) * 22.0, 0.0, 1.0) + clampf(1.0 - absf(d - 0.8) * 6.0, 0.0, 1.0) * 0.25 * float(d < 0.82)
				BLOB:
					a = pow(clampf(1.0 - d, 0.0, 1.0), 1.6)
			img.set_pixel(x, y, Color(1, 1, 1, clampf(a, 0.0, 1.0)))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_textures[which] = tex
	_hook_exit()
	return tex


static func _hook_exit() -> void:
	if _hooked:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return
	_hooked = true
	tree.root.tree_exiting.connect(func() -> void:
		_textures.clear()
		_materials.clear()
		_hooked = false)
