class_name DiceTray
extends Node3D
## The 3D dice tray (Phase 6.3): a felt-lined wooden tray where the host's decided results are thrown.
##
## The host decides every number first. To make physical dice land on them without ever changing the physics:
## 1. the throw is simulated hidden, fast (Jolt, a few frames of sped-up physics), and recorded;
## 2. for each die the face that ended on top is found, and the visual die is turned inside its body by a
##    symmetry of its shape that carries the decided face there (DieGeometry.symmetry_to). The collision shape
##    maps onto itself, so the recorded motion is still exactly right;
## 3. the recording is played back at normal speed. Nothing changes on screen after the throw starts.
## Dice that end up leaning (on a wall or another die) are nudged during the hidden run, so none rest on an edge.
##
## Signals for the rest of the game: `impact` (for clatter audio: strength 0..1 and the set's sound material),
## `die_landed`, `roll_finished`, and `flourish` (crit / fumble). `fast_dice` skips the animation.

signal impact(strength: float, position: Vector3, sound: String)
signal die_landed(index: int, value: int)
signal roll_finished(values: Array)
signal flourish(kind: StringName, position: Vector3)

const PHYSICS_PATH := "res://game/dice/data/dice_physics.json"
const SURFACE_SHADER := preload("res://game/dice/shaders/tray_surface.gdshader")
const SURFACES: Array[String] = ["felt", "velvet", "leather", "wood"]
const TRAY_LAYER := 1
const DICE_LAYER := 2

@export var fast_dice := false
@export var throw_seed := 0  # 0 = a different throw every time (throws are cosmetic; results come from the host)

var tunables: Dictionary = {}
var busy := false
var dice: Array[DieVisual] = []
var values: Array[int] = []
var last_receipt: Dictionary = {}

var _rng := RandomNumberGenerator.new()
var _dice_root: Node3D
var _fx_root: Node3D
var _floor_mat: ShaderMaterial
var _wood_mat: ShaderMaterial
var _sim: Array[RigidBody3D] = []
var _plan: Array[Dictionary] = []      # per die: {"kind", "value", "kept"}
var _frames: Array = []                # per die: Array[Transform3D], one per physics tick
var _impacts: Array[Dictionary] = []   # {"tick", "die", "strength", "pos"}
var _last_vel: Array[Vector3] = []
var _nudges: Array[int] = []
var _still_ticks := 0
var _tick := 0
var _presim := false
var _saved_engine := {}
var _replay_t := -1.0
var _replay_ticks := 0
var _next_impact := 0
var _landed: Array[bool] = []
var _dice_set: Dictionary = {}
var _outcome: Dictionary = {}


func _ready() -> void:
	tunables = JsonUtil.read_file(PHYSICS_PATH).value_or({})
	_rng.seed = throw_seed if throw_seed != 0 else int(Time.get_ticks_usec())
	_build_tray()
	_dice_root = Node3D.new()
	_dice_root.name = "Dice"
	add_child(_dice_root)
	_fx_root = Node3D.new()
	_fx_root.name = "Fx"
	add_child(_fx_root)
	set_physics_process(false)
	set_process(false)


func _exit_tree() -> void:
	_restore_engine()


## Throws the dice of a finished roll (RollResult) in a dice set's look.
func roll_result(result: RollResult, dice_set: Dictionary) -> void:
	last_receipt = result.receipt
	roll(result.dice_faces(), dice_set, {"crit": result.crit, "fumble": result.fumble, "natural": result.natural})


## Throws dice that must land showing the given results. faces: [{"sides": 20, "value": 17, "kept": true}] (a d100
## becomes a tens die and a units die; sizes without a physical die, like d7, aren't thrown). outcome:
## {"crit": bool, "fumble": bool} for the flourish on the counting d20.
func roll(faces: Array, dice_set: Dictionary, outcome: Dictionary = {}) -> void:
	clear()
	_dice_set = dice_set
	_outcome = outcome
	_plan = expand(faces)
	values = []
	for p: Dictionary in _plan:
		values.append(int(p["value"]))
	if _plan.is_empty():
		roll_finished.emit(values)
		return
	busy = true
	for i in range(_plan.size()):
		var v := DieVisual.new()
		v.setup(String(_plan[i]["kind"]), dice_set, _mm())
		v.visible = false
		_dice_root.add_child(v)
		dice.append(v)
	if fast_dice:
		_place_at_rest(true)
		_finish()
		return
	_start_presim()


