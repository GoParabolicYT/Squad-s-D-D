class_name BuildingSmoke
extends RefCounted
## Thin chimney smoke for lived-in buildings: one small GPUParticles3D per chimney pot (14 soft puffs rising and
## drifting downwind, fading out over 7 s). The process material, the puff mesh and its material are made once
## and shared by every chimney. Graphics scales the particle amount per tier (GPUParticles3D amount_ratio);
## the emitter stops drawing beyond VISIBLE_M.

const SHADER := preload("res://game/env/buildings/chimney_smoke.gdshader")
const VISIBLE_M := 140.0
const AMOUNT := 14
const LIFETIME := 7.0

static var _process: ParticleProcessMaterial
static var _mesh: QuadMesh


## A smoke emitter to add at a chimney top (local position `at`).
static func make(at: Vector3, seed_value: int) -> GPUParticles3D:
	_ensure()
	var gp := GPUParticles3D.new()
	gp.name = "Smoke"
	gp.position = at
	gp.amount = AMOUNT
	gp.lifetime = LIFETIME
	gp.preprocess = LIFETIME
	gp.randomness = 0.4
	gp.fixed_fps = 20
	gp.seed = absi(seed_value) % 100000
	gp.use_fixed_seed = true
	gp.process_material = _process
	gp.draw_pass_1 = _mesh
	gp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gp.visibility_range_end = VISIBLE_M
	gp.visibility_range_end_margin = 15.0
	gp.visibility_aabb = AABB(Vector3(-4, -1, -4), Vector3(10, 12, 8))
	return gp


static func _ensure() -> void:
	if _process != null:
		return
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 10.0
	pm.initial_velocity_min = 0.35
	pm.initial_velocity_max = 0.6
	pm.gravity = Vector3(0.22, 0.12, 0.05)   # warm air rises; a light breeze carries it east
	pm.damping_min = 0.02
	pm.damping_max = 0.06
	pm.angle_min = 0.0
	pm.angle_max = 360.0
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.08
	pm.scale_min = 0.45
	pm.scale_max = 0.7
	var grow := Curve.new()
	grow.add_point(Vector2(0.0, 0.35))
	grow.add_point(Vector2(1.0, 1.0))
	var gt := CurveTexture.new()
	gt.curve = grow
	pm.scale_curve = gt
	var ramp := Gradient.new()
	ramp.set_offset(0, 0.0)
	ramp.set_color(0, Color(1, 1, 1, 0))
	ramp.set_offset(1, 1.0)
	ramp.set_color(1, Color(1, 1, 1, 0))
	ramp.add_point(0.12, Color(0.95, 0.95, 0.95, 0.9))
	ramp.add_point(0.55, Color(1, 1, 1, 0.55))
	var rt := GradientTexture1D.new()
	rt.gradient = ramp
	pm.color_ramp = rt
	_process = pm
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	var q := QuadMesh.new()
	q.size = Vector2(1.6, 1.6)
	q.material = mat
	_mesh = q
