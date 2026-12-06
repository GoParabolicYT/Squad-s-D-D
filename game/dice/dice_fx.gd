class_name DiceFx
extends RefCounted
## Dice effect pieces (Phase 6.3): trails, embers, bursts, light flashes, rings, cracks, contact shadows,
## caustics under clear dice, and each die type's "number hit" as it comes to rest (number_hit). DiceFeel decides
## when to use them; this class only builds them. All cosmetic.
##
## Particles are GPU emitters with generated sprite textures (soft dot, star, rune, smoke, crack, ring, blob
## shadow, shockwave, half ring, starburst) or small meshes (crystal shards, ribbon streaks). One-shots free
## themselves when done. `particle_scale` scales every emitter's particle count
## (DiceFeel sets it from the quality tier), and emitters opt out of the Graphics service's own particle
## scaling (metadata "gfx_ignore") so counts aren't cut twice.

const SOFT := 0
const STAR := 1
const RUNE := 2
const SMOKE := 3
const RING := 4
const CRACK := 5
const BLOB := 6
const SHOCK := 7
const HALF := 8
const BURST := 9
const SLASH := 10
const SHIELD := 11
const GOLD := Color(1.0, 0.78, 0.32)
const FUMBLE_RED := Color(0.78, 0.14, 0.1)
const SHADOW_SHADER := preload("res://game/dice/shaders/dice_fx_shadow.gdshader")
const CAUSTIC_SHADER := preload("res://game/dice/shaders/dice_fx_caustic.gdshader")

## Multiplies every particle count (quality tier). 0.25 on Low, 1.0 on Ultra.
static var particle_scale := 1.0
## Reduced flashes (accessibility): glints and starbursts are dimmer and smaller.
static var soft_flashes := false

static var _textures: Dictionary = {}
static var _materials: Dictionary = {}
static var _hooked := false
## The last materials made, kept alive: Godot frees a material shader once no material uses it, so without
## these every batch of effects would compile the same shaders again (a 100 ms hitch, cold or warm).
static var _held: Array[Material] = []
const HELD_MAX := 160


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
	if soft_flashes:
		energy *= 0.35
	var l := OmniLight3D.new()
	l.name = "Flash"
	l.light_color = color
	l.omni_range = radius
	l.omni_attenuation = 1.6
	l.light_energy = 0.0
	l.shadow_enabled = false
	l.light_volumetric_fog_energy = 0.2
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


## A soft shadow lying on the felt that multiplies it by `tint` (the caller moves it under its die and sets the
## "strength" shader parameter). Dark and neutral for opaque dice, light and coloured for clear ones.
static func contact_shadow(tint: Color = Color(0.1, 0.09, 0.12), strength: float = 0.5) -> MeshInstance3D:
	var mi := _shader_quad(SHADOW_SHADER, -2)
	mi.name = "ContactShadow"
	var m := mi.material_override as ShaderMaterial
	m.set_shader_parameter("tint", tint)
	m.set_shader_parameter("strength", strength)
	return mi


## Light focused through a clear die onto the felt: a moving caustic net tinted by the die (the caller places it
## beside its die, away from the light, and sets "strength" and "drift"). detail 1 is the cheap pattern (Low).
static func caustic(tint: Color, detail: int = 2) -> MeshInstance3D:
	var mi := _shader_quad(CAUSTIC_SHADER, -1)
	mi.name = "Caustic"
	var m := mi.material_override as ShaderMaterial
	m.set_shader_parameter("tint", tint)
	m.set_shader_parameter("detail", detail)
	m.set_shader_parameter("strength", 0.0)
	return mi


## Invisible walls and floor for effect particles, so sparks and shards bounce inside the tray instead of
## passing through it. size: the tray's inside (x, z); the floor is at the parent's height.
static func tray_colliders(parent: Node3D, size: Vector2, wall_height: float = 1.2) -> Node3D:
	var root := Node3D.new()
	root.name = "FxColliders"
	parent.add_child(root, true)
	var t := 0.3
	var boxes := [
		[Vector3(0, -t * 0.5, 0), Vector3(size.x + 2.0 * t, t, size.y + 2.0 * t)],
		[Vector3(-(size.x + t) * 0.5, wall_height * 0.5, 0), Vector3(t, wall_height, size.y)],
		[Vector3((size.x + t) * 0.5, wall_height * 0.5, 0), Vector3(t, wall_height, size.y)],
		[Vector3(0, wall_height * 0.5, -(size.y + t) * 0.5), Vector3(size.x, wall_height, t)],
		[Vector3(0, wall_height * 0.5, (size.y + t) * 0.5), Vector3(size.x, wall_height, t)],
	]
	for b: Array in boxes:
		var c := GPUParticlesCollisionBox3D.new()
		c.size = b[1]
		root.add_child(c)
		c.position = b[0]
	return root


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
	_hold(m)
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
	var key := "quad|%d|%s|%.4f" % [sprite, additive, size]
	if _materials.has(key):
		return _materials[key]
	var q := QuadMesh.new()
	q.size = Vector2.ONE * maxf(size, 0.005)
	q.material = _sprite_material(sprite, additive)
	_materials[key] = q
	_hook_exit()
	return q


## Shared billboard materials, one per sprite and blend.
static func _sprite_material(sprite: int, additive: bool) -> StandardMaterial3D:
	var key := "%d_%s" % [sprite, additive]
	if _materials.has(key):
		return _materials[key]
	var m := StandardMaterial3D.new()
	_hold(m)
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
	_hold(m)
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
	return _curve("fade", [Vector2(0.0, 0.3), Vector2(0.15, 1.0), Vector2(1.0, 0.0)])