## Shows a set's dice resting in a neat arc (Workshop preview, gallery shots). No signals.
func show_display(dice_set: Dictionary, kinds: Array[String] = ["d4", "d6", "d8", "d10", "d100", "d12", "d20"], show_values: Array[int] = []) -> void:
	clear()
	_dice_set = dice_set
	_plan = []
	for i in range(kinds.size()):
		var kind := kinds[i]
		var top := show_values[i] if i < show_values.size() else _display_value(kind)
		_plan.append({"kind": kind, "value": top, "kept": true})
	for p: Dictionary in _plan:
		var v := DieVisual.new()
		v.setup(String(p["kind"]), dice_set, _mm())
		_dice_root.add_child(v)
		dice.append(v)
	_place_at_rest(false)


## Removes every die and stops any throw.
func clear() -> void:
	_stop_presim()
	set_process(false)
	_replay_t = -1.0
	for v: DieVisual in dice:
		v.queue_free()
	dice.clear()
	for c: Node in _fx_root.get_children():
		c.queue_free()
	busy = false


## Turns a roll's dice into physical dice: d100 -> tens die + units d10; unsupported sizes dropped.
static func expand(faces: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for f: Variant in faces:
		var face: Dictionary = f
		var sides := int(face.get("sides", 0))
		var value := int(face.get("value", 1))
		var kept := bool(face.get("kept", true))
		if sides == 100:
			var tens := 0 if value == 100 else (value / 10) * 10
			var units := 0 if value == 100 else value % 10
			out.append({"kind": "d100", "value": tens, "kept": kept})
			out.append({"kind": "d10", "value": units if units > 0 else 10, "kept": kept})
			continue
		var kind := DieGeometry.kind_for_sides(sides)
		if kind.is_empty():
			continue
		out.append({"kind": kind, "value": value, "kept": kept})
	return out


## Lining and colour of the tray: {"surface": "felt" | "velvet" | "leather" | "wood", "color": "#rrggbb"}.
func set_tray_style(style: Dictionary) -> void:
	if _floor_mat == null:
		return
	var text := String(style.get("color", "#1d3b2c"))
	_floor_mat.set_shader_parameter("base_color", Color.html(text) if Color.html_is_valid(text) else Color("1d3b2c"))
	_floor_mat.set_shader_parameter("surface", maxi(SURFACES.find(String(style.get("surface", "felt"))), 0))


func tray_size() -> Vector2:
	var t: Dictionary = tunables.get("tray", {})
	return Vector2(float(t.get("width", 7.2)), float(t.get("depth", 4.6)))


# ------------------------------------------------------------------------------------------------ the hidden throw

func _start_presim() -> void:
	var t: Dictionary = tunables.get("throw", {})
	var size := tray_size()
	var mat := PhysicsMaterial.new()
	mat.friction = float(tunables.get("friction", 0.55))
	mat.bounce = float(tunables.get("bounce", 0.3))
	var spread := float(t.get("spread", 0.9))
	var from_left := String(t.get("start_from", "left")) == "left"
	var dir := 1.0 if from_left else -1.0
	_frames = []
	_impacts = []
	_last_vel = []
	_nudges = []
	for i in range(_plan.size()):
		var body := RigidBody3D.new()
		body.name = "SimDie%d" % i
		body.collision_layer = DICE_LAYER
		body.collision_mask = TRAY_LAYER | DICE_LAYER
		body.mass = float(tunables.get("die_mass", 0.35))
		body.gravity_scale = float(tunables.get("gravity_scale", 2.6))
		body.linear_damp = float(tunables.get("linear_damp", 0.1))
		body.angular_damp = float(tunables.get("angular_damp", 0.5))
		body.continuous_cd = true
		body.physics_material_override = mat
		var shape := CollisionShape3D.new()
		var hull := ConvexPolygonShape3D.new()
		hull.points = dice[i].hull
		shape.shape = hull
		body.add_child(shape)
		add_child(body)
		var lane := (float(i) - (_plan.size() - 1) * 0.5) * 0.45
		var start := Vector3(-dir * (size.x * 0.5 - 0.7), float(t.get("start_height", 1.5)) + _rng.randf_range(0.0, 0.5), clampf(lane + _rng.randf_range(-spread, spread) * 0.5, -size.y * 0.35, size.y * 0.35))
		body.global_transform = Transform3D(Basis(_random_quat()), start)
		var aim := Vector3(dir, -0.15, _rng.randf_range(-0.25, 0.25)).normalized()
		body.linear_velocity = aim * _rng.randf_range(float(t.get("speed_min", 5.5)), float(t.get("speed_max", 7.5)))
		body.angular_velocity = Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-1, 1), _rng.randf_range(-1, 1)).normalized() * _rng.randf_range(float(t.get("spin_min", 14.0)), float(t.get("spin_max", 26.0)))
		_sim.append(body)
		_frames.append([body.global_transform])
		_last_vel.append(body.linear_velocity)
		_nudges.append(0)
	_tick = 0
	_still_ticks = 0
	_presim = true
	_speed_up_engine()
	set_physics_process(true)


