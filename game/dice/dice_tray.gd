class_name DiceTray
extends Node3D
## The shared 3D dice tray (Phase 6.3): everyone's dice, thrown into one felt-lined tray, each landing on the
## result the host already decided.
##
## How a die lands on a decided number without ever changing the physics or the engine's clock:
## 1. the throw is simulated hidden, in real time (Jolt), and recorded, while the dice rattle in the roller's
##    hand for a moment (`stream.delay`, dice_physics.json);
## 2. the recording plays back that much later. Once the hidden run is at rest, the face that ended on top of
##    each die is known, and the die's numbers are turned inside its body by a symmetry of its shape that carries
##    the decided face there (DieGeometry.symmetry_to). The collision shape maps onto itself, so the recorded
##    motion stays exactly right; the turn happens at a replay frame where the die spins fast, so it can't be
##    seen. Leaning dice are nudged in the hidden run, so none rest on an edge.
## Nothing else in the game is slowed or sped up, so the live table keeps running smoothly.
##
## Many rollers at once (group checks, initiative): each roller gets a lane of the tray, a name tag and their
## own dice set. All throws share one hidden physics world shown with the same delay, so dice from different
## rollers collide naturally, and dice at rest stay solid for later throws. A hidden roll the viewer may not see
## shows only as a little DM screen with a muffled rattle: no faces, and no values ever reach the tray.
##
## Signals for the effects director (DiceFeel), the audio and the UI are below. `fast_dice` / `reduced_motion`
## put the dice straight down at rest.

signal throw_started(roller_id: String, dice: Array)
signal impact(strength: float, position: Vector3, sound: String, in_cup: bool)
signal die_touched_down(die: DieVisual, position: Vector3)
signal die_settled(die: DieVisual, value: int)
signal throw_finished(roller_id: String, values: Array)
signal flourish(kind: StringName, die: DieVisual)
signal shake_started(roller_id: String, cup: Node3D)
signal shake_ended(roller_id: String)
## A throw's dice are all at rest: how the roll turned out, for the reveal effects and stings (DiceFeel).
## outcome: {"crit", "fumble" (natural 20 / natural 1 on the kept d20), "result": "success" | "failure" | ""
## ("" when there's no DC or this viewer may not know it), "kind": "attack" | "save" | "check" | "skill" |
## "initiative" | "death_save" | "damage" | "custom", "max": bool (every damage die at its highest),
## "damage_type": String, "total": int, "label": String}. dice: the roller's DieVisuals.
signal outcome_revealed(roller_id: String, outcome: Dictionary, dice: Array)
## Older single-roller signals (Workshop, demos): every finished throw, and each die as it lands.
signal roll_finished(values: Array)
signal die_landed(index: int, value: int)

const PHYSICS_PATH := "res://game/dice/data/dice_physics.json"
const TRAY_LAYER := 1
const DICE_LAYER := 2
const MAX_DICE := 72
const SOLO := "_solo"

@export var fast_dice := false
@export var throw_seed := 0  # 0 = a different throw every time (throws are cosmetic; results come from the host)
## Effects the tray draws itself (dust, crit burst). Turn off when a DiceFeel director is attached.
@export var own_effects := true

var reduced_motion := false
var tunables: Dictionary = {}
var busy := false
var dice: Array[DieVisual] = []      # every die in the tray, oldest first
var values: Array[int] = []          # the last throw's values (single-roller API)
var last_receipt: Dictionary = {}
var board: DiceBoard
var fx_root: Node3D

var _rng := RandomNumberGenerator.new()
var _dice_root: Node3D
var _throws: Dictionary = {}          # roller id -> _Throw
var _lane_order: PackedStringArray = []
var _last_us := 0
var _tag_font: Font


## One roller's throw.
class _Throw:
	extends RefCounted
	var roller_id := ""
	var plan: Array[Dictionary] = []      # {"kind", "value", "kept"}
	var dice: Array[DieVisual] = []
	var bodies: Array[RigidBody3D] = []
	var frames: Array = []                # per die: Array of Transform3D, one per physics tick
	var spins: Array = []                 # per die: Array of angular speed per tick (airborne counts more)
	var last_fast: Array[int] = []        # per die: the last tick it spun fast (-1: never)
	var impacts: Array[Dictionary] = []   # {"tick", "die", "strength", "pos"}
	var last_vel: Array[Vector3] = []
	var nudges: Array[int] = []
	var touched: Array[bool] = []
	var swap_at: Array[int] = []          # per die: the replay frame where its numbers turn
	var swap_basis: Array[Basis] = []
	var swapped: Array[bool] = []
	var next_impact := 0
	var tick := 0
	var still_ticks := 0
	var start_us := 0
	var play_pos := -1.0                  # replay position in ticks; < 0 while the dice are still in the hand
	var next_rattle_us := 0
	var state := "sim"                    # sim (hidden run going), settled (hidden run at rest), rest
	var dice_set: Dictionary = {}
	var outcome: Dictionary = {}
	var label := ""
	var color := Color.WHITE
	var glows := false
	var tag: Label3D
	var statics: Array[StaticBody3D] = []
	var extras: Array[Node] = []
	var rng := RandomNumberGenerator.new()
	var cup: Node3D                       # the see-through cup the dice rattle in before the throw
	var cup_base := Vector3.ZERO


