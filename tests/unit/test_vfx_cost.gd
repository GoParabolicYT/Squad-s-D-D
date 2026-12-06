extends TestCase
## What playing effects costs the CPU (VfxPlayer.play): the frame a salvo starts on must stay smooth. Prints
## the numbers ("[vfx cost]") so changes can be compared; the limits are loose (machines differ, CI is busy).

var vfx: VfxPlayer
var cam: Camera3D


func before_each() -> void:
	vfx = VfxPlayer.new()
	vfx.auto_warm_up = false
	vfx.auto_connect = false
	vfx.tier_override = "high"
	vfx.sounds_enabled = false
	vfx.comfort_overrides = {"reduce_motion": false, "reduce_flashes": false}
	vfx.ground_ray_mask = 0
	tree.root.add_child(vfx)
	cam = Camera3D.new()
	cam.set_meta("gfx_ignore", true)
	tree.root.add_child(cam)
	cam.position = Vector3(0, 12, 12)
	vfx.camera = cam


func after_each() -> void:
	if is_instance_valid(vfx):
		vfx.free()
	if is_instance_valid(cam):
		cam.free()


func _salvo() -> void:
	var ring: Array = []
	for i in 10:
		var a := TAU * float(i) / 10.0
		ring.append(Vector3(cos(a) * 4.0, 0.0, sin(a) * 4.0))
	vfx.play(&"sphere_burst", &"fire", Vector3(-8, 0, 0), Vector3.ZERO, {"radius_ft": 20, "targets": ring})
	for k in 3:
		vfx.play(&"line", &"lightning", Vector3(-10, 0, -4 + k * 4), Vector3(10, 0, -4 + k * 4), {"length_ft": 60, "width_ft": 5})


## The best of `reps` runs (a busy machine only ever adds time).
func _avg_ms(fn: Callable, reps: int) -> float:
	var best := 1 << 40
	for i in reps:
		var t0 := Time.get_ticks_usec()
		fn.call()
		best = mini(best, Time.get_ticks_usec() - t0)
		vfx.stop_all()
	return float(best) / 1000.0


## Plays a salvo to the end, so parts built late (a fireball's blast after its flight) are made too.
func _salvo_through() -> void:
	_salvo()
	for f in 150:
		vfx.advance(1.0 / 60.0)
	vfx.stop_all()


func test_a_salvo_costs_little_cpu() -> void:
	for i in 2:
		_salvo_through()
	var made := vfx.pool.created
	var salvo := _avg_ms(_salvo, 12)
	var fireball := _avg_ms(func() -> void: vfx.play(&"sphere_burst", &"fire", Vector3(-8, 0, 0), Vector3.ZERO, {"radius_ft": 20}), 12)
	var bolt := _avg_ms(func() -> void: vfx.play(&"spell_bolt", &"fire", Vector3(-8, 0, 0), Vector3.ZERO, {}), 12)
	var hit := _avg_ms(func() -> void: vfx.play(&"melee_hit", &"slashing", Vector3(-1, 0, 0), Vector3.ZERO, {}), 12)
	var ring10: Array = []
	for i in 10:
		ring10.append(Vector3(cos(float(i)), 0.0, sin(float(i))) * 4.0)
	var fireball10 := _avg_ms(func() -> void: vfx.play(&"sphere_burst", &"fire", Vector3(-8, 0, 0), Vector3.ZERO, {"radius_ft": 20, "targets": ring10}), 12)
	var line := _avg_ms(func() -> void: vfx.play(&"line", &"lightning", Vector3(-10, 0, 0), Vector3(10, 0, 0), {"length_ft": 60, "width_ft": 5}), 12)
	_salvo()
	var frames := 0
	var tf := Time.get_ticks_usec()
	while vfx.active_effects() > 0 and frames < 400:
		vfx.advance(1.0 / 60.0)
		frames += 1
	var per_frame := float(Time.get_ticks_usec() - tf) / float(maxi(frames, 1)) / 1000.0
	print("[vfx cost] fireball x10 targets %.2f ms | lightning line %.2f ms | advance per frame during a salvo %.3f ms over %d frames" % [fireball10, line, per_frame, frames])
	var t0 := Time.get_ticks_usec()
	for i in 40:
		vfx.library.resolve("sphere_burst", "fire", {"radius_ft": 20})
	var resolve := float(Time.get_ticks_usec() - t0) / 40.0 / 1000.0
	_salvo()
	var emitters := vfx.pool.in_use()
	vfx.stop_all()
	print("[vfx cost] salvo (10-target fireball + 3 bolts) %.2f ms, %d nodes | fireball %.2f | fire bolt %.2f | melee hit %.2f | resolve %.3f ms | new nodes after warm: %d" % [
		salvo, emitters, fireball, bolt, hit, resolve, vfx.pool.created - made])
	vfx.profile_cpu = true
	vfx.profile.clear()
	_salvo()
	vfx.stop_all()
	vfx.profile_cpu = false
	print("[vfx cost] one salvo by layer type (us): %s" % [vfx.profile])
	assert_eq(vfx.pool.created, made, "a warmed pool makes no new nodes")
	assert_true(salvo < 60.0, "a salvo took %.1f ms" % salvo)