func _physics_process(_delta: float) -> void:
	if not _presim:
		return
	_tick += 1
	var settle: Dictionary = tunables.get("settle", {})
	var imp: Dictionary = tunables.get("impact", {})
	var all_still := true
	for i in range(_sim.size()):
		var b := _sim[i]
		var frames: Array = _frames[i]
		frames.append(b.global_transform)
		var dv := (b.linear_velocity - _last_vel[i]).length()
		_last_vel[i] = b.linear_velocity
		if dv > float(imp.get("min_delta_v", 0.9)) and _tick > 1:
			var recent := false
			for k in range(_impacts.size() - 1, -1, -1):
				var e: Dictionary = _impacts[k]
				if int(e["die"]) == i and _tick - int(e["tick"]) < int(imp.get("min_gap_ticks", 4)):
					recent = true
					break
			if not recent:
				_impacts.append({"tick": _tick, "die": i, "strength": clampf(dv / float(imp.get("full_delta_v", 7.0)), 0.05, 1.0), "pos": b.global_position})
		var still := b.sleeping or (b.linear_velocity.length() < float(settle.get("linear", 0.03)) and b.angular_velocity.length() < float(settle.get("angular", 0.12)))
		all_still = all_still and still
	_still_ticks = _still_ticks + 1 if all_still else 0
	var timed_out := _tick > int(float(settle.get("max_seconds", 7.0)) * 60.0)
	if _still_ticks >= int(settle.get("ticks", 14)) or timed_out:
		if not timed_out and _nudge_cocked(settle):
			_still_ticks = 0
			return
		_finish_presim()


## Leaning dice get a small push (hidden), so every die rests flat on a face. True if any was pushed.
func _nudge_cocked(settle: Dictionary) -> bool:
	var pushed := false
	for i in range(_sim.size()):
		var b := _sim[i]
		var up_local := b.global_transform.basis.inverse() * Vector3.UP
		var q := DieGeometry.rest_quality(dice[i].table, up_local)
		if q < float(settle.get("cocked_dot", 0.985)) and _nudges[i] < int(settle.get("max_nudges", 4)):
			_nudges[i] += 1
			b.sleeping = false
			b.apply_central_impulse(Vector3(_rng.randf_range(-0.4, 0.4), 1.1, _rng.randf_range(-0.4, 0.4)) * b.mass)
			b.angular_velocity = Vector3(_rng.randf_range(-6, 6), _rng.randf_range(-3, 3), _rng.randf_range(-6, 6))
			pushed = true
	return pushed


func _finish_presim() -> void:
	_presim = false
	set_physics_process(false)
	_restore_engine()
	_replay_ticks = 0
	for i in range(_sim.size()):
		var frames: Array = _frames[i]
		_replay_ticks = maxi(_replay_ticks, frames.size())
		var final_t: Transform3D = frames.back()
		var up_local := final_t.basis.orthonormalized().inverse() * Vector3.UP
		var landed := DieGeometry.read_up(dice[i].table, up_local)
		var landed_dir: Vector3 = landed.get("dir", Vector3.UP)
		dice[i].set_symmetry(DieGeometry.symmetry_to(dice[i].table, int(_plan[i]["value"]), landed_dir))
		dice[i].global_transform = Transform3D(final_t.basis.orthonormalized(), final_t.origin)
		dice[i].visible = true
		var fx := DiceFx.trail(String((_dice_set.get("effects", {}) as Dictionary).get("trail", "none")), DiceStyle.color(DiceSet.style_for(_dice_set, dice[i].kind), "glow_color"), dice[i].radius_world / 0.3)
		if fx != null:
			_fx_root.add_child(fx)
			dice[i].trail = fx
	_stop_presim()
	_landed = []
	for i in range(dice.size()):
		_landed.append(false)
	_next_impact = 0
	_replay_t = 0.0
	_apply_frame(0.0)
	set_process(true)