func _ready() -> void:
	tunables = JsonUtil.read_file(PHYSICS_PATH).value_or({})
	_rng.seed = throw_seed if throw_seed != 0 else int(Time.get_ticks_usec())
	_build_tray()
	_dice_root = Node3D.new()
	_dice_root.name = "Dice"
	add_child(_dice_root)
	fx_root = Node3D.new()
	fx_root.name = "Fx"
	add_child(fx_root)
	set_physics_process(false)
	set_process(false)


# ------------------------------------------------------------------------------------------------ public API

## Throws one roller's dice into their lane. faces: RollResult.dice_faces() ([{"sides", "value", "kept"}]).
## options: {"label": "Aria", "color": Color, "glows": bool (the DM's dice), "outcome": {"crit", "fumble"},
## "fast": bool, "seed": int (same seed, same throw)}. Replaces that roller's previous dice.
func throw_for(roller_id: String, faces: Array, dice_set: Dictionary, options: Dictionary = {}) -> void:
	clear_roller(roller_id)
	var t := _Throw.new()
	t.roller_id = roller_id
	t.dice_set = dice_set
	t.outcome = options.get("outcome", {})
	t.label = String(options.get("label", ""))
	t.color = options.get("color", Color(0.94, 0.9, 0.81)) as Color
	t.glows = bool(options.get("glows", false))
	# The same seed (e.g. from the roll's receipt) gives the same throw on every screen while the tray is quiet.
	var given := int(options.get("seed", 0))
	t.rng.seed = given if given != 0 else _rng.randi()
	t.plan = expand(faces)
	_lane_of(roller_id)
	_throws[roller_id] = t
	busy = true
	if t.plan.is_empty():
		_finish_throw(t)
		return
	for p: Dictionary in t.plan:
		var v := DieVisual.new()
		v.setup(String(p["kind"]), dice_set, _mm(), t.glows)
		v.roller_id = roller_id
		v.kept = bool(p["kept"])
		v.value = int(p["value"])
		v.visible = false
		_dice_root.add_child(v)
		t.dice.append(v)
		dice.append(v)
	_trim()
	if fast_dice or reduced_motion or bool(options.get("fast", false)):
		_place_throw_at_rest(t, true)
		_finish_throw(t)
		return
	_start_sim(t)


## A roll whose faces this viewer may not see (a hidden DM roll): a DM screen and a muffled rattle, no dice.
func screen_roll(roller_id: String, label: String = "The DM rolls behind the screen") -> void:
	clear_roller(roller_id)
	var t := _Throw.new()
	t.roller_id = roller_id
	t.label = label
	t.state = "rest"
	_throws[roller_id] = t
	var lane := _lane_rect(_lane_of(roller_id))
	var screen := _dm_screen()
	add_child(screen)
	screen.position = Vector3(lane.get_center().x, 0.0, lane.get_center().y)
	t.extras.append(screen)
	t.tag = _make_tag(label, Color("e3ac5c"))
	t.tag.position = screen.position + Vector3(0, 1.35, 0)
	add_child(t.tag)
	var tw := create_tween()
	for i in range(6):
		tw.tween_interval(0.09 + _rng.randf_range(0.0, 0.08))
		tw.tween_callback(func() -> void:
			if is_instance_valid(screen) and screen.is_inside_tree():
				impact.emit(_rng.randf_range(0.15, 0.45), screen.global_position, "wood", true))
	throw_finished.emit(roller_id, [])


## Throws a finished roll (RollResult) as the single roller (the whole tray).
func roll_result(result: RollResult, dice_set: Dictionary) -> void:
	last_receipt = result.receipt
	roll(result.dice_faces(), dice_set, {"crit": result.crit, "fumble": result.fumble, "natural": result.natural})


## Single-roller throw across the whole tray (clears the tray first). See throw_for for faces and outcome.
func roll(faces: Array, dice_set: Dictionary, outcome: Dictionary = {}) -> void:
	clear()
	values = []
	for p: Dictionary in expand(faces):
		values.append(int(p["value"]))
	throw_for(SOLO, faces, dice_set, {"outcome": outcome, "glows": _is_dm_set(dice_set)})


## Shows a set's dice resting in a neat cluster (Workshop preview, gallery shots). No signals.
func show_display(dice_set: Dictionary, kinds: Array[String] = ["d4", "d6", "d8", "d10", "d100", "d12", "d20"], show_values: Array[int] = [], compact: bool = true) -> void:
	clear()
	var t := _Throw.new()
	t.roller_id = SOLO
	t.dice_set = dice_set
	t.glows = _is_dm_set(dice_set)
	for i in range(kinds.size()):
		var top := show_values[i] if i < show_values.size() else _display_value(kinds[i])
		t.plan.append({"kind": kinds[i], "value": top, "kept": true})
	for p: Dictionary in t.plan:
		var v := DieVisual.new()
		v.setup(String(p["kind"]), dice_set, _mm(), t.glows)
		v.roller_id = SOLO
		v.value = int(p["value"])
		v.dice_set = dice_set
		_dice_root.add_child(v)
		t.dice.append(v)
		dice.append(v)
	_throws[SOLO] = t
	t.state = "rest"
	_place_throw_at_rest(t, false, compact)