## Shared curve textures (baking one costs a little, and hits make many emitters at once).
static func _curve(key: String, points: Array[Vector2]) -> CurveTexture:
	if _materials.has("curve|" + key):
		return _materials["curve|" + key]
	var c := Curve.new()
	for pt: Vector2 in points:
		c.add_point(pt)
	var t := CurveTexture.new()
	t.curve = c
	_materials["curve|" + key] = t
	_hook_exit()
	return t


static func _ramp(colors: Array[Color]) -> GradientTexture1D:
	var key := "ramp|" + str(colors)
	if _materials.has(key):
		return _materials[key]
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
	_materials[key] = t
	_hook_exit()
	return t


## Sprite textures drawn once: soft dot, four-point star, rune marks, smoke puff, ring, crack, blob shadow.
static func _texture(which: int) -> Texture2D:
	if _textures.has(which):
		return _textures[which]
	var n := 256 if which == BURST else (128 if which in [CRACK, RING, SHOCK, HALF, SLASH, SHIELD] else 64)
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
				SHOCK:
					# A pressure wave: a hard bright front with a fading wake inside it.
					a = (smoothstep(0.5, 0.9, d) * 0.16 + clampf(1.0 - absf(d - 0.92) * 34.0, 0.0, 1.0)) * float(d < 0.97)
				HALF:
					var ring := clampf(1.0 - absf(d - 0.82) * 22.0, 0.0, 1.0) + clampf(1.0 - absf(d - 0.8) * 6.0, 0.0, 1.0) * 0.3 * float(d < 0.82)
					a = ring * smoothstep(0.5, 0.36, p.y)
				BURST:
					# Eight long rays, eight short ones and a hot core.
					var ang := atan2(p.y - 0.5, p.x - 0.5)
					var rays := pow(absf(cos(ang * 4.0)), 140.0) + 0.45 * pow(absf(cos(ang * 4.0 + PI * 0.5)), 180.0)
					a = rays * pow(clampf(1.0 - d, 0.0, 1.0), 1.4) + pow(clampf(1.0 - d * 3.2, 0.0, 1.0), 2.0)
				SLASH:
					# A blade's crescent from lower left to upper right, thick in the middle, sharp at both ends.
					var arc := absf(p.distance_to(Vector2(0.95, 1.0)) - 0.78)
					var along := clampf((p.x - 0.12) / 0.78, 0.0, 1.0)
					var thick := 0.008 + 0.05 * sin(along * PI)
					a = clampf(1.0 - arc / thick, 0.0, 1.0) * float(p.x > 0.12 and p.y < 0.92) + clampf(1.0 - arc / (thick * 3.0), 0.0, 1.0) * 0.25 * sin(along * PI)
				SHIELD:
					# A segmented ward ring with a faint inner wash.
					var ang2 := atan2(p.y - 0.5, p.x - 0.5) / TAU + 0.5
					var seg := float(fposmod(ang2 * 12.0, 1.0) > 0.1)
					a = clampf(1.0 - absf(d - 0.86) * 24.0, 0.0, 1.0) * seg + clampf(1.0 - absf(d - 0.74) * 40.0, 0.0, 1.0) * 0.5 + smoothstep(0.86, 0.3, d) * 0.12 * float(d < 0.86)
			img.set_pixel(x, y, Color(1, 1, 1, clampf(a, 0.0, 1.0)))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_textures[which] = tex
	_hook_exit()
	return tex


## Keeps a new material (and so its shader) alive for a while after its effect is gone.
static func _hold(m: Material) -> void:
	_held.append(m)
	if _held.size() > HELD_MAX:
		_held.pop_front()
	_hook_exit()


static func _hook_exit() -> void:
	if _hooked:
		return
	_hooked = true
	# A worker thread (warming dice up off the main thread) may not touch the scene tree: hook up later.
	if OS.get_thread_caller_id() != OS.get_main_thread_id():
		_connect_exit.call_deferred()
		return
	_connect_exit()


static func _connect_exit() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		_hooked = false
		return
	if not tree.root.tree_exiting.is_connected(_release_caches):
		tree.root.tree_exiting.connect(_release_caches)


static func _release_caches() -> void:
	_textures.clear()
	_materials.clear()
	_held.clear()
	_hooked = false


# ------------------------------------------------------------------------------------------------ number hits

## What one number hit is drawing (passed between the helpers below).
class Hit:
	var parent: Node3D
	var out: Array[Node] = []
	var at := Vector3.ZERO
	var ground := Vector3.ZERO
	var radius := 0.28
	var k := 1.0
	var main := Color.WHITE
	var second := Color.WHITE
	var dark := Color(0.08, 0.07, 0.09)
	var up := false
	var down := false
	var streaks := true


## The "number hit" as a die comes to rest: a short effect of the die type's own, in the die's palette
## ("main", "second" and "dark" colours: DiceFeel picks them from the die's style).
##   d4: crystal shards burst from the point     d6: a stamped shockwave ring and dust
##   d8: twin spiralling motes                   d10 / d100: a ripple that splits in two
##   d12: a ring of runes that orbits once        d20: a starburst with streaks
## variant: &"" a plain result, &"crit" / &"max" the upgraded version, &"fumble" the broken one. lights: may flash
## a light; streaks: may use particle trails (off on Low). Returns the top-level nodes made; each frees itself.
static func number_hit(parent: Node3D, kind: String, at: Vector3, radius: float, floor_y: float, palette: Dictionary, variant: StringName = &"", lights: bool = true, streaks: bool = true) -> Array[Node]:
	var h := Hit.new()
	if parent == null:
		return h.out
	h.parent = parent
	h.at = at
	h.radius = radius
	h.k = radius / 0.28
	h.ground = Vector3(at.x, floor_y, at.z)
	h.up = variant == &"crit" or variant == &"max"
	h.down = variant == &"fumble"
	h.streaks = streaks
	h.main = palette.get("main", Color.WHITE)
	h.second = palette.get("second", h.main)
	h.dark = palette.get("dark", h.dark)
	if h.up:
		h.main = h.main.lerp(GOLD, 0.45)
		h.second = h.second.lerp(Color(1.0, 0.93, 0.72), 0.35)
	elif h.down:
		h.main = Color.from_hsv(h.main.h, h.main.s * 0.4, h.main.v * 0.6).lerp(FUMBLE_RED, 0.4)
		h.second = Color.from_hsv(h.second.h, h.second.s * 0.3, h.second.v * 0.5)
	match kind:
		"d4", "d3":
			_hit_d4(h)
		"d6":
			_hit_d6(h)
		"d8":
			_hit_d8(h)
		"d10":
			_hit_d10(h, false)
		"d100":
			_hit_d10(h, true)
		"d12":
			_hit_d12(h)
		_:
			_hit_d20(h)
	if lights:
		var energy := 2.5 if h.up else (1.6 if h.down else 1.0)
		var l := flash_light(parent, at + Vector3.UP * radius * 2.2, h.main, energy, 1.3 if h.up else 0.55, radius * (9.0 if h.up else 6.0))
		h.out.append(l)
	return h.out