func _process(delta: float) -> void:
	if _replay_t < 0.0:
		return
	_replay_t += delta
	var f := _replay_t * 60.0
	_apply_frame(f)
	while _next_impact < _impacts.size() and float(int(_impacts[_next_impact]["tick"])) <= f:
		var e: Dictionary = _impacts[_next_impact]
		var i := int(e["die"])
		var pos: Vector3 = e["pos"]
		impact.emit(float(e["strength"]), pos, String(_dice_set.get("sound", "stone")))
		if not _landed[i] and pos.y < dice[i].radius_world * 1.6:
			_landed[i] = true
			_landing_fx(dice[i], pos)
		_next_impact += 1
	if f >= float(_replay_ticks - 1):
		set_process(false)
		_replay_t = -1.0
		for v: DieVisual in dice:
			if v.trail != null:
				v.trail.emitting = false
		_finish()


func _apply_frame(f: float) -> void:
	var k := int(floor(f))
	var w := f - k
	for i in range(dice.size()):
		var frames: Array = _frames[i]
		var a: Transform3D = frames[mini(k, frames.size() - 1)]
		var b: Transform3D = frames[mini(k + 1, frames.size() - 1)]
		var t := a.interpolate_with(b, w)
		dice[i].global_transform = Transform3D(t.basis.orthonormalized(), t.origin)
		if dice[i].trail != null:
			var speed := (b.origin - a.origin).length() * 60.0
			dice[i].trail.global_position = t.origin
			dice[i].trail.emitting = speed > 1.2


## Every die has landed: read them, dim dropped dice, flourish, and report.
func _finish() -> void:
	busy = false
	var crit_done := false
	for i in range(dice.size()):
		var v := dice[i]
		v.visible = true
		var shown := v.top_entry()
		die_landed.emit(i, int(shown.get("value", 0)))
		if not bool(_plan[i]["kept"]):
			v.set_dim(1.0)
		if not crit_done and v.kind == "d20" and bool(_plan[i]["kept"]) and (bool(_outcome.get("crit", false)) or bool(_outcome.get("fumble", false))):
			crit_done = true
			_flourish(v, bool(_outcome.get("crit", false)))
	roll_finished.emit(values)


func _flourish(v: DieVisual, crit: bool) -> void:
	var effects: Dictionary = _dice_set.get("effects", {})
	var kind := String(effects.get("crit" if crit else "fumble", "golden_burst" if crit else "smoke"))
	var at := v.global_position
	flourish.emit(&"crit" if crit else &"fumble", at)
	if kind == "none":
		return
	var colors := {"golden_burst": Color(1.0, 0.78, 0.35), "arcane_nova": Color(0.62, 0.45, 1.0), "fireworks": Color(1.0, 0.5, 0.8), "inferno": Color(1.0, 0.42, 0.1),
		"smoke": Color(0.5, 0.45, 0.55), "crack": Color(0.75, 0.08, 0.1), "fizzle": Color(0.5, 0.55, 0.7)}
	var c: Color = colors.get(kind, Color(1, 0.8, 0.4))
	if crit:
		DiceFx.flash_light(_fx_root, at + Vector3(0, 0.6, 0), c, 6.0, 1.6, 4.0)
		DiceFx.burst(_fx_root, at, kind, c, 1.3)
		if kind == "arcane_nova":
			DiceFx.ripple(_fx_root, Vector3(at.x, 0.0, at.z), c, 3.0)
		v.set_flash(1.0)
		var t := v.create_tween()
		var base := v.position
		t.tween_property(v, "position", base + Vector3(0, v.radius_world * 1.6, 0), 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		t.tween_property(v, "position", base, 0.5).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
		var glow_tween := v.create_tween()
		glow_tween.tween_method(v.set_flash, 1.0, 0.0, 1.8)
	else:
		DiceFx.flash_light(_fx_root, at + Vector3(0, 0.5, 0), c, 3.0, 1.2, 3.0)
		DiceFx.burst(_fx_root, at, kind, c, 1.0)
		var t := v.create_tween()
		var s := v.scale
		t.tween_property(v, "scale", s * Vector3(1.12, 0.82, 1.12), 0.12)
		t.tween_property(v, "scale", s, 0.4).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)