## Removes one roller's dice (and name tag).
func clear_roller(roller_id: String) -> void:
	if not _throws.has(roller_id):
		return
	var t: _Throw = _throws[roller_id]
	_throws.erase(roller_id)
	for b: RigidBody3D in t.bodies:
		if is_instance_valid(b):
			b.queue_free()
	t.bodies.clear()
	for v: DieVisual in t.dice:
		dice.erase(v)
		v.queue_free()
	for s: StaticBody3D in t.statics:
		s.queue_free()
	for n: Node in t.extras:
		if is_instance_valid(n):
			n.queue_free()
	if t.cup != null and is_instance_valid(t.cup):
		t.cup.queue_free()
	if t.tag != null:
		t.tag.queue_free()
	_update_busy()


## Removes every die and stops every throw.
func clear() -> void:
	for id: String in _throws.keys():
		clear_roller(id)
	for c: Node in fx_root.get_children():
		c.queue_free()
	busy = false


## Sets the lane order (a group roll: everyone asked, in order), so lanes don't depend on who rolls first.
func set_lanes(roller_ids: Array) -> void:
	_lane_order = PackedStringArray()
	for id: Variant in roller_ids:
		_lane_order.append(String(id))


## Who has dice in the tray right now.
func rollers() -> PackedStringArray:
	return PackedStringArray(_throws.keys())


func dice_of(roller_id: String) -> Array[DieVisual]:
	var out: Array[DieVisual] = []
	if _throws.has(roller_id):
		out.assign((_throws[roller_id] as _Throw).dice)
	return out


## Whether that roller's dice are all at rest.
func is_settled(roller_id: String) -> bool:
	return _throws.has(roller_id) and (_throws[roller_id] as _Throw).state == "rest"


## The tray area (x, z rectangle) for a roller's lane.
func lane_rect_of(roller_id: String) -> Rect2:
	return _lane_rect(_lane_of(roller_id))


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
	if board != null:
		board.set_tray_style(style)


func tray_size() -> Vector2:
	var t: Dictionary = tunables.get("tray", {})
	return Vector2(float(t.get("width", 7.2)), float(t.get("depth", 4.6)))


# ------------------------------------------------------------------------------------------------ the hidden run

## Starts a throw's hidden run: invisible bodies in the tray's physics world, recorded every tick.
func _start_sim(t: _Throw) -> void:
	var th: Dictionary = tunables.get("throw", {})
	var mat := PhysicsMaterial.new()
	mat.friction = float(tunables.get("friction", 0.55))
	mat.bounce = float(tunables.get("bounce", 0.3))
	var solo := t.roller_id == SOLO or _active_lane_count() <= 1
	var lane := _lane_rect(_lane_of(t.roller_id))
	for i in range(t.dice.size()):
		var body := RigidBody3D.new()
		body.collision_layer = DICE_LAYER
		body.collision_mask = TRAY_LAYER | DICE_LAYER
		body.mass = float(tunables.get("die_mass", 0.35))
		body.gravity_scale = float(tunables.get("gravity_scale", 2.6))
		body.linear_damp = float(tunables.get("linear_damp", 0.1))
		body.angular_damp = float(tunables.get("angular_damp", 0.5))
		body.continuous_cd = true
		body.physics_material_override = mat
		var shape := CollisionShape3D.new()
		shape.shape = t.dice[i].collision_shape()
		body.add_child(shape)
		add_child(body)
		var start: Vector3
		var vel: Vector3
		var spread := float(th.get("spread", 0.9))
		if solo:
			var size := tray_size()
			var lane_z := (float(i) - (t.dice.size() - 1) * 0.5) * 0.45
			start = Vector3(-(size.x * 0.5 - 0.7), float(th.get("start_height", 1.5)) + t.rng.randf_range(0.0, 0.5), clampf(lane_z + t.rng.randf_range(-spread, spread) * 0.5, -size.y * 0.35, size.y * 0.35))
			vel = Vector3(1.0, -0.15, t.rng.randf_range(-0.25, 0.25)).normalized() * t.rng.randf_range(float(th.get("speed_min", 5.5)), float(th.get("speed_max", 7.5)))
		else:
			var c := lane.get_center()
			var span := lane.size
			var k := float(i) - (t.dice.size() - 1) * 0.5
			start = Vector3(c.x - span.x * 0.32 + t.rng.randf_range(-0.1, 0.1), 1.3 + t.rng.randf_range(0.0, 0.5) + i * 0.08, clampf(c.y + k * 0.32, lane.position.y + 0.35, lane.end.y - 0.35))
			vel = Vector3(t.rng.randf_range(1.8, 3.0) * span.x / 3.6, -1.2, t.rng.randf_range(-0.6, 0.6))
		body.global_transform = Transform3D(Basis(_random_quat(t.rng)), start)
		body.linear_velocity = vel
		body.angular_velocity = Vector3(t.rng.randf_range(-1, 1), t.rng.randf_range(-1, 1), t.rng.randf_range(-1, 1)).normalized() * t.rng.randf_range(float(th.get("spin_min", 14.0)), float(th.get("spin_max", 26.0)))
		t.bodies.append(body)
		t.frames.append([body.global_transform])
		t.spins.append([body.angular_velocity.length() * 1.5])
		t.last_fast.append(0)
		t.last_vel.append(body.linear_velocity)
		t.nudges.append(0)
		t.touched.append(false)
		t.swap_at.append(-1)
		t.swap_basis.append(Basis.IDENTITY)
		t.swapped.append(false)
	t.state = "sim"
	t.start_us = Time.get_ticks_usec()
	t.play_pos = -1.0
	t.next_rattle_us = t.start_us
	var mouth := Vector3.ZERO
	for fr: Variant in t.frames:
		mouth += ((fr as Array)[0] as Transform3D).origin
	t.cup_base = mouth / maxf(t.frames.size(), 1.0) + Vector3(-0.15, -0.25, 0.0)
	t.cup = _make_cup(t)
	add_child(t.cup)
	t.cup.position = t.cup_base
	shake_started.emit(t.roller_id, t.cup)
	set_physics_process(true)
	set_process(true)