## The reduced-motion stand-in for a number hit: a soft glow on the felt that fades in and out, nothing moving.
static func soft_fade(parent: Node3D, at: Vector3, color: Color, size: float, seconds: float = 0.9) -> MeshInstance3D:
	if parent == null:
		return null
	var mi := _flat_quad(BLOB, Color(color.r, color.g, color.b, 0.0), true)
	mi.name = "SoftFade"
	parent.add_child(mi, true)
	mi.global_position = at + Vector3(0, 0.007, 0)
	mi.scale = Vector3.ONE * size
	var mat := mi.material_override as StandardMaterial3D
	var t := mi.create_tween()
	t.tween_property(mat, "albedo_color:a", 0.45, seconds * 0.2)
	t.tween_property(mat, "albedo_color:a", 0.0, seconds * 0.8)
	t.tween_callback(mi.queue_free)
	return mi


## A flat ring rushing out over the felt. Frees itself.
static func shockwave(parent: Node3D, at: Vector3, color: Color, from_size: float, to_size: float, seconds: float = 0.4, additive: bool = true, delay: float = 0.0, sprite: int = SHOCK) -> MeshInstance3D:
	if parent == null:
		return null
	var mi := _flat_quad(sprite, color, additive)
	mi.name = "Shockwave"
	parent.add_child(mi, true)
	mi.global_position = at + Vector3(0, 0.008 + randf() * 0.003, 0)
	mi.scale = Vector3.ONE * from_size
	var mat := mi.material_override as StandardMaterial3D
	var alpha := color.a
	mat.albedo_color.a = 0.0 if delay > 0.0 else alpha
	var t := mi.create_tween()
	if delay > 0.0:
		t.tween_interval(delay)
		t.tween_property(mat, "albedo_color:a", alpha, 0.01)
	t.set_parallel(true)
	t.tween_property(mi, "scale", Vector3.ONE * to_size, seconds).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	t.tween_property(mat, "albedo_color:a", 0.0, seconds).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	t.chain().tween_callback(mi.queue_free)
	return mi


static func _hit_d4(h: Hit) -> void:
	var apex := h.at + Vector3.UP * h.radius * 0.95
	var boost := 1.35 if h.up else 1.0
	var p := _emitter(_count(40 if h.up else (12 if h.down else 24)), 0.75 if h.down else 1.0)
	p.name = "Shards"
	p.one_shot = true
	p.explosiveness = 1.0
	var m := ParticleProcessMaterial.new()
	_hold(m)
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = 0.02 * h.k
	m.direction = Vector3.UP
	m.spread = 30.0 if h.down else 75.0
	var speed := (0.5 if h.down else 1.6) * h.k * boost
	m.initial_velocity_min = speed
	m.initial_velocity_max = speed * 2.1
	m.gravity = Vector3(0, -9.0 if h.down else -6.0, 0) * h.k
	m.damping_min = 0.3
	m.damping_max = 1.2
	m.particle_flag_align_y = true
	m.angular_velocity_min = -200.0
	m.angular_velocity_max = 200.0
	m.scale_min = 0.55
	m.scale_max = 1.25
	m.scale_curve = _shrink_curve()
	m.color = h.main
	_collide(m)
	p.process_material = m
	p.draw_pass_1 = _shard_mesh(0.032 * h.k, 0.16 * h.k, h.main, not h.down)
	_place(h, p, apex)
	_glint(h, apex, _hdr(h.main.lerp(Color.WHITE, 0.4), 1.8 if h.up else (0.7 if h.down else 1.2)), h.radius * (3.2 if h.up else (1.3 if h.down else 2.0)), 0.32, STAR)
	if h.up:
		var ring := p.duplicate() as GPUParticles3D
		ring.name = "Shards"
		ring.amount = _count(28)
		var rm := m.duplicate() as ParticleProcessMaterial
		rm.direction = Vector3.RIGHT
		rm.spread = 180.0
		rm.flatness = 0.85
		rm.color = h.second
		ring.process_material = rm
		ring.draw_pass_1 = _shard_mesh(0.026 * h.k, 0.12 * h.k, h.second, true)
		_place(h, ring, h.at + Vector3.UP * h.radius * 0.3)
	if h.down:
		_dust(h, 1.0)


static func _hit_d6(h: Hit) -> void:
	var to := h.radius * (6.0 if h.up else (3.0 if h.down else 4.4))
	var col := Color(h.dark, 0.75) if h.down else _hdr(h.main, 1.7 if h.up else 1.15)
	h.out.append(shockwave(h.parent, h.ground, col, h.radius * 1.1, to, 0.55 if h.down else 0.38, not h.down))
	if h.up:
		h.out.append(shockwave(h.parent, h.ground, _hdr(h.second, 1.5), h.radius, to * 1.35, 0.55, true, 0.09))
		_floor_sparks(h)
	_dust(h, 1.6 if h.down else (1.3 if h.up else 1.0))
	if h.down:
		h.out.append(crack(h.parent, h.ground, h.radius * 3.6, 1.6))


