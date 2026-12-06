extends TestCase
## Weather and ambient effects (game/vfx/vfx_weather.gd through VfxPlayer.start_weather).

var vfx: VfxPlayer
var cam: Camera3D
var area := Rect2(-30, -20, 120, 80)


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
	cam.position = Vector3(0, 14, 12)
	cam.look_at(Vector3.ZERO)
	vfx.camera = cam


func after_each() -> void:
	if is_instance_valid(vfx):
		vfx.free()
	if is_instance_valid(cam):
		cam.free()


func _run(seconds: float, step: float = 0.1) -> void:
	var t := 0.0
	while t < seconds:
		vfx.advance(step)
		t += step


func test_every_sky_weather_plays_and_stops() -> void:
	var kinds: Array = PowersModule.WEATHER_KINDS.duplicate()
	kinds.append_array(["grass", "dust", "drips"])
	for kind: String in kinds:
		if kind.is_empty():
			continue
		var h := vfx.start_weather(area, {"kind": kind, "intensity": 0.7, "wind": 0.4})
		assert_true(h != 0, "%s plays" % kind)
		var st := vfx.weather.state_of(h)
		assert_true(not (st["emitters"] as Array).is_empty() or not (st["drips"] as Array).is_empty(), "%s has emitters" % kind)
		vfx.stop_weather(h)
	assert_eq(vfx.weather_active(), 0)
	_run(20.0, 0.5)
	assert_eq(vfx.pool.in_use(), 0, "every emitter went back to the pool")


func test_unknown_kind_or_effects_off_plays_nothing() -> void:
	assert_eq(vfx.start_weather(area, {"kind": "frogs"}), 0)
	vfx.enabled = false
	assert_eq(vfx.start_weather(area, {"kind": "rain"}), 0)


func test_light_and_heavy_rain_differ_and_retune_live() -> void:
	var h := vfx.start_weather(area, {"kind": "rain", "intensity": 0.25, "wind": 0.1})
	var drops: GPUParticles3D = ((vfx.weather.state_of(h)["emitters"] as Array)[0] as Dictionary)["node"]
	var light_ratio := drops.amount_ratio * float(drops.amount)
	assert_eq(vfx.set_weather(h, {"kind": "rain", "intensity": 0.95, "wind": 0.8}), h, "same kind: the same weather, retuned")
	var heavy_ratio := drops.amount_ratio * float(drops.amount)
	assert_true(heavy_ratio > light_ratio * 2.0, "heavy rain has far more drops (%d vs %d)" % [heavy_ratio, light_ratio])
	var h2 := vfx.set_weather(h, {"kind": "snow", "intensity": 0.5})
	assert_true(h2 != h and h2 != 0, "a new kind starts afresh")
	assert_eq(vfx.weather_active(), 1)


## The names of the layers a weather drew (a dense layer is split over several emitters).
func _layers_of(h: int) -> Array:
	var names: Array = []
	for e: Dictionary in vfx.weather.state_of(h)["emitters"]:
		var n := String((e["layer"] as Dictionary).get("name", ""))
		if not names.has(n):
			names.append(n)
	return names


func test_rain_splashes_where_it_lands_but_not_on_low() -> void:
	var h := vfx.start_weather(area, {"kind": "rain", "intensity": 0.8})
	var high := _layers_of(h)
	var drops := 0
	for e: Dictionary in vfx.weather.state_of(h)["emitters"]:
		if String((e["layer"] as Dictionary).get("name", "")) == "drops":
			drops += 1
			assert_true((e["node"] as GPUParticles3D).amount <= 1024)
	vfx.stop_weather(h)
	vfx.tier_override = "low"
	var h2 := vfx.start_weather(area, {"kind": "rain", "intensity": 0.8})
	var low := _layers_of(h2)
	assert_eq(high.size(), 3, "drops, ripples and spray: %s" % [high])
	assert_true(drops >= 2, "heavy rain on High is split over several emitters (%d)" % drops)
	assert_eq(low, ["drops"], "Low keeps only the drops")


func test_the_window_follows_the_camera_inside_the_area() -> void:
	var h := vfx.start_weather(area, {"kind": "snow", "intensity": 0.6})
	var w0: Rect2 = vfx.weather.state_of(h)["window"]
	assert_true(w0.size.x <= 40.0 + 0.01, "a 40 m window, not the whole map")
	cam.position = Vector3(60, 14, 30)
	cam.look_at(Vector3(60, 0, 18))
	_run(0.2)
	var w1: Rect2 = vfx.weather.state_of(h)["window"]
	assert_true(w1.get_center().x > w0.get_center().x + 20.0, "it moved with the view")
	assert_true(area.encloses(w1), "and stays inside the map: %s" % [w1])


func test_storm_lightning_strikes_and_respects_reduced_flashes() -> void:
	var strikes: Array = []
	vfx.lightning_struck.connect(func(at: Vector3) -> void: strikes.append(at))
	vfx.comfort_overrides = {"reduce_motion": false, "reduce_flashes": true}
	vfx.start_weather(area, {"kind": "storm", "intensity": 1.0, "wind": 0.6})
	var flashes := 0
	for i in 300:
		vfx.advance(0.1)
		for tr: VfxTrack in vfx._tracks:
			if tr.type == VfxTrack.SCREEN_FLASH:
				flashes += 1
	assert_true(strikes.size() >= 2, "a storm strikes now and then (%d in 30 s)" % strikes.size())
	assert_eq(flashes, 0, "no screen flash with reduced flashes")


func test_dust_fills_sunbeams_and_drips_ripple_where_they_fall() -> void:
	var h := vfx.start_weather(area, {"kind": "dust", "intensity": 0.6, "beams": [{"at": [2, 0, 1], "radius": 1.2, "height": 3.0}, {"at": [6, 0, 1], "radius": 0.8, "height": 3.0}]})
	assert_eq((vfx.weather.state_of(h)["emitters"] as Array).size(), 2, "one emitter per sunbeam")
	var d := vfx.start_weather(area, {"kind": "drips", "intensity": 0.6, "height": 4.0})
	var st := vfx.weather.state_of(d)
	assert_true((st["drips"] as Array).size() >= 3)
	var spot: Dictionary = (st["drips"] as Array)[0]
	var drop: GPUParticles3D = spot["drop"]
	var ripple: GPUParticles3D = spot["ripple"]
	assert_true(absf(drop.global_position.x - ripple.global_position.x) < 0.001, "the ripple is under the drop")
	assert_false(ripple.emitting, "the ripple waits for the first drop to land")
	_run(1.2)
	assert_true(ripple.emitting)


func test_specks_grow_with_distance_so_they_stay_visible() -> void:
	var h := vfx.start_weather(area, {"kind": "snow", "intensity": 0.6})
	var st := vfx.weather.state_of(h)
	var flakes: GPUParticles3D = ((st["emitters"] as Array)[0] as Dictionary)["node"]
	var far_k := float(st["view_k"])
	var far_size: Vector2 = (flakes.process_material as ShaderMaterial).get_shader_parameter(&"size")
	assert_true(far_k > 2.0, "18 m away: drawn bigger (%.2f)" % far_k)
	cam.position = Vector3(0, 3, 3)
	cam.look_at(Vector3.ZERO)
	_run(0.2)
	var near_size: Vector2 = (flakes.process_material as ShaderMaterial).get_shader_parameter(&"size")
	assert_eq(float(st["view_k"]), 1.0, "up close: true size")
	assert_true(far_size.y > near_size.y * 2.0, "flakes %.3f m far vs %.3f m near" % [far_size.y, near_size.y])