func _physics_process(_delta: float) -> void:
	var any := false
	var settle: Dictionary = tunables.get("settle", {})
	var imp: Dictionary = tunables.get("impact", {})
	var fast := float((tunables.get("stream", {}) as Dictionary).get("swap_spin", 7.0))
	for id: String in _throws.keys():
		var t: _Throw = _throws[id]
		if t.state != "sim" or t.bodies.is_empty():
			continue
		any = true
		t.tick += 1
		var all_still := true
		for i in range(t.bodies.size()):
			var b := t.bodies[i]
			(t.frames[i] as Array).append(b.global_transform)
			var spin := b.angular_velocity.length() * (1.5 if b.global_position.y > t.dice[i].radius_world * 1.3 else 1.0)
			(t.spins[i] as Array).append(spin)
			if spin >= fast:
				t.last_fast[i] = t.tick
			var dv := (b.linear_velocity - t.last_vel[i]).length()
			t.last_vel[i] = b.linear_velocity
			if dv > float(imp.get("min_delta_v", 0.9)) and t.tick > 1:
				var recent := false
				for k in range(t.impacts.size() - 1, -1, -1):
					var e: Dictionary = t.impacts[k]
					if int(e["die"]) == i and t.tick - int(e["tick"]) < int(imp.get("min_gap_ticks", 4)):
						recent = true
						break
				if not recent:
					t.impacts.append({"tick": t.tick, "die": i, "strength": clampf(dv / float(imp.get("full_delta_v", 7.0)), 0.05, 1.0), "pos": b.global_position})
			var still := b.sleeping or (b.linear_velocity.length() < float(settle.get("linear", 0.03)) and b.angular_velocity.length() < float(settle.get("angular", 0.12)))
			all_still = all_still and still
		t.still_ticks = t.still_ticks + 1 if all_still else 0
		var timed_out := t.tick > int(float(settle.get("max_seconds", 7.0)) * 60.0)
		if t.still_ticks >= int(settle.get("ticks", 14)) or timed_out:
			if not timed_out and _nudge_cocked(t, settle):
				t.still_ticks = 0
				continue
			_settle_sim(t)
	if not any:
		set_physics_process(false)


## Leaning dice get a small push (hidden), so every die rests flat. True if any was pushed.
func _nudge_cocked(t: _Throw, settle: Dictionary) -> bool:
	var pushed := false
	for i in range(t.bodies.size()):
		var b := t.bodies[i]
		var q := DieGeometry.rest_quality(t.dice[i].table, b.global_transform.basis.inverse() * Vector3.UP)
		if q < float(settle.get("cocked_dot", 0.985)) and t.nudges[i] < int(settle.get("max_nudges", 4)):
			t.nudges[i] += 1
			b.sleeping = false
			b.apply_central_impulse(Vector3(t.rng.randf_range(-0.4, 0.4), 1.1, t.rng.randf_range(-0.4, 0.4)) * b.mass)
			b.angular_velocity = Vector3(t.rng.randf_range(-6, 6), t.rng.randf_range(-3, 3), t.rng.randf_range(-6, 6))
			pushed = true
	return pushed


## The hidden run is at rest: read each die's landed face, plan its number turn at its fastest replay frame
## still to come, and leave solid dice behind for later throws.
func _settle_sim(t: _Throw) -> void:
	var from := maxi(int(ceil(t.play_pos)) + 2, 1)
	for i in range(t.dice.size()):
		var frames: Array = t.frames[i]
		var final_t: Transform3D = frames.back()
		var up_local := final_t.basis.orthonormalized().inverse() * Vector3.UP
		var landed := DieGeometry.read_up(t.dice[i].table, up_local)
		t.swap_basis[i] = DieGeometry.symmetry_to(t.dice[i].table, int(t.plan[i]["value"]), landed.get("dir", Vector3.UP) as Vector3)
		var spins: Array = t.spins[i]
		var best := mini(from, frames.size() - 1)
		var best_spin := -1.0
		for f in range(from, spins.size()):
			if float(spins[f]) > best_spin:
				best_spin = float(spins[f])
				best = f
		t.swap_at[i] = best
		t.statics.append(_solid_at(t.dice[i], final_t))
		t.bodies[i].queue_free()
	t.bodies.clear()
	t.state = "settled"