static func _hit_d8(h: Hit) -> void:
	var holder := Node3D.new()
	holder.name = "Motes"
	h.parent.add_child(holder, true)
	h.out.append(holder)
	var count := 4 if h.up else 2
	var emitters: Array[GPUParticles3D] = []
	var heads: Array[MeshInstance3D] = []
	for i in range(count):
		var col := h.main if i % 2 == 0 else h.second
		var e := _emitter(_count(50 if h.down else 110), 0.4)
		e.name = "Mote"
		var m := _make_process(0.012 * h.k)
		m.direction = Vector3.UP
		m.spread = 180.0
		m.initial_velocity_min = 0.02
		m.initial_velocity_max = 0.12
		m.gravity = Vector3(0, -0.6 if h.down else 0.15, 0)
		m.color = _hdr(col, 0.9 if h.down else 2.0)
		m.color_ramp = _ramp([Color(1, 1, 1, 1), Color(1, 1, 1, 0.6), Color(1, 1, 1, 0)])
		e.process_material = m
		e.draw_pass_1 = _quad(0.04 * h.k, SOFT, true)
		holder.add_child(e, true)
		e.emitting = true
		emitters.append(e)
		var head := _sprite(SOFT, _hdr(col, 1.0 if h.down else 2.2), 0.09 * h.k)
		head.name = "MoteHead"
		holder.add_child(head, true)
		heads.append(head)
	var at := h.at
	var radius := h.radius
	var down := h.down
	var turns := 1.6 if h.up else 1.25
	var path := func(t: float) -> void:
		for i in range(count):
			var a := TAU * float(i) / float(count) + t * TAU * turns * (-1.0 if down else 1.0)
			var rho := radius * ((1.2 + 0.4 * t) if down else (1.55 - 1.05 * t))
			var y := radius * ((1.9 - 2.2 * t) if down else (-0.25 + 2.4 * t))
			var p := at + Vector3(cos(a) * rho, y, sin(a) * rho)
			if is_instance_valid(emitters[i]):
				emitters[i].global_position = p
			if is_instance_valid(heads[i]):
				heads[i].global_position = p
	path.call(0.0)
	var t := holder.create_tween()
	t.tween_method(path, 0.0, 1.0, 1.0 if h.up else (0.8 if h.down else 0.85)).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	t.tween_callback(func() -> void:
		for e: GPUParticles3D in emitters:
			e.emitting = false
		for hd: MeshInstance3D in heads:
			hd.visible = false
		if h.down:
			burst(h.parent, Vector3(at.x, h.ground.y + 0.03, at.z), "fizzle", h.main, 0.7)
		else:
			burst(h.parent, at + Vector3.UP * radius * 2.15, "sparks", h.main, 0.8 if h.up else 0.45))
	t.tween_interval(0.6)
	t.tween_callback(holder.queue_free)


static func _hit_d10(h: Hit, tens: bool) -> void:
	var phi := randf() * PI + (PI * 0.5 if tens else 0.0)
	for j in range(2 if h.up else 1):
		var ang := phi + PI * 0.5 * j
		for side in range(2):
			var col := h.main if side == 0 else h.second
			var tint := Color(h.dark, 0.7) if h.down else _hdr(col, 1.6 if h.up else 1.15)
			var q := _flat_quad(HALF, tint, not h.down)
			q.name = "SplitRipple"
			h.parent.add_child(q, true)
			q.global_position = h.ground + Vector3(0, 0.009 + 0.0015 * side + 0.003 * j, 0)
			q.rotation.y = ang + PI * side
			var dir := -q.global_transform.basis.z.normalized()
			q.scale = Vector3.ONE * h.radius * 1.5
			var dur := 0.75 if h.down else 0.6
			var mat := q.material_override as StandardMaterial3D
			var t := q.create_tween().set_parallel(true)
			t.tween_property(q, "scale", Vector3.ONE * h.radius * (5.2 if h.up else (2.8 if h.down else 4.2)), dur).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
			t.tween_property(q, "position", q.position + dir * h.radius * (0.5 if h.down else 1.3), dur).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			t.tween_property(mat, "albedo_color:a", 0.0, dur).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
			t.chain().tween_callback(q.queue_free)
			h.out.append(q)
		var mist := _emitter(_count(34 if h.up else 22), 0.8)
		mist.name = "SplitMist"
		mist.one_shot = true
		mist.explosiveness = 0.85
		mist.rotation.y = ang
		var m := ParticleProcessMaterial.new()
		_hold(m)
		m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		m.emission_box_extents = Vector3(h.radius * 1.5, 0.005, 0.01)
		m.direction = Vector3.UP
		m.spread = 25.0
		m.scale_curve = _fade_curve()
		if h.up:
			m.initial_velocity_min = 1.0 * h.k
			m.initial_velocity_max = 2.2 * h.k
			m.gravity = Vector3(0, -6.0, 0) * h.k
			_collide(m)
		else:
			m.initial_velocity_min = 0.15 * h.k
			m.initial_velocity_max = 0.5 * h.k
			m.gravity = Vector3(0, 0.2 if not h.down else -0.4, 0)
			m.damping_min = 0.5
			m.damping_max = 1.0
		m.color = Color(0.42, 0.4, 0.44, 0.45) if h.down else _hdr(h.main.lerp(h.second, 0.5), 1.5)
		m.color_ramp = _ramp([Color(1, 1, 1, 1), Color(1, 1, 1, 0.7), Color(1, 1, 1, 0)])
		mist.process_material = m
		mist.draw_pass_1 = _quad((0.12 if h.down else 0.05) * h.k, SMOKE if h.down else SOFT, not h.down)
		_place(h, mist, h.ground + Vector3(0, 0.02, 0))