func _landing_fx(v: DieVisual, at: Vector3) -> void:
	var kind := String((_dice_set.get("effects", {}) as Dictionary).get("landing", "dust"))
	var floor_at := Vector3(at.x, 0.02, at.z)
	var c := DiceStyle.color(DiceSet.style_for(_dice_set, v.kind), "glow_color")
	match kind:
		"dust":
			DiceFx.burst(_fx_root, floor_at, "dust", c, 0.6)
		"sparks":
			DiceFx.burst(_fx_root, floor_at, "sparks", Color(1.0, 0.8, 0.45), 0.5)
		"ripple":
			DiceFx.ripple(_fx_root, floor_at, c, 1.2)
		"flash":
			DiceFx.flash_light(_fx_root, floor_at + Vector3(0, 0.3, 0), c, 2.0, 0.5, 1.6)


## Fast dice and displays: every die placed at rest with its value on top, in a row (or a gentle arc).
func _place_at_rest(random_yaw: bool) -> void:
	var size := tray_size()
	var spacing := float((tunables.get("display", {}) as Dictionary).get("spacing", 0.95))
	var count := dice.size()
	var per_row := maxi(1, int(floor((size.x - 1.0) / spacing)))
	for i in range(count):
		var v := dice[i]
		var row := i / per_row
		var col := i % per_row
		var in_row := mini(per_row, count - row * per_row)
		var x := (float(col) - (in_row - 1) * 0.5) * spacing
		var z := (float(row) - (ceilf(float(count) / per_row) - 1) * 0.5) * spacing * 1.1 + absf(x) * 0.12
		var target := DieGeometry.symmetry_to(v.table, int(_plan[i]["value"]), v.table[0]["dir"] as Vector3)
		v.set_symmetry(target)
		var up_dir: Vector3 = v.table[0]["dir"]
		var yaw := _rng.randf_range(-0.6, 0.6) if random_yaw else (float(col) - (in_row - 1) * 0.5) * -0.12
		var b := Basis(Vector3.UP, yaw) * Basis(Quaternion(up_dir, Vector3.UP))
		var lift := -v.lowest_offset(b)
		v.global_transform = Transform3D(b, Vector3(x, lift + 0.002, z))
		v.visible = true


func _display_value(kind: String) -> int:
	match kind:
		"d100":
			return 0
		"d10":
			return 10
		"d3":
			return 3
	return int(kind.trim_prefix("d"))


func _stop_presim() -> void:
	if _presim:
		_presim = false
		set_physics_process(false)
		_restore_engine()
	for b: RigidBody3D in _sim:
		if is_instance_valid(b):
			b.queue_free()
	_sim.clear()


## The hidden throw runs faster than real time: each frame runs several fixed 1/60 s physics steps.
func _speed_up_engine() -> void:
	if not _saved_engine.is_empty():
		return
	var p: Dictionary = tunables.get("presim", {})
	var k := int(p.get("speedup", 16))
	_saved_engine = {"time_scale": Engine.time_scale, "ticks": Engine.physics_ticks_per_second, "max_steps": Engine.max_physics_steps_per_frame}
	Engine.physics_ticks_per_second = 60 * k
	Engine.time_scale = float(k)
	Engine.max_physics_steps_per_frame = int(p.get("max_steps_per_frame", k + 4))


func _restore_engine() -> void:
	if _saved_engine.is_empty():
		return
	Engine.time_scale = float(_saved_engine["time_scale"])
	Engine.physics_ticks_per_second = int(_saved_engine["ticks"])
	Engine.max_physics_steps_per_frame = int(_saved_engine["max_steps"])
	_saved_engine = {}


func _mm() -> float:
	return float(tunables.get("mm_to_world", 0.024))