func _process(_delta: float) -> void:
	# Real time, not scaled time: replays keep their pace whatever the game's time scale is.
	var now := Time.get_ticks_usec()
	var dt := clampf(float(now - _last_us) / 1000000.0, 0.0, 0.1) if _last_us > 0 else 1.0 / 60.0
	_last_us = now
	var stream: Dictionary = tunables.get("stream", {})
	var delay := float(stream.get("delay", 1.1))
	var active := false
	for id: String in _throws.keys():
		var t: _Throw = _throws[id]
		if t.state == "rest" or t.frames.is_empty():
			continue
		active = true
		var recorded := (t.frames[0] as Array).size()
		if t.play_pos < 0.0:
			var held := float(now - t.start_us) / 1000000.0
			if held < delay:
				_rattle(t, now, stream)
				_shake_cup(t, held, delay)
				continue
			_begin_replay(t)
		var rate := 1.0
		if t.state == "sim":
			# Don't run past the last frame a die spun fast before its landed face is known (its numbers turn there).
			var limit := INF
			for i in range(t.last_fast.size()):
				if t.last_fast[i] > 0:
					limit = minf(limit, float(t.last_fast[i]))
			if t.play_pos >= limit - 3.0:
				rate = float(stream.get("slow_rate", 0.35))
			if t.play_pos > recorded - 4.0:
				rate = 0.0  # the hidden run fell behind (a slow frame): wait for it
		t.play_pos = minf(t.play_pos + dt * 60.0 * rate, float(recorded - 1))
		_replay(t, t.play_pos)
	if not active:
		_last_us = 0
		set_process(false)


func _rattle(t: _Throw, now: int, stream: Dictionary) -> void:
	if now < t.next_rattle_us:
		return
	var gap: Array = stream.get("rattle_ms", [70, 150])
	t.next_rattle_us = now + int(_rng.randf_range(float(gap[0]), float(gap[1])) * 1000.0)
	var at := t.cup.position if t.cup != null else t.cup_base
	impact.emit(_rng.randf_range(0.15, 0.5), at, String(t.dice_set.get("sound", "stone")), true)


func _begin_replay(t: _Throw) -> void:
	t.play_pos = 0.0
	t.next_impact = 0
	if t.cup != null:
		var cup := t.cup
		t.cup = null
		var fade := cup.create_tween()
		fade.tween_property(cup, "position", cup.position + Vector3(-0.25, 0.35, 0.0), 0.45).set_ease(Tween.EASE_OUT)
		fade.parallel().tween_property(cup, "scale", Vector3.ONE * 0.85, 0.45)
		fade.parallel().tween_method(func(a: float) -> void: _cup_alpha(cup, a), 1.0, 0.0, 0.45)
		fade.tween_callback(cup.queue_free)
	for v: DieVisual in t.dice:
		v.visible = true
	if t.tag == null:
		t.tag = _make_tag(t.label, t.color)
		if t.tag != null:
			add_child(t.tag)
	shake_ended.emit(t.roller_id)
	throw_started.emit(t.roller_id, t.dice.duplicate())


func _replay(t: _Throw, f: float) -> void:
	var k := int(floor(f))
	var w := f - k
	var centre := Vector3.ZERO
	for i in range(t.dice.size()):
		var frames: Array = t.frames[i]
		var a: Transform3D = frames[mini(k, frames.size() - 1)]
		var b: Transform3D = frames[mini(k + 1, frames.size() - 1)]
		var tr := a.interpolate_with(b, w)
		var v := t.dice[i]
		if t.state == "settled" and not t.swapped[i] and k >= t.swap_at[i]:
			t.swapped[i] = true
			v.set_symmetry(t.swap_basis[i])
		v.global_transform = Transform3D(tr.basis.orthonormalized(), tr.origin)
		v.speed = (b.origin - a.origin).length() * 60.0
		v.angular_speed = (a.basis.get_rotation_quaternion().angle_to(b.basis.get_rotation_quaternion())) * 60.0
		centre += tr.origin
	if t.tag != null and not t.dice.is_empty():
		centre /= t.dice.size()
		var want := Vector3(centre.x, 1.25, centre.z)
		t.tag.position = t.tag.position.lerp(want, 0.2) if f > 0.0 else want
	while t.next_impact < t.impacts.size() and float(int(t.impacts[t.next_impact]["tick"])) <= f:
		var e: Dictionary = t.impacts[t.next_impact]
		var i := int(e["die"])
		var pos: Vector3 = e["pos"]
		impact.emit(float(e["strength"]), pos, String(t.dice_set.get("sound", "stone")), false)
		if not t.touched[i] and pos.y < t.dice[i].radius_world * 1.6:
			t.touched[i] = true
			die_touched_down.emit(t.dice[i], pos)
			if board != null:
				board.mark_landing(pos, float(e["strength"]))
			if own_effects:
				_landing_fx(t, t.dice[i], pos)
		t.next_impact += 1
	if t.state == "settled" and f >= float((t.frames[0] as Array).size() - 1):
		for i in range(t.dice.size()):
			if not t.swapped[i]:
				t.swapped[i] = true
				t.dice[i].set_symmetry(t.swap_basis[i])
			t.dice[i].speed = 0.0
			t.dice[i].angular_speed = 0.0
		_finish_throw(t)