static func _hit_d12(h: Hit) -> void:
	for j in range(2 if h.up else 1):
		var pivot := Node3D.new()
		pivot.name = "RuneRing"
		h.parent.add_child(pivot, true)
		pivot.global_position = h.at + Vector3.UP * h.radius * (0.15 - 0.4 * j)
		h.out.append(pivot)
		var col := _hdr(h.main if j == 0 else h.second, 0.8 if h.down else 1.9)
		var mat := _billboard_material(RUNE, col, not h.down)
		var ring_r := h.radius * (1.75 + 0.65 * j)
		var quad := QuadMesh.new()
		quad.size = Vector2.ONE * 0.16 * h.k * (1.0 - 0.15 * j)
		for i in range(12):
			var a := TAU * float(i) / 12.0
			var mi := MeshInstance3D.new()
			mi.mesh = quad
			mi.material_override = mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			pivot.add_child(mi)
			mi.position = Vector3(cos(a), 0.0, sin(a)) * ring_r
		var sparkle := _emitter(_count(36), 0.6)
		sparkle.name = "RuneSparkle"
		var m := ParticleProcessMaterial.new()
		_hold(m)
		m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
		m.emission_ring_axis = Vector3.UP
		m.emission_ring_radius = ring_r
		m.emission_ring_inner_radius = ring_r * 0.92
		m.emission_ring_height = 0.01
		m.direction = Vector3.UP
		m.spread = 40.0
		m.initial_velocity_min = 0.05
		m.initial_velocity_max = 0.25
		m.gravity = Vector3(0, -2.0 if h.down else 0.3, 0)
		m.scale_curve = _fade_curve()
		m.color = col
		m.color_ramp = _ramp([Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
		sparkle.process_material = m
		sparkle.draw_pass_1 = _quad(0.035 * h.k, SOFT, true)
		pivot.add_child(sparkle, true)
		sparkle.emitting = true
		var dur := 1.1 if h.up else (0.9 if h.down else 1.0)
		var spin := TAU * 0.45 if h.down else TAU * (1.0 if j == 0 else -1.0)
		pivot.scale = Vector3.ONE * 0.6
		mat.albedo_color.a = 0.0
		var t := pivot.create_tween().set_parallel(true)
		t.tween_property(pivot, "rotation:y", spin, dur).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		t.tween_property(pivot, "scale", Vector3.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		t.tween_property(mat, "albedo_color:a", col.a, 0.12)
		t.tween_property(pivot, "position:y", pivot.position.y + h.radius * (-0.9 if h.down else 0.5), dur).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN if h.down else Tween.EASE_OUT)
		t.tween_property(mat, "albedo_color:a", 0.0, 0.35).set_delay(dur - 0.3)
		t.chain().tween_callback(func() -> void: sparkle.emitting = false)
		t.chain().tween_interval(0.6)
		t.chain().tween_callback(pivot.queue_free)


static func _hit_d20(h: Hit) -> void:
	var top := h.at + Vector3.UP * h.radius * 0.85
	_glint(h, top, _hdr(h.main.lerp(Color.WHITE, 0.35), 2.0 if h.up else (0.8 if h.down else 1.3)), h.radius * (4.8 if h.up else (1.6 if h.down else 3.0)), 0.42 if h.up else 0.3, BURST)
	if h.up:
		_glint(h, top, _hdr(h.second, 1.6), h.radius * 3.6, 0.55, STAR)
	# A plain 20-sider's streaks stay close to the die (the outcome reveal plays right after); a natural 20 flies.
	var p := _emitter(_count(64 if h.up else (14 if h.down else 24)), 0.75 if h.up else 0.55)
	p.name = "Streaks"
	p.one_shot = true
	p.explosiveness = 1.0
	var m := ParticleProcessMaterial.new()
	_hold(m)
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = 0.06 * h.k
	m.direction = Vector3.UP
	m.spread = 60.0 if h.down else 180.0
	var v := (0.6 if h.down else (3.6 if h.up else 1.7)) * h.k
	m.initial_velocity_min = v
	m.initial_velocity_max = v * 1.8
	m.damping_min = 0.5 if h.down else 3.0
	m.damping_max = 1.0 if h.down else 5.0
	m.gravity = Vector3(0, -9.0 if h.down else -1.2, 0) * h.k
	m.color = _hdr(h.main, 1.0 if h.down else (2.4 if h.up else 1.7))
	m.color_ramp = _ramp([Color(1, 1, 1, 1), Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
	if h.up:
		m.hue_variation_min = -0.06
		m.hue_variation_max = 0.06
	_collide(m)
	p.process_material = m
	if h.streaks:
		p.trail_enabled = true
		p.trail_lifetime = 0.1 if h.down else (0.2 if h.up else 0.12)
		p.draw_pass_1 = _ribbon(0.022 * h.k)
	else:
		p.draw_pass_1 = _quad(0.05 * h.k, SOFT, true)
	_place(h, p, top)
	if h.up:
		h.out.append(shockwave(h.parent, h.ground, _hdr(h.main, 1.4), h.radius, h.radius * 6.5, 0.5, true, 0.0, RING))
	if h.down:
		h.out.append(burst(h.parent, h.at, "smoke", h.dark, 0.6))


## Dust kicked out flat along the felt.
static func _dust(h: Hit, strength: float) -> void:
	var p := _emitter(_count(int(16 * strength)), 0.9)
	p.name = "Dust"
	p.one_shot = true
	p.explosiveness = 0.95
	var m := ParticleProcessMaterial.new()
	_hold(m)
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	m.emission_ring_axis = Vector3.UP
	m.emission_ring_radius = h.radius * 0.85
	m.emission_ring_inner_radius = h.radius * 0.6
	m.emission_ring_height = 0.005
	m.direction = Vector3.RIGHT
	m.spread = 180.0
	m.flatness = 1.0
	m.initial_velocity_min = 0.0
	m.initial_velocity_max = 0.2 * h.k
	m.radial_velocity_min = 0.5 * h.k * strength
	m.radial_velocity_max = 1.2 * h.k * strength
	m.gravity = Vector3(0, 0.3, 0)
	m.damping_min = 2.5
	m.damping_max = 3.5
	var c := Color(0.78, 0.72, 0.62).lerp(h.main, 0.2)
	m.color = Color(c, 0.32)
	m.color_ramp = _ramp([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
	m.scale_curve = _curve("grow", [Vector2(0.0, 0.5), Vector2(1.0, 1.0)])
	p.process_material = m
	p.draw_pass_1 = _quad(0.22 * h.k, SMOKE, false)
	_place(h, p, h.ground + Vector3(0, 0.02, 0))


## Sparks skidding out over the felt (upgraded d6).
static func _floor_sparks(h: Hit) -> void:
	var p := _emitter(_count(36), 0.8)
	p.name = "FloorSparks"
	p.one_shot = true
	p.explosiveness = 1.0
	var m := ParticleProcessMaterial.new()
	_hold(m)
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	m.emission_ring_axis = Vector3.UP
	m.emission_ring_radius = h.radius
	m.emission_ring_inner_radius = h.radius * 0.8
	m.emission_ring_height = 0.01
	m.direction = Vector3.RIGHT
	m.spread = 180.0
	m.flatness = 0.85
	m.radial_velocity_min = 1.5 * h.k
	m.radial_velocity_max = 3.0 * h.k
	m.gravity = Vector3(0, -6.0, 0) * h.k
	m.color = _hdr(h.main, 2.4)
	m.color_ramp = _ramp([Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
	_collide(m)
	p.process_material = m
	if h.streaks:
		p.trail_enabled = true
		p.trail_lifetime = 0.15
		p.draw_pass_1 = _ribbon(0.018 * h.k)
	else:
		p.draw_pass_1 = _quad(0.04 * h.k, SOFT, true)
	_place(h, p, h.ground + Vector3(0, 0.03, 0))


## A bright billboard flash that pops open and fades (glints, starbursts).
static func _glint(h: Hit, at: Vector3, color: Color, size: float, seconds: float, sprite: int) -> void:
	if soft_flashes:
		color = _hdr(color, 0.45)
		size *= 0.6
	var mi := _sprite(sprite, color, 1.0)
	mi.name = "Glint"
	var mat := mi.material_override as StandardMaterial3D
	mat.no_depth_test = true
	mat.render_priority = 2
	h.parent.add_child(mi, true)
	mi.global_position = at
	mi.scale = Vector3.ONE * size * 0.15
	var t := mi.create_tween()
	t.tween_property(mi, "scale", Vector3.ONE * size, seconds * 0.22).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	t.set_parallel(true)
	t.tween_property(mi, "scale", Vector3.ONE * size * 0.4, seconds * 0.78).set_delay(seconds * 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	t.tween_property(mat, "albedo_color:a", 0.0, seconds * 0.78).set_delay(seconds * 0.22)
	t.chain().tween_callback(mi.queue_free)
	h.out.append(mi)


static func _place(h: Hit, node: Node3D, at: Vector3) -> void:
	h.parent.add_child(node, true)
	node.global_position = at
	if node is GPUParticles3D:
		var p := node as GPUParticles3D
		p.emitting = true
		_free_after(p, p.lifetime * 1.4 + 0.3)
	h.out.append(node)


## Particles bounce off the tray's invisible walls and floor (tray_colliders).
static func _collide(m: ParticleProcessMaterial) -> void:
	m.collision_mode = ParticleProcessMaterial.COLLISION_RIGID
	m.collision_bounce = 0.25
	m.collision_friction = 0.4


static func _hdr(c: Color, k: float) -> Color:
	return Color(c.r * k, c.g * k, c.b * k, c.a)


static func _shrink_curve() -> CurveTexture:
	return _curve("shrink", [Vector2(0.0, 1.0), Vector2(0.7, 0.85), Vector2(1.0, 0.0)])


## A crystal shard: a thin glossy prism that catches the light (particles align it with their flight).
static func _shard_mesh(width: float, length: float, color: Color, lit: bool) -> PrismMesh:
	var key := "shard|%s|%.4f|%.4f|%s" % [color.to_html(), width, length, lit]
	if _materials.has(key):
		return _materials[key]
	var mesh := PrismMesh.new()
	mesh.size = Vector3(width, length, width * 0.7)
	var m := StandardMaterial3D.new()
	_hold(m)
	m.vertex_color_use_as_albedo = true
	m.metallic = 0.1
	m.metallic_specular = 0.9
	m.roughness = 0.06
	m.rim_enabled = true
	m.rim = 0.7
	m.rim_tint = 0.3
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = 0.5 if lit else 0.1
	mesh.material = m
	_materials[key] = mesh
	_hook_exit()
	return mesh


## A streak behind each particle (particle trails): two crossed ribbons, so it reads from any angle.
static func _ribbon(width: float) -> RibbonTrailMesh:
	var key := "ribbon|%.4f" % width
	if _materials.has(key):
		return _materials[key]
	var r := RibbonTrailMesh.new()
	r.shape = RibbonTrailMesh.SHAPE_CROSS
	r.size = width
	r.sections = 4
	r.section_segments = 1
	var c := Curve.new()
	c.add_point(Vector2(0.0, 0.0))
	c.add_point(Vector2(1.0, 1.0))
	r.curve = c
	if not _materials.has("ribbon"):
		var m := StandardMaterial3D.new()
		_hold(m)
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.vertex_color_use_as_albedo = true
		m.use_particle_trails = true
		m.disable_receive_shadows = true
		m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		_materials["ribbon"] = m
		_hook_exit()
	r.material = _materials["ribbon"]
	_materials[key] = r
	return r


## A camera-facing quad with its own material (its colour and alpha get tweened).
static func _sprite(sprite: int, color: Color, size: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2.ONE * size
	mi.mesh = q
	mi.material_override = _billboard_material(sprite, color, true)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


static func _billboard_material(sprite: int, color: Color, additive: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	_hold(m)
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if additive else BaseMaterial3D.BLEND_MODE_MIX
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.albedo_texture = _texture(sprite)
	m.albedo_color = color
	m.disable_receive_shadows = true
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	return m


static func _shader_quad(shader: Shader, priority: int) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE
	mi.mesh = plane
	var m := ShaderMaterial.new()
	m.shader = shader
	m.render_priority = priority
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


# ------------------------------------------------------------------------------------------------ outcome reveals

## A ring on the felt that rises and fades around a die: success gold (additive), failure a darker stain (mix).
## Shares one mesh and material per look (six players revealing at once make no new materials); fades with the
## instance's transparency.
static func halo_ring(parent: Node3D, at: Vector3, color: Color, from_size: float, to_size: float, rise: float, seconds: float, additive: bool, label: String, sprite: int = RING) -> MeshInstance3D:
	if parent == null:
		return null
	var mi := _shared_quad(sprite, color, additive, false)
	mi.name = label
	parent.add_child(mi, true)
	mi.global_position = at + Vector3(0, 0.011, 0)
	mi.scale = Vector3.ONE * from_size
	var t := mi.create_tween().set_parallel(true)
	t.tween_property(mi, "scale", Vector3.ONE * to_size, seconds).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.tween_property(mi, "position:y", mi.position.y + rise, seconds).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	t.tween_property(mi, "transparency", 1.0, seconds).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	t.chain().tween_callback(mi.queue_free)
	return mi


## A quad with a mesh and material shared by every quad of the same look: flat on the floor, or camera-facing.
static func _shared_quad(sprite: int, color: Color, additive: bool, billboard: bool) -> MeshInstance3D:
	var key := "shared|%d|%s|%s|%s" % [sprite, str(color), additive, billboard]
	if not _materials.has(key):
		var m: StandardMaterial3D
		if billboard:
			m = _billboard_material(sprite, color, additive)
			m.billboard_keep_scale = true
			m.no_depth_test = true
			m.render_priority = 2
		else:
			var tmp := _flat_quad(sprite, color, additive)
			m = tmp.material_override as StandardMaterial3D
			tmp.free()
			# Stains (mix) always draw before light (add), so overlapping rings never swap order and flicker.
			m.render_priority = 0 if additive else -1
		_materials[key] = m
		_hook_exit()
	var mesh_key := "shared_mesh|%s" % billboard
	if not _materials.has(mesh_key):
		if billboard:
			var q := QuadMesh.new()
			q.size = Vector2.ONE
			_materials[mesh_key] = q
		else:
			var plane := PlaneMesh.new()
			plane.size = Vector2.ONE
			_materials[mesh_key] = plane
		_hook_exit()
	var mi := MeshInstance3D.new()
	mi.mesh = _materials[mesh_key]
	mi.material_override = _materials[key]
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## A light that swells and settles (success warmth, failure ember, heartbeats). beats: 1 or 2 pulses.
static func pulse_light(parent: Node3D, at: Vector3, color: Color, energy: float, seconds: float, radius: float, beats: int = 1, label: String = "Glow") -> OmniLight3D:
	if parent == null:
		return null
	if soft_flashes:
		energy *= 0.5
	var l := OmniLight3D.new()
	l.name = label
	l.light_color = color
	l.omni_range = radius
	l.omni_attenuation = 1.4
	l.light_energy = 0.0
	l.shadow_enabled = false
	l.light_volumetric_fog_energy = 0.2
	parent.add_child(l, true)
	l.global_position = at
	var t := l.create_tween()
	if beats >= 2:
		t.tween_property(l, "light_energy", energy, 0.08)
		t.tween_property(l, "light_energy", energy * 0.15, 0.16)
		t.tween_property(l, "light_energy", energy * 0.8, 0.08)
		t.tween_property(l, "light_energy", 0.0, maxf(seconds - 0.32, 0.1)).set_trans(Tween.TRANS_SINE)
	else:
		t.tween_property(l, "light_energy", energy, seconds * 0.25).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		t.tween_property(l, "light_energy", 0.0, seconds * 0.75).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	t.tween_callback(l.queue_free)
	return l


## A blade's slash across a die (attack rolls). Shares its material; frees itself.
static func slash(parent: Node3D, at: Vector3, color: Color, size: float, seconds: float = 0.35) -> MeshInstance3D:
	if parent == null:
		return null
	var mi := _shared_quad(SLASH, color, true, true)
	mi.name = "Slash"
	parent.add_child(mi, true)
	mi.global_position = at
	mi.scale = Vector3(size * 0.15, size * 0.15, 1.0)
	var t := mi.create_tween()
	t.tween_property(mi, "scale", Vector3(size, size, 1.0), seconds * 0.3).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	t.tween_property(mi, "transparency", 1.0, seconds * 0.7).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	t.tween_callback(mi.queue_free)
	return mi


## Sand that swirls up around a die and pours down again, like an hourglass (initiative). Frees itself.
static func sand_swirl(parent: Node3D, at: Vector3, radius: float, color: Color, seconds: float = 1.1) -> Node3D:
	if parent == null:
		return null
	var holder := Node3D.new()
	holder.name = "Sand"
	parent.add_child(holder, true)
	var k := radius / 0.28
	var e := _emitter(_count(120), 0.9)
	var m := _make_process(0.01 * k)
	m.direction = Vector3.UP
	m.spread = 30.0
	m.initial_velocity_min = 0.0
	m.initial_velocity_max = 0.1
	m.gravity = Vector3(0, -2.5, 0) * k
	m.color = Color(color.r * 1.2, color.g * 1.2, color.b * 1.2, 1.0)
	m.color_ramp = _ramp([Color(1, 1, 1, 1), Color(1, 1, 1, 0.8), Color(1, 1, 1, 0)])
	_collide(m)
	e.process_material = m
	e.draw_pass_1 = _quad(0.022 * k, SOFT, true)
	holder.add_child(e, true)
	e.emitting = true
	var path := func(t: float) -> void:
		var a := t * TAU * 2.2
		var rho := radius * (1.6 - 0.9 * t)
		if is_instance_valid(e):
			e.global_position = at + Vector3(cos(a) * rho, radius * (-0.2 + 2.6 * t), sin(a) * rho)
	path.call(0.0)
	var tw := holder.create_tween()
	tw.tween_method(path, 0.0, 1.0, seconds).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.tween_callback(func() -> void: e.emitting = false)
	tw.tween_interval(1.0)
	tw.tween_callback(holder.queue_free)
	return holder


## A die's own crack: a dark crack pattern projected onto its upper faces (opaque dice; decals skip clear ones).
static func die_crack(parent: Node3D, die_at: Vector3, radius: float, seconds: float = 2.4) -> Decal:
	if parent == null:
		return null
	var dc := Decal.new()
	dc.name = "DieCrack"
	dc.texture_albedo = _texture(CRACK)
	dc.modulate = Color(0.12, 0.03, 0.03, 0.0)
	dc.albedo_mix = 1.0
	dc.size = Vector3(radius * 2.3, radius * 1.6, radius * 2.3)
	dc.upper_fade = 0.05
	dc.lower_fade = 0.25
	dc.normal_fade = 0.35  # the upper faces only: no streaks down the steep sides
	parent.add_child(dc, true)
	# From just below the middle to above the top: the upper faces, never the felt under the die.
	dc.global_position = die_at + Vector3(0, radius * 0.3, 0)
	dc.rotation.y = randf() * TAU
	var t := dc.create_tween()
	t.tween_property(dc, "modulate:a", 1.0, 0.12)
	t.tween_interval(seconds * 0.6)
	t.tween_property(dc, "modulate:a", 0.0, seconds * 0.4)
	t.tween_callback(dc.queue_free)
	return dc


## A damage roll's accent in its damage type's look. style: embers, frost, rays, smoke, bubbles, sparks, shock,
## drops, runes, ripple or dust. Returns the nodes made; each frees itself.
static func damage_accent(parent: Node3D, at: Vector3, ground: Vector3, radius: float, style: String, color: Color, lights: bool) -> Array[Node]:
	var out: Array[Node] = []
	if parent == null:
		return out
	var k := radius / 0.28
	var n: Node3D = null
	match style:
		"embers":
			n = burst(parent, at, "embers", color, 0.8)
		"frost", "bubbles", "drops":
			var p := _emitter(_count(40), 1.2)
			p.one_shot = true
			p.explosiveness = 0.7
			var m := _make_process(radius * 0.8)
			m.direction = Vector3.UP
			m.spread = 40.0 if style != "drops" else 55.0
			m.initial_velocity_min = 0.2 * k if style != "drops" else 1.2 * k
			m.initial_velocity_max = 0.6 * k if style != "drops" else 2.2 * k
			m.gravity = Vector3(0, -0.3 if style == "frost" else (0.5 if style == "bubbles" else -6.0), 0) * k
			if style != "drops":
				m.turbulence_enabled = true
				m.turbulence_noise_strength = 0.4
			m.angular_velocity_min = -90.0
			m.angular_velocity_max = 90.0
			m.color = _hdr(color, 1.6)
			m.color_ramp = _ramp([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
			_collide(m)
			p.process_material = m
			p.draw_pass_1 = _quad((0.07 if style == "frost" else 0.045) * k, STAR if style == "frost" else SOFT, true)
			parent.add_child(p, true)
			p.global_position = at
			p.emitting = true
			_free_after(p, p.lifetime * 1.4 + 0.3)
			n = p
		"rays":
			var mi := _sprite(BURST, _hdr(color, 0.9 if soft_flashes else 1.4), 1.0)
			var mat := mi.material_override as StandardMaterial3D
			mat.no_depth_test = true
			parent.add_child(mi, true)
			mi.global_position = at + Vector3.UP * radius
			mi.scale = Vector3.ONE * radius
			var t := mi.create_tween().set_parallel(true)
			t.tween_property(mi, "scale", Vector3.ONE * radius * 4.0, 0.6).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
			t.tween_property(mat, "albedo_color:a", 0.0, 0.6).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
			t.chain().tween_callback(mi.queue_free)
			n = mi
		"smoke":
			var sm := burst(parent, at, "smoke", color, 0.9)
			(sm.process_material as ParticleProcessMaterial).color = Color(color.r, color.g, color.b, 0.55)
			n = sm
		"sparks":
			n = burst(parent, at + Vector3.UP * radius, "sparks", color, 0.9)
			if lights:
				out.append(flash_light(parent, at + Vector3.UP * radius * 2.0, color, 1.6, 0.3, radius * 6.0))
		"shock":
			n = shockwave(parent, ground, _hdr(color, 1.2), radius, radius * 5.0, 0.45, true)
		"runes":
			n = burst(parent, at, "runes", color, 0.8)
		"ripple":
			n = ripple(parent, ground, color, radius * 2.4, 0.7)
		_:
			n = burst(parent, ground + Vector3(0, 0.02, 0), "dust", color, 0.9)
	if n != null:
		n.name = "DamageAccent"
		out.append(n)
	return out