func _random_quat() -> Quaternion:
	var u1 := _rng.randf()
	var u2 := _rng.randf() * TAU
	var u3 := _rng.randf() * TAU
	return Quaternion(sqrt(1.0 - u1) * sin(u2), sqrt(1.0 - u1) * cos(u2), sqrt(u1) * sin(u3), sqrt(u1) * cos(u3))


# ------------------------------------------------------------------------------------------------ the tray

func _build_tray() -> void:
	var t: Dictionary = tunables.get("tray", {})
	var w := float(t.get("width", 7.2))
	var d := float(t.get("depth", 4.6))
	var wall_h := float(t.get("wall_height", 0.62))
	var wall_t := float(t.get("wall_thickness", 0.34))
	var lid_h := float(t.get("lid_height", 3.4))
	_floor_mat = ShaderMaterial.new()
	_floor_mat.shader = SURFACE_SHADER
	_floor_mat.set_shader_parameter("base_color", Color("1d3b2c"))
	_floor_mat.set_shader_parameter("surface", 0)
	_wood_mat = ShaderMaterial.new()
	_wood_mat.shader = SURFACE_SHADER
	_wood_mat.set_shader_parameter("base_color", Color("6b4226"))
	_wood_mat.set_shader_parameter("surface", 3)
	_wood_mat.set_shader_parameter("scale", 0.6)
	var body := StaticBody3D.new()
	body.name = "Tray"
	body.collision_layer = TRAY_LAYER
	body.collision_mask = 0
	var pm := PhysicsMaterial.new()
	pm.friction = float(tunables.get("friction", 0.55)) + 0.15
	pm.bounce = float(tunables.get("bounce", 0.3))
	body.physics_material_override = pm
	add_child(body)
	# Floor: a thick slab whose top is y = 0.
	_box(body, Vector3(w + wall_t * 2.0, 0.6, d + wall_t * 2.0), Vector3(0, -0.3, 0), _floor_mat, true)
	# Walls.
	var hw := w * 0.5 + wall_t * 0.5
	var hd := d * 0.5 + wall_t * 0.5
	_box(body, Vector3(wall_t, wall_h, d + wall_t * 2.0), Vector3(-hw, wall_h * 0.5, 0), _wood_mat, true)
	_box(body, Vector3(wall_t, wall_h, d + wall_t * 2.0), Vector3(hw, wall_h * 0.5, 0), _wood_mat, true)
	_box(body, Vector3(w, wall_h, wall_t), Vector3(0, wall_h * 0.5, -hd), _wood_mat, true)
	_box(body, Vector3(w, wall_h, wall_t), Vector3(0, wall_h * 0.5, hd), _wood_mat, true)
	# Invisible walls above the rim and a lid, so no die can leave the tray.
	var tall := lid_h - wall_h
	for spec: Array in [[Vector3(wall_t, tall, d), Vector3(-hw, wall_h + tall * 0.5, 0)], [Vector3(wall_t, tall, d), Vector3(hw, wall_h + tall * 0.5, 0)],
			[Vector3(w, tall, wall_t), Vector3(0, wall_h + tall * 0.5, -hd)], [Vector3(w, tall, wall_t), Vector3(0, wall_h + tall * 0.5, hd)],
			[Vector3(w + wall_t * 2.0, 0.3, d + wall_t * 2.0), Vector3(0, lid_h + 0.15, 0)]]:
		_box(body, spec[0], spec[1], null, false)
	# A darker felt-edge strip where the lining meets the wood gives the tray depth.
	var outer := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(w + wall_t * 2.0 + 3.0, d + wall_t * 2.0 + 3.0)
	outer.mesh = plane
	var table_mat := ShaderMaterial.new()
	table_mat.shader = SURFACE_SHADER
	table_mat.set_shader_parameter("base_color", Color("2a1a10"))
	table_mat.set_shader_parameter("surface", 3)
	table_mat.set_shader_parameter("scale", 0.35)
	outer.material_override = table_mat
	outer.position = Vector3(0, -0.62, 0)
	outer.name = "Table"
	add_child(outer)


func _box(body: StaticBody3D, size: Vector3, at: Vector3, mat: Material, visible_mesh: bool) -> void:
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	cs.position = at
	body.add_child(cs)
	if visible_mesh:
		var mi := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = size
		mi.mesh = box
		mi.material_override = mat
		mi.position = at
		add_child(mi)