## A throw is at rest: read its dice, flourish, report.
func _finish_throw(t: _Throw) -> void:
	t.state = "rest"
	t.frames = []
	t.spins = []
	var crit_done := false
	var shown: Array[int] = []
	for i in range(t.dice.size()):
		var v := t.dice[i]
		v.visible = true
		var top := v.top_entry()
		var value := int(top.get("value", 0))
		shown.append(value)
		if t.roller_id == SOLO:
			die_landed.emit(i, value)
		die_settled.emit(v, value)
		if not v.kept and own_effects:
			v.set_dim(1.0)
		var is_crit := bool(t.outcome.get("crit", false))
		var is_fumble := bool(t.outcome.get("fumble", false))
		if not crit_done and v.kind == "d20" and v.kept and (is_crit or is_fumble):
			crit_done = true
			flourish.emit(&"crit" if is_crit else &"fumble", v)
			if own_effects:
				_flourish_fx(t, v, is_crit)
	if t.statics.is_empty():
		for v: DieVisual in t.dice:
			t.statics.append(_solid_at(v, v.global_transform))
	if t.tag == null and not t.label.is_empty():
		t.tag = _make_tag(t.label, t.color)
		if t.tag != null:
			add_child(t.tag)
			t.tag.position = _cluster_centre(t) + Vector3(0, 1.1, 0)
	var told := t.outcome.duplicate()
	if not told.has("max"):
		told["max"] = _all_max(t) and String(told.get("kind", "")) == "damage"
	outcome_revealed.emit(t.roller_id, told, t.dice.duplicate())
	throw_finished.emit(t.roller_id, shown)
	roll_finished.emit(shown)
	_update_busy()


## Every kept die shows its highest face (max damage).
func _all_max(t: _Throw) -> bool:
	var any := false
	for i in range(t.plan.size()):
		var p: Dictionary = t.plan[i]
		if not bool(p["kept"]):
			continue
		any = true
		var top := {"d4": 4, "d6": 6, "d8": 8, "d10": 10, "d12": 12, "d20": 20, "d3": 3}
		if not top.has(String(p["kind"])) or int(p["value"]) != int(top[String(p["kind"])]):
			return false
	return any


func _update_busy() -> void:
	var any := false
	for id: String in _throws:
		any = any or (_throws[id] as _Throw).state != "rest"
	busy = any


## A resting die becomes a static collider, so later throws bounce off it.
func _solid_at(v: DieVisual, at: Transform3D) -> StaticBody3D:
	var s := StaticBody3D.new()
	s.collision_layer = DICE_LAYER
	s.collision_mask = 0
	var cs := CollisionShape3D.new()
	cs.shape = v.collision_shape()
	s.add_child(cs)
	add_child(s)
	s.global_transform = Transform3D(at.basis.orthonormalized(), at.origin)
	return s


# ------------------------------------------------------------------------------------------------ the cup

## A clear glass dice cup: open at the top, thick-bottomed, with a bright rim so it reads against the felt.
func _make_cup(t: _Throw) -> Node3D:
	var root := Node3D.new()
	root.name = "Cup_%s" % t.roller_id
	var glass := StandardMaterial3D.new()
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.albedo_color = Color(0.86, 0.92, 1.0, 0.16)
	glass.roughness = 0.04
	glass.metallic_specular = 0.9
	glass.rim_enabled = true
	glass.rim = 0.6
	glass.rim_tint = 0.2
	glass.cull_mode = BaseMaterial3D.CULL_DISABLED
	glass.set_meta(&"base_alpha", 0.16)
	var body := MeshInstance3D.new()
	var tube := CylinderMesh.new()
	tube.top_radius = 0.43
	tube.bottom_radius = 0.36
	tube.height = 0.78
	tube.cap_top = false
	tube.radial_segments = 40
	tube.rings = 1
	body.mesh = tube
	body.material_override = glass
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(body)
	var rim_mat := StandardMaterial3D.new()
	rim_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rim_mat.albedo_color = Color(t.color, 0.55)
	rim_mat.emission_enabled = false
	rim_mat.roughness = 0.2
	rim_mat.set_meta(&"base_alpha", 0.55)
	var rim := MeshInstance3D.new()
	var ring := TorusMesh.new()
	ring.inner_radius = 0.41
	ring.outer_radius = 0.45
	ring.rings = 40
	ring.ring_segments = 8
	rim.mesh = ring
	rim.material_override = rim_mat
	rim.position.y = 0.39
	root.add_child(rim)
	return root


