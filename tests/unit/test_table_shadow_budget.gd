extends TestCase
## PERF-010: one shadow budget for every light on the board (map lights, lit props, carried torches, fires),
## set by the quality tier's "light_shadows": the brightest and nearest to where the camera looks keep their
## shadows, every other light lights without one, and hidden lights never cast.

var holder: Node3D
var screen: TableScreen


func before_each() -> void:
	holder = Node3D.new()
	tree.root.add_child(holder)


func after_each() -> void:
	holder.queue_free()
	if screen != null:
		screen.on_exit()
		screen.queue_free()
		screen = null


func _omni(x: float, energy: float = 1.0) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.light_energy = energy
	l.omni_range = 6.0
	l.shadow_enabled = true
	l.position = Vector3(x, 1.0, 0.0)
	holder.add_child(l)
	return l


func test_the_nearest_and_brightest_keep_their_shadows() -> void:
	var list: Array[Light3D] = []
	for i in 6:
		list.append(_omni(float(i) * 4.0))
	var far_bright := _omni(40.0, 30.0)
	list.append(far_bright)
	var hidden := _omni(0.5)
	hidden.visible = false
	list.append(hidden)
	assert_eq(LightsView.cap_shadows(list, 2, Vector3.ZERO), 2)
	assert_true(list[0].shadow_enabled, "the nearest")
	assert_true(far_bright.shadow_enabled, "a far but very bright one")
	for i in range(1, 6):
		assert_false(list[i].shadow_enabled, "light %d lights without a shadow" % i)
	assert_false(hidden.shadow_enabled, "a hidden light never casts")
	# the camera moves: the budget follows it
	LightsView.cap_shadows(list, 2, Vector3(20.0, 0.0, 0.0))
	assert_true(list[5].shadow_enabled)
	assert_false(list[0].shadow_enabled)
	assert_eq(LightsView.cap_shadows(list, 0, Vector3.ZERO), 0, "Low: no shadowed lights at all")


func test_the_table_holds_every_light_to_the_tiers_budget() -> void:
	screen = TableScreen.new()
	tree.root.add_child(screen)
	screen.on_enter()
	var v := screen.view
	for i in 8:
		assert_ok(v.request(WallModule.LIGHT_CREATE, {"map": v.map_id, "light": {"x": 1 + i, "y": 2, "preset": "torch"}}))
	v.set_quality("medium")
	var shadowed := 0
	var lit := 0
	for n: Node in v.find_children("*", "OmniLight3D", true, false):
		lit += 1
		if (n as Light3D).shadow_enabled:
			shadowed += 1
	assert_true(lit >= 8, "the torches are lit (%d lights)" % lit)
	assert_true(shadowed <= int(TableQuality.tier("medium").get("light_shadows", 2)), "%d shadowed lights" % shadowed)
	assert_true(shadowed >= 1, "but the nearest keep theirs")