## The worst frame of a salvo, building everything at once vs spread over the frames before each part shows.
func test_spreading_the_build_lowers_the_worst_frame() -> void:
	var worst := {}
	for lazy: bool in [false, true]:
		vfx.lazy_build = lazy
		_salvo_through()  # warm the pool for this way of building
		var w := 1 << 40
		for rep in 8:
			var t1 := Time.get_ticks_usec()
			_salvo()
			var m := Time.get_ticks_usec() - t1
			for f in 60:
				var t2 := Time.get_ticks_usec()
				vfx.advance(1.0 / 60.0)
				m = maxi(m, Time.get_ticks_usec() - t2)
			vfx.stop_all()
			w = mini(w, m)
		worst[lazy] = float(w) / 1000.0
	vfx.lazy_build = true
	print("[vfx cost] worst frame of a salvo: all at once %.2f ms, spread %.2f ms" % [worst[false], worst[true]])
	# Best of 8 on a busy machine: allow 10% noise; it is usually about half.
	assert_true(float(worst[true]) < float(worst[false]) * 1.1, "spreading the build doesn't raise the worst frame")


func test_warm_for_readies_a_scenes_looks() -> void:
	var looks := VfxPlayer.looks_in({"monsters": [{"name": "Ghoul", "actions": [{"name": "Claws"}, {"name": "Bite"}]}],
		"party": [{"name": "Mira", "spells": ["Fireball", "Cure Wounds"], "weapons": ["Light Crossbow"]}]})
	for n: String in ["Claws", "Bite", "Fireball", "Cure Wounds", "Light Crossbow"]:
		assert_true(looks.has(n), "looks_in finds %s in %s" % [n, looks])
	looks.append("sphere_burst:lightning")
	var r: Dictionary = await vfx.warm_for(looks + ["no such thing at all qq"], {"max_targets": 8})
	print("[vfx cost] warm_for %s" % [r])
	assert_true(int(r["looks"]) >= 6, "most names have a look: %s" % [r])
	assert_eq(vfx.active_effects(), 0, "nothing left playing")
	assert_eq(vfx.shake_level(), 0.0, "no shake while warming")
	var made := vfx.pool.created
	var ring: Array = []
	for i in 8:
		ring.append(Vector3(cos(float(i)), 0.0, sin(float(i))) * 3.0)
	vfx.play_action("Fireball", Vector3(-6, 0, 0), Vector3.ZERO, {"targets": ring})
	vfx.play_action("Claws", Vector3(-1, 0, 0), Vector3.ZERO, {})
	assert_eq(vfx.pool.created, made, "the warmed looks make no new nodes when they play")


func test_a_spread_build_still_finishes_once() -> void:
	var done: Array = []
	vfx.effect_finished.connect(func(id: int) -> void: done.append(id))
	_salvo()
	assert_true(vfx.queued_parts() > 0, "the fireball's blast waits while it flies")
	for f in 600:
		vfx.advance(1.0 / 60.0)
	assert_eq(vfx.queued_parts(), 0)
	assert_eq(done.size(), 4, "each of the four effects finished exactly once")
	assert_eq(vfx.active_effects(), 0)
	assert_eq(vfx.pool.in_use(), 0, "every node went back")
	_salvo()
	vfx.advance(0.1)
	vfx.stop_all()
	assert_eq(vfx.queued_parts(), 0, "stop_all drops waiting parts")
	assert_eq(vfx.pool.in_use(), 0)