## Shaken in the hand, then tipped toward the tray just before the dice come out.
func _shake_cup(t: _Throw, held: float, delay: float) -> void:
	if t.cup == null:
		return
	var tip := clampf((held - (delay - 0.3)) / 0.3, 0.0, 1.0)
	var shake := (1.0 - tip) * minf(held / 0.15, 1.0)
	var wob := Vector3(sin(held * 71.0) * 0.07, absf(sin(held * 53.0)) * 0.06, cos(held * 61.0) * 0.05) * shake
	t.cup.position = t.cup_base + wob + Vector3(-0.1, 0.12, 0.0) * tip
	t.cup.rotation = Vector3(sin(held * 47.0) * 0.12 * shake, 0.0, sin(held * 59.0) * 0.14 * shake - 1.75 * tip * tip)


func _cup_alpha(cup: Node3D, a: float) -> void:
	if not is_instance_valid(cup):
		return
	for c: Node in cup.get_children():
		if c is MeshInstance3D:
			var m := (c as MeshInstance3D).material_override as StandardMaterial3D
			if m != null:
				m.albedo_color.a = float(m.get_meta(&"base_alpha", 1.0)) * a


# ------------------------------------------------------------------------------------------------ lanes, tags

func _lane_of(roller_id: String) -> int:
	if roller_id == SOLO:
		return 0
	var i := _lane_order.find(roller_id)
	if i < 0:
		_lane_order.append(roller_id)
		i = _lane_order.size() - 1
	return i


func _active_lane_count() -> int:
	var n := 0
	for id: String in _throws:
		if id != SOLO:
			n = maxi(n, _lane_of(id) + 1)
	return maxi(n, 1)


## Lanes: one roller gets the whole tray; 2 side by side; 3-4 a 2x2 grid; 5-8 a 4x2 grid.
func _lane_rect(index: int) -> Rect2:
	var size := tray_size()
	var n := maxi(_active_lane_count(), _lane_order.size())
	var cols := 1
	var rows := 1
	if n == 2:
		cols = 2
	elif n <= 4 and n > 2:
		cols = 2
		rows = 2
	elif n > 4:
		cols = 4
		rows = 2
	var cell := Vector2(size.x / cols, size.y / rows)
	var slot := index % (cols * rows)
	var col := slot % cols
	var row := slot / cols
	return Rect2(Vector2(-size.x * 0.5 + col * cell.x, -size.y * 0.5 + row * cell.y), cell)


func _make_tag(text: String, color: Color) -> Label3D:
	if text.is_empty():
		return null
	var l := Label3D.new()
	l.text = text
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.font_size = 56
	l.pixel_size = 0.0055
	l.outline_size = 14
	l.modulate = color
	l.outline_modulate = Color(0.05, 0.04, 0.07, 0.85)
	l.no_depth_test = true
	l.render_priority = 5
	if _tag_font == null:
		_tag_font = UiTokens.heading_font()  # once per tray: looking a system font up costs tens of ms
	l.font = _tag_font
	return l


func _cluster_centre(t: _Throw) -> Vector3:
	var c := Vector3.ZERO
	for v: DieVisual in t.dice:
		c += v.global_position
	return c / maxf(t.dice.size(), 1.0)


## A small folding DM screen, for hidden rolls.
func _dm_screen() -> Node3D:
	var root := Node3D.new()
	root.name = "DmScreen"
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("5a3520")
	mat.roughness = 0.55
	var face := StandardMaterial3D.new()
	face.albedo_color = Color("d9c9a3")
	face.roughness = 0.8
	for k in range(3):
		var panel := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.62, 0.8, 0.04)
		panel.mesh = box
		panel.material_override = mat if k != 1 else face
		var ang := (k - 1) * deg_to_rad(28.0)
		panel.position = Vector3(sin(ang) * 0.6, 0.4, cos(ang) * 0.6 - 0.6)
		panel.rotation.y = ang
		root.add_child(panel)
	return root


# ------------------------------------------------------------------------------------------------ at rest

## Fast dice and displays: every die placed at rest with its value on top, inside its lane.
func _place_throw_at_rest(t: _Throw, random_yaw: bool, compact: bool = false) -> void:
	var lane := _lane_rect(_lane_of(t.roller_id)) if t.roller_id != SOLO else Rect2(-tray_size() * 0.5, tray_size())
	var spacing := float((tunables.get("display", {}) as Dictionary).get("spacing", 0.95))
	var count := t.dice.size()
	var per_row := maxi(1, int(floor((lane.size.x - 0.6) / spacing)))
	if compact and count > 4:
		per_row = mini(per_row, ceili(count / 2.0))
	var rows := ceili(float(count) / per_row)
	for i in range(count):
		var v := t.dice[i]
		var row := i / per_row
		var col := i % per_row
		var in_row := mini(per_row, count - row * per_row)
		var x := lane.get_center().x + (float(col) - (in_row - 1) * 0.5) * spacing + (0.25 * spacing if row % 2 == 1 and compact else 0.0)
		var z := lane.get_center().y + (float(row) - (rows - 1) * 0.5) * spacing * 1.05
		var up_dir: Vector3 = v.table[0]["dir"]
		v.set_symmetry(DieGeometry.symmetry_to(v.table, int(t.plan[i]["value"]), up_dir))
		var yaw := _rng.randf_range(-0.6, 0.6) if random_yaw else (float(col) - (in_row - 1) * 0.5) * -0.12
		var b := Basis(Vector3.UP, yaw) * Basis(Quaternion(up_dir, Vector3.UP))
		# Grounded by its measured base: the lowest hull point sits on the felt (y = 0).
		var lift := -v.lowest_offset(b)
		v.global_transform = Transform3D(b, Vector3(x, lift, z))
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


func _trim() -> void:
	while dice.size() > MAX_DICE:
		var oldest := dice[0]
		var victim := oldest.roller_id
		if victim.is_empty() or not _throws.has(victim):
			dice.remove_at(0)
			oldest.queue_free()
		else:
			clear_roller(victim)


static func _is_dm_set(dice_set: Dictionary) -> bool:
	return String(dice_set.get("model", "")) == DicePackLibrary.DM_DEFAULT_SET


# ------------------------------------------------------------------------------------------------ own effects

## Simple effects for when no DiceFeel director is attached (Workshop, tests).
func _landing_fx(t: _Throw, v: DieVisual, at: Vector3) -> void:
	var kind := String((t.dice_set.get("effects", {}) as Dictionary).get("landing", "dust"))
	var floor_at := Vector3(at.x, 0.02, at.z)
	if kind == "dust" or kind == "sparks":
		DiceFx.burst(fx_root, floor_at, kind, Color(1.0, 0.85, 0.6), 0.5)
	var _unused := v


func _flourish_fx(t: _Throw, v: DieVisual, crit: bool) -> void:
	var effects: Dictionary = t.dice_set.get("effects", {})
	var kind := String(effects.get("crit" if crit else "fumble", "golden_burst" if crit else "smoke"))
	if kind == "none":
		return
	var c := Color(1.0, 0.78, 0.35) if crit else Color(0.6, 0.2, 0.25)
	DiceFx.flash_light(fx_root, v.global_position + Vector3(0, 0.6, 0), c, 5.0 if crit else 2.5, 1.4, 4.0)
	DiceFx.burst(fx_root, v.global_position, kind, c, 1.2 if crit else 0.9)


# ------------------------------------------------------------------------------------------------ helpers

func _mm() -> float:
	return float(tunables.get("mm_to_world", 0.024))


func _random_quat(rng: RandomNumberGenerator) -> Quaternion:
	var u1 := rng.randf()
	var u2 := rng.randf() * TAU
	var u3 := rng.randf() * TAU
	return Quaternion(sqrt(1.0 - u1) * sin(u2), sqrt(1.0 - u1) * cos(u2), sqrt(u1) * sin(u3), sqrt(u1) * cos(u3))


# ------------------------------------------------------------------------------------------------ the tray

## Colliders only; DiceBoard draws what you see.
func _build_tray() -> void:
	var t: Dictionary = tunables.get("tray", {})
	var w := float(t.get("width", 7.2))
	var d := float(t.get("depth", 4.6))
	var wall_h := float(t.get("wall_height", 0.62))
	var wall_t := float(t.get("wall_thickness", 0.34))
	var lid_h := float(t.get("lid_height", 3.4))
	board = DiceBoard.new()
	board.name = "Board"
	add_child(board)
	board.build(w, d, wall_h, wall_t)
	var body := StaticBody3D.new()
	body.name = "Tray"
	body.collision_layer = TRAY_LAYER
	body.collision_mask = 0
	var pm := PhysicsMaterial.new()
	pm.friction = float(tunables.get("friction", 0.55)) + 0.15
	pm.bounce = float(tunables.get("bounce", 0.3))
	body.physics_material_override = pm
	add_child(body)
	# Floor slab (top at y = 0), walls as tall as the lid, and a lid: no die can leave the tray.
	var hw := w * 0.5 + wall_t * 0.5
	var hd := d * 0.5 + wall_t * 0.5
	for spec: Array in [[Vector3(w + wall_t * 2.0, 0.6, d + wall_t * 2.0), Vector3(0, -0.3, 0)],
			[Vector3(wall_t, lid_h, d + wall_t * 2.0), Vector3(-hw, lid_h * 0.5, 0)], [Vector3(wall_t, lid_h, d + wall_t * 2.0), Vector3(hw, lid_h * 0.5, 0)],
			[Vector3(w, lid_h, wall_t), Vector3(0, lid_h * 0.5, -hd)], [Vector3(w, lid_h, wall_t), Vector3(0, lid_h * 0.5, hd)],
			[Vector3(w + wall_t * 2.0, 0.3, d + wall_t * 2.0), Vector3(0, lid_h + 0.15, 0)]]:
		var cs := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = spec[0]
		cs.shape = shape
		cs.position = spec[1]
		body.add_child(cs)
